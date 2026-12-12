import Foundation
import AppKit
import SharedKit

/// Central `@MainActor` coordinator for the AkibaruHost menu bar app.
@MainActor
public final class HostController: ObservableObject {
    @Published public private(set) var isServerRunning: Bool = false
    @Published public private(set) var connectedClients: Int = 0
    @Published public private(set) var serverError: String?
    @Published public private(set) var addressInfo: NetworkAddressInfo
    @Published public private(set) var pairingPayload: PairingPayload
    @Published public private(set) var qrCodeImage: NSImage?
    @Published public private(set) var sessions: [TmuxSession] = []
    @Published public private(set) var recentEvents: [InboxEvent] = []
    @Published public private(set) var tmuxAvailable: Bool = false
    @Published public private(set) var registeredDeviceCount: Int = 0
    @Published public private(set) var isScreenStreaming: Bool = false
    @Published public private(set) var screenRecordingGranted: Bool = false
    @Published public private(set) var accessibilityGranted: Bool = false
    @Published public private(set) var recentLogs: [LogEntry] = []

    public let port: Int
    public let hookPort: Int
    public let hostName: String
    public let keepAwake: KeepAwakeManager
    public let launchAtLogin: LaunchAtLoginManager
    public let hookInstaller: HookInstaller
    public let addonStore: AddonStore
    public let apnsClient: APNsClient
    public let logger: AkibaruLogger

    private let startedAt = Date()
    private let tokenStore: TokenStore
    private let tmuxManager: TmuxManager
    private let inboxManager: AgentInboxManager
    private let screenTargetProvider: ScreenTargetProvider
    private let screenStreamEngine: ScreenStreamEngine
    private let inputInjector: RemoteInputInjector
    private let wsServer: WebSocketServer
    private var refreshTimer: Timer?
    /// Akibaru Guard: safeguard switches + policy settings, and the gate that applies them.
    public let safeguards: SafeguardConfig
    public let gate: GateController

    public init(
        port: Int = AkibaruProtocol.defaultPort,
        hookPort: Int = AkibaruProtocol.defaultHookPort,
        logger: AkibaruLogger = .shared
    ) {
        let safeguards = SafeguardConfig.load()
        self.safeguards = safeguards
        self.port = safeguards.wsPort ?? port
        self.hookPort = safeguards.hookPort ?? hookPort
        self.logger = logger
        let name = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        self.hostName = name

        if let testToken = safeguards.testToken {
            self.tokenStore = TokenStore(backend: .memory, initialToken: testToken)
        } else {
            self.tokenStore = TokenStore()
        }
        self.gate = GateController(config: safeguards, logger: logger)
        if let outbox = safeguards.outboxLogPath {
            OutboxRecorder.shared = OutboxRecorder(path: outbox)
        }
        self.tmuxManager = TmuxManager()
        self.inboxManager = AgentInboxManager(logger: logger)
        self.apnsClient = APNsClient(logger: logger)
        self.keepAwake = KeepAwakeManager()
        self.launchAtLogin = LaunchAtLoginManager(logger: logger)
        self.hookInstaller = HookInstaller(logger: logger)
        self.addonStore = AddonStore(logger: logger)
        self.screenTargetProvider = ScreenTargetProvider(logger: logger)
        self.screenStreamEngine = ScreenStreamEngine(targetProvider: screenTargetProvider, logger: logger)
        self.inputInjector = RemoteInputInjector(logger: logger)

        let addr = NetworkInterfaceDetector.preferredAddress()
        self.addressInfo = addr
        let token = tokenStore.loadOrCreateToken()
        let payload = PairingPayload(host: addr.address, port: self.port, token: token, hostName: name)
        self.pairingPayload = payload
        self.qrCodeImage = payload.pairingURL.flatMap { QRCodeGenerator.generateNSImage(from: $0.absoluteString) }
        self.tmuxAvailable = tmuxManager.resolveTmuxPath() != nil
        self.registeredDeviceCount = apnsClient.allRegisteredDevices().count
        self.screenRecordingGranted = ScreenTargetProvider.isScreenRecordingGranted()
        self.accessibilityGranted = RemoteInputInjector.isAccessibilityGranted()

        self.wsServer = WebSocketServer(
            port: UInt16(clamping: self.port),
            hostName: name,
            tokenStore: tokenStore,
            tmuxManager: tmuxManager,
            inboxManager: inboxManager,
            apnsClient: apnsClient,
            screenTargetProvider: screenTargetProvider,
            screenStreamEngine: screenStreamEngine,
            inputInjector: inputInjector,
            addonStore: addonStore,
            logger: logger
        )

        inboxManager.redactor = SecretRedactor(enabled: safeguards.isOn(.n3))
        wsServer.safeguards = safeguards
        wsServer.gate = gate
        let ws = wsServer
        gate.broadcast = { message in
            ws.broadcast(message)
        }

        wireCallbacks()
        writeTestPairingFileIfNeeded()
    }

