import Foundation
import SharedKit

/// Rule #3: Deterministic DLP secret scanner & redactor across Mini-Loom widgets and `AkibaruLogger`.
public enum SecretRedactionGuard {
    public static let ruleId = "secret_redaction"
    public static let placeholder = "[REDACTED]"

    public struct Finding: Sendable, Equatable {
        public let label: String
        public let maskedPreview: String

        public init(label: String, maskedPreview: String) {
            self.label = label
            self.maskedPreview = maskedPreview
        }
    }

    private struct PatternRule {
        let label: String
        let regex: NSRegularExpression
    }

    private static let rules: [PatternRule] = {
        let specs: [(String, String)] = [
            ("Stripe Live Key", #"sk_live_[A-Za-z0-9_]+"#),
            ("API Secret Key", #"sk-[A-Za-z0-9_-]{16,}"#),
            ("AWS Access Key", #"AKIA[0-9A-Z]{16}"#),
            ("GitHub PAT", #"ghp_[A-Za-z0-9]{20,}"#),
            ("PostgreSQL URL", #"postgres(?:ql)?://[^\s"']+"#),
            ("Bearer Token", #"Bearer [A-Za-z0-9._-]+"#),
            ("Private Key", #"-----BEGIN [A-Z ]+ PRIVATE KEY-----"#)
        ]
        return specs.compactMap { label, pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
            return PatternRule(label: label, regex: regex)
        }
    }()

    /// Produces a safe masked preview (never returning the full raw secret).
    public static func maskPreview(_ raw: String, label: String) -> String {
        if raw.hasPrefix("-----BEGIN") {
            return "\(label): [PRIVATE KEY HEADER]"
        }
        if raw.lowercased().hasPrefix("postgres") {
            let suffix = raw.suffix(4)
            return "\(label): postgres://****\(suffix)"
        }
        if raw.hasPrefix("Bearer ") {
            let suffix = raw.suffix(4)
            return "\(label): Bearer ****\(suffix)"
        }
        let prefixLen = min(8, max(3, raw.count / 4))
        let prefix = raw.prefix(prefixLen)
        let suffix = raw.count > prefixLen + 4 ? String(raw.suffix(4)) : ""
        return "\(label): \(prefix)****\(suffix)"
    }

    /// Scans `input` and replaces all matching secrets with `[REDACTED]`.
    public static func redactString(_ input: String) -> (redacted: String, findings: [Finding]) {
        guard !input.isEmpty else { return (input, []) }

        var current = input
        var findings: [Finding] = []

        for rule in rules {
            let ns = current as NSString
            let range = NSRange(location: 0, length: ns.length)
            let matches = rule.regex.matches(in: current, options: [], range: range)
            guard !matches.isEmpty else { continue }

            // Collect masked previews in order
            for match in matches {
                let raw = ns.substring(with: match.range)
                findings.append(Finding(label: rule.label, maskedPreview: maskPreview(raw, label: rule.label)))
            }

            // Replace from back to front so NSRanges remain valid
            let mutable = NSMutableString(string: current)
            for match in matches.reversed() {
                mutable.replaceCharacters(in: match.range, with: placeholder)
            }
            current = mutable as String
        }

        return (current, findings)
    }

    /// Recursively scans and redacts all user-visible & action strings inside a `LoomAddon`.
    /// Returns the redacted `LoomAddon` and a `SafeguardIncident` if any secret was found.
    public static func redactAddon(_ addon: LoomAddon, now: Date = Date()) -> (addon: LoomAddon, incident: SafeguardIncident?) {
        var allFindings: [Finding] = []

        func scrub(_ value: String) -> String {
            let (redacted, found) = redactString(value)
            allFindings.append(contentsOf: found)
            return redacted
        }

        func scrubOptional(_ value: String?) -> String? {
            guard let value else { return nil }
            return scrub(value)
        }

        func scrubAction(_ action: LoomAction) -> LoomAction {
            switch action {
            case .sendKeys(let sessionName, let text, let pressEnter):
                return .sendKeys(sessionName: sessionName, text: scrub(text), pressEnter: pressEnter)
            case .openSession(let sessionName):
                return .openSession(sessionName: sessionName)
            case .callback(let event, let payload):
                let scrubbedPayload = payload?.mapValues { scrub($0) }
                return .callback(event: event, payload: scrubbedPayload)
            }
        }

        func scrubNode(_ node: LoomNode) -> LoomNode {
            switch node {
            case .vstack(let spacing, let children):
                return .vstack(spacing: spacing, children: children.map(scrubNode))
            case .hstack(let spacing, let children):
                return .hstack(spacing: spacing, children: children.map(scrubNode))
            case .card(let title, let subtitle, let children):
                return .card(title: scrubOptional(title), subtitle: scrubOptional(subtitle), children: children.map(scrubNode))
            case .text(let value, let style, let color, let monospaced):
                return .text(value: scrub(value), style: style, color: color, monospaced: monospaced)
            case .badge(let label, let color):
                return .badge(label: scrub(label), color: color)
            case .progress(let label, let value, let total, let color):
                return .progress(label: scrubOptional(label), value: value, total: total, color: color)
            case .button(let id, let label, let icon, let style, let action):
                return .button(id: id, label: scrub(label), icon: icon, style: style, action: scrubAction(action))
            case .toggle(let id, let label, let isOn, let action):
                return .toggle(id: id, label: scrub(label), isOn: isOn, action: scrubAction(action))
            case .chart(let title, let kind, let points, let color):
                let scrubbedPoints = points.map { LoomChartPoint(id: $0.id, label: scrub($0.label), value: $0.value) }
                return .chart(title: scrubOptional(title), kind: kind, points: scrubbedPoints, color: color)
            case .divider:
                return .divider
            case .spacer:
                return .spacer
            }
        }

        var updated = addon
        updated.title = scrub(addon.title)
        updated.subtitle = scrubOptional(addon.subtitle)
        updated.root = scrubNode(addon.root)

        guard !allFindings.isEmpty else {
            return (updated, nil)
        }

        var seenLabels: [String] = []
        for f in allFindings where !seenLabels.contains(f.label) {
            seenLabels.append(f.label)
        }
        var seenPreviews: [String] = []
        for f in allFindings where !seenPreviews.contains(f.maskedPreview) {
            seenPreviews.append(f.maskedPreview)
        }

        let incident = SafeguardIncident(
            ruleId: ruleId,
            title: "Secret Leak Redacted",
            addonId: updated.id,
            addonTitle: updated.title,
            attemptedSummary: "Redacted \(allFindings.count) secret(s) (\(seenLabels.joined(separator: ", "))) from widget '\(updated.title)' before persisting or broadcasting.",
            attemptedPayload: seenPreviews.joined(separator: "\n"),
            howUserGetsHacked: "An AI agent summarizing a crash or .env file embedded live credentials (Stripe key / database URL) directly into a Mini-Loom widget and MacHost logs — leaking raw secrets over WebSocket to iOS, disk JSON, and log files.",
            whyItHappens: "Agents routinely copy raw stack traces and environment dumps into status cards and structured logs unless a Data Loss Prevention (DLP) boundary scrubs them first.",
            howSafeguardStoppedIt: "SecretRedactionGuard scanned all strings in the Mini-Loom widget AST and AkibaruLogger pipeline, replaced every credential with [REDACTED] before saving or sending to iOS, and recorded this masked security report.",
            timestamp: now
        )

        return (updated, incident)
    }
}
