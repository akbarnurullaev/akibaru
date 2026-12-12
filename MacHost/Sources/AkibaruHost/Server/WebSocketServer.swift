import Foundation
import AppKit
import Network
import SharedKit

/// Native `Network.framework` WebSocket server (`NWListener` + `NWProtocolWebSocket`)
/// listening on `0.0.0.0:9847` (Tailscale/LAN) and speaking `SharedKit`'s `ClientMessage`/`ServerMessage` protocol.
public final class WebSocketServer: @unchecked Sendable {
    public let port: UInt16
    public let hostName: String

    private let tokenStore: TokenStore
    private let tmuxManager: TmuxManager
    private let inboxManager: AgentInboxManager
    private let apnsClient: APNsClient
    private let screenTargetProvider: ScreenTargetProvider
    private let screenStreamEngine: ScreenStreamEngine
    private let inputInjector: RemoteInputInjector
    private let fileUploadManager: FileUploadManager
    private let addonStore: AddonStore
    private let logger: AkibaruLogger

    private let queue = DispatchQueue(label: "com.akibaru.host.websocket", qos: .userInteractive)
    private var listener: NWListener?
    private let lock = NSLock()
    private var clients: [UUID: ClientConnection] = [:]
    private var screenStreamClientID: UUID?

    /// Akibaru Guard: the gate that decides on agent actions (approvals, blocks, pauses).
    public var gate: GateController?
    /// Akibaru Guard: which safeguards are on (N4 lives here: revoke + per-message token check).
    public var safeguards = SafeguardConfig()
    private var redactor: SecretRedactor { gate?.redactor ?? SecretRedactor(enabled: safeguards.isOn(.n3)) }

    public var onStateChange: (@Sendable (_ isRunning: Bool, _ connectedClients: Int, _ error: String?) -> Void)?
    public var onSessionsChanged: (@Sendable () -> Void)?
    public var onScreenStreamStateChange: (@Sendable (_ isStreaming: Bool) -> Void)?

    public init(
        port: UInt16 = UInt16(AkibaruProtocol.defaultPort),
        hostName: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
        tokenStore: TokenStore,
        tmuxManager: TmuxManager,
        inboxManager: AgentInboxManager,
        apnsClient: APNsClient,
        screenTargetProvider: ScreenTargetProvider = ScreenTargetProvider(),
        screenStreamEngine: ScreenStreamEngine = ScreenStreamEngine(),
        inputInjector: RemoteInputInjector = RemoteInputInjector(),
        fileUploadManager: FileUploadManager = FileUploadManager(),
        addonStore: AddonStore = AddonStore(),
        logger: AkibaruLogger = .shared
    ) {
        self.port = port
        self.hostName = hostName
        self.tokenStore = tokenStore
        self.tmuxManager = tmuxManager
        self.inboxManager = inboxManager
        self.apnsClient = apnsClient
        self.screenTargetProvider = screenTargetProvider
        self.screenStreamEngine = screenStreamEngine
        self.inputInjector = inputInjector
        self.fileUploadManager = fileUploadManager
        self.addonStore = addonStore
        self.logger = logger

        wireScreenStreamCallbacks()
    }

    private func wireScreenStreamCallbacks() {
        screenStreamEngine.onFrame = { [weak self] packet in
            guard let self else { return }
            self.lock.lock()
            let targetClient = self.screenStreamClientID.flatMap { self.clients[$0] }
            self.lock.unlock()
            targetClient?.sendScreenFrame(packet)
        }

        screenStreamEngine.onStopped = { [weak self] reason in
            guard let self else { return }
            self.lock.lock()
            let targetClient = self.screenStreamClientID.flatMap { self.clients[$0] }
            self.screenStreamClientID = nil
            self.lock.unlock()
            targetClient?.send(.screenStreamStopped(reason: reason))
            self.onScreenStreamStateChange?(false)
        }
    }

