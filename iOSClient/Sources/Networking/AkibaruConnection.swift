import Combine
import Foundation
import SharedKit
import UIKit

struct ActiveScreenStream: Equatable {
    let targetId: UInt32
    var width: Int
    var height: Int
    var title: String
}

@MainActor
final class AkibaruConnection: ObservableObject {
    static let shared = AkibaruConnection()

    enum ConnectionState: Equatable {
        case unpaired
        case disconnected
        case connecting
        case authenticating
        case connected(hostName: String, version: String)
        case authFailed(String)

        var isConnected: Bool {
            if case .connected = self { return true }
            return false
        }

        var statusLabel: String {
            switch self {
            case .unpaired:
                return "Not Paired"
            case .disconnected:
                return "Reconnecting…"
            case .connecting:
                return "Connecting…"
            case .authenticating:
                return "Authenticating…"
            case .connected(let hostName, _):
                return hostName
            case .authFailed:
                return "Auth Failed"
            }
        }
    }

    @Published private(set) var state: ConnectionState = .unpaired
    @Published private(set) var pairing: PairingPayload?
    @Published private(set) var sessions: [TmuxSession] = []
    @Published private(set) var inboxEvents: [InboxEvent] = []
    @Published private(set) var addons: [LoomAddon] = []
    @Published private(set) var capturedPaneContent: [String: String] = [:]
    @Published private(set) var isCapturingPane: Bool = false
    @Published var activeSessionName: String?
    @Published var lastErrorMessage: String?
    @Published var statusToastMessage: String?

    // Akibaru Guard state
    @Published private(set) var pendingApprovals: [ApprovalRequestInfo] = []
    @Published private(set) var gateEvents: [GateEventInfo] = []
    @Published private(set) var pausedSessions: [PausedSessionInfo] = []
    @Published private(set) var rememberedRules: [RememberedRule] = []
    @Published private(set) var awayStats: GuardStats?
    /// Safeguards switched off on the Mac; non-empty = UNPROTECTED.
    @Published private(set) var safeguardsOff: [String] = []

    // Phase 2: Remote Mac Screen state
    @Published private(set) var screenTargets: [ScreenTarget] = []
    @Published private(set) var isLoadingScreenTargets: Bool = false
    @Published private(set) var activeScreenStream: ActiveScreenStream?
    @Published private(set) var streamFPS: Int = 0
    private(set) var streamFrameCount: Int = 0

    private let keychain: KeychainStore
    private let pairingKeychainKey = "paired_mac_host"
    private let urlSession: URLSession
    private let logger = AkibaruLogger.shared

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt: Int = 0
    private var shouldAutoReconnect: Bool = false

    private var pendingAPNsToken: (token: String, isSandbox: Bool)?
    private var ptyHandlers: [String: (Data) -> Void] = [:]
    private var ptyBuffers: [String: [Data]] = [:]
    private var attachedSessions: [String: (cols: Int, rows: Int)] = [:]

    private var screenFrameHandler: ((ScreenFramePacket) -> Void)?
    private var pendingScreenTargetTitle: String?
    private var fpsWindowStart: Date = Date()
    private var fpsWindowFrames: Int = 0
    private var toastDismissTask: Task<Void, Never>?

