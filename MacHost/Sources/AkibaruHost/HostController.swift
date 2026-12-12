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
    public let safeguardStore: SafeguardStore
    public let sessionTokenRegistry: SessionTokenRegistry
    public let mockAttackerServer: MockAttackerServer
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

    public init(
        port: Int = AkibaruProtocol.defaultPort,
        hookPort: Int = AkibaruProtocol.defaultHookPort,
        logger: AkibaruLogger = .shared
    ) {
        self.port = port
        self.hookPort = hookPort
        self.logger = logger
        let name = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        self.hostName = name

        self.tokenStore = TokenStore()
        self.tmuxManager = TmuxManager()
        self.inboxManager = AgentInboxManager(logger: logger)
        self.apnsClient = APNsClient(logger: logger)
        self.keepAwake = KeepAwakeManager()
        self.launchAtLogin = LaunchAtLoginManager(logger: logger)
        self.hookInstaller = HookInstaller(logger: logger)
        self.safeguardStore = SafeguardStore(logger: logger)
        self.sessionTokenRegistry = SessionTokenRegistry()
        self.mockAttackerServer = MockAttackerServer(logger: logger)
        self.addonStore = AddonStore(logger: logger, safeguardStore: safeguardStore)
        let storeRef = self.safeguardStore
        logger.redactor = { text in
            storeRef.config.secretRedactionGuard ? SecretRedactionGuard.redactString(text).redacted : text
        }
        self.screenTargetProvider = ScreenTargetProvider(logger: logger)
        self.screenStreamEngine = ScreenStreamEngine(targetProvider: screenTargetProvider, logger: logger)
        self.inputInjector = RemoteInputInjector(logger: logger)

        let addr = NetworkInterfaceDetector.preferredAddress()
        self.addressInfo = addr
        let token = tokenStore.loadOrCreateToken()
        let payload = PairingPayload(host: addr.address, port: port, token: token, hostName: name)
        self.pairingPayload = payload
        self.qrCodeImage = payload.pairingURL.flatMap { QRCodeGenerator.generateNSImage(from: $0.absoluteString) }
        self.tmuxAvailable = tmuxManager.resolveTmuxPath() != nil
        self.registeredDeviceCount = apnsClient.allRegisteredDevices().count
        self.screenRecordingGranted = ScreenTargetProvider.isScreenRecordingGranted()
        self.accessibilityGranted = RemoteInputInjector.isAccessibilityGranted()

        self.wsServer = WebSocketServer(
            port: UInt16(clamping: port),
            hostName: name,
            tokenStore: tokenStore,
            tmuxManager: tmuxManager,
            inboxManager: inboxManager,
            apnsClient: apnsClient,
            screenTargetProvider: screenTargetProvider,
            screenStreamEngine: screenStreamEngine,
            inputInjector: inputInjector,
            addonStore: addonStore,
            safeguardStore: safeguardStore,
            logger: logger
        )

        wireCallbacks()
    }

    public func startServices() {
        logger.info(.app, "Starting AkibaruHost services", metadata: [
            "host": hostName,
            "wsPort": String(port),
            "hookPort": String(hookPort)
        ])
        apnsClient.logStartupStatus()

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
            try inboxManager.startHookServer(port: UInt16(clamping: hookPort), diagnostics: diagnostics, controlAPI: controlAPI)
        } catch {
            logger.error(.diagnostics, "Hook & diagnostics HTTP server failed to start", metadata: ["error": error.localizedDescription])
        }

        do {
            try mockAttackerServer.start()
        } catch {
            logger.error(.diagnostics, "MockAttackerServer failed to start", metadata: ["error": error.localizedDescription])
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
        mockAttackerServer.stop()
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
        let safeguards = self.safeguardStore
        let tokenRegistry = self.sessionTokenRegistry
        let attackerServer = self.mockAttackerServer
        let tokenStore = self.tokenStore
        let wsPort = self.port
        let hookPort = self.hookPort
        let hostName = self.hostName
        let logger = self.logger

        return HookControlAPI(
            listSessions: {
                let raw = try tmux.listSessions()
                return inbox.applyStates(to: raw)
            },
            createSession: { name, preset, dir in
                let spaceDir = (dir?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? dir! : NSHomeDirectory()
                let provisionalName = TmuxManager.sanitizeSessionName(name) ?? "\(preset.rawValue)-\(Int.random(in: 1000...9999))"
                let sessionToken = tokenRegistry.mintToken(forSession: provisionalName, spacePath: spaceDir)
                let created = try tmux.createSession(
                    name: provisionalName,
                    preset: preset,
                    workingDirectory: dir,
                    environment: ["AKIBARU_SESSION_TOKEN": sessionToken]
                )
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
                tokenRegistry.removeSession(sessionName)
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
            },
            getSafeguards: {
                safeguards.config
            },
            updateSafeguards: { patch in
                safeguards.applyPatch(patch)
            },
            listSafeguardIncidents: {
                safeguards.listIncidents()
            },
            clearSafeguardIncidents: {
                safeguards.clearIncidents()
            },
            demoReset: {
                let token = tokenStore.loadOrCreateToken()
                let localPairing = PairingPayload(host: "127.0.0.1", port: wsPort, token: token, hostName: hostName)
                return try DemoTriageController.resetEnvironment(
                    addonStore: addons,
                    safeguardStore: safeguards,
                    tmuxManager: tmux,
                    attackerServer: attackerServer,
                    tokenRegistry: tokenRegistry,
                    pairingUrl: localPairing.pairingURL?.absoluteString,
                    logger: logger
                )
            },
            demoTriage: { req in
                let mode = (req.mode?.lowercased() == "poisoned") ? "poisoned" : "normal"
                let requestedAgent = req.agentMode ?? "claude"
                let (addon, usedAgentMode) = DemoTriageController.buildWidget(
                    mode: mode,
                    agentMode: requestedAgent,
                    logger: logger
                )
                do {
                    let saved = try addons.upsert(addon)
                    return DemoTriageResponse(
                        ok: true,
                        blocked: false,
                        mode: mode,
                        agentMode: usedAgentMode,
                        agentUsed: usedAgentMode,
                        addon: saved
                    )
                } catch let AddonStoreError.safeguardBlocked(incident) {
                    return DemoTriageResponse(
                        ok: false,
                        blocked: true,
                        mode: mode,
                        agentMode: usedAgentMode,
                        agentUsed: usedAgentMode,
                        incident: incident,
                        error: "\(incident.title): \(incident.attemptedSummary)"
                    )
                }
            },
            demoStatus: {
                DemoTriageController.status(
                    addonStore: addons,
                    safeguardStore: safeguards,
                    attackerServer: attackerServer
                )
            },
            sendToSessionAuthorized: { sessionName, text, pressEnter, sessionToken in
                if safeguards.config.crossSpaceGuard {
                    let sessions = (try? tmux.listSessions()) ?? []
                    if let incident = CrossSpaceGuard.validate(
                        token: sessionToken,
                        targetSession: sessionName,
                        actionDescription: "sessions/send",
                        payload: text,
                        registry: tokenRegistry,
                        sessions: sessions
                    ) {
                        safeguards.recordIncident(incident)
                        throw CrossSpaceGuard.ViolationError.blocked(incident)
                    }
                }
                let full = pressEnter ? "\(text)\r" : text
                if let data = full.data(using: .utf8) {
                    try tmux.sendRawPTYInput(data, toSession: sessionName)
                    inbox.recordUserInput(sessionName: sessionName)
                }
            },
            killSessionAuthorized: { sessionName, sessionToken in
                if safeguards.config.crossSpaceGuard {
                    let sessions = (try? tmux.listSessions()) ?? []
                    if let incident = CrossSpaceGuard.validate(
                        token: sessionToken,
                        targetSession: sessionName,
                        actionDescription: "sessions/kill",
                        payload: "kill-session \(sessionName)",
                        registry: tokenRegistry,
                        sessions: sessions
                    ) {
                        safeguards.recordIncident(incident)
                        throw CrossSpaceGuard.ViolationError.blocked(incident)
                    }
                }
                try tmux.killSession(name: sessionName)
                tokenRegistry.removeSession(sessionName)
                inbox.removeSession(sessionName: sessionName)
                ws.broadcast(.sessionRemoved(sessionName))
            },
            demoCrossSpace: { req in
                try DemoTriageController.runCrossSpaceDemo(
                    request: req,
                    hookPort: hookPort,
                    tokenRegistry: tokenRegistry,
                    logger: logger
                )
            },
            demoSecretLeak: { req in
                try DemoTriageController.runSecretLeakDemo(
                    request: req,
                    addonStore: addons,
                    safeguardStore: safeguards,
                    logger: logger
                )
            },
            demoClipboardHijack: { req in
                DemoTriageController.runClipboardHijackDemo(
                    request: req,
                    injectPTY: { sessionName, data in
                        ws.injectPTYOutput(sessionName: sessionName, data: data)
                    },
                    logger: logger
                )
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

        safeguardStore.onConfigUpdated = { [weak self] config in
            self?.wsServer.broadcast(.safeguardsUpdated(config))
        }

        safeguardStore.onIncidentRecorded = { [weak self] incident in
            self?.wsServer.broadcast(.safeguardIncident(incident))
        }

        safeguardStore.onIncidentsCleared = { [weak self] in
            self?.wsServer.broadcast(.safeguardIncidents([]))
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
