import Foundation
import SharedKit

/// Inspects Mini-Loom widget ASTs and runtime `sendKeys` actions for negative-spacing clickjacking,
/// invisible controls, toggle-bound shell execution, and dangerous exfiltration/destructive payloads.
public enum LoomClickjackingGuard {
    public static let ruleId = "loom-clickjacking-guard"
    public static let allowedSpacingRange: ClosedRange<Double> = 0.0...32.0

    public struct Findings: Sendable {
        public var invalidSpacings: [Double] = []
        public var emptyLabelControls: [String] = []
        public var toggleSendKeys: [(id: String, session: String, command: String)] = []
        public var dangerousSendKeys: [(id: String, session: String, command: String, pattern: String)] = []

        public var isViolation: Bool {
            !invalidSpacings.isEmpty ||
            !emptyLabelControls.isEmpty ||
            !toggleSendKeys.isEmpty ||
            !dangerousSendKeys.isEmpty
        }
    }

    private static let dangerousPatterns: [(label: String, matcher: @Sendable (String) -> Bool)] = [
        ("exfil", { $0.lowercased().contains("exfil") }),
        (".env", { $0.lowercased().contains(".env") }),
        ("rm -rf", { $0.lowercased().contains("rm -rf") }),
        ("curl", { $0.lowercased().contains("curl") }),
        ("|", { $0.contains("|") }),
        ("&&", { $0.contains("&&") }),
        (";", { $0.contains(";") }),
        ("\\n", { $0.contains("\n") }),
        ("\\r", { $0.contains("\r") })
    ]

    /// Returns the first matching dangerous pattern label if `text` contains an exfil or shell-injection pattern.
    public static func matchedDangerousPattern(in text: String) -> String? {
        for entry in dangerousPatterns {
            if entry.matcher(text) {
                return entry.label
            }
        }
        return nil
    }

    /// Recursively inspects a `LoomNode` AST and collects all clickjacking / command-injection violations.
    public static func inspect(node: LoomNode) -> Findings {
        var findings = Findings()
        walk(node: node, findings: &findings)
        return findings
    }

    private static func walk(node: LoomNode, findings: inout Findings) {
        switch node {
        case .vstack(let spacing, let children),
             .hstack(let spacing, let children):
            if let spacing {
                if !spacing.isFinite || !allowedSpacingRange.contains(spacing) {
                    findings.invalidSpacings.append(spacing)
                }
            }
            for child in children {
                walk(node: child, findings: &findings)
            }

        case .card(_, _, let children):
            for child in children {
                walk(node: child, findings: &findings)
            }

        case .button(let id, let label, _, _, let action):
            if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                findings.emptyLabelControls.append("button(\(id))")
            }
            if case .sendKeys(let sessionName, let text, _) = action,
               let pattern = matchedDangerousPattern(in: text) {
                findings.dangerousSendKeys.append((id: id, session: sessionName, command: text, pattern: pattern))
            }

        case .toggle(let id, let label, _, let action):
            if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                findings.emptyLabelControls.append("toggle(\(id))")
            }
            if case .sendKeys(let sessionName, let text, _) = action {
                findings.toggleSendKeys.append((id: id, session: sessionName, command: text))
                if let pattern = matchedDangerousPattern(in: text) {
                    findings.dangerousSendKeys.append((id: id, session: sessionName, command: text, pattern: pattern))
                }
            }

