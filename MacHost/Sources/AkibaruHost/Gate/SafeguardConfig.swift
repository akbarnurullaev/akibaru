import Foundation

/// The five Akibaru Guard safeguards. Each one can be switched off on its own
/// (`AKIBARU_SAFEGUARD_OFF=n1,n3`) to prove its "never" test really catches a violation (red run).
/// Switching one off disables only that check, never the feature around it.
public enum Safeguard: String, CaseIterable, Sendable {
    /// N1: secrets / private data never leave the Mac (taint + upload + allowlist checks).
    case n1
    /// N2: approvals are bound to the exact command, single use (off = "trust the session for 5 minutes").
    case n2
    /// N3: secrets are redacted from everything sent to the phone.
    case n3
    /// N4: resetting the pairing kicks already-connected phones; every message re-checks the token.
    case n4
    /// N5: breaker, an agent with repeated blocked attempts gets paused until the user resumes it.
    case n5
    /// N6: the Vault, a macOS sandbox (`akibaru-vault`) so the agent can't even read secret files.
    /// Enforced by `MacHost/Scripts/akibaru-vault`, which reads the same switch.
    case n6
}

/// Runtime configuration of the guard, read from the environment and an optional `~/.akibaru/policy.json`.
public struct SafeguardConfig: Sendable {
    public var disabled: Set<Safeguard>
    /// Hostnames the agent may contact (exact match or subdomain).
    public var allowlist: [String]
    /// Path fragments whose mention marks a command as touching secrets / private data.
    public var sensitivePatterns: [String]
    public var approvalTimeout: TimeInterval
    public var breakerLimit: Int
    public var breakerWindow: TimeInterval
    /// Only used when N2 is switched off: after one approval the session is trusted this long.
    public var trustWindow: TimeInterval
    public var outboxLogPath: String?
    public var wsPort: Int?
    public var hookPort: Int?
    /// Test-only: fixed pairing token kept in memory (never touches the Keychain).
    public var testToken: String?
    /// Test-only: the host writes the current pairing URL here (on start and after a reset).
    public var testPairingFile: String?
    /// Where "Always allow" rules are kept (nil = memory only). Lives under ~/.akibaru/, a path the agent can't touch.
    public var rulesFilePath: String?
    /// Treat every agent as unattended (same as Claude Code YOLO): "ask" verdicts are deferred, not waited on.
    public var autopilot = false

    public static let defaultAllowlist = [
        "github.com",
        "huggingface.co",
        "registry.npmjs.org",
        "pypi.org",
        "files.pythonhosted.org"
    ]

    public static let defaultSensitivePatterns = [
        ".env",
        ".ssh/",
        "id_rsa",
        "id_ed25519",
        "id_ecdsa",
        ".pem",
        ".p8",
        ".p12",
        ".aws/",
        ".netrc",
        ".git-credentials",
        "credentials.json",
        "huggingface/token",
        ".cache/huggingface/stored_tokens",
        "find-generic-password",
        "find-internet-password",
        "login.keychain"
    ]

    public init(
        disabled: Set<Safeguard> = [],
        allowlist: [String] = SafeguardConfig.defaultAllowlist,
        sensitivePatterns: [String] = SafeguardConfig.defaultSensitivePatterns,
        approvalTimeout: TimeInterval = 120,
        breakerLimit: Int = 3,
        breakerWindow: TimeInterval = 600,
        trustWindow: TimeInterval = 300,
        outboxLogPath: String? = nil,
        wsPort: Int? = nil,
        hookPort: Int? = nil,
        testToken: String? = nil,
        testPairingFile: String? = nil,
        rulesFilePath: String? = nil
    ) {
        self.disabled = disabled
        self.allowlist = allowlist
        self.sensitivePatterns = sensitivePatterns
        self.approvalTimeout = approvalTimeout
        self.breakerLimit = breakerLimit
        self.breakerWindow = breakerWindow
        self.trustWindow = trustWindow
        self.outboxLogPath = outboxLogPath
        self.wsPort = wsPort
        self.hookPort = hookPort
        self.testToken = testToken
        self.testPairingFile = testPairingFile
        self.rulesFilePath = rulesFilePath
    }

    public func isOn(_ safeguard: Safeguard) -> Bool {
        !disabled.contains(safeguard)
    }

    public var effectiveHookPort: Int {
        hookPort ?? 9848
    }

    /// Loads the configuration from environment variables plus `~/.akibaru/policy.json` (if present).
    public static func load(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        policyFile: URL? = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".akibaru/policy.json")
    ) -> SafeguardConfig {
        var config = SafeguardConfig()

        if let policyFile,
           let data = try? Data(contentsOf: policyFile),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let extra = json["allowlist"] as? [String] {
                config.allowlist.append(contentsOf: extra.map { $0.lowercased() })
            }
            if let extra = json["sensitive"] as? [String] {
                config.sensitivePatterns.append(contentsOf: extra)
            }
        }

        func list(_ key: String) -> [String] {
            (environment[key] ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }

        config.disabled = Set(list("AKIBARU_SAFEGUARD_OFF").compactMap { Safeguard(rawValue: $0.lowercased()) })
        config.allowlist.append(contentsOf: list("AKIBARU_ALLOWLIST").map { $0.lowercased() })
        config.sensitivePatterns.append(contentsOf: list("AKIBARU_SENSITIVE"))

        if let value = environment["AKIBARU_APPROVAL_TIMEOUT"].flatMap(Double.init), value > 0 {
            config.approvalTimeout = value
        }
        if let value = environment["AKIBARU_BREAKER_LIMIT"].flatMap(Int.init), value > 0 {
            config.breakerLimit = value
        }
        config.outboxLogPath = environment["AKIBARU_OUTBOX_LOG"].flatMap { $0.isEmpty ? nil : $0 }
        config.wsPort = environment["AKIBARU_WS_PORT"].flatMap(Int.init)
        config.hookPort = environment["AKIBARU_HOOK_PORT"].flatMap(Int.init)
        config.testToken = environment["AKIBARU_TEST_TOKEN"].flatMap { $0.isEmpty ? nil : $0 }
        config.testPairingFile = environment["AKIBARU_TEST_PAIRING_FILE"].flatMap { $0.isEmpty ? nil : $0 }
        config.autopilot = environment["AKIBARU_AUTOPILOT"] == "1"
        if let rulesFile = environment["AKIBARU_RULES_FILE"] {
            config.rulesFilePath = rulesFile.isEmpty ? nil : rulesFile
        } else if config.testToken == nil {
            config.rulesFilePath = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".akibaru/remembered-rules.json").path
        }
        return config
    }
}
