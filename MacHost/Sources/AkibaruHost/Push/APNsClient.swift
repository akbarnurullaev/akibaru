import Foundation
import SharedKit

/// Configuration for direct APNs HTTP/2 delivery from the Mac host.
public struct APNsConfiguration: Codable, Sendable, Equatable {
    public var p8PrivateKeyPEM: String
    public var keyID: String
    public var teamID: String
    public var bundleID: String
    public var useSandboxByDefault: Bool

    public init(
        p8PrivateKeyPEM: String = "",
        keyID: String = "",
        teamID: String = "",
        bundleID: String = "",
        useSandboxByDefault: Bool = true
    ) {
        self.p8PrivateKeyPEM = p8PrivateKeyPEM
        self.keyID = keyID
        self.teamID = teamID
        self.bundleID = bundleID
        self.useSandboxByDefault = useSandboxByDefault
    }

    public var isConfigured: Bool {
        !p8PrivateKeyPEM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !keyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !teamID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct RegisteredDeviceToken: Codable, Sendable, Equatable, Hashable {
    public let deviceToken: String
    public let isSandbox: Bool
    public let registeredAt: Date

    public init(deviceToken: String, isSandbox: Bool, registeredAt: Date = Date()) {
        self.deviceToken = deviceToken
        self.isSandbox = isSandbox
        self.registeredAt = registeredAt
    }
}

public enum APNsClientError: Error, LocalizedError, Sendable {
    case notConfigured
    case invalidEndpoint
    case httpError(statusCode: Int, body: String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "APNs is not configured. Provide your .p8 key, Key ID, Team ID, and iOS Bundle ID in Settings."
        case .invalidEndpoint:
            return "Failed to construct APNs request URL"
        case .httpError(let code, let body):
            return "APNs returned HTTP \(code): \(body)"
        }
    }
}

/// Sends direct HTTP/2 push notifications from macOS to Apple's APNs servers
/// (`api.push.apple.com` / `api.sandbox.push.apple.com`) using ES256 JWT authentication.
public final class APNsClient: @unchecked Sendable {
    public static let productionHost = "https://api.push.apple.com"
    public static let sandboxHost = "https://api.sandbox.push.apple.com"

    private let lock = NSLock()
    private var configuration: APNsConfiguration
    private var jwtGenerator: APNsJWTGenerator?
    private var registeredDevices: [String: RegisteredDeviceToken] = [:]
    private var lastPushResultValue: String = "none"
    private let session: URLSession
    private let defaultsKey: String?
    private let logger: AkibaruLogger

    public init(
        configuration: APNsConfiguration = APNsConfiguration(),
        session: URLSession = .shared,
        defaultsKey: String? = "com.akibaru.host.apns",
        logger: AkibaruLogger = .shared
    ) {
        self.configuration = configuration
        self.session = session
        self.defaultsKey = defaultsKey
        self.logger = logger

        if let defaultsKey,
           let savedData = UserDefaults.standard.data(forKey: "\(defaultsKey).config"),
           let savedConfig = try? JSONDecoder().decode(APNsConfiguration.self, from: savedData),
           !configuration.isConfigured {
            self.configuration = savedConfig
        }
        if let defaultsKey,
           let savedDevicesData = UserDefaults.standard.data(forKey: "\(defaultsKey).devices"),
           let savedDevices = try? JSONDecoder().decode([RegisteredDeviceToken].self, from: savedDevicesData) {
            for device in savedDevices {
                self.registeredDevices[device.deviceToken] = device
            }
        }
        rebuildJWTGeneratorLocked()
    }

    public func currentConfiguration() -> APNsConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    public var isConfigured: Bool {
        currentConfiguration().isConfigured
    }

    public var lastPushResult: String {
        lock.lock()
        defer { lock.unlock() }
        return lastPushResultValue
    }

    /// Logs APNs readiness once at startup without spamming on subsequent events.
    public func logStartupStatus() {
        if isConfigured {
            logger.info(.apns, "APNs push notifications configured", metadata: [
                "bundleId": currentConfiguration().bundleID,
                "devices": String(allRegisteredDevices().count)
            ])
        } else {
            logger.info(.apns, "APNs not configured — push notifications disabled until configured in Settings")
        }
    }

    public func updateConfiguration(_ newConfig: APNsConfiguration) throws {
        lock.lock()
        configuration = newConfig
        var validationError: Error?
        if newConfig.isConfigured {
            do {
                jwtGenerator = try APNsJWTGenerator(
                    p8PEM: newConfig.p8PrivateKeyPEM,
                    keyID: newConfig.keyID,
                    teamID: newConfig.teamID
                )
            } catch {
                jwtGenerator = nil
                validationError = error
            }
        } else {
            jwtGenerator = nil
        }
        if let defaultsKey, let data = try? JSONEncoder().encode(newConfig) {
            UserDefaults.standard.set(data, forKey: "\(defaultsKey).config")
        }
        lock.unlock()

        if let validationError {
            throw validationError
        }
    }

