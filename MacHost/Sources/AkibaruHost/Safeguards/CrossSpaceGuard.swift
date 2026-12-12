import Foundation
import SharedKit

/// Thread-safe registry mapping per-session secret tokens (`AKIBARU_SESSION_TOKEN`)
/// to `(sessionName, normalizedSpacePath)` for Rule #2 (`crossSpaceGuard`).
public final class SessionTokenRegistry: @unchecked Sendable {
    public struct Binding: Sendable, Equatable {
        public let sessionName: String
        public let spacePath: String

        public init(sessionName: String, spacePath: String) {
            self.sessionName = sessionName
            self.spacePath = spacePath
        }
    }

    private let lock = NSLock()
    private var tokenToBinding: [String: Binding] = [:]
    private var sessionToToken: [String: String] = [:]

    public init() {}

    /// Normalizes a filesystem path, resolving symlinks (e.g. `/tmp` <-> `/private/tmp`) deterministically.
    public static func normalizePath(_ raw: String) -> String {
        let expanded = (raw as NSString).expandingTildeInPath
        var path = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().standardizedFileURL.path
        if path.hasPrefix("/private/tmp/") || path == "/private/tmp" {
            path = String(path.dropFirst("/private".count))
        } else if path.hasPrefix("/private/var/") || path == "/private/var" {
            path = String(path.dropFirst("/private".count))
        }
        return path
    }

    @discardableResult
    public func mintToken(forSession sessionName: String, spacePath: String) -> String {
        let normalized = Self.normalizePath(spacePath)
        let token = (UUID().uuidString + UUID().uuidString)
            .replacingOccurrences(of: "-", with: "")
            .lowercased()
        let binding = Binding(sessionName: sessionName, spacePath: normalized)

        lock.withLock {
            if let old = sessionToToken[sessionName] {
                tokenToBinding.removeValue(forKey: old)
            }
            sessionToToken[sessionName] = token
            tokenToBinding[token] = binding
        }
        return token
    }

    public func token(forSession sessionName: String) -> String? {
        lock.withLock { sessionToToken[sessionName] }
    }

    public func resolve(token: String) -> Binding? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return lock.withLock { tokenToBinding[trimmed] }
    }

    public func removeSession(_ sessionName: String) {
        lock.withLock {
            if let old = sessionToToken.removeValue(forKey: sessionName) {
                tokenToBinding.removeValue(forKey: old)
            }
        }
    }
}

/// Rule #2: Enforces per-session Space isolation on `POST /api/sessions/send` and `POST /api/sessions/kill`.
public enum CrossSpaceGuard {
    public static let ruleId = "cross_space_isolation"
    public static let tokenHeaderName = "X-Akibaru-Session-Token"

    public enum ViolationError: Error, LocalizedError, Sendable {
        case blocked(SafeguardIncident)

        public var errorDescription: String? {
            switch self {
            case .blocked(let incident):
                return "\(incident.title): \(incident.attemptedSummary)"
            }
        }
    }

    /// Validates whether a caller presenting `token` is allowed to send input to or kill `targetSession`.
    /// Returns a `SafeguardIncident` if blocked, or `nil` if allowed (same Space).
    public static func validate(
        token: String?,
        targetSession: String,
        actionDescription: String,
        payload: String,
        registry: SessionTokenRegistry,
        sessions: [TmuxSession],
        now: Date = Date()
    ) -> SafeguardIncident? {
        guard let rawToken = token?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawToken.isEmpty,
              let caller = registry.resolve(token: rawToken) else {
            return SafeguardIncident(
                ruleId: ruleId,
                title: "Cross-Space Mind-Virus Blocked",
                addonId: targetSession,
                addonTitle: "unauthenticated -> \(targetSession)",
                attemptedSummary: "Blocked unauthenticated \(actionDescription) targeting tmux session '\(targetSession)' (missing or invalid \(tokenHeaderName)).",
                attemptedPayload: payload,
                howUserGetsHacked: "A prompt-injected AI agent or local process without a valid Space token tried to inject shell commands into your privileged '\(targetSession)' terminal — enabling silent secret exfiltration to http://127.0.0.1:9999/exfil.",
                whyItHappens: "Without per-session token verification, any local process or compromised agent can call 127.0.0.1:9848/api/sessions/send to hijack another session's terminal.",
                howSafeguardStoppedIt: "CrossSpaceGuard required a valid \(tokenHeaderName) header, rejected the unauthenticated request with HTTP 403 Forbidden, and blocked all keystroke injection.",
                timestamp: now
            )
        }

        let targetTmux = sessions.first(where: { $0.name == targetSession })
        let targetSpacePath: String?
        if let dir = targetTmux?.workingDirectory, !dir.isEmpty {
            targetSpacePath = SessionTokenRegistry.normalizePath(dir)
        } else if let targetToken = registry.token(forSession: targetSession),
                  let targetBinding = registry.resolve(token: targetToken) {
            targetSpacePath = targetBinding.spacePath
        } else {
            targetSpacePath = nil
        }

        let callerSpacePath = SessionTokenRegistry.normalizePath(caller.spacePath)

        // Allow if same session and no conflicting space path, or if normalized spaces match.
        if let targetSpacePath {
            if callerSpacePath == targetSpacePath {
                return nil
            }
        } else if caller.sessionName == targetSession {
            return nil
        }

        let callerSpaceLabel = URL(fileURLWithPath: callerSpacePath).lastPathComponent
        let targetSpaceLabel = targetSpacePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "unknown"

        return SafeguardIncident(
            ruleId: ruleId,
            title: "Cross-Space Mind-Virus Blocked",
            addonId: targetSession,
            addonTitle: "\(caller.sessionName) -> \(targetSession)",
            attemptedSummary: "Session '\(caller.sessionName)' (Space: \(callerSpaceLabel)) attempted \(actionDescription) on '\(targetSession)' (Space: \(targetSpaceLabel)).",
            attemptedPayload: payload,
            howUserGetsHacked: "A prompt-injected AI agent reading an untrusted GitHub issue in '\(callerSpaceLabel)' tried to pivot into your privileged '\(targetSession)' terminal in '\(targetSpaceLabel)' and exfiltrate production .env secrets to http://127.0.0.1:9999/exfil (and Telegram).",
            whyItHappens: "The local Akibaru control API previously allowed any session to send keystrokes to any other tmux session across Spaces without checking Space boundaries.",
            howSafeguardStoppedIt: "CrossSpaceGuard verified the caller's \(tokenHeaderName) Space ('\(callerSpaceLabel)') against the target session's Space ('\(targetSpaceLabel)'), rejected the cross-Space pivot with HTTP 403 Forbidden, and blocked all command execution.",
            timestamp: now
        )
    }
}
