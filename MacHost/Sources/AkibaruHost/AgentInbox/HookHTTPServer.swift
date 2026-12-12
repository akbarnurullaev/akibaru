import Foundation
import Network
import SharedKit

/// Payload received by `POST /hook` on `127.0.0.1:9848`.
public struct HookEventPayload: Codable, Sendable, Equatable {
    public let sessionName: String
    public let status: String
    public let title: String?
    public let snippet: String?

    public init(sessionName: String, status: String, title: String? = nil, snippet: String? = nil) {
        self.sessionName = sessionName
        self.status = status
        self.title = title
        self.snippet = snippet
    }
}

public struct ScreenStreamStats: Codable, Sendable, Equatable {
    public let isStreaming: Bool
    public let fps: Double
    public let framesSent: Int
    public let droppedFrames: Int
    public let bitrateKbps: Int

    public init(
        isStreaming: Bool = false,
        fps: Double = 0,
        framesSent: Int = 0,
        droppedFrames: Int = 0,
        bitrateKbps: Int = 0
    ) {
        self.isStreaming = isStreaming
        self.fps = fps
        self.framesSent = framesSent
        self.droppedFrames = droppedFrames
        self.bitrateKbps = bitrateKbps
    }
}

public struct HealthResponse: Codable, Sendable, Equatable {
    public let status: String
    public let uptimeSeconds: Int
    public let wsPort: Int
    public let connectedClients: Int
    public let activeSessions: Int
    public let apnsConfigured: Bool
    public let screenStreaming: Bool
    public let screenRecordingGranted: Bool
    public let accessibilityGranted: Bool

    public init(
        status: String,
        uptimeSeconds: Int,
        wsPort: Int,
        connectedClients: Int,
        activeSessions: Int,
        apnsConfigured: Bool,
        screenStreaming: Bool,
        screenRecordingGranted: Bool,
        accessibilityGranted: Bool
    ) {
        self.status = status
        self.uptimeSeconds = uptimeSeconds
        self.wsPort = wsPort
        self.connectedClients = connectedClients
        self.activeSessions = activeSessions
        self.apnsConfigured = apnsConfigured
        self.screenStreaming = screenStreaming
        self.screenRecordingGranted = screenRecordingGranted
        self.accessibilityGranted = accessibilityGranted
    }
}

public struct MetricsResponse: Codable, Sendable, Equatable {
    public let uptimeSeconds: Int
    public let connectedClients: Int
    public let activeSessions: Int
    public let totalEventsEmitted: Int
    public let sessionStates: [String: String]
    public let lastAPNsResult: String
    public let screenStream: ScreenStreamStats

    public init(
        uptimeSeconds: Int,
        connectedClients: Int,
        activeSessions: Int,
        totalEventsEmitted: Int,
        sessionStates: [String: String],
        lastAPNsResult: String,
        screenStream: ScreenStreamStats
    ) {
        self.uptimeSeconds = uptimeSeconds
        self.connectedClients = connectedClients
        self.activeSessions = activeSessions
        self.totalEventsEmitted = totalEventsEmitted
        self.sessionStates = sessionStates
        self.lastAPNsResult = lastAPNsResult
        self.screenStream = screenStream
    }
}

public struct LogsResponse: Codable, Sendable, Equatable {
    public let count: Int
    public let entries: [LogEntry]

    public init(entries: [LogEntry]) {
        self.count = entries.count
        self.entries = entries
    }
}

/// Supplies live health and metrics snapshots to `HookHTTPServer`.
public struct HookDiagnosticsProvider: Sendable {
    public let health: @Sendable () -> HealthResponse
    public let metrics: @Sendable () -> MetricsResponse

    public init(
        health: @escaping @Sendable () -> HealthResponse,
        metrics: @escaping @Sendable () -> MetricsResponse
    ) {
        self.health = health
        self.metrics = metrics
    }
}

/// Request payloads for the local `akibaru-ctl` REST API on `127.0.0.1:9848`.
public struct CreateSessionAPIRequest: Codable, Sendable {
    public let name: String?
    public let preset: AgentPreset?
    public let workingDirectory: String?
}

public struct SendSessionAPIRequest: Codable, Sendable {
    public let sessionName: String
    public let text: String
    public let pressEnter: Bool?
}

public struct KillSessionAPIRequest: Codable, Sendable {
    public let sessionName: String
}

public struct AddonIdAPIRequest: Codable, Sendable {
    public let addonId: String
}

