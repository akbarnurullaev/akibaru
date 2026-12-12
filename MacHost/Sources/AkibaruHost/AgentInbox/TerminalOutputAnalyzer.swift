import Foundation

/// Signals detected from raw PTY output streams before mapping into SharedKit's `AgentStatus`.
public enum TerminalSignal: Sendable, Equatable {
    case oscNotification(title: String, body: String)
    case bell(snippet: String)
    case approvalPrompt(snippet: String)
    case errorDetected(snippet: String)
}

/// Stateless parser for terminal escape sequences (BEL, OSC 9/777), ANSI stripping,
/// and Codex / Antigravity / Claude Code approval or error prompt detection.
public enum TerminalOutputAnalyzer {
    /// Extracts OSC 9 (`\e]9;message\a` or ST) and OSC 777 (`\e]777;notify;title;body\a` or ST) notifications.
    public static func extractOSCNotifications(from text: String) -> [(title: String, body: String)] {
        var results: [(String, String)] = []
        // Match ESC ] (9|777) ; ... terminated by BEL (\u{07}) or ST (\e\\)
        let pattern = #"\x1B\](9|777);([^\x07\x1B]*)(?:\x07|\x1B\\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return results
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }
            let code = nsText.substring(with: match.range(at: 1))
            let payload = nsText.substring(with: match.range(at: 2))

            if code == "9" {
                let cleaned = payload.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    results.append(("Terminal Notification", cleaned))
                }
            } else if code == "777" {
                // Format: notify;Title;Body
                let parts = payload.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
                if parts.count >= 3, parts[0].lowercased() == "notify" {
                    let title = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let body = String(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                    results.append((title.isEmpty ? "Terminal Notification" : title, body))
                } else if parts.count == 2 {
                    results.append((String(parts[0]), String(parts[1])))
                }
            }
        }
        return results
    }

    /// Strips ANSI CSI, OSC, and simple ESC sequences from terminal output.
    public static func stripANSI(_ text: String) -> String {
        var result = text
        // Remove OSC sequences
        result = result.replacingOccurrences(
            of: #"\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)"#,
            with: "",
            options: .regularExpression
        )
        // Remove CSI sequences
        result = result.replacingOccurrences(
            of: #"\x1B\[[0-9;?]*[ -/]*[@-~]"#,
            with: "",
            options: .regularExpression
        )
        // Remove other 2-byte ESC sequences
        result = result.replacingOccurrences(
            of: #"\x1B[@-Z\\-_]"#,
            with: "",
            options: .regularExpression
        )
        // Remove BEL and carriage return noise
        result = result.replacingOccurrences(of: "\u{07}", with: "")
        result = result.replacingOccurrences(of: "\r", with: "")
        return result
    }

    /// Detects standalone terminal bell (`\u{07}`) that is NOT part of an OSC terminator.
    public static func containsStandaloneBell(_ text: String) -> Bool {
        // Strip OSC sequences first so BEL terminators inside OSC 9/777 don't double-trigger bell.
        let withoutOSC = text.replacingOccurrences(
            of: #"\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)"#,
            with: "",
            options: .regularExpression
        )
        return withoutOSC.contains("\u{07}")
    }

    /// Patterns commonly printed by Codex, Antigravity (agy), Claude Code, and CLI tools when waiting for user approval.
    private static let approvalPatterns: [String] = [
        #"\[[yY]/[nN]\]"#,
        #"\[[nN]/[yY]\]"#,
        #"\([yY]/[nN]\)"#,
        #"(?i)\bdo you want to\b"#,
        #"(?i)\bwould you like to\b"#,
        #"(?i)\ballow\b.*\?"#,
        #"(?i)\bapprove\b"#,
        #"(?i)\bproceed\?"#,
        #"(?i)\bcontinue\?"#,
        #"(?i)\bconfirm\b.*\?"#,
        #"(?i)\bpress enter to continue\b"#,
        #"(?i)\bwaiting for (your )?(input|approval|confirmation)\b"#,
        #"(?i)\byes,\s*allow\b"#
    ]

    /// Inspects a chunk of raw PTY output and returns the highest-priority signal detected, if any.
    public static func analyze(chunk: Data) -> TerminalSignal? {
        guard let rawText = String(data: chunk, encoding: .utf8), !rawText.isEmpty else {
            return nil
        }

        // 1. Explicit OSC 9 / 777 notification
        if let firstOSC = extractOSCNotifications(from: rawText).first {
            return .oscNotification(title: firstOSC.title, body: firstOSC.body)
        }

        let cleaned = stripANSI(rawText)
        let lastNonEmptyLine = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last(where: { !$0.isEmpty }) ?? ""

        // 2. Approval / interactive prompt patterns
        for pattern in approvalPatterns {
            if cleaned.range(of: pattern, options: .regularExpression) != nil {
                let snippet = lastNonEmptyLine.isEmpty ? "Waiting for your approval" : String(lastNonEmptyLine.prefix(160))
                return .approvalPrompt(snippet: snippet)
            }
        }

        // 3. Standalone BEL character
        if containsStandaloneBell(rawText) {
            let snippet = lastNonEmptyLine.isEmpty ? "Terminal bell triggered" : String(lastNonEmptyLine.prefix(160))
            return .bell(snippet: snippet)
        }

        return nil
    }
}