    init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        self.urlSession = URLSession(configuration: config)
        loadSavedPairing()
    }

    // MARK: - Computed Helpers

    var attentionSessions: [TmuxSession] {
        sessions
            .filter { $0.status.needsAttention }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var sortedSessions: [TmuxSession] {
        sessions.sorted { lhs, rhs in
            if lhs.status.needsAttention != rhs.status.needsAttention {
                return lhs.status.needsAttention
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    // MARK: - Pairing & Lifecycle

    func loadSavedPairing() {
        do {
            if let saved = try keychain.load(PairingPayload.self, forKey: pairingKeychainKey) {
                pairing = saved
                state = .disconnected
                logger.info(.pairing, "Loaded paired host \(saved.hostName) (\(saved.host):\(saved.port))")
                connect()
            } else {
                pairing = nil
                state = .unpaired
                logger.info(.pairing, "No saved Mac host pairing found")
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            logger.error(.pairing, "Failed to load pairing from Keychain: \(error.localizedDescription)")
            pairing = nil
            state = .unpaired
        }
    }

    func pair(with payload: PairingPayload) {
        do {
            try keychain.save(payload, forKey: pairingKeychainKey)
            pairing = payload
            lastErrorMessage = nil
            reconnectAttempt = 0
            logger.info(.pairing, "Saved pairing for \(payload.hostName) (\(payload.host):\(payload.port))")
            connect()
        } catch {
            lastErrorMessage = "Failed to save pairing to Keychain: \(error.localizedDescription)"
            logger.error(.pairing, "Failed to save pairing: \(error.localizedDescription)")
        }
    }

    func unpair() {
        logger.info(.pairing, "Unpairing from Mac host")
        disconnect(permanently: true)
        try? keychain.delete(forKey: pairingKeychainKey)
        pairing = nil
        sessions = []
        inboxEvents = []
        addons = []
        capturedPaneContent = [:]
        screenTargets = []
        activeSessionName = nil
        activeScreenStream = nil
        attachedSessions.removeAll()
        ptyBuffers.removeAll()
        pendingApprovals = []
        gateEvents = []
        pausedSessions = []
        rememberedRules = []
        awayStats = nil
        state = .unpaired
    }

    // MARK: - Akibaru Guard

    /// Approves exactly this pending action (the host checks the hash, so it can't unlock anything else).
    func approve(_ request: ApprovalRequestInfo) {
        logger.info(.network, "Guard: approving '\(request.displayCommand)' for \(request.sessionName)")
        send(.decideApproval(id: request.id, hash: request.hash, approve: true))
        pendingApprovals.removeAll { $0.id == request.id }
    }

    func deny(_ request: ApprovalRequestInfo) {
        logger.info(.network, "Guard: denying '\(request.displayCommand)' for \(request.sessionName)")
        send(.decideApproval(id: request.id, hash: request.hash, approve: false))
        pendingApprovals.removeAll { $0.id == request.id }
    }

    /// Approves this action and remembers a narrow "Always allow" rule for its kind (normal risk only).
    func approveAndRemember(_ request: ApprovalRequestInfo) {
        logger.info(.network, "Guard: always-allow '\(request.displayCommand)' for \(request.sessionName)")
        send(.approveAndRemember(id: request.id, hash: request.hash))
        pendingApprovals.removeAll { $0.id == request.id }
    }

    func forgetRule(_ rule: RememberedRule) {
        send(.forgetRule(id: rule.id))
        rememberedRules.removeAll { $0.id == rule.id }
    }

    func resume(sessionName: String) {
        logger.info(.network, "Guard: resuming paused session \(sessionName)")
        send(.resumeSession(sessionName: sessionName))
    }

    private func recordGateEvent(_ event: GateEventInfo) {
        gateEvents.removeAll { $0.id == event.id }
        gateEvents.insert(event, at: 0)
        if gateEvents.count > 30 {
            gateEvents.removeLast(gateEvents.count - 30)
        }
    }

    func connect() {
        guard let payload = pairing, let wsURL = payload.webSocketURL else {
            state = .unpaired
            return
        }

        disconnect(permanently: false)
        shouldAutoReconnect = true
        state = .connecting
        logger.info(.network, "Connecting WebSocket to \(wsURL.absoluteString)")

        let task = urlSession.webSocketTask(with: wsURL)
        self.webSocketTask = task
        task.resume()

        state = .authenticating
        send(.auth(token: payload.token))
        startReceiveLoop(for: task)
        startPingLoop(for: task)
    }

    func disconnect(permanently: Bool) {
        if permanently {
            shouldAutoReconnect = false
        }
        reconnectTask?.cancel()
        reconnectTask = nil
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil

        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil

        if pairing != nil && state != .unpaired {
            if case .authFailed = state {
                // Keep authFailed visible
            } else {
                state = .disconnected
            }
        }
    }

    // MARK: - Session & PTY Protocol Actions

    func refreshSessions() {
        send(.listSessions)
    }

    func createSession(name: String?, preset: AgentPreset, workingDirectory: String?) {
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDir = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines)
        logger.info(.pty, "Creating session preset=\(preset.rawValue) name=\(trimmedName ?? "auto")")
        send(.createSession(
            name: (trimmedName?.isEmpty == false) ? trimmedName : nil,
            preset: preset,
            workingDirectory: (trimmedDir?.isEmpty == false) ? trimmedDir : nil
        ))
    }

    func killSession(named sessionName: String) {
        logger.info(.pty, "Killing session '\(sessionName)'")
        send(.killSession(sessionName: sessionName))
        attachedSessions.removeValue(forKey: sessionName)
        ptyBuffers.removeValue(forKey: sessionName)
        if activeSessionName == sessionName {
            activeSessionName = nil
        }
    }

    func attachSession(named sessionName: String, cols: Int, rows: Int) {
        let safeCols = max(cols, 20)
        let safeRows = max(rows, 8)
        attachedSessions[sessionName] = (safeCols, safeRows)
        logger.info(.pty, "Attaching to session '\(sessionName)' (\(safeCols)x\(safeRows))")
        send(.attachSession(sessionName: sessionName, cols: safeCols, rows: safeRows))
    }

    func detachSession(named sessionName: String) {
        attachedSessions.removeValue(forKey: sessionName)
        logger.info(.pty, "Detaching from session '\(sessionName)'")
        send(.detachSession(sessionName: sessionName))
    }

    func sendPTYInput(sessionName: String, data: Data) {
        guard !data.isEmpty else { return }
        send(.ptyInput(sessionName: sessionName, data: data))
    }

    func sendPTYResize(sessionName: String, cols: Int, rows: Int) {
        let safeCols = max(cols, 20)
        let safeRows = max(rows, 8)
        attachedSessions[sessionName] = (safeCols, safeRows)
        send(.ptyResize(sessionName: sessionName, cols: safeCols, rows: safeRows))
    }

    func registerAPNsToken(_ hexToken: String, isSandbox: Bool) {
        pendingAPNsToken = (hexToken, isSandbox)
        if state.isConnected {
            logger.info(.push, "Sending APNs token to MacHost (sandbox=\(isSandbox))")
            send(.registerAPNsToken(deviceToken: hexToken, isSandbox: isSandbox))
        }
    }

    func openSessionFromNotification(named sessionName: String) {
        activeSessionName = sessionName
        if !state.isConnected, pairing != nil {
            connect()
        } else if state.isConnected {
            refreshSessions()
        }
    }

    // MARK: - Phase 2: Screen Streaming & Remote Input Actions

    func listScreenTargets() {
        isLoadingScreenTargets = true
        logger.info(.screen, "Requesting shareable displays & windows from MacHost")
        send(.listScreenTargets)
    }

    func startScreenStream(
        target: ScreenTarget,
        maxWidth: Int = ScreenStreamConfig.defaultMaxWidth,
        fps: Int = ScreenStreamConfig.defaultFPS,
        bitrateKbps: Int = ScreenStreamConfig.defaultBitrateKbps
    ) {
        pendingScreenTargetTitle = target.displayTitle
        fpsWindowStart = Date()
        fpsWindowFrames = 0
        streamFPS = 0
        streamFrameCount = 0

        let config = ScreenStreamConfig(
            targetId: target.targetId,
            targetKind: target.kind,
            maxWidth: maxWidth,
            fps: fps,
            bitrateKbps: bitrateKbps
        )
        logger.info(.screen, "Starting screen stream target=\(target.id) (\(target.displayTitle), \(maxWidth)px @ \(fps)fps)")
        send(.startScreenStream(config))
    }

    func stopScreenStream() {
        logger.info(.screen, "Stopping screen stream")
        send(.stopScreenStream)
        activeScreenStream = nil
        streamFPS = 0
    }

    func requestKeyframe() {
        logger.debug(.screen, "Requesting H.264 keyframe")
        send(.requestKeyframe)
    }

    func sendRemoteInput(_ event: RemoteInputEvent) {
        send(.remoteInput(event))
    }

    // MARK: - Phase 3: File Uploads & Manual Clipboard Sync

    func uploadFile(
        sessionName: String,
        fileName: String,
        mimeType: String,
        data: Data,
        insertPathIntoTerminal: Bool = true
    ) {
        logger.info(.pty, "Uploading '\(fileName)' (\(data.count) bytes) for session '\(sessionName)'")
        send(.uploadFile(
            sessionName: sessionName,
            fileName: fileName,
            mimeType: mimeType,
            data: data,
            insertPathIntoTerminal: insertPathIntoTerminal
        ))
    }

    func pullMacClipboard() {
        logger.info(.network, "Pulling Mac clipboard on demand")
        send(.getClipboard)
    }

    func pushClipboardToMac() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            showToast("iPhone clipboard is empty")
            return
        }
        logger.info(.network, "Pushing iPhone clipboard to Mac (\(text.count) chars)")
        send(.setClipboard(text: text))
        Haptics.notification(.success)
        showToast("Pushed clipboard to Mac")
    }

    func showToast(_ message: String) {
        toastDismissTask?.cancel()
        statusToastMessage = message
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self else { return }
            self.statusToastMessage = nil
        }
    }

    // MARK: - Phase 4: Mini-Loom Add-ons

    func refreshAddons() {
        send(.listAddons)
    }

    func triggerAddonAction(
        addonId: String,
        actionId: String,
        action: LoomAction,
        toggleValue: Bool? = nil
    ) {
        switch action {
        case .openSession(let sessionName):
            logger.info(.pty, "Mini-Loom addon '\(addonId)' opening session '\(sessionName)'")
            activeSessionName = sessionName
        case .sendKeys, .callback:
            logger.info(.pty, "Mini-Loom addon '\(addonId)' triggering action '\(actionId)'")
            send(.triggerAddonAction(
                addonId: addonId,
                actionId: actionId,
                action: action,
                toggleValue: toggleValue
            ))
        }
    }

    func undoAddon(addonId: String) {
        logger.info(.pty, "Undoing Mini-Loom addon '\(addonId)'")
        send(.undoAddon(addonId: addonId))
    }

    func removeAddon(addonId: String) {
        logger.info(.pty, "Removing Mini-Loom addon '\(addonId)'")
        send(.removeAddon(addonId: addonId))
    }

    // MARK: - Terminal 2.0: Capture Pane (Reader / Copy)

    func capturePane(sessionName: String, lines: Int = 2000) {
        isCapturingPane = true
        logger.info(.pty, "Capturing pane scrollback for '\(sessionName)' (\(lines) lines)")
        send(.capturePane(sessionName: sessionName, lines: lines))
    }

    func registerScreenFrameHandler(_ handler: @escaping (ScreenFramePacket) -> Void) {
        screenFrameHandler = handler
    }

    func unregisterScreenFrameHandler() {
        screenFrameHandler = nil
    }

    // MARK: - PTY Output Subscription

    func registerPTYHandler(for sessionName: String, handler: @escaping (Data) -> Void) {
        ptyHandlers[sessionName] = handler
        if let buffered = ptyBuffers.removeValue(forKey: sessionName) {
            for chunk in buffered {
                handler(chunk)
            }
        }
    }

    func unregisterPTYHandler(for sessionName: String) {
        ptyHandlers.removeValue(forKey: sessionName)
    }

    // MARK: - WebSocket Internals

    private func send(_ message: ClientMessage) {
        guard let task = webSocketTask else { return }
        do {
            let data = try ProtocolCodec.encode(message)
            guard let text = String(data: data, encoding: .utf8) else { return }
            task.send(.string(text)) { [weak self] error in
                if let error {
                    Task { @MainActor [weak self] in
                        self?.handleSocketFailure(error)
                    }
                }
            }
        } catch {
            lastErrorMessage = "Encode error: \(error.localizedDescription)"
            logger.error(.network, "ClientMessage encode error: \(error.localizedDescription)")
        }
    }

    private func startReceiveLoop(for task: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self else { return }
                    let rawData: Data
                    switch message {
                    case .string(let text):
                        rawData = Data(text.utf8)
                    case .data(let data):
                        rawData = data
                    @unknown default:
                        continue
                    }
                    self.handleIncomingData(rawData)
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.handleSocketFailure(error)
                    return
                }
            }
        }
    }

    private func startPingLoop(for task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled, let self else { return }
                guard self.webSocketTask === task else { return }

                self.send(.ping)
                task.sendPing { [weak self] error in
                    if let error {
                        Task { @MainActor [weak self] in
                            self?.handleSocketFailure(error)
                        }
                    }
                }
            }
        }
    }

    private func handleIncomingData(_ data: Data) {
        do {
            let serverMessage = try ProtocolCodec.decodeServerMessage(from: data)
            handleServerMessage(serverMessage)
        } catch {
            lastErrorMessage = "Protocol decode error: \(error.localizedDescription)"
            logger.error(.network, "ServerMessage decode error: \(error.localizedDescription)")
        }
    }

    private func handleServerMessage(_ message: ServerMessage) {
        switch message {
        case .authOK(let hostName, let version):
            reconnectAttempt = 0
            lastErrorMessage = nil
            state = .connected(hostName: hostName, version: version)
            logger.info(.network, "Authenticated with \(hostName) (protocol v\(version))")
            send(.listSessions)
            send(.listAddons)
            if let apns = pendingAPNsToken {
                send(.registerAPNsToken(deviceToken: apns.token, isSandbox: apns.isSandbox))
            }
            for (sessionName, size) in attachedSessions {
                send(.attachSession(sessionName: sessionName, cols: size.cols, rows: size.rows))
            }

        case .authError(let reason):
            shouldAutoReconnect = false
            state = .authFailed(reason)
            lastErrorMessage = "Authentication failed: \(reason)"
            logger.error(.network, "Authentication failed: \(reason)")
            disconnect(permanently: true)

        case .sessionList(let list):
            sessions = list
            logger.debug(.pty, "Received session list (\(list.count) sessions)")

        case .sessionCreated(let session):
            if let idx = sessions.firstIndex(where: { $0.name == session.name }) {
                sessions[idx] = session
            } else {
                sessions.insert(session, at: 0)
            }
            activeSessionName = session.name
            logger.info(.pty, "Session created: '\(session.name)' (\(session.preset.rawValue))")

        case .sessionRemoved(let sessionName):
            sessions.removeAll { $0.name == sessionName }
            attachedSessions.removeValue(forKey: sessionName)
            ptyBuffers.removeValue(forKey: sessionName)
            if activeSessionName == sessionName {
                activeSessionName = nil
            }
            logger.info(.pty, "Session removed: '\(sessionName)'")

        case .ptyOutput(let sessionName, let data):
            if let handler = ptyHandlers[sessionName] {
                handler(data)
            } else {
                var queue = ptyBuffers[sessionName, default: []]
                queue.append(data)
                if queue.count > 64 {
                    queue.removeFirst(queue.count - 64)
                }
                ptyBuffers[sessionName] = queue
            }

        case .inboxUpdate(let event):
            inboxEvents.removeAll { $0.id == event.id }
            inboxEvents.insert(event, at: 0)
            if inboxEvents.count > 50 {
                inboxEvents = Array(inboxEvents.prefix(50))
            }
            if let idx = sessions.firstIndex(where: { $0.name == event.sessionName }) {
                sessions[idx].status = event.status
                sessions[idx].lastPromptSnippet = event.snippet
                sessions[idx].updatedAt = event.timestamp
            }
            logger.info(.pty, "Inbox update '\(event.sessionName)': \(event.status.rawValue)")

        case .pong:
            break

        case .error(let errorMessage):
            lastErrorMessage = errorMessage
            logger.error(.network, "Host error: \(errorMessage)")

        case .screenTargets(let targets):
            isLoadingScreenTargets = false
            screenTargets = targets
            logger.info(.screen, "Received \(targets.count) screen targets")

        case .screenStreamStarted(let targetId, let width, let height):
            let matchedTitle = pendingScreenTargetTitle
                ?? screenTargets.first(where: { $0.targetId == targetId })?.displayTitle
                ?? "Mac Screen"
            activeScreenStream = ActiveScreenStream(
                targetId: targetId,
                width: width,
                height: height,
                title: matchedTitle
            )
            logger.info(.screen, "Screen stream started targetId=\(targetId) (\(width)x\(height))")

        case .screenStreamStopped(let reason):
            logger.info(.screen, "Screen stream stopped: \(reason ?? "client requested")")
            activeScreenStream = nil
            streamFPS = 0
            if let reason, !reason.isEmpty {
                lastErrorMessage = "Screen stream stopped: \(reason)"
            }

        case .screenFrame(let packet):
            streamFrameCount += 1
            fpsWindowFrames += 1
            let now = Date()
            let elapsed = now.timeIntervalSince(fpsWindowStart)
            if elapsed >= 1.0 {
                streamFPS = Int((Double(fpsWindowFrames) / elapsed).rounded())
                fpsWindowStart = now
                fpsWindowFrames = 0
            }
            if var current = activeScreenStream,
               (current.width != packet.width || current.height != packet.height),
               packet.width > 0, packet.height > 0 {
                current.width = packet.width
                current.height = packet.height
                activeScreenStream = current
            }
            screenFrameHandler?(packet)

        case .fileUploaded(let sessionName, let remotePath, let insertedIntoTerminal):
            logger.info(.pty, "File uploaded for '\(sessionName)': \(remotePath) (inserted=\(insertedIntoTerminal))")
            Haptics.notification(.success)
            if insertedIntoTerminal {
                showToast("Inserted \(remotePath)")
            } else {
                showToast("Uploaded \(remotePath)")
            }

        case .clipboardContent(let text):
            if let text, !text.isEmpty {
                UIPasteboard.general.string = text
                logger.info(.network, "Copied Mac clipboard to iPhone (\(text.count) chars)")
                Haptics.notification(.success)
                showToast("Copied from Mac")
            } else {
                logger.info(.network, "Mac clipboard is empty or concealed")
                showToast("Mac clipboard is empty")
            }

        case .addonList(let list):
            addons = list.sorted { $0.updatedAt > $1.updatedAt }
            logger.debug(.pty, "Received \(list.count) Mini-Loom addons")

        case .addonUpdated(let addon):
            if let idx = addons.firstIndex(where: { $0.id == addon.id }) {
                addons[idx] = addon
            } else {
                addons.insert(addon, at: 0)
            }
            logger.info(.pty, "Mini-Loom addon updated: '\(addon.id)' v\(addon.version)")

        case .addonRemoved(let addonId):
            addons.removeAll { $0.id == addonId }
            logger.info(.pty, "Mini-Loom addon removed: '\(addonId)'")

        case .paneCaptured(let sessionName, let content):
            isCapturingPane = false
            capturedPaneContent[sessionName] = content
            logger.info(.pty, "Captured pane for '\(sessionName)' (\(content.count) chars)")

        case .guardSnapshot(let snapshot):
            pendingApprovals = snapshot.approvals
            pausedSessions = snapshot.paused
            gateEvents = snapshot.recentEvents
            rememberedRules = snapshot.rules ?? []
            awayStats = snapshot.stats
            safeguardsOff = snapshot.safeguardsOff ?? []

        case .approvalRequested(let request):
            pendingApprovals.removeAll { $0.id == request.id }
            pendingApprovals.append(request)
            Haptics.notification(.warning)

        case .approvalResolved(let id, _):
            pendingApprovals.removeAll { $0.id == id }

        case .gateEvent(let event):
            recordGateEvent(event)
            if event.kind == .blocked {
                Haptics.notification(.error)
            }

        case .sessionPaused(let info):
            pausedSessions.removeAll { $0.sessionName == info.sessionName }
            pausedSessions.append(info)

        case .sessionResumed(let sessionName):
            pausedSessions.removeAll { $0.sessionName == sessionName }

        case .rulesUpdated(let rules):
            rememberedRules = rules

        case .guardStats(let stats):
            awayStats = stats
        }
    }

    private func handleSocketFailure(_ error: Error) {
        guard shouldAutoReconnect else { return }
        if case .authFailed = state { return }

        logger.warning(.network, "WebSocket disconnected: \(error.localizedDescription)")
        pingTask?.cancel()
        receiveTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        activeScreenStream = nil
        state = .disconnected

        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard shouldAutoReconnect, pairing != nil else { return }
        reconnectTask?.cancel()

        let exponent = min(reconnectAttempt, 5)
        let delaySeconds = min(pow(2.0, Double(exponent)), 30.0)
        reconnectAttempt += 1
        logger.info(.network, "Scheduling reconnect attempt #\(reconnectAttempt) in \(Int(delaySeconds))s")

        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled, let self else { return }
            self.connect()
        }
    }
}
