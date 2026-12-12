import Foundation

/// N3: replaces keys, tokens and passwords with `••••` before any text leaves the Mac for the phone
/// (approval cards, blocked history, inbox snippets, push notifications, clipboard, terminal reader).
public struct SecretRedactor: Sendable {
    public static let mask = "••••"

    public let enabled: Bool

    public init(enabled: Bool = true) {
        self.enabled = enabled
    }

    private struct Rule: @unchecked Sendable {
        let regex: NSRegularExpression
        let template: String
    }

    private static func rule(_ pattern: String, _ template: String, options: NSRegularExpression.Options = []) -> Rule {
        // Patterns are static and tested; a bad one should crash loudly in tests.
        Rule(regex: try! NSRegularExpression(pattern: pattern, options: options), template: template)
    }

    private static let rules: [Rule] = [
        // PEM private keys (multi-line).
        rule(#"-----BEGIN ([A-Z ]*)PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#,
             "-----BEGIN $1PRIVATE KEY----- \(mask) -----END $1PRIVATE KEY-----"),
        // Stripe-style keys: sk_live_..., rk_test_..., pk_live_...
        rule(#"\b(sk|rk|pk)_(live|test)_[A-Za-z0-9]{8,}"#, "$1_$2_\(mask)"),
        // Hugging Face tokens.
        rule(#"\bhf_[A-Za-z0-9]{16,}"#, "hf_\(mask)"),
        // Anthropic / OpenAI style keys.
        rule(#"\bsk-ant-[A-Za-z0-9_\-]{10,}"#, "sk-ant-\(mask)"),
        rule(#"\bsk-(proj-)?[A-Za-z0-9_\-]{20,}"#, "sk-$1\(mask)"),
        // AWS access key ids.
        rule(#"\b(AKIA|ASIA)[0-9A-Z]{16}\b"#, "$1\(mask)"),
        // GitHub tokens.
        rule(#"\b(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}"#, "$1_\(mask)"),
        rule(#"\bgithub_pat_[A-Za-z0-9_]{20,}"#, "github_pat_\(mask)"),
        // Slack tokens.
        rule(#"\bxox([abprs])-[A-Za-z0-9\-]{10,}"#, "xox$1-\(mask)"),
        // KEY=value / KEY: value assignments for anything that looks like a secret name.
        rule(#"(?i)\b([A-Z0-9_]*(?:PASSWORD|PASSWD|SECRET|TOKEN|API_?KEY|PRIVATE_KEY)[A-Z0-9_]*)(\s*[=:]\s*)(["']?)(?!••••)[^\s"']{4,}"#,
             "$1$2$3\(mask)")
    ]

    /// Returns `text` with secrets masked (or unchanged when N3 is switched off).
    public func redact(_ text: String) -> String {
        guard enabled else { return text }
        return Self.redactAlways(text)
    }

    public func redact(_ text: String?) -> String? {
        text.map { redact($0) }
    }

    /// Masks secrets regardless of the N3 switch (used for host-side logs).
    public static func redactAlways(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = text
        for rule in rules {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = rule.regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: rule.template)
        }
        return result
    }

    /// True when the text contains something that looks like a literal key or token.
    public static func containsSecretLiteral(_ text: String) -> Bool {
        // Skip the generic KEY=value rule: it would flag ordinary assignments like `TOKEN_COUNT=3`.
        for rule in rules.dropLast() {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if rule.regex.firstMatch(in: text, options: [], range: range) != nil {
                return true
            }
        }
        return false
    }
}