    public func startServices() {
        logger.info(.app, "Starting AkibaruHost services", metadata: [
            "host": hostName,
            "wsPort": String(port),
            "hookPort": String(hookPort)
        ])
        apnsClient.logStartupStatus()
        let off = Safeguard.allCases.filter { !safeguards.isOn($0) }.map(\.rawValue)
        if off.isEmpty {
            logger.info(.gate, "Akibaru Guard active: all safeguards ON (n1-n5)")
        } else {
            logger.warning(.gate, "Akibaru Guard: safeguards switched OFF for a red run", metadata: ["off": off.joined(separator: ",")])
        }

        do {
            try wsServer.start()
            serverError = nil
        } catch {
            serverError = error.localizedDescription
            logger.error(.server, "Failed to start WebSocket server", metadata: ["error": error.localizedDescription])
        }

        let diagnostics = makeDiagnosticsProvider()
        let controlAPI = makeControlAPI()
        do {
            try inboxManager.startHookServer(
                port: UInt16(clamping: hookPort),
                diagnostics: diagnostics,
                controlAPI: controlAPI,
                asyncRouter: makeGateRouter(),
                controlToken: makeControlToken()
            )
        } catch {
            logger.error(.diagnostics, "Hook & diagnostics HTTP server failed to start", metadata: ["error": error.localizedDescription])
        }

        refreshNetworkAndSessions()
        startPollingTimer()
    }

    public func stopServices() {
        logger.info(.app, "Stopping AkibaruHost services")
        refreshTimer?.invalidate()
        refreshTimer = nil
        wsServer.stop()
        inboxManager.stopHookServer()
        keepAwake.disable()
    }

    public func refreshNetworkAndSessions() {
        let addr = NetworkInterfaceDetector.preferredAddress()
        if addr != addressInfo {
            addressInfo = addr
            rebuildPairingPayload()
        }
        tmuxAvailable = tmuxManager.resolveTmuxPath() != nil
        registeredDeviceCount = apnsClient.allRegisteredDevices().count
        screenRecordingGranted = ScreenTargetProvider.isScreenRecordingGranted()
        accessibilityGranted = RemoteInputInjector.isAccessibilityGranted()
        isScreenStreaming = screenStreamEngine.isStreaming
        recentLogs = logger.recentEntries(limit: 50)
        refreshSessions()
    }

    public func refreshDiagnostics() {
        screenRecordingGranted = ScreenTargetProvider.isScreenRecordingGranted()
        accessibilityGranted = RemoteInputInjector.isAccessibilityGranted()
        isScreenStreaming = screenStreamEngine.isStreaming
        recentLogs = logger.recentEntries(limit: 100)
    }

    public func requestScreenRecordingPermission() {
        _ = ScreenTargetProvider.requestScreenRecordingAccess()
        refreshDiagnostics()
    }

    public func requestAccessibilityPermission() {
        _ = RemoteInputInjector.requestAccessibilityAccess()
        refreshDiagnostics()
    }

    public func refreshSessions() {
        guard tmuxManager.resolveTmuxPath() != nil else {
            sessions = []
            return
        }
        if let raw = try? tmuxManager.listSessions() {
            sessions = inboxManager.applyStates(to: raw)
        }
    }

    public func createSession(preset: AgentPreset) {
        do {
            let created = try tmuxManager.createSession(name: nil, preset: preset, workingDirectory: nil)
            wsServer.broadcast(.sessionCreated(created))
            refreshSessions()
        } catch {
            serverError = error.localizedDescription
            logger.error(.tmux, "Failed to create session from menu bar", metadata: ["error": error.localizedDescription])
        }
    }