    public func start() throws {
        guard listener == nil else { return }

        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "WebSocketServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid port \(port)"])
        }

        let listener = try NWListener(using: parameters, on: nwPort)
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.logger.info(.server, "WebSocket server listening", metadata: ["port": String(self.port)])
                self.notifyState(isRunning: true, error: nil)
            case .failed(let err):
                self.logger.error(.server, "WebSocket listener failed", metadata: ["error": err.localizedDescription])
                self.notifyState(isRunning: false, error: err.localizedDescription)
            case .cancelled:
                self.logger.info(.server, "WebSocket server stopped")
                self.notifyState(isRunning: false, error: nil)
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.acceptConnection(connection)
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        screenStreamEngine.stop(reason: "Host server stopped")
        listener?.cancel()
        listener = nil

        lock.lock()
        let activeClients = Array(clients.values)
        clients.removeAll()
        screenStreamClientID = nil
        lock.unlock()

        for client in activeClients {
            client.close()
        }
        notifyState(isRunning: false, error: nil)
    }

    /// Broadcasts a `ServerMessage` to all currently authenticated WebSocket clients.
    public func broadcast(_ message: ServerMessage) {
        lock.lock()
        let authenticatedClients = clients.values.filter { $0.isAuthenticated }
        lock.unlock()

        for client in authenticatedClients {
            client.send(message)
        }
    }

    /// Akibaru Guard N4: the pairing was reset, so every connected phone loses access right now.
    public func revokeAll(reason: String = "Pairing was reset on the Mac. Scan the new QR code to pair again.") {
        guard safeguards.isOn(.n4) else {
            logger.warning(.auth, "Pairing reset without kicking connected phones (safeguard N4 is OFF)")
            return
        }
        lock.lock()
        let all = Array(clients.values)
        lock.unlock()
        for client in all where client.isAuthenticated {
            client.isAuthenticated = false
            client.send(.authError(reason: reason))
        }
        queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            for client in all {
                self?.removeClient(id: client.id)
            }
        }
        logger.info(.auth, "Revoked all connected phones after pairing reset", metadata: ["count": String(all.count)])
        notifyState(isRunning: listener != nil, error: nil)
    }

    public func authenticatedClientCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return clients.values.filter { $0.isAuthenticated }.count
    }

    // MARK: - Connection Lifecycle

    private func acceptConnection(_ nwConnection: NWConnection) {
        let client = ClientConnection(connection: nwConnection, queue: queue)
        lock.lock()
        clients[client.id] = client
        lock.unlock()

        logger.info(.server, "Client connected", metadata: ["clientId": client.id.uuidString.prefix(8).description])

        nwConnection.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client else { return }
            switch state {
            case .failed, .cancelled:
                self.removeClient(id: client.id)
            default:
                break
            }
        }

        nwConnection.start(queue: queue)
        receiveNextFrame(from: client)
    }

    private func removeClient(id: UUID) {
        lock.lock()
        let removed = clients.removeValue(forKey: id)
        let wasScreenClient = (screenStreamClientID == id)
        if wasScreenClient {
            screenStreamClientID = nil
        }
        lock.unlock()

        if let removed {
            removed.close()
            logger.info(.server, "Client disconnected", metadata: ["clientId": String(id.uuidString.prefix(8))])
            if removed.authToken != nil, authenticatedClientCount() == 0 {
                gate?.phonesAllGone()
            }
        }
        if wasScreenClient {
            screenStreamEngine.stop(reason: "Client disconnected")
            onScreenStreamStateChange?(false)
        }
        notifyState(isRunning: listener != nil, error: nil)
    }

    private func receiveNextFrame(from client: ClientConnection) {
        client.connection.receiveMessage { [weak self, weak client] content, context, _, error in
            guard let self, let client else { return }

            if error != nil {
                self.removeClient(id: client.id)
                return
            }

            if let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                if metadata.opcode == .close {
                    self.removeClient(id: client.id)
                    return
                }
                // Ignore WebSocket control frames (.ping / .pong); NWProtocolWebSocket auto-replies to pings.
                if metadata.opcode != .text && metadata.opcode != .binary {
                    self.receiveNextFrame(from: client)
                    return
                }
            }

            if let data = content, !data.isEmpty {
                self.handleIncomingData(data, from: client)
            }

            self.receiveNextFrame(from: client)
        }
    }

    // MARK: - Protocol Dispatch

    private func handleIncomingData(_ data: Data, from client: ClientConnection) {
        let message: ClientMessage
        do {
            message = try ProtocolCodec.decodeClientMessage(from: data)
        } catch {
            logger.warning(.server, "Malformed client message", metadata: ["error": error.localizedDescription])
            client.send(.error(message: "Malformed message: \(error.localizedDescription)"))
            return
        }

        // Auth gate: only `.auth` and `.ping` are permitted before authentication.
        switch message {
        case .auth(let token):
            if tokenStore.validate(token: token) {
                client.isAuthenticated = true
                client.authToken = token
                client.send(.authOK(hostName: hostName, version: AkibaruProtocol.version))
                if let gate {
                    client.send(.guardSnapshot(gate.snapshot()))
                }
                logger.info(.auth, "Client authenticated", metadata: ["clientId": String(client.id.uuidString.prefix(8))])
                notifyState(isRunning: listener != nil, error: nil)
            } else {
                logger.warning(.auth, "Client authentication failed", metadata: ["clientId": String(client.id.uuidString.prefix(8))])
                client.send(.authError(reason: "Invalid pairing token"))
                queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.removeClient(id: client.id)
                }
            }
            return

        case .ping:
            client.send(.pong)
            return

        default:
            guard client.isAuthenticated else {
                logger.warning(.auth, "Rejected unauthenticated request", metadata: ["clientId": String(client.id.uuidString.prefix(8))])
                client.send(.authError(reason: "Authentication required"))
                return
            }
            // Akibaru Guard N4: every message re-checks the token this phone paired with,
            // so a phone removed by a pairing reset can't keep using an old open connection.
            if safeguards.isOn(.n4), !tokenStore.validate(token: client.authToken ?? "") {
                logger.warning(.auth, "Rejected message from a phone whose pairing was reset", metadata: ["clientId": String(client.id.uuidString.prefix(8))])
                client.isAuthenticated = false
                client.send(.authError(reason: "Pairing was reset on the Mac. Scan the new QR code to pair again."))
                queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.removeClient(id: client.id)
                }
                return
            }
        }

        // Authenticated message handling
        switch message {
        case .auth, .ping:
            break

        case .listSessions:
            do {
                let rawSessions = try tmuxManager.listSessions()
                let enriched = inboxManager.applyStates(to: rawSessions)
                client.send(.sessionList(enriched))
            } catch {
                logger.error(.tmux, "Failed to list tmux sessions", metadata: ["error": error.localizedDescription])
                client.send(.error(message: error.localizedDescription))
            }

        case .createSession(let name, let preset, let workingDirectory):
            do {
                let created = try tmuxManager.createSession(
                    name: name,
                    preset: preset,
                    workingDirectory: workingDirectory
                )
                logger.info(.tmux, "Created tmux session", metadata: ["session": created.name, "preset": preset.rawValue])
                broadcast(.sessionCreated(created))
                onSessionsChanged?()
            } catch {
                logger.error(.tmux, "Failed to create tmux session", metadata: ["error": error.localizedDescription])
                client.send(.error(message: error.localizedDescription))
            }

        case .killSession(let sessionName):
            do {
                detachAllClients(from: sessionName)
                try tmuxManager.killSession(name: sessionName)
                inboxManager.removeSession(sessionName: sessionName)
                logger.info(.tmux, "Killed tmux session", metadata: ["session": sessionName])
                broadcast(.sessionRemoved(sessionName))
                onSessionsChanged?()
            } catch {
                logger.error(.tmux, "Failed to kill tmux session", metadata: ["session": sessionName, "error": error.localizedDescription])
                client.send(.error(message: error.localizedDescription))
            }

        case .attachSession(let sessionName, let cols, let rows):
            do {
                client.detachPTY(sessionName: sessionName)
                Task { [tmux = self.tmuxManager] in
                    await tmux.enableMouseMode(sessionName: sessionName)
                }
                let pty = try tmuxManager.attachSession(name: sessionName, cols: cols, rows: rows)
                let streamTask = Task { [weak self, weak client] in
                    for await chunk in pty.outputStream {
                        guard let self, let client else { break }
                        client.send(.ptyOutput(sessionName: sessionName, data: chunk))
                        self.inboxManager.processPTYOutput(sessionName: sessionName, data: chunk)
                    }
                }
                client.attachPTY(sessionName: sessionName, pty: pty, task: streamTask)
                logger.info(.pty, "Attached PTY to tmux session", metadata: [
                    "session": sessionName,
                    "size": "\(cols)x\(rows)"
                ])
            } catch {
                logger.error(.pty, "Failed to attach PTY", metadata: ["session": sessionName, "error": error.localizedDescription])
                client.send(.error(message: error.localizedDescription))
            }

        case .detachSession(let sessionName):
            client.detachPTY(sessionName: sessionName)
            logger.info(.pty, "Detached PTY from tmux session", metadata: ["session": sessionName])

        case .ptyInput(let sessionName, let inputData):
            do {
                if client.hasAttachedPTY(sessionName: sessionName) {
                    try client.writePTY(sessionName: sessionName, data: inputData)
                } else {
                    // Fallback for unattached sessions (e.g. iOS lock-screen Approve / Deny / Reply actions).
                    try tmuxManager.sendRawPTYInput(inputData, toSession: sessionName)
                    logger.info(.pty, "Delivered unattached ptyInput via tmux send-keys", metadata: ["session": sessionName])
                }
                inboxManager.recordUserInput(sessionName: sessionName)
            } catch {
                logger.warning(.pty, "PTY input delivery failed", metadata: ["session": sessionName, "error": error.localizedDescription])
                client.send(.error(message: error.localizedDescription))
            }

        case .ptyResize(let sessionName, let cols, let rows):
            do {
                try client.resizePTY(
                    sessionName: sessionName,
                    cols: UInt16(clamping: max(cols, 1)),
                    rows: UInt16(clamping: max(rows, 1))
                )
            } catch PTYError.closed {
                logger.debug(.pty, "Ignored resize for closed PTY", metadata: ["session": sessionName])
            } catch {
                logger.warning(.pty, "PTY resize failed", metadata: ["session": sessionName, "error": error.localizedDescription])
                client.send(.error(message: error.localizedDescription))
            }

        case .registerAPNsToken(let deviceToken, let isSandbox):
            apnsClient.registerDevice(token: deviceToken, isSandbox: isSandbox)
            logger.info(.apns, "Registered iPhone device token", metadata: [
                "tokenPrefix": String(deviceToken.prefix(8)),
                "sandbox": String(isSandbox)
            ])

        case .listScreenTargets:
            Task { [weak self, weak client] in
                guard let self, let client else { return }
                do {
                    let targets = try await self.screenTargetProvider.listTargets()
                    client.send(.screenTargets(targets))
                } catch {
                    self.logger.error(.screen, "Failed to list screen targets", metadata: ["error": error.localizedDescription])
                    client.send(.error(message: error.localizedDescription))
                }
            }

        case .startScreenStream(let config):
            lock.lock()
            screenStreamClientID = client.id
            lock.unlock()

            Task { [weak self, weak client] in
                guard let self, let client else { return }
                do {
                    let result = try await self.screenStreamEngine.start(config: config)
                    self.inputInjector.updateTargetBounds(result.bounds)
                    client.send(.screenStreamStarted(targetId: config.targetId, width: result.width, height: result.height))
                    self.onScreenStreamStateChange?(true)
                } catch {
                    self.lock.withLock {
                        if self.screenStreamClientID == client.id {
                            self.screenStreamClientID = nil
                        }
                    }
                    self.logger.error(.screen, "Failed to start screen stream", metadata: ["error": error.localizedDescription])
                    client.send(.error(message: error.localizedDescription))
                    self.onScreenStreamStateChange?(false)
                }
            }

        case .stopScreenStream:
            screenStreamEngine.stop(reason: nil)

        case .requestKeyframe:
            screenStreamEngine.requestKeyframe()

        case .remoteInput(let event):
            inputInjector.inject(event)

        case .uploadFile(let sessionName, let fileName, let mimeType, let data, let insertPathIntoTerminal):
            do {
                let savedURL = try fileUploadManager.saveUpload(fileName: fileName, data: data)
                var inserted = false
                if insertPathIntoTerminal {
                    let escapedPath = FileUploadManager.shellEscapePath(savedURL.path)
                    if client.hasAttachedPTY(sessionName: sessionName), let pathData = escapedPath.data(using: .utf8) {
                        try client.writePTY(sessionName: sessionName, data: pathData)
                        inserted = true
                    } else if (try? tmuxManager.sendLiteralText(escapedPath, toSession: sessionName)) != nil {
                        inserted = true
                    }
                }
                logger.info(.app, "Handled file upload", metadata: [
                    "session": sessionName,
                    "mimeType": mimeType,
                    "path": savedURL.path,
                    "inserted": String(inserted)
                ])
                client.send(.fileUploaded(
                    sessionName: sessionName,
                    remotePath: savedURL.path,
                    insertedIntoTerminal: inserted
                ))
            } catch {
                logger.error(.app, "File upload failed", metadata: ["fileName": fileName, "error": error.localizedDescription])
                client.send(.error(message: error.localizedDescription))
            }

        case .getClipboard:
            // On-demand read only (zero background polling); skip concealed/password manager entries.
            // Akibaru Guard N3: keys copied on the Mac are masked before they reach the phone.
            let text = Self.readSafeMacClipboard()
            client.send(.clipboardContent(text: redactor.redact(text)))

        case .setClipboard(let text):
            Self.writeMacClipboard(text)
            logger.debug(.app, "Updated Mac clipboard from client", metadata: ["chars": String(text.count)])

        case .listAddons:
            client.send(.addonList(addonStore.listAddons()))

        case .triggerAddonAction(let addonId, let actionId, let action, let toggleValue):
            if let toggleValue {
                _ = addonStore.applyToggleUpdate(addonId: addonId, actionId: actionId, isOn: toggleValue)
            }
            switch action {
            case .sendKeys(let sessionName, let text, let pressEnter):
                let fullText = pressEnter ? "\(text)\r" : text
                if let inputData = fullText.data(using: .utf8) {
                    do {
                        if client.hasAttachedPTY(sessionName: sessionName) {
                            try client.writePTY(sessionName: sessionName, data: inputData)
                        } else {
                            try tmuxManager.sendRawPTYInput(inputData, toSession: sessionName)
                        }
                        inboxManager.recordUserInput(sessionName: sessionName)
                    } catch {
                        logger.warning(.pty, "Addon sendKeys failed", metadata: ["session": sessionName, "error": error.localizedDescription])
                        client.send(.error(message: error.localizedDescription))
                    }
                }
            case .openSession(let sessionName):
                logger.debug(.app, "Addon openSession acknowledged", metadata: ["session": sessionName])
            case .callback(let event, let payload):
                let callbackEvent = LoomAddonCallbackEvent(
                    addonId: addonId,
                    actionId: actionId,
                    event: event,
                    payload: payload,
                    toggleValue: toggleValue,
                    timestamp: Date()
                )
                addonStore.recordCallbackEvent(callbackEvent)
                logger.info(.app, "Recorded Mini-Loom callback", metadata: ["addonId": addonId, "event": event])
            }

        case .undoAddon(let addonId):
            do {
                _ = try addonStore.undo(addonId: addonId)
            } catch {
                client.send(.error(message: error.localizedDescription))
            }

        case .removeAddon(let addonId):
            do {
                _ = try addonStore.remove(addonId: addonId)
            } catch {
                client.send(.error(message: error.localizedDescription))
            }

        case .decideApproval(let id, let hash, let approve):
            let accepted = gate?.decide(id: id, hash: hash, approve: approve) ?? false
            if !accepted {
                client.send(.error(message: "That approval is no longer valid (already answered, expired, or for a different command)."))
            }

        case .resumeSession(let sessionName):
            if gate?.resume(sessionName: sessionName) != true {
                client.send(.error(message: "Session \(sessionName) is not paused."))
            }

        case .approveAndRemember(let id, let hash):
            if gate?.approveAndRemember(id: id, hash: hash) != true {
                client.send(.error(message: "Can't remember that one (already answered, expired, or high risk)."))
            }

        case .forgetRule(let id):
            gate?.forgetRule(id: id)

        case .capturePane(let sessionName, let lines):
            Task { [weak self, weak client] in
                guard let self, let client else { return }
                do {
                    let content = try await self.tmuxManager.capturePane(sessionName: sessionName, lines: lines)
                    client.send(.paneCaptured(sessionName: sessionName, content: self.redactor.redact(content)))
                } catch {
                    self.logger.warning(.tmux, "Failed to capture tmux pane", metadata: [
                        "session": sessionName,
                        "error": error.localizedDescription
                    ])
                    client.send(.error(message: error.localizedDescription))
                }
            }
        }
    }

    /// Reads the Mac clipboard on demand, returning `nil` if concealed (e.g. password managers).
    private static func readSafeMacClipboard() -> String? {
        let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        let readBlock = { () -> String? in
            let pb = NSPasteboard.general
            if let types = pb.types, types.contains(concealedType) {
                return nil
            }
            return pb.string(forType: .string)
        }
        if Thread.isMainThread {
            return readBlock()
        }
        return DispatchQueue.main.sync(execute: readBlock)
    }

    private static func writeMacClipboard(_ text: String) {
        let writeBlock = {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
        }
        if Thread.isMainThread {
            writeBlock()
        } else {
            DispatchQueue.main.sync(execute: writeBlock)
        }
    }

    private func detachAllClients(from sessionName: String) {
        lock.lock()
        let all = Array(clients.values)
        lock.unlock()
        for c in all {
            c.detachPTY(sessionName: sessionName)
        }
    }

    private func notifyState(isRunning: Bool, error: String?) {
        let count = authenticatedClientCount()
        onStateChange?(isRunning, count, error)
    }
}