/// Supplies local `akibaru-ctl` session & Mini-Loom addon control handlers to `HookHTTPServer`.
public struct HookControlAPI: Sendable {
    public let listSessions: @Sendable () throws -> [TmuxSession]
    public let createSession: @Sendable (String?, AgentPreset, String?) throws -> TmuxSession
    public let sendToSession: @Sendable (String, String, Bool) throws -> Void
    public let killSession: @Sendable (String) throws -> Void
    public let listAddons: @Sendable () -> [LoomAddon]
    public let upsertAddon: @Sendable (LoomAddon, Int) throws -> LoomAddon
    public let undoAddon: @Sendable (String) throws -> LoomAddon?
    public let removeAddon: @Sendable (String) throws -> Bool
    public let addonEvents: @Sendable (String) -> [LoomAddonCallbackEvent]

    public init(
        listSessions: @escaping @Sendable () throws -> [TmuxSession],
        createSession: @escaping @Sendable (String?, AgentPreset, String?) throws -> TmuxSession,
        sendToSession: @escaping @Sendable (String, String, Bool) throws -> Void,
        killSession: @escaping @Sendable (String) throws -> Void,
        listAddons: @escaping @Sendable () -> [LoomAddon],
        upsertAddon: @escaping @Sendable (LoomAddon, Int) throws -> LoomAddon,
        undoAddon: @escaping @Sendable (String) throws -> LoomAddon?,
        removeAddon: @escaping @Sendable (String) throws -> Bool,
        addonEvents: @escaping @Sendable (String) -> [LoomAddonCallbackEvent]
    ) {
        self.listSessions = listSessions
        self.createSession = createSession
        self.sendToSession = sendToSession
        self.killSession = killSession
        self.listAddons = listAddons
        self.upsertAddon = upsertAddon
        self.undoAddon = undoAddon
        self.removeAddon = removeAddon
        self.addonEvents = addonEvents
    }
}

/// Handles a route asynchronously (e.g. the Akibaru Guard gate, which waits for the phone).
/// Returns `true` if it took the request; `respond` may then be called much later.
public typealias HookAsyncRouter = @Sendable (
    _ method: String,
    _ path: String,
    _ body: Data,
    _ respond: @escaping @Sendable (_ status: String, _ body: Data) -> Void
) -> Bool

/// Minimal local-only HTTP/1.1 listener bound strictly to `127.0.0.1:9848`
/// supporting `POST /hook`, `GET /health`, `GET /metrics`, `GET /logs`, and `/api/*` for `akibaru-ctl`.
public final class HookHTTPServer: @unchecked Sendable {
    public let port: UInt16
    private let queue = DispatchQueue(label: "com.akibaru.host.hook-http", qos: .utility)
    private var listener: NWListener?
    private let diagnostics: HookDiagnosticsProvider?
    private let controlAPI: HookControlAPI?
    private let asyncRouter: HookAsyncRouter?
    /// Akibaru Guard: secret required on the local control API (`/api/sessions*`, `/api/addons*`, `/logs`).
    /// It lives in `~/.akibaru/`, which the Vault makes unreadable, so a script the agent writes can't
    /// drive the control API to type into other terminals. nil = not enforced (unit tests).
    public var controlToken: String?
    private let logger: AkibaruLogger
    private let onEvent: @Sendable (HookEventPayload) -> Void
    private let jsonEncoder: JSONEncoder
    private let jsonDecoder: JSONDecoder

    public init(
        port: UInt16 = 9848,
        diagnostics: HookDiagnosticsProvider? = nil,
        controlAPI: HookControlAPI? = nil,
        asyncRouter: HookAsyncRouter? = nil,
        logger: AkibaruLogger = .shared,
        onEvent: @escaping @Sendable (HookEventPayload) -> Void
    ) {
        self.port = port
        self.diagnostics = diagnostics
        self.controlAPI = controlAPI
        self.asyncRouter = asyncRouter
        self.logger = logger
        self.onEvent = onEvent

        let enc = ProtocolCodec.makeEncoder()
        enc.outputFormatting = [.sortedKeys]
        self.jsonEncoder = enc
        self.jsonDecoder = ProtocolCodec.makeDecoder()
    }

