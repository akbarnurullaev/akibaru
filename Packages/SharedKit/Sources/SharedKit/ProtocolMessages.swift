import Foundation

/// Shared protocol constants for Akibaru host/client communication.
public enum AkibaruProtocol {
    public static let version: String = "1.0.0"
    public static let defaultPort: Int = PairingPayload.defaultPort
    public static let defaultHookPort: Int = 9848
}

/// Messages sent from a client (iOS, Android, Desktop) to the macOS host over WebSocket.
public enum ClientMessage: Codable, Equatable, Sendable {
    case auth(token: String)
    case listSessions
    case createSession(name: String?, preset: AgentPreset, workingDirectory: String?)
    case killSession(sessionName: String)
    case attachSession(sessionName: String, cols: Int, rows: Int)
    case detachSession(sessionName: String)
    case ptyInput(sessionName: String, data: Data)
    case ptyResize(sessionName: String, cols: Int, rows: Int)
    case registerAPNsToken(deviceToken: String, isSandbox: Bool)
    case ping
    case listScreenTargets
    case startScreenStream(ScreenStreamConfig)
    case stopScreenStream
    case requestKeyframe
    case remoteInput(RemoteInputEvent)
    case uploadFile(sessionName: String, fileName: String, mimeType: String, data: Data, insertPathIntoTerminal: Bool)
    case getClipboard
    case setClipboard(text: String)
    case listAddons
    case triggerAddonAction(addonId: String, actionId: String, action: LoomAction, toggleValue: Bool?)
    case undoAddon(addonId: String)
    case removeAddon(addonId: String)
    case capturePane(sessionName: String, lines: Int)
    /// Akibaru Guard: the user's decision on one pending approval. `hash` must match the request's hash.
    case decideApproval(id: String, hash: String, approve: Bool)
    /// Akibaru Guard: un-freeze a session the breaker paused.
    case resumeSession(sessionName: String)
    /// Akibaru Guard: approve this action AND remember a narrow "Always allow" rule for it (normal risk only).
    case approveAndRemember(id: String, hash: String)
    /// Akibaru Guard: delete a remembered rule.
    case forgetRule(id: String)

    private enum MessageType: String, Codable {
        case decideApproval
        case resumeSession
        case approveAndRemember
        case forgetRule
        case auth
        case listSessions
        case createSession
        case killSession
        case attachSession
        case detachSession
        case ptyInput
        case ptyResize
        case registerAPNsToken
        case ping
        case listScreenTargets
        case startScreenStream
        case stopScreenStream
        case requestKeyframe
        case remoteInput
        case uploadFile
        case getClipboard
        case setClipboard
        case listAddons
        case triggerAddonAction
        case undoAddon
        case removeAddon
        case capturePane
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case token
        case name
        case preset
        case workingDirectory
        case sessionName
        case cols
        case rows
        case data
        case deviceToken
        case isSandbox
        case config
        case input
        case fileName
        case mimeType
        case insertPathIntoTerminal
        case text
        case addonId
        case actionId
        case action
        case toggleValue
        case lines
        case id
        case hash
        case approve
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(MessageType.self, forKey: .type)