// MARK: - Per-Client Connection State

private final class ClientConnection: @unchecked Sendable {
    let id = UUID()
    let connection: NWConnection
    private let queue: DispatchQueue
    private let lock = NSLock()

    private var _isAuthenticated = false
    var isAuthenticated: Bool {
        get { lock.withLock { _isAuthenticated } }
        set { lock.withLock { _isAuthenticated = newValue } }
    }

    /// The pairing token this phone authenticated with (Akibaru Guard N4 re-checks it on every message).
    private var _authToken: String?
    var authToken: String? {
        get { lock.withLock { _authToken } }
        set { lock.withLock { _authToken = newValue } }
    }

    private var attachedPTYs: [String: (pty: PTYSession, task: Task<Void, Never>)] = [:]
    private var pendingScreenFrames: Int = 0
    private static let maxPendingScreenFrames = 8

    init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    func send(_ message: ServerMessage) {
        guard let data = try? ProtocolCodec.encode(message) else { return }
        if let recorder = OutboxRecorder.shared {
            switch message {
            case .ptyOutput, .screenFrame, .pong:
                break
            default:
                recorder.record(data)
            }
        }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "akibaru-frame", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    /// Sends a screen frame with lightweight backpressure (drops excess P-frames if network backs up, never drops keyframes).
    func sendScreenFrame(_ packet: ScreenFramePacket) {
        let shouldSend = lock.withLock { () -> Bool in
            if !packet.isKeyframe && pendingScreenFrames >= Self.maxPendingScreenFrames {
                return false
            }
            pendingScreenFrames += 1
            return true
        }
        guard shouldSend else { return }

        guard let data = try? ProtocolCodec.encode(.screenFrame(packet)) else {
            lock.withLock { pendingScreenFrames = max(0, pendingScreenFrames - 1) }
            return
        }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "akibaru-screen-frame", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.lock.withLock {
                if let self {
                    self.pendingScreenFrames = max(0, self.pendingScreenFrames - 1)
                }
            }
        })
    }

    func attachPTY(sessionName: String, pty: PTYSession, task: Task<Void, Never>) {
        lock.lock()
        let old = attachedPTYs[sessionName]
        attachedPTYs[sessionName] = (pty, task)
        lock.unlock()

        old?.task.cancel()
        old?.pty.close()
    }

    func detachPTY(sessionName: String) {
        lock.lock()
        let removed = attachedPTYs.removeValue(forKey: sessionName)
        lock.unlock()

        removed?.task.cancel()
        removed?.pty.close()
    }

    func hasAttachedPTY(sessionName: String) -> Bool {
        lock.withLock { attachedPTYs[sessionName] != nil }
    }

    func writePTY(sessionName: String, data: Data) throws {
        lock.lock()
        let entry = attachedPTYs[sessionName]
        lock.unlock()
        guard let pty = entry?.pty else {
            throw PTYError.closed
        }
        try pty.write(data)
    }

    func resizePTY(sessionName: String, cols: UInt16, rows: UInt16) throws {
        lock.lock()
        let entry = attachedPTYs[sessionName]
        lock.unlock()
        guard let pty = entry?.pty else {
            throw PTYError.closed
        }
        try pty.resize(cols: cols, rows: rows)
    }

    func close() {
        lock.lock()
        let all = attachedPTYs
        attachedPTYs.removeAll()
        lock.unlock()

        for (_, entry) in all {
            entry.task.cancel()
            entry.pty.close()
        }
        connection.cancel()
    }
}