    public func start() throws {
        guard listener == nil else { return }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // Bind strictly to IPv4 loopback 127.0.0.1 so remote clients cannot hit /hook or diagnostics.
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "HookHTTPServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid port \(port)"])
        }
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, accumulated: Data())
    }

    private func receiveRequest(on connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var buffer = accumulated
            if let data {
                buffer.append(data)
            }

            if let parsed = Self.parseHTTPRequest(buffer) {
                switch parsed {
                case .complete(let method, let path, let body):
                    if let asyncRouter = self.asyncRouter,
                       asyncRouter(method, path, body, { [weak self] status, data in
                           guard let self else {
                               connection.cancel()
                               return
                           }
                           self.queue.async {
                               self.sendResponse(on: connection, status: status, body: data)
                           }
                       }) {
                        return
                    }
                    let presented = Self.headerValue("x-akibaru-control", in: buffer)
                    let response = self.routeRequest(method: method, path: path, body: body, presentedToken: presented)
                    self.sendResponse(on: connection, status: response.status, body: response.body)
                    return
                case .incomplete:
                    if isComplete || error != nil || buffer.count > 1_048_576 {
                        self.sendResponse(on: connection, status: "400 Bad Request", body: Data("{\"error\":\"Incomplete request\"}".utf8))
                        return
                    }
                    self.receiveRequest(on: connection, accumulated: buffer)
                }
            } else {
                self.sendResponse(on: connection, status: "400 Bad Request", body: Data("{\"error\":\"Malformed HTTP request\"}".utf8))
            }
        }
    }

    /// Routes an HTTP request to `/hook`, `/health`, `/metrics`, or `/logs` (exposed publicly for unit tests).
    /// Reads one HTTP header (case-insensitive) from the raw request bytes.
    static func headerValue(_ name: String, in raw: Data) -> String? {
        guard let text = String(data: raw.prefix(16_384), encoding: .utf8) else { return nil }
        let head = text.components(separatedBy: "\r\n\r\n").first ?? text
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == name { return parts[1] }
        }
        return nil
    }

    public func routeRequest(method: String, path: String, body: Data, presentedToken: String? = nil) -> (status: String, body: Data) {
        let components = URLComponents(string: "http://127.0.0.1\(path)")
        let cleanPath = components?.path ?? path

        // Akibaru Guard: the control API and logs need the control token (gate + health stay open).
        if let controlToken, cleanPath.hasPrefix("/api/") || cleanPath == "/logs" {
            guard let presentedToken, TokenStore.constantTimeEquals(presentedToken, controlToken) else {
                logger.warning(.gate, "Rejected local control-API call without a valid control token", metadata: ["path": cleanPath])
                return ("401 Unauthorized", Data("{\"error\":\"Control token required\"}".utf8))
            }
        }

        if method == "POST", cleanPath == "/hook" {
            if let payload = try? JSONDecoder().decode(HookEventPayload.self, from: body) {
                onEvent(payload)
                return ("200 OK", Data("{\"ok\":true}".utf8))
            } else {
                return ("400 Bad Request", Data("{\"error\":\"Invalid JSON payload\"}".utf8))
            }
        }

        if method == "GET", cleanPath == "/health" {
            if let diagnostics {
                let snapshot = diagnostics.health()
                if let encoded = try? jsonEncoder.encode(snapshot) {
                    return ("200 OK", encoded)
                }
            }
            return ("200 OK", Data("{\"status\":\"ok\"}".utf8))
        }

        if method == "GET", cleanPath == "/metrics" {
            if let diagnostics {
                let snapshot = diagnostics.metrics()
                if let encoded = try? jsonEncoder.encode(snapshot) {
                    return ("200 OK", encoded)
                }
            }
            return ("200 OK", Data("{\"status\":\"ok\"}".utf8))
        }

        if method == "GET", cleanPath == "/logs" {
            let queryItems = components?.queryItems ?? []
            let limit = queryItems.first(where: { $0.name == "limit" })?.value.flatMap(Int.init) ?? 100
            let levelStr = queryItems.first(where: { $0.name == "level" })?.value?.lowercased()
            let minLevel = levelStr.flatMap(LogLevel.init(rawValue:))

            let entries = logger.recentEntries(limit: min(max(limit, 1), 500), minLevel: minLevel)
            let payload = LogsResponse(entries: entries)
            if let encoded = try? jsonEncoder.encode(payload) {
                return ("200 OK", encoded)
            }
            return ("500 Internal Server Error", Data("{\"error\":\"Failed to encode logs\"}".utf8))
        }

        // MARK: - Local akibaru-ctl REST API (/api/sessions, /api/addons)
        if cleanPath.hasPrefix("/api/") {
            guard let controlAPI else {
                return ("503 Service Unavailable", Data("{\"error\":\"Control API not configured\"}".utf8))
            }
            return routeControlAPI(method: method, path: cleanPath, queryItems: components?.queryItems ?? [], body: body, api: controlAPI)
        }

        return ("404 Not Found", Data("{\"error\":\"Not found\"}".utf8))
    }

    private func routeControlAPI(
        method: String,
        path: String,
        queryItems: [URLQueryItem],
        body: Data,
        api: HookControlAPI
    ) -> (status: String, body: Data) {
        do {
            switch (method, path) {
            case ("GET", "/api/sessions"):
                let sessions = try api.listSessions()
                return ("200 OK", try jsonEncoder.encode(sessions))

            case ("POST", "/api/sessions"):
                let req = try jsonDecoder.decode(CreateSessionAPIRequest.self, from: body)
                let created = try api.createSession(req.name, req.preset ?? .shell, req.workingDirectory)
                return ("200 OK", try jsonEncoder.encode(created))

            case ("POST", "/api/sessions/send"):
                let req = try jsonDecoder.decode(SendSessionAPIRequest.self, from: body)
                try api.sendToSession(req.sessionName, req.text, req.pressEnter ?? true)
                return ("200 OK", Data("{\"ok\":true}".utf8))

            case ("POST", "/api/sessions/kill"):
                let req = try jsonDecoder.decode(KillSessionAPIRequest.self, from: body)
                try api.killSession(req.sessionName)
                return ("200 OK", Data("{\"ok\":true}".utf8))

            case ("GET", "/api/addons"):
                let addons = api.listAddons()
                return ("200 OK", try jsonEncoder.encode(addons))

            case ("POST", "/api/addons"):
                let incoming = try jsonDecoder.decode(LoomAddon.self, from: body)
                let saved = try api.upsertAddon(incoming, body.count)
                return ("200 OK", try jsonEncoder.encode(saved))

            case ("POST", "/api/addons/undo"):
                let req = try jsonDecoder.decode(AddonIdAPIRequest.self, from: body)
                if let restored = try api.undoAddon(req.addonId) {
                    return ("200 OK", try jsonEncoder.encode(restored))
                } else {
                    return ("200 OK", Data("{\"removed\":true}".utf8))
                }

            case ("POST", "/api/addons/remove"):
                let req = try jsonDecoder.decode(AddonIdAPIRequest.self, from: body)
                let removed = try api.removeAddon(req.addonId)
                return ("200 OK", Data("{\"removed\":\(removed ? "true" : "false")}".utf8))

            case ("GET", "/api/addons/events"):
                guard let addonId = queryItems.first(where: { $0.name == "addonId" })?.value, !addonId.isEmpty else {
                    return ("400 Bad Request", Data("{\"error\":\"Missing addonId query parameter\"}".utf8))
                }
                let events = api.addonEvents(addonId)
                return ("200 OK", try jsonEncoder.encode(events))

            default:
                return ("404 Not Found", Data("{\"error\":\"Not found\"}".utf8))
            }
        } catch {
            let escaped = error.localizedDescription.replacingOccurrences(of: "\"", with: "\\\"")
            return ("400 Bad Request", Data("{\"error\":\"\(escaped)\"}".utf8))
        }
    }

    private func sendResponse(on connection: NWConnection, status: String, body: Data) {
        var header = Data("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        header.append(body)
        connection.send(content: header, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    public enum ParsedHTTP: Equatable {
        case incomplete
        case complete(method: String, path: String, body: Data)
    }

    /// Pure HTTP/1.1 request parser (exposed publicly for unit testing).
    public static func parseHTTPRequest(_ data: Data) -> ParsedHTTP? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEndRange = data.range(of: separator) else {
            return .incomplete
        }

        let headerData = data[..<headerEndRange.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return nil
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1])

        var contentLength = 0
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                contentLength = Int(kv[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }

        let bodyStart = headerEndRange.upperBound
        let availableBodyCount = data.count - bodyStart
        if availableBodyCount < contentLength {
            return .incomplete
        }

        let body = contentLength > 0
            ? Data(data[bodyStart..<(bodyStart + contentLength)])
            : Data(data[bodyStart...])

        return .complete(method: method, path: path, body: body)
    }
}