    public func killSession(name: String) {
        do {
            try tmuxManager.killSession(name: name)
            inboxManager.removeSession(sessionName: name)
            wsServer.broadcast(.sessionRemoved(name))
            refreshSessions()
        } catch {
            serverError = error.localizedDescription
            logger.error(.tmux, "Failed to kill session from menu bar", metadata: ["session": name, "error": error.localizedDescription])
        }
    }

    public func rotatePairingToken() {
        _ = tokenStore.rotateToken()
        rebuildPairingPayload()
        logger.info(.auth, "Pairing token rotated")
        // Akibaru Guard N4: phones paired with the old token lose access immediately,
        // even if their connection is still open.
        wsServer.revokeAll()
        writeTestPairingFileIfNeeded()
    }

    /// Akibaru Guard: a fresh random secret for the local control API, written to
    /// `~/.akibaru/control-token-<hookPort>` (0600) for `akibaru-ctl`. The Vault denies reading `~/.akibaru/`.
    private func makeControlToken() -> String {
        let token = TokenStore.generateRandomToken()
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".akibaru")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("control-token-\(hookPort)")
        try? token.write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return token
    }

    /// Test-only (`AKIBARU_TEST_PAIRING_FILE`): lets e2e tests re-pair after a reset.
    private func writeTestPairingFileIfNeeded() {
        guard let path = safeguards.testPairingFile,
              let url = pairingPayload.pairingURL?.absoluteString else { return }
        try? url.write(toFile: path, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    /// Async routes on the local HTTP server: the agent gate (long-poll until the phone decides)
    /// and the pairing reset. No route here can ever approve anything: decisions only come from the phone.
    private func makeGateRouter() -> HookAsyncRouter {
        let gate = self.gate
        return { [weak self] method, path, body, respond in
            let components = URLComponents(string: "http://127.0.0.1\(path)")
            let cleanPath = components?.path ?? path
            let query = components?.queryItems ?? []

            switch (method, cleanPath) {
            case ("POST", "/api/gate/claude"):
                let session = query.first(where: { $0.name == "session" })?.value
                guard let request = GateController.request(fromClaudeHook: body, sessionOverride: session) else {
                    respond("400 Bad Request", GateController.claudeHookResponse(.deny("Akibaru Guard could not read this tool call.")))
                    return true
                }
                gate.handle(request) { decision in
                    respond("200 OK", GateController.claudeHookResponse(decision))
                }
                return true

            case ("POST", "/api/gate"):
                guard let request = GateController.request(fromGeneric: body) else {
                    respond("400 Bad Request", GateController.genericResponse(.deny("Malformed gate request.")))
                    return true
                }
                gate.handle(request) { decision in
                    respond("200 OK", GateController.genericResponse(decision))
                }
                return true

            case ("POST", "/api/pairing/rotate"):
                Task { @MainActor in
                    self?.rotatePairingToken()
                    respond("200 OK", Data("{\"ok\":true}".utf8))
                }
                return true

            default:
                return false
            }
        }
    }

    @discardableResult
    public func publishDemoWidget() throws -> LoomAddon {
        let firstSession = sessions.first?.name
        let demo = AddonStore.makeDemoAddon(sessionName: firstSession)
        return try addonStore.upsert(demo)
    }

    private func rebuildPairingPayload() {
        let token = tokenStore.loadOrCreateToken()
        let payload = PairingPayload(host: addressInfo.address, port: port, token: token, hostName: hostName)
        pairingPayload = payload
        qrCodeImage = payload.pairingURL.flatMap { QRCodeGenerator.generateNSImage(from: $0.absoluteString) }
    }

    private func makeDiagnosticsProvider() -> HookDiagnosticsProvider {
        let startedAt = self.startedAt
        let wsPort = self.port
        let wsServer = self.wsServer
        let tmuxManager = self.tmuxManager
        let inboxManager = self.inboxManager
        let apnsClient = self.apnsClient
        let screenEngine = self.screenStreamEngine

        return HookDiagnosticsProvider(
            health: {
                let uptime = max(0, Int(Date().timeIntervalSince(startedAt)))
                let activeCount = (try? tmuxManager.listSessions().count) ?? inboxManager.allSessionStates().count
                return HealthResponse(
                    status: "ok",
                    uptimeSeconds: uptime,
                    wsPort: wsPort,
                    connectedClients: wsServer.authenticatedClientCount(),
                    activeSessions: activeCount,
                    apnsConfigured: apnsClient.isConfigured,
                    screenStreaming: screenEngine.isStreaming,
                    screenRecordingGranted: ScreenTargetProvider.isScreenRecordingGranted(),
                    accessibilityGranted: RemoteInputInjector.isAccessibilityGranted()
                )
            },
            metrics: {
                let uptime = max(0, Int(Date().timeIntervalSince(startedAt)))
                let states = inboxManager.allSessionStates().mapValues { $0.status.rawValue }
                let activeCount = (try? tmuxManager.listSessions().count) ?? states.count
                return MetricsResponse(
                    uptimeSeconds: uptime,
                    connectedClients: wsServer.authenticatedClientCount(),
                    activeSessions: activeCount,
                    totalEventsEmitted: inboxManager.totalEventsEmitted,
                    sessionStates: states,
                    lastAPNsResult: apnsClient.lastPushResult,
                    screenStream: screenEngine.currentStats()
                )
            }
        )
    }

    private func makeControlAPI() -> HookControlAPI {
        let tmux = self.tmuxManager
        let inbox = self.inboxManager
        let ws = self.wsServer
        let addons = self.addonStore

        return HookControlAPI(
            listSessions: {
                let raw = try tmux.listSessions()
                return inbox.applyStates(to: raw)
            },
            createSession: { name, preset, dir in
                let created = try tmux.createSession(name: name, preset: preset, workingDirectory: dir)
                ws.broadcast(.sessionCreated(created))
                return created
            },
            sendToSession: { sessionName, text, pressEnter in
                let full = pressEnter ? "\(text)\r" : text
                if let data = full.data(using: .utf8) {
                    try tmux.sendRawPTYInput(data, toSession: sessionName)
                    inbox.recordUserInput(sessionName: sessionName)
                }
            },
            killSession: { sessionName in
                try tmux.killSession(name: sessionName)
                inbox.removeSession(sessionName: sessionName)
                ws.broadcast(.sessionRemoved(sessionName))
            },
            listAddons: {
                addons.listAddons()
            },
            upsertAddon: { incoming, byteCount in
                try addons.upsert(incoming, rawByteCount: byteCount)
            },
            undoAddon: { addonId in
                try addons.undo(addonId: addonId)
            },
            removeAddon: { addonId in
                try addons.remove(addonId: addonId)
            },
            addonEvents: { addonId in
                addons.recentEvents(addonId: addonId)
            }
        )
    }

    private func wireCallbacks() {
        addonStore.onAddonUpdated = { [weak self] addon in
            self?.wsServer.broadcast(.addonUpdated(addon))
        }

        addonStore.onAddonRemoved = { [weak self] addonId in
            self?.wsServer.broadcast(.addonRemoved(addonId: addonId))
        }
        wsServer.onStateChange = { [weak self] running, count, error in
            Task { @MainActor in
                guard let self else { return }
                self.isServerRunning = running
                self.connectedClients = count
                if let error {
                    self.serverError = error
                }
                self.registeredDeviceCount = self.apnsClient.allRegisteredDevices().count
            }
        }

        wsServer.onSessionsChanged = { [weak self] in
            Task { @MainActor in
                self?.refreshSessions()
            }
        }

        wsServer.onScreenStreamStateChange = { [weak self] streaming in
            Task { @MainActor in
                self?.isScreenStreaming = streaming
            }
        }

        inboxManager.onInboxEvent = { [weak self] event in
            guard let self else { return }
            self.wsServer.broadcast(.inboxUpdate(event))

            let hostName = self.hostName
            let apns = self.apnsClient
            Task {
                await apns.notifyAllDevices(for: event, hostName: hostName)
            }

            Task { @MainActor in
                self.recentEvents = self.inboxManager.allEvents()
                self.refreshSessions()
            }
        }
    }

    private func startPollingTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNetworkAndSessions()
            }
        }
    }
}