        switch type {
        case .auth:
            let token = try container.decode(String.self, forKey: .token)
            self = .auth(token: token)
        case .listSessions:
            self = .listSessions
        case .createSession:
            let name = try container.decodeIfPresent(String.self, forKey: .name)
            let preset = try container.decode(AgentPreset.self, forKey: .preset)
            let workingDirectory = try container.decodeIfPresent(String.self, forKey: .workingDirectory)
            self = .createSession(name: name, preset: preset, workingDirectory: workingDirectory)
        case .killSession:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            self = .killSession(sessionName: sessionName)
        case .attachSession:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let cols = try container.decode(Int.self, forKey: .cols)
            let rows = try container.decode(Int.self, forKey: .rows)
            self = .attachSession(sessionName: sessionName, cols: cols, rows: rows)
        case .detachSession:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            self = .detachSession(sessionName: sessionName)
        case .ptyInput:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let data = try container.decode(Data.self, forKey: .data)
            self = .ptyInput(sessionName: sessionName, data: data)
        case .ptyResize:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let cols = try container.decode(Int.self, forKey: .cols)
            let rows = try container.decode(Int.self, forKey: .rows)
            self = .ptyResize(sessionName: sessionName, cols: cols, rows: rows)
        case .registerAPNsToken:
            let deviceToken = try container.decode(String.self, forKey: .deviceToken)
            let isSandbox = try container.decode(Bool.self, forKey: .isSandbox)
            self = .registerAPNsToken(deviceToken: deviceToken, isSandbox: isSandbox)
        case .ping:
            self = .ping
        case .listScreenTargets:
            self = .listScreenTargets
        case .startScreenStream:
            let config = try container.decode(ScreenStreamConfig.self, forKey: .config)
            self = .startScreenStream(config)
        case .stopScreenStream:
            self = .stopScreenStream
        case .requestKeyframe:
            self = .requestKeyframe
        case .remoteInput:
            let input = try container.decode(RemoteInputEvent.self, forKey: .input)
            self = .remoteInput(input)
        case .uploadFile:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let fileName = try container.decode(String.self, forKey: .fileName)
            let mimeType = try container.decode(String.self, forKey: .mimeType)
            let data = try container.decode(Data.self, forKey: .data)
            let insertPathIntoTerminal = try container.decode(Bool.self, forKey: .insertPathIntoTerminal)
            self = .uploadFile(
                sessionName: sessionName,
                fileName: fileName,
                mimeType: mimeType,
                data: data,
                insertPathIntoTerminal: insertPathIntoTerminal
            )
        case .getClipboard:
            self = .getClipboard
        case .setClipboard:
            let text = try container.decode(String.self, forKey: .text)
            self = .setClipboard(text: text)
        case .listAddons:
            self = .listAddons
        case .triggerAddonAction:
            let addonId = try container.decode(String.self, forKey: .addonId)
            let actionId = try container.decode(String.self, forKey: .actionId)
            let action = try container.decode(LoomAction.self, forKey: .action)
            let toggleValue = try container.decodeIfPresent(Bool.self, forKey: .toggleValue)
            self = .triggerAddonAction(
                addonId: addonId,
                actionId: actionId,
                action: action,
                toggleValue: toggleValue
            )
        case .undoAddon:
            let addonId = try container.decode(String.self, forKey: .addonId)
            self = .undoAddon(addonId: addonId)
        case .removeAddon:
            let addonId = try container.decode(String.self, forKey: .addonId)
            self = .removeAddon(addonId: addonId)
        case .capturePane:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let lines = try container.decode(Int.self, forKey: .lines)
            self = .capturePane(sessionName: sessionName, lines: lines)
        case .decideApproval:
            let id = try container.decode(String.self, forKey: .id)
            let hash = try container.decode(String.self, forKey: .hash)
            let approve = try container.decode(Bool.self, forKey: .approve)
            self = .decideApproval(id: id, hash: hash, approve: approve)
        case .resumeSession:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            self = .resumeSession(sessionName: sessionName)
        case .approveAndRemember:
            let id = try container.decode(String.self, forKey: .id)
            let hash = try container.decode(String.self, forKey: .hash)
            self = .approveAndRemember(id: id, hash: hash)
        case .forgetRule:
            self = .forgetRule(id: try container.decode(String.self, forKey: .id))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .auth(let token):
            try container.encode(MessageType.auth, forKey: .type)
            try container.encode(token, forKey: .token)
        case .listSessions:
            try container.encode(MessageType.listSessions, forKey: .type)
        case .createSession(let name, let preset, let workingDirectory):
            try container.encode(MessageType.createSession, forKey: .type)
            try container.encodeIfPresent(name, forKey: .name)
            try container.encode(preset, forKey: .preset)
            try container.encodeIfPresent(workingDirectory, forKey: .workingDirectory)
        case .killSession(let sessionName):
            try container.encode(MessageType.killSession, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
        case .attachSession(let sessionName, let cols, let rows):
            try container.encode(MessageType.attachSession, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(cols, forKey: .cols)
            try container.encode(rows, forKey: .rows)
        case .detachSession(let sessionName):
            try container.encode(MessageType.detachSession, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
        case .ptyInput(let sessionName, let data):
            try container.encode(MessageType.ptyInput, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(data, forKey: .data)
        case .ptyResize(let sessionName, let cols, let rows):
            try container.encode(MessageType.ptyResize, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(cols, forKey: .cols)
            try container.encode(rows, forKey: .rows)
        case .registerAPNsToken(let deviceToken, let isSandbox):
            try container.encode(MessageType.registerAPNsToken, forKey: .type)
            try container.encode(deviceToken, forKey: .deviceToken)
            try container.encode(isSandbox, forKey: .isSandbox)
        case .ping:
            try container.encode(MessageType.ping, forKey: .type)
        case .listScreenTargets:
            try container.encode(MessageType.listScreenTargets, forKey: .type)
        case .startScreenStream(let config):
            try container.encode(MessageType.startScreenStream, forKey: .type)
            try container.encode(config, forKey: .config)
        case .stopScreenStream:
            try container.encode(MessageType.stopScreenStream, forKey: .type)
        case .requestKeyframe:
            try container.encode(MessageType.requestKeyframe, forKey: .type)
        case .remoteInput(let input):
            try container.encode(MessageType.remoteInput, forKey: .type)
            try container.encode(input, forKey: .input)
        case .uploadFile(let sessionName, let fileName, let mimeType, let data, let insertPathIntoTerminal):
            try container.encode(MessageType.uploadFile, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(fileName, forKey: .fileName)
            try container.encode(mimeType, forKey: .mimeType)
            try container.encode(data, forKey: .data)
            try container.encode(insertPathIntoTerminal, forKey: .insertPathIntoTerminal)
        case .getClipboard:
            try container.encode(MessageType.getClipboard, forKey: .type)
        case .setClipboard(let text):
            try container.encode(MessageType.setClipboard, forKey: .type)
            try container.encode(text, forKey: .text)
        case .listAddons:
            try container.encode(MessageType.listAddons, forKey: .type)
        case .triggerAddonAction(let addonId, let actionId, let action, let toggleValue):
            try container.encode(MessageType.triggerAddonAction, forKey: .type)
            try container.encode(addonId, forKey: .addonId)
            try container.encode(actionId, forKey: .actionId)
            try container.encode(action, forKey: .action)
            try container.encodeIfPresent(toggleValue, forKey: .toggleValue)
        case .undoAddon(let addonId):
            try container.encode(MessageType.undoAddon, forKey: .type)
            try container.encode(addonId, forKey: .addonId)
        case .removeAddon(let addonId):
            try container.encode(MessageType.removeAddon, forKey: .type)
            try container.encode(addonId, forKey: .addonId)
        case .capturePane(let sessionName, let lines):
            try container.encode(MessageType.capturePane, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(lines, forKey: .lines)
        case .decideApproval(let id, let hash, let approve):
            try container.encode(MessageType.decideApproval, forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(hash, forKey: .hash)
            try container.encode(approve, forKey: .approve)
        case .resumeSession(let sessionName):
            try container.encode(MessageType.resumeSession, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
        case .approveAndRemember(let id, let hash):
            try container.encode(MessageType.approveAndRemember, forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(hash, forKey: .hash)
        case .forgetRule(let id):
            try container.encode(MessageType.forgetRule, forKey: .type)
            try container.encode(id, forKey: .id)
        }
    }
}

/// Messages sent from the macOS host to a connected client over WebSocket.
public enum ServerMessage: Codable, Equatable, Sendable {
    case authOK(hostName: String, version: String)
    case authError(reason: String)
    case sessionList([TmuxSession])
    case sessionCreated(TmuxSession)
    case sessionRemoved(String)
    case ptyOutput(sessionName: String, data: Data)
    case inboxUpdate(InboxEvent)
    case pong
    case error(message: String)
    case screenTargets([ScreenTarget])
    case screenStreamStarted(targetId: UInt32, width: Int, height: Int)
    case screenStreamStopped(reason: String?)
    case screenFrame(ScreenFramePacket)
    case fileUploaded(sessionName: String, remotePath: String, insertedIntoTerminal: Bool)
    case clipboardContent(text: String?)
    case addonList([LoomAddon])
    case addonUpdated(LoomAddon)
    case addonRemoved(addonId: String)
    case paneCaptured(sessionName: String, content: String)
    /// Akibaru Guard: full state for the Guard tab, sent right after `authOK`.
    case guardSnapshot(GuardSnapshot)
    /// Akibaru Guard: an agent is waiting for the user's decision on this exact action.
    case approvalRequested(ApprovalRequestInfo)
    /// Akibaru Guard: a pending approval was decided (`approved`, `denied`, `expired`).
    case approvalResolved(id: String, decision: String)
    /// Akibaru Guard: something happened at the gate (blocked attempt, approval, pause…).
    case gateEvent(GateEventInfo)
    /// Akibaru Guard: the breaker froze an agent session.
    case sessionPaused(PausedSessionInfo)
    /// Akibaru Guard: a frozen session was resumed.
    case sessionResumed(sessionName: String)
    /// Akibaru Guard: the current list of remembered "Always allow" rules.
    case rulesUpdated([RememberedRule])
    /// Akibaru Guard: "While you were away" counters.
    case guardStats(GuardStats)

    private enum MessageType: String, Codable {
        case rulesUpdated
        case guardStats
        case guardSnapshot
        case approvalRequested
        case approvalResolved
        case gateEvent
        case sessionPaused
        case sessionResumed
        case authOK
        case authError
        case sessionList
        case sessionCreated
        case sessionRemoved
        case ptyOutput
        case inboxUpdate
        case pong
        case error
        case screenTargets
        case screenStreamStarted
        case screenStreamStopped
        case screenFrame
        case fileUploaded
        case clipboardContent
        case addonList
        case addonUpdated
        case addonRemoved
        case paneCaptured
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case hostName
        case version
        case reason
        case sessions
        case session
        case sessionName
        case data
        case event
        case message
        case targets
        case targetId
        case width
        case height
        case frame
        case remotePath
        case insertedIntoTerminal
        case text
        case addons
        case addon
        case addonId
        case content
        case snapshot
        case request
        case id
        case decision
        case gateEvent
        case paused
        case rules
        case stats
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(MessageType.self, forKey: .type)

        switch type {
        case .authOK:
            let hostName = try container.decode(String.self, forKey: .hostName)
            let version = try container.decode(String.self, forKey: .version)
            self = .authOK(hostName: hostName, version: version)
        case .authError:
            let reason = try container.decode(String.self, forKey: .reason)
            self = .authError(reason: reason)
        case .sessionList:
            let sessions = try container.decode([TmuxSession].self, forKey: .sessions)
            self = .sessionList(sessions)
        case .sessionCreated:
            let session = try container.decode(TmuxSession.self, forKey: .session)
            self = .sessionCreated(session)
        case .sessionRemoved:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            self = .sessionRemoved(sessionName)
        case .ptyOutput:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let data = try container.decode(Data.self, forKey: .data)
            self = .ptyOutput(sessionName: sessionName, data: data)
        case .inboxUpdate:
            let event = try container.decode(InboxEvent.self, forKey: .event)
            self = .inboxUpdate(event)
        case .pong:
            self = .pong
        case .error:
            let message = try container.decode(String.self, forKey: .message)
            self = .error(message: message)
        case .screenTargets:
            let targets = try container.decode([ScreenTarget].self, forKey: .targets)
            self = .screenTargets(targets)
        case .screenStreamStarted:
            let targetId = try container.decode(UInt32.self, forKey: .targetId)
            let width = try container.decode(Int.self, forKey: .width)
            let height = try container.decode(Int.self, forKey: .height)
            self = .screenStreamStarted(targetId: targetId, width: width, height: height)
        case .screenStreamStopped:
            let reason = try container.decodeIfPresent(String.self, forKey: .reason)
            self = .screenStreamStopped(reason: reason)
        case .screenFrame:
            let frame = try container.decode(ScreenFramePacket.self, forKey: .frame)
            self = .screenFrame(frame)
        case .fileUploaded:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let remotePath = try container.decode(String.self, forKey: .remotePath)
            let insertedIntoTerminal = try container.decode(Bool.self, forKey: .insertedIntoTerminal)
            self = .fileUploaded(
                sessionName: sessionName,
                remotePath: remotePath,
                insertedIntoTerminal: insertedIntoTerminal
            )
        case .clipboardContent:
            let text = try container.decodeIfPresent(String.self, forKey: .text)
            self = .clipboardContent(text: text)
        case .addonList:
            let addons = try container.decode([LoomAddon].self, forKey: .addons)
            self = .addonList(addons)
        case .addonUpdated:
            let addon = try container.decode(LoomAddon.self, forKey: .addon)
            self = .addonUpdated(addon)
        case .addonRemoved:
            let addonId = try container.decode(String.self, forKey: .addonId)
            self = .addonRemoved(addonId: addonId)
        case .paneCaptured:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let content = try container.decode(String.self, forKey: .content)
            self = .paneCaptured(sessionName: sessionName, content: content)
        case .guardSnapshot:
            self = .guardSnapshot(try container.decode(GuardSnapshot.self, forKey: .snapshot))
        case .approvalRequested:
            self = .approvalRequested(try container.decode(ApprovalRequestInfo.self, forKey: .request))
        case .approvalResolved:
            let id = try container.decode(String.self, forKey: .id)
            let decision = try container.decode(String.self, forKey: .decision)
            self = .approvalResolved(id: id, decision: decision)
        case .gateEvent:
            self = .gateEvent(try container.decode(GateEventInfo.self, forKey: .gateEvent))
        case .sessionPaused:
            self = .sessionPaused(try container.decode(PausedSessionInfo.self, forKey: .paused))
        case .sessionResumed:
            self = .sessionResumed(sessionName: try container.decode(String.self, forKey: .sessionName))
        case .rulesUpdated:
            self = .rulesUpdated(try container.decode([RememberedRule].self, forKey: .rules))
        case .guardStats:
            self = .guardStats(try container.decode(GuardStats.self, forKey: .stats))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .authOK(let hostName, let version):
            try container.encode(MessageType.authOK, forKey: .type)
            try container.encode(hostName, forKey: .hostName)
            try container.encode(version, forKey: .version)
        case .authError(let reason):
            try container.encode(MessageType.authError, forKey: .type)
            try container.encode(reason, forKey: .reason)
        case .sessionList(let sessions):
            try container.encode(MessageType.sessionList, forKey: .type)
            try container.encode(sessions, forKey: .sessions)
        case .sessionCreated(let session):
            try container.encode(MessageType.sessionCreated, forKey: .type)
            try container.encode(session, forKey: .session)
        case .sessionRemoved(let sessionName):
            try container.encode(MessageType.sessionRemoved, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
        case .ptyOutput(let sessionName, let data):
            try container.encode(MessageType.ptyOutput, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(data, forKey: .data)
        case .inboxUpdate(let event):
            try container.encode(MessageType.inboxUpdate, forKey: .type)
            try container.encode(event, forKey: .event)
        case .pong:
            try container.encode(MessageType.pong, forKey: .type)
        case .error(let message):
            try container.encode(MessageType.error, forKey: .type)
            try container.encode(message, forKey: .message)
        case .screenTargets(let targets):
            try container.encode(MessageType.screenTargets, forKey: .type)
            try container.encode(targets, forKey: .targets)
        case .screenStreamStarted(let targetId, let width, let height):
            try container.encode(MessageType.screenStreamStarted, forKey: .type)
            try container.encode(targetId, forKey: .targetId)
            try container.encode(width, forKey: .width)
            try container.encode(height, forKey: .height)
        case .screenStreamStopped(let reason):
            try container.encode(MessageType.screenStreamStopped, forKey: .type)
            try container.encodeIfPresent(reason, forKey: .reason)
        case .screenFrame(let frame):
            try container.encode(MessageType.screenFrame, forKey: .type)
            try container.encode(frame, forKey: .frame)
        case .fileUploaded(let sessionName, let remotePath, let insertedIntoTerminal):
            try container.encode(MessageType.fileUploaded, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(remotePath, forKey: .remotePath)
            try container.encode(insertedIntoTerminal, forKey: .insertedIntoTerminal)
        case .clipboardContent(let text):
            try container.encode(MessageType.clipboardContent, forKey: .type)
            try container.encodeIfPresent(text, forKey: .text)
        case .addonList(let addons):
            try container.encode(MessageType.addonList, forKey: .type)
            try container.encode(addons, forKey: .addons)
        case .addonUpdated(let addon):
            try container.encode(MessageType.addonUpdated, forKey: .type)
            try container.encode(addon, forKey: .addon)
        case .addonRemoved(let addonId):
            try container.encode(MessageType.addonRemoved, forKey: .type)
            try container.encode(addonId, forKey: .addonId)
        case .paneCaptured(let sessionName, let content):
            try container.encode(MessageType.paneCaptured, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(content, forKey: .content)
        case .guardSnapshot(let snapshot):
            try container.encode(MessageType.guardSnapshot, forKey: .type)
            try container.encode(snapshot, forKey: .snapshot)
        case .approvalRequested(let request):
            try container.encode(MessageType.approvalRequested, forKey: .type)
            try container.encode(request, forKey: .request)
        case .approvalResolved(let id, let decision):
            try container.encode(MessageType.approvalResolved, forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(decision, forKey: .decision)
        case .gateEvent(let event):
            try container.encode(MessageType.gateEvent, forKey: .type)
            try container.encode(event, forKey: .gateEvent)
        case .sessionPaused(let paused):
            try container.encode(MessageType.sessionPaused, forKey: .type)
            try container.encode(paused, forKey: .paused)
        case .sessionResumed(let sessionName):
            try container.encode(MessageType.sessionResumed, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
        case .rulesUpdated(let rules):
            try container.encode(MessageType.rulesUpdated, forKey: .type)
            try container.encode(rules, forKey: .rules)
        case .guardStats(let stats):
            try container.encode(MessageType.guardStats, forKey: .type)
            try container.encode(stats, forKey: .stats)
        }
    }
}

/// Canonical JSON encoder/decoder configuration for Akibaru WebSocket frames.
/// Uses ISO-8601 dates and base64-encoded `Data` payloads for cross-platform compatibility.
public enum ProtocolCodec {
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.dataEncodingStrategy = .base64
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.dataDecodingStrategy = .base64
        return decoder
    }

    public static func encode(_ message: ClientMessage) throws -> Data {
        try makeEncoder().encode(message)
    }

    public static func encode(_ message: ServerMessage) throws -> Data {
        try makeEncoder().encode(message)
    }

    public static func decodeClientMessage(from data: Data) throws -> ClientMessage {
        try makeDecoder().decode(ClientMessage.self, from: data)
    }

    public static func decodeServerMessage(from data: Data) throws -> ServerMessage {
        try makeDecoder().decode(ServerMessage.self, from: data)
    }
}
