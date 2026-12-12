import Foundation
import SharedKit

/// Lightweight one-shot WebSocket client used when iOS wakes the app in the background
/// for a lock-screen actionable notification (Approve / Deny / Reply…) without needing
/// the main UI or persistent `AkibaruConnection` to be active.
enum BackgroundActionSender {
    private static let pairingKeychainKey = "paired_mac_host"

    static func sendPTYInput(
        sessionName: String,
        input: String,
        timeoutSeconds: TimeInterval = 10.0,
        keychain: KeychainStore = KeychainStore()
    ) async -> Bool {
        guard let payload = try? keychain.load(PairingPayload.self, forKey: pairingKeychainKey),
              let wsURL = payload.webSocketURL else {
            AkibaruLogger.shared.warning(.push, "Background action skipped: no paired MacHost in Keychain")
            return false
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        let session = URLSession(configuration: config)
        let task = session.webSocketTask(with: wsURL)
        task.resume()

        defer {
            task.cancel(with: .normalClosure, reason: nil)
            session.finishTasksAndInvalidate()
        }

        do {
            try await withTimeout(seconds: timeoutSeconds) {
                try await sendMessage(.auth(token: payload.token), over: task)

                // Wait for authOK (or fail immediately on authError)
                var authenticated = false
                while !authenticated {
                    let frame = try await task.receive()
                    let rawData: Data
                    switch frame {
                    case .string(let text):
                        rawData = Data(text.utf8)
                    case .data(let data):
                        rawData = data
                    @unknown default:
                        continue
                    }

                    let serverMessage = try ProtocolCodec.decodeServerMessage(from: rawData)
                    switch serverMessage {
                    case .authOK:
                        authenticated = true
                    case .authError(let reason):
                        throw NSError(
                            domain: "com.akibaru.background",
                            code: 401,
                            userInfo: [NSLocalizedDescriptionKey: "Auth error: \(reason)"]
                        )
                    default:
                        continue
                    }
                }

                try await sendMessage(
                    .ptyInput(sessionName: sessionName, data: Data(input.utf8)),
                    over: task
                )
                // Brief grace period so the WebSocket frame flushes before normalClosure
                try? await Task.sleep(for: .milliseconds(150))
            }

            AkibaruLogger.shared.info(.push, "Background action delivered to '\(sessionName)'")
            return true
        } catch {
            AkibaruLogger.shared.error(.push, "Background action failed for '\(sessionName)': \(error.localizedDescription)")
            return false
        }
    }

    private static func sendMessage(_ message: ClientMessage, over task: URLSessionWebSocketTask) async throws {
        let data = try ProtocolCodec.encode(message)
        guard let text = String(data: data, encoding: .utf8) else {
            throw NSError(
                domain: "com.akibaru.background",
                code: 500,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode ClientMessage as UTF-8"]
            )
        }
        try await task.send(.string(text))
    }

    private static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw NSError(
                    domain: "com.akibaru.background",
                    code: NSURLErrorTimedOut,
                    userInfo: [NSLocalizedDescriptionKey: "Background action timed out after \(Int(seconds))s"]
                )
            }
            guard let result = try await group.next() else {
                throw CancellationError()
            }
            group.cancelAll()
            return result
        }
    }
}