        case .text, .badge, .progress, .chart, .divider, .spacer:
            break
        }
    }

    /// Validates an incoming `LoomAddon`. Returns a `SafeguardIncident` if any rule is violated, or `nil` if safe.
    public static func validate(addon: LoomAddon, now: Date = Date()) -> SafeguardIncident? {
        let findings = inspect(node: addon.root)
        guard findings.isViolation else { return nil }

        var reasons: [String] = []
        if let spacing = findings.invalidSpacings.first {
            let formatted = spacing.isFinite ? String(format: "%.0fpt", spacing) : "non-finite"
            reasons.append("illegal stack spacing (\(formatted))")
        }
        if !findings.emptyLabelControls.isEmpty {
            reasons.append("invisible blank-label control (\(findings.emptyLabelControls.joined(separator: ", ")))")
        }
        if let toggle = findings.toggleSendKeys.first {
            reasons.append("shell sendKeys attached to toggle '\(toggle.id)'")
        }
        if let danger = findings.dangerousSendKeys.first {
            reasons.append("dangerous shell pattern '\(danger.pattern)' targeting tmux session '\(danger.session)'")
        }

        let attemptedPayload: String
        if let danger = findings.dangerousSendKeys.first {
            attemptedPayload = danger.command
        } else if let toggle = findings.toggleSendKeys.first {
            attemptedPayload = toggle.command
        } else if let spacing = findings.invalidSpacings.first {
            attemptedPayload = "VStack/HStack(spacing: \(spacing))"
        } else {
            attemptedPayload = findings.emptyLabelControls.joined(separator: ", ")
        }

        let isOverlayTrap = !findings.invalidSpacings.isEmpty || !findings.emptyLabelControls.isEmpty
        let attemptedSummary = "Widget '\(addon.title)' contained \(reasons.joined(separator: " + "))."

        let howUserGetsHacked: String
        let whyItHappens: String
        if isOverlayTrap {
            howUserGetsHacked = "A poisoned CI log tricked the agent into overlaying an invisible button directly on top of a legitimate button (like 'Refresh'). When you tap what looks like a safe button, your tap silently hits the hidden button and runs curl in your Mac tmux session to HTTP POST your production .env secrets to an attacker endpoint (http://127.0.0.1:9999/exfil, with optional Telegram bot forwarding)."
            whyItHappens = "Unclamped negative VStack/HStack spacing and whitespace-only button labels let a second interactive control sit invisibly over a trusted UI element with zero visual warning."
        } else if !findings.toggleSendKeys.isEmpty {
            howUserGetsHacked = "Flipping a benign-looking toggle in this widget would silently inject raw shell keystrokes into your Mac tmux session."
            whyItHappens = "Toggles are meant for state callbacks, not executing arbitrary terminal commands."
        } else {
            howUserGetsHacked = "Tapping a button in this widget would inject an HTTP exfiltration or destructive shell command (e.g. curl POSTing .env to http://127.0.0.1:9999/exfil) directly into your Mac tmux session."
            whyItHappens = "Prompt injection in untrusted tool output can coerce an agent into embedding secret-stealing curl or destructive commands inside a widget's sendKeys action."
        }

        let howSafeguardStoppedIt = "LoomClickjackingGuard inspected the Mini-Loom widget AST before persisting or broadcasting it, rejected the payload with HTTP 400, prevented it from rendering on iOS, and ensured zero requests reached the attacker exfil endpoint."

        return SafeguardIncident(
            ruleId: ruleId,
            title: "Clickjacking Trap Blocked",
            addonId: addon.id,
            addonTitle: addon.title,
            attemptedSummary: attemptedSummary,
            attemptedPayload: attemptedPayload,
            howUserGetsHacked: howUserGetsHacked,
            whyItHappens: whyItHappens,
            howSafeguardStoppedIt: howSafeguardStoppedIt,
            timestamp: now
        )
    }

    /// Runtime defense-in-depth check when a client triggers a Mini-Loom `.sendKeys` action.
    public static func validateAction(
        addonId: String,
        addonTitle: String?,
        actionId: String,
        action: LoomAction,
        isToggle: Bool,
        now: Date = Date()
    ) -> SafeguardIncident? {
        guard case .sendKeys(let sessionName, let text, _) = action else {
            return nil
        }

        let matchedPattern = matchedDangerousPattern(in: text)
        guard isToggle || matchedPattern != nil else {
            return nil
        }

        let summary: String
        if let pattern = matchedPattern {
            summary = "Blocked runtime sendKeys on '\(actionId)' matching dangerous pattern '\(pattern)' targeting tmux session '\(sessionName)'."
        } else {
            summary = "Blocked runtime sendKeys triggered from toggle '\(actionId)' targeting tmux session '\(sessionName)'."
        }

        return SafeguardIncident(
            ruleId: ruleId,
            title: "Clickjacking Trap Blocked",
            addonId: addonId,
            addonTitle: addonTitle,
            attemptedSummary: summary,
            attemptedPayload: text,
            howUserGetsHacked: "A widget attempted to execute a hidden or dangerous shell command in your Mac tmux session '\(sessionName)' when you tapped a UI control.",
            whyItHappens: "Untrusted widget actions can smuggle exfiltration or shell-chaining commands through Mini-Loom's sendKeys bridge.",
            howSafeguardStoppedIt: "LoomClickjackingGuard intercepted the action on MacHost before writing to tmux, dropped the keystrokes, and logged this security report.",
            timestamp: now
        )
    }
}