    public func registerDevice(token: String, isSandbox: Bool) {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        lock.lock()
        registeredDevices[cleaned] = RegisteredDeviceToken(deviceToken: cleaned, isSandbox: isSandbox)
        persistDevicesLocked()
        lock.unlock()
    }

    public func unregisterDevice(token: String) {
        lock.lock()
        registeredDevices.removeValue(forKey: token)
        persistDevicesLocked()
        lock.unlock()
    }

    public func allRegisteredDevices() -> [RegisteredDeviceToken] {
        lock.lock()
        defer { lock.unlock() }
        return Array(registeredDevices.values)
    }

    /// Builds the APNs JSON payload using `APNsPayloadKeys` from `SharedKit` so tapping a push
    /// deep-links directly into the matching tmux session on iPhone.
    /// Includes `APNsNotificationCategory.agentPrompt` when `event.status == .waitingForInput`
    /// so iOS presents Approve / Deny / Reply actions right on the lock screen.
    public static func buildPayload(for event: InboxEvent, hostName: String) throws -> Data {
        let body = event.snippet.isEmpty ? "\(event.sessionName) is \(event.status.displayName.lowercased())" : event.snippet
        var aps: [String: Any] = [
            "alert": [
                "title": "\(hostName) • \(event.sessionName)",
                "subtitle": event.title,
                "body": body
            ],
            "sound": "default",
            "interruption-level": event.status == .waitingForInput || event.status == .error ? "time-sensitive" : "active"
        ]
        if event.status == .waitingForInput {
            aps["category"] = APNsNotificationCategory.agentPrompt
        }

        let payload: [String: Any] = [
            "aps": aps,
            APNsPayloadKeys.sessionName: event.sessionName,
            APNsPayloadKeys.eventType: event.status.rawValue,
            APNsPayloadKeys.eventId: event.id,
            APNsPayloadKeys.hostName: hostName,
            APNsPayloadKeys.snippet: event.snippet
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    /// Builds a signed HTTP/2 `URLRequest` targeting APNs for a specific device token.
    public func buildRequest(
        for event: InboxEvent,
        hostName: String,
        device: RegisteredDeviceToken
    ) throws -> URLRequest {
        lock.lock()
        let config = configuration
        let generator = jwtGenerator
        lock.unlock()

        guard config.isConfigured, let generator else {
            throw APNsClientError.notConfigured
        }

        let base = device.isSandbox ? Self.sandboxHost : Self.productionHost
        guard let url = URL(string: "\(base)/3/device/\(device.deviceToken)") else {
            throw APNsClientError.invalidEndpoint
        }

        let jwt = try generator.validToken()
        let body = try Self.buildPayload(for: event, hostName: hostName)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("bearer \(jwt)", forHTTPHeaderField: "authorization")
        request.setValue(config.bundleID, forHTTPHeaderField: "apns-topic")
        request.setValue("alert", forHTTPHeaderField: "apns-push-type")
        request.setValue("10", forHTTPHeaderField: "apns-priority")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        return request
    }

    /// Sends a push notification to all registered iPhones if APNs is configured and the event
    /// requires attention (`waitingForInput`, `done`, or `error`).
    /// Skips silently when APNs is not configured to prevent log spam.
    public func notifyAllDevices(for event: InboxEvent, hostName: String) async {
        guard event.status.needsAttention else { return }
        guard isConfigured else { return }

        let devices = allRegisteredDevices()
        guard !devices.isEmpty else { return }

        for device in devices {
            do {
                let request = try buildRequest(for: event, hostName: hostName, device: device)
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse {
                    if http.statusCode >= 400 {
                        if http.statusCode == 410 {
                            unregisterDevice(token: device.deviceToken)
                        }
                        let body = String(data: data, encoding: .utf8) ?? ""
                        setLastPushResult("http_\(http.statusCode)")
                        logger.error(.apns, "Push delivery failed", metadata: [
                            "statusCode": String(http.statusCode),
                            "tokenPrefix": String(device.deviceToken.prefix(8)),
                            "body": String(body.prefix(160))
                        ])
                    } else {
                        setLastPushResult("ok")
                        logger.info(.apns, "Push delivered", metadata: [
                            "session": event.sessionName,
                            "status": event.status.rawValue,
                            "tokenPrefix": String(device.deviceToken.prefix(8))
                        ])
                    }
                }
            } catch {
                setLastPushResult("error: \(error.localizedDescription)")
                logger.error(.apns, "Push delivery error", metadata: [
                    "session": event.sessionName,
                    "error": error.localizedDescription
                ])
            }
        }
    }

    private func setLastPushResult(_ value: String) {
        lock.lock()
        lastPushResultValue = value
        lock.unlock()
    }

    private func rebuildJWTGeneratorLocked() {
        guard configuration.isConfigured else {
            jwtGenerator = nil
            return
        }
        jwtGenerator = try? APNsJWTGenerator(
            p8PEM: configuration.p8PrivateKeyPEM,
            keyID: configuration.keyID,
            teamID: configuration.teamID
        )
    }

    private func persistDevicesLocked() {
        guard let defaultsKey else { return }
        let list = Array(registeredDevices.values)
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: "\(defaultsKey).devices")
        }
    }
}
