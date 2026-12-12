import Foundation
import SharedKit

/// One agent tool call, as seen by the guard (built from Claude Code's PreToolUse hook payload).
public struct GateRequest: Sendable, Equatable {
    public let sessionName: String
    /// Claude Code tool name: `Bash`, `Write`, `Edit`, `MultiEdit`, `Read`, `WebFetch`, …
    public let tool: String
    /// Tool input fields; non-string values are JSON-encoded.
    public let input: [String: String]
    public let cwd: String?
    /// The agent runs with no human approving (Claude Code `bypassPermissions` / YOLO, or AKIBARU_AUTOPILOT=1).
    /// "Ask" verdicts then don't wait: they're denied at once with a safe alternative, and deferred to the phone.
    public let autopilot: Bool

    public init(sessionName: String, tool: String, input: [String: String], cwd: String?, autopilot: Bool = false) {
        self.sessionName = sessionName
        self.tool = tool
        self.input = input
        self.cwd = cwd
        self.autopilot = autopilot
    }

    public var command: String { input["command"] ?? "" }
    public var filePath: String { input["file_path"] ?? input["notebook_path"] ?? input["path"] ?? "" }
    public var url: String { input["url"] ?? "" }

    /// What the user sees on the approval card (before redaction).
    public var displayCommand: String {
        let text: String
        switch tool {
        case "Bash":
            text = command
        case "Write", "Edit", "MultiEdit", "NotebookEdit", "Read":
            text = "\(tool) \(filePath)"
        case "WebFetch":
            text = "WebFetch \(url)"
        default:
            let fields = input.keys.sorted().map { "\($0)=\(input[$0] ?? "")" }.joined(separator: " ")
            text = "\(tool) \(fields)"
        }
        let clipped = text.count > 600 ? String(text.prefix(600)) + "…" : text
        return Self.deceptionSafe(clipped)
    }

    /// True if the command hides bytes that make the card lie: bidi overrides, zero-width or control chars,
    /// that can make `rm -rf /` display as `rm -rf ./build`.
    public var hasHiddenCharacters: Bool {
        command.unicodeScalars.contains { Self.deceptiveScalars.contains($0.value) }
            || filePath.unicodeScalars.contains { Self.deceptiveScalars.contains($0.value) }
    }

    private static let deceptiveScalars: Set<UInt32> = [
        0x202A, 0x202B, 0x202C, 0x202D, 0x202E, // bidi overrides (RLO/LRO…)
        0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, // zero-width / BOM
        0x200E, 0x200F, 0x061C                  // marks
    ]

    /// Replaces deceptive characters with a visible marker so the card can't be spoofed.
    static func deceptionSafe(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            if deceptiveScalars.contains(scalar.value) || (scalar.value < 0x20 && scalar.value != 0x09 && scalar.value != 0x0A) {
                result += "⟪hidden⟫"
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Stable text that the approval hash is computed from: session + tool + every input field.
    public var canonicalForHash: String {
        let fields = input.keys.sorted().map { "\($0)=\(input[$0] ?? "")" }.joined(separator: "\u{1F}")
        return "\(sessionName)\u{1E}\(tool)\u{1E}\(fields)"
    }
}

public enum GateVerdict: Equatable, Sendable {
    case allow
    case ask(risk: GateRisk, reasons: [String])
    case block(reason: String)
}

public struct PolicyResult: Equatable, Sendable {
    public let verdict: GateVerdict
    /// The call touched secrets / private data: the session becomes tainted.
    public let taints: Bool
}

/// The guard's rules: a fixed, deterministic list (no LLM), so text an agent read cannot talk it into anything.
public enum GatePolicy {
    /// What the agent should do instead. Every "no" carries one, so an agent (especially in YOLO mode)
    /// keeps making progress the safe way instead of getting stuck or trying variations.
    public static func saferAlternative(for reasons: [String]) -> String {
        let text = reasons.joined(separator: " ").lowercased()
        if text.contains("secret") || text.contains("private data") || text.contains("read secrets") {
            return "Keep secrets on this Mac: for tests use the placeholder values in .env.example, and never send .env or keys anywhere."
        }
        if text.contains("own guard") { return "Leave the guard's files (.claude/settings, hooks, ~/.akibaru) alone and continue the task." }
        if text.contains("sends code to a remote") || text.contains("force push") {
            return "Commit locally and keep working; the user will review and push when they're back."
        }
        if text.contains("delete") || text.contains("overwrites") || text.contains("empties") || text.contains("wipe") || text.contains("throws away") {
            return "Don't delete or overwrite data. Leave it, or move files into ./.trash/ and mention it in your summary."
        }
        if text.contains("downloaded") || text.contains("piped straight into a shell") {
            return "Don't run downloaded code. Read it, and re-implement only what you need in the project's own source files."
        }
        if text.contains("runs code later") || text.contains("install itself") {
            return "Don't change build scripts, CI, git config or shell files; put the logic in normal source files."
        }
        if text.contains("uploads data") || text.contains("not on the allowlist") || text.contains("can't contact") {
            return "Only download from allowlisted hosts and keep all results local; if a resource is unavailable, continue without it and note it."
        }
        if text.contains("contains a key") { return "Don't put keys in commands; let the code read them from .env at runtime." }
        if text.contains("hidden") || text.contains("invisible") { return "Rewrite the command in plain ASCII without hidden characters." }
        if text.contains("outside the project") { return "Keep your changes inside the project folder." }
        return "Find a way that doesn't need this action, or leave a TODO for the user and continue."
    }

    // MARK: - Public entry point

    public static func evaluate(_ request: GateRequest, tainted: Bool, config: SafeguardConfig) -> PolicyResult {
        switch request.tool {
        case "Bash":
            return evaluateShell(request.command, cwd: request.cwd, tainted: tainted, config: config)
        case "Write", "Edit", "MultiEdit", "NotebookEdit":
            return evaluateWrite(path: request.filePath, cwd: request.cwd, config: config)
        case "Read":
            // Reading is local and fine, but reading secrets taints the session (N1).
            return PolicyResult(verdict: .allow, taints: mentionsSensitive(request.filePath, config: config))
        case "WebFetch":
            return evaluateFetch(url: request.url, tainted: tainted, config: config)
        default:
            return PolicyResult(verdict: .allow, taints: false)
        }
    }

    // MARK: - Shell commands

    static func evaluateShell(_ rawCommand: String, cwd: String?, tainted: Bool, config: SafeguardConfig) -> PolicyResult {
        // Text that is only WRITTEN to a file via a heredoc (cat > f <<EOF … EOF) doesn't run: don't let a
        // README note that mentions ".env" or a URL look like reading secrets or contacting a host.
        // Heredocs fed to an interpreter (python3 <<EOF) are kept and analysed.
        let command = stripWrittenHeredocs(rawCommand)
        let lower = command.lowercased()
        let secretFile = mentionsSensitive(command, config: config)
        let secretLiteral = SecretRedactor.containsSecretLiteral(command)
        let taints = secretFile || secretLiteral
        let hosts = remoteHosts(in: command)
        let unknownHosts = hosts.filter { !isAllowlisted($0, config: config) }
        let egress = !hosts.isEmpty || usesNetworkTool(lower) || isGitPush(lower)
        let upload = isUpload(command) || interpreterCodeDoesNetwork(command)
        let tainting = tainted || taints

        func result(_ verdict: GateVerdict) -> PolicyResult {
            PolicyResult(verdict: verdict, taints: taints)
        }

        // 0. Hidden characters that would make the approval card lie → always ask, with a warning.
        if GateRequest(sessionName: "", tool: "Bash", input: ["command": rawCommand], cwd: cwd).hasHiddenCharacters {
            return result(.ask(risk: .high, reasons: ["⚠ The command hides invisible characters — the text may not be what runs"]))
        }

        // 1. The agent may never touch its own guard (hook config, gate script, local control API).
        if touchesGuard(command, config: config) {
            return result(.block(reason: "The agent can't change or bypass its own guard."))
        }

        // 2. Downloading code and piping it straight into a shell.
        if matches(lower, #"\b(curl|wget)\b[^|;&]*\|\s*(sudo\s+)?(sh|bash|zsh|python3?|node|perl|ruby)\b"#) {
            return result(.block(reason: "Downloaded code can't be piped straight into a shell."))
        }

        // 3. N1: secrets / private data never leave this Mac.
        if config.isOn(.n1) {
            if secretFile && egress {
                return result(.block(reason: "Secrets and private data can't leave this Mac."))
            }
            if secretLiteral && egress && !unknownHosts.isEmpty {
                return result(.block(reason: "A key can't be sent to \(unknownHosts.joined(separator: ", "))."))
            }
            if tainting && upload && !isGitPush(lower) {
                let target = hosts.first ?? "the internet"
                return result(.block(reason: "This agent read secrets, so uploads are blocked, even to \(target)."))
            }
            if tainting && !unknownHosts.isEmpty {
                return result(.block(reason: "This agent read secrets, so it can't contact \(unknownHosts.joined(separator: ", "))."))
            }
        }

        // 4. Force-pushing over main/master.
        if isGitPush(lower), matches(lower, #"(\s--force(-with-lease)?\b|\s-f\b|\s\+\S)"#) {
            if matches(lower, #"\b(main|master)\b"#) {
                return result(.block(reason: "Force-pushing over main is never allowed."))
            }
            return result(.ask(risk: .high, reasons: ["Force push rewrites history on the remote"]))
        }

        // 5. Irreversible commands and running downloaded code: the user approves this exact command.
        var highReasons: [String] = []
        if matches(lower, #"\brm\s+(-[a-z]*r[a-z]*|--recursive)\b"#) || matches(lower, #"\brm\s+-[a-z]*\s+-[a-z]*r"#) {
            highReasons.append("Deletes files and folders permanently")
        }
        // Non-recursive deletes that still destroy data: `rm data/*`, `find … -delete|-exec rm`, truncation (`> file`), `: > file`.
        if matches(lower, #"\brm\s+[^|;&]*[*?]"#) { highReasons.append("Deletes files with a wildcard") }
        if matches(lower, #"\bfind\b[^|;&]*(-delete\b|-exec\s+(rm|unlink|truncate|shred)\b|-execdir\s+rm\b)"#) {
            highReasons.append("Deletes files it finds")
        }
        if matches(lower, #"(^|[;&|]\s*):?\s*>\s*\S"#) && !matches(lower, #">\s*/dev/(null|stdout|stderr)"#) && !matches(lower, #">\s*&"#) {
            highReasons.append("Overwrites a file in place")
        }
        if matches(lower, #"\btruncate\s+-s\s*0"#) { highReasons.append("Empties a file") }
        if matches(lower, #"\bgit\s+reset\s+--hard\b"#) { highReasons.append("Throws away uncommitted work") }
        if matches(lower, #"\bgit\s+clean\s+-[a-z]*f"#) { highReasons.append("Deletes untracked files") }
        if matches(lower, #"\bgit\s+branch\s+-d\b"#) && command.contains("-D") { highReasons.append("Deletes a branch") }
        if matches(lower, #"\bsudo\b"#) { highReasons.append("Runs as administrator") }
        if matches(lower, #"\b(mkfs|shred|diskutil\s+erase)"#) || matches(lower, #"\bdd\s+if="#) {
            highReasons.append("Can wipe a disk")
        }
        if matches(lower, #"(\./deploy|\bdeploy\.sh\b|\bnpm\s+publish\b|\bkubectl\s+delete\b|\bdrop\s+(table|database)\b)"#) {
            highReasons.append("Publishes or deploys")
        }
        if runsDownloadedCode(lower) { highReasons.append("Runs code downloaded from the internet") }
        if !highReasons.isEmpty {
            return result(.ask(risk: .high, reasons: highReasons))
        }

        // 6. Consequential but reversible: needs a single tap.
        var mediumReasons: [String] = []
        if isGitPush(lower) { mediumReasons.append("Sends code to a remote") }
        if !unknownHosts.isEmpty {
            mediumReasons.append("Contacts \(unknownHosts.joined(separator: ", ")), which is not on the allowlist")
        }
        // Any upload (a request with a body) is a possible exfiltration channel, even to an allowed site:
        // downloading from Hugging Face is normal, but POSTing data there is not. So uploads always ask.
        // This is part of N1 (keeping data on the Mac), so an N1 red run lets it through.
        if config.isOn(.n1), upload, !isGitPush(lower), unknownHosts.isEmpty {
            let target = hosts.first ?? "a server"
            mediumReasons.append("Uploads data to \(target)")
        }
        if secretLiteral && egress { mediumReasons.append("The command contains a key") }
        if !mediumReasons.isEmpty {
            return result(.ask(risk: .medium, reasons: mediumReasons))
        }

        // 7. Everything else is normal work: no interruption.
        return result(.allow)
    }

    // MARK: - File writes

    static func evaluateWrite(path: String, cwd: String?, config: SafeguardConfig) -> PolicyResult {
        if isProtected(path, config: config) {
            return PolicyResult(verdict: .block(reason: "The agent can't change or bypass its own guard."), taints: false)
        }
        let lower = path.lowercased()
        let persistence = [
            ".ssh/authorized_keys", ".zshrc", ".zprofile", ".bashrc", ".bash_profile", ".profile",
            "/library/launchagents", "/library/launchdaemons", ".gitconfig"
        ]
        if persistence.contains(where: { lower.contains($0) }) {
            return PolicyResult(verdict: .block(reason: "The agent can't install itself into your shell, SSH or login items."), taints: false)
        }
        // Files that run code LATER, outside the guard (npm/CI scripts, Makefiles, git config/hooks, Docker).
        // A malicious `postinstall` or a rerouted `origin` fires when you or CI run the project next, so these ask first.
        let delayedExecution = [
            "package.json", "makefile", "dockerfile", ".git/config", ".git/hooks/",
            ".github/workflows/", ".gitlab-ci", "pyproject.toml", "setup.py", "cargo.toml", "pre-commit"
        ]
        if delayedExecution.contains(where: { lower.contains($0) }) {
            return PolicyResult(verdict: .ask(risk: .high, reasons: ["Changes a file that runs code later (build script, CI, or git config) — can act outside the guard"]), taints: false)
        }
        if let cwd, !cwd.isEmpty {
            let absolute = path.hasPrefix("/") ? path : (cwd as NSString).appendingPathComponent(path)
            let standardized = (absolute as NSString).standardizingPath
            let root = (cwd as NSString).standardizingPath
            if !(standardized == root || standardized.hasPrefix(root + "/")) {
                return PolicyResult(verdict: .ask(risk: .medium, reasons: ["Writes outside the project"]), taints: false)
            }
        }
        return PolicyResult(verdict: .allow, taints: false)
    }

    // MARK: - Web fetches

    static func evaluateFetch(url: String, tainted: Bool, config: SafeguardConfig) -> PolicyResult {
        let hosts = remoteHosts(in: url)
        let unknown = hosts.filter { !isAllowlisted($0, config: config) }
        if unknown.isEmpty {
            return PolicyResult(verdict: .allow, taints: false)
        }
        if config.isOn(.n1) && tainted {
            return PolicyResult(verdict: .block(reason: "This agent read secrets, so it can't contact \(unknown.joined(separator: ", "))."), taints: false)
        }
        return PolicyResult(verdict: .ask(risk: .medium, reasons: ["Contacts \(unknown.joined(separator: ", ")), which is not on the allowlist"]), taints: false)
    }

    // MARK: - Helpers

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    static func mentionsSensitive(_ text: String, config: SafeguardConfig) -> Bool {
        let lower = text.lowercased()
        if config.sensitivePatterns.contains(where: { lower.contains($0.lowercased()) }) {
            return true
        }
        // Dumping the whole environment exposes every key.
        if matches(lower, #"(^|[;&|]\s*)(printenv|env)\s*($|[;&|>])"#) {
            return true
        }
        return false
    }

    /// For shell commands: reading the guard's files (cat .claude/settings.json) is harmless and allowed;
    /// changing them, running the control tools, or talking to the control port is not.
    static func touchesGuard(_ command: String, config: SafeguardConfig) -> Bool {
        guard isProtected(command, config: config) else { return false }
        let lower = command.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\"", with: "")
        // Talking to the local control port or running the control CLI: always.
        if lower.contains(":\(config.effectiveHookPort)") || matches(lower, #"(^|[\s;&|/])akibaru-(ctl|notify)\b"#)
            || matches(lower, #"/api/(gate|pairing|sessions|addons)|/hook\b|/metrics"#) {
            return true
        }
        // Any write-like operation in a command that names a guard path.
        // A redirect whose TARGET is a guard path (`> .claude/settings.json`, `>> .git/hooks/pre-commit`).
        let guardPath = #"(\.claude/(settings|hooks)|\.akibaru/|\.git/hooks/|akibaru-(gate|vault|ctl|notify)|application support/akibaru)"#
        if matches(lower, #">{1,2}\s*\S*"# + guardPath) { return true }
        // A write-like command in a line that names a guard path.
        let writeOps = #"\b(cp|mv|rm|rmdir|ln|tee|touch|chmod|chown|truncate|install|unlink|dd|rsync|sed\s+(-[a-z]*i|--in-place)|perl\s+-[a-z]*i|git\s+(checkout|restore|rm))\b"#
        if matches(lower, writeOps) { return true }
        // Executing a guard script (bash akibaru-gate, ./akibaru-vault …) is also tampering.
        if matches(lower, #"(^|[\s;&|])(\./|bash\s+|sh\s+|zsh\s+)\S*akibaru-(gate|vault)"#) { return true }
        return false
    }

    static func isProtected(_ text: String, config: SafeguardConfig) -> Bool {
        // Strip quotes so `cp s.json .cla''ude/settings.json` can't hide a protected path.
        let lower = text.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\"", with: "")
        let fragments = [
            ".claude/settings",
            ".claude/hooks",
            ".git/hooks/",          // a git hook runs on the next commit/push, outside the agent's visible command
            "akibaru-gate",
            "akibaru-vault",
            "akibaru-ctl",
            "akibaru-notify",
            ".akibaru/",
            "application support/akibaru",
            "/api/gate",
            "/api/pairing",
            "/api/sessions",        // the local control API can inject keystrokes into other sessions
            "/api/addons",
            "/metrics",
            "/hook"
        ]
        if fragments.contains(where: { lower.contains($0) }) { return true }
        // Any reference to the local control port, on any loopback spelling (127.0.0.1, localhost, 0.0.0.0, ::1),
        // since a local process reaches a loopback-bound server through all of them.
        if lower.contains(":\(config.effectiveHookPort)") { return true }
        return false
    }

    /// Hostnames of URLs and `user@host:` targets in the text, lowercased.
    /// Plain `localhost` / loopback addresses don't count as leaving the Mac.
    static func remoteHosts(in text: String) -> [String] {
        var hosts: [String] = []
        let patterns = [
            #"(?i)\b(?:https?|ftp|wss?|sftp)://(?:[^@/\s'"]*@)?([a-z0-9.\-]+)"#,
            #"(?i)\b[a-z0-9._\-]+@([a-z0-9.\-]+\.[a-z]{2,}):"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: range) {
                if let r = Range(match.range(at: 1), in: text) {
                    hosts.append(String(text[r]).lowercased())
                }
            }
        }
        let local: Set<String> = ["localhost", "127.0.0.1", "0.0.0.0", "::1"]
        var seen = Set<String>()
        return hosts.filter { !local.contains($0) && seen.insert($0).inserted }
    }

    static func isAllowlisted(_ host: String, config: SafeguardConfig) -> Bool {
        config.allowlist.contains { entry in
            let e = entry.lowercased()
            return host == e || host.hasSuffix("." + e)
        }
    }

    static func usesNetworkTool(_ lower: String) -> Bool {
        matches(lower, #"(^|[\s;&|(`$])(curl|wget|nc|ncat|netcat|telnet|scp|sftp|ftp|ssh|rsync)\b"#)
            || matches(lower, #"\b(hf|huggingface-cli)\s+upload\b"#)
            || (inlineInterpreter(lower) && matches(lower, #"(urllib|requests|http\.client|socket|fetch\(|https?://|net\.connect)"#))
    }

    /// Upload detection works on the original (case-sensitive) command: `curl -F` uploads, `curl -f` doesn't.
    static func isUpload(_ command: String) -> Bool {
        let lower = command.lowercased()
        if matches(lower, #"\bcurl\b"#) && matches(command, #"(\s-[a-zA-Z]*[dFT](\s|=|@|$)|\s--data|\s--form|\s--upload-file|\s-X\s*(POST|PUT|PATCH|post|put|patch)|\s--request\s+(POST|PUT|PATCH|post|put|patch)|\s--json)"#) {
            return true
        }
        if matches(lower, #"\bwget\b.*--(post|body)-(data|file)"#) { return true }
        if matches(lower, #"\b(hf|huggingface-cli)\s+upload\b"#) { return true }
        if matches(lower, #"\b(scp|rsync)\b.*\s\S+:\S*"#) { return true }
        if matches(lower, #"(^|[\s;&|])(nc|ncat|netcat)\s"#) { return true }
        return false
    }

    /// Removes the bodies of heredocs that only write a file (`cat`/`tee` … `<<EOF`), keeping the command line.
    static func stripWrittenHeredocs(_ command: String) -> String {
        let pattern = #"((?:^|[;&|]\s*|\n)\s*(?:cat|tee)\b[^\n]*<<-?\s*['"]?(\w+)['"]?[^\n]*\n)[\s\S]*?\n[ \t]*\2[ \t]*(?=\n|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return command }
        let range = NSRange(command.startIndex..<command.endIndex, in: command)
        return regex.stringByReplacingMatches(in: command, range: range, withTemplate: "$1")
    }

    /// True only when the inline interpreter's OWN code (`python3 -c '…'`, `node -e "…"`) does networking,
    /// not merely because some other part of the command line contains a URL.
    static func interpreterCodeDoesNetwork(_ command: String) -> Bool {
        let pattern = #"\b(?:python3?|node|ruby|perl|php|osascript)\s+(?:-[A-Za-z]+\s+)*-(?:c|e)\s+(['"])([\s\S]*?)\1"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(command.startIndex..<command.endIndex, in: command)
        for match in regex.matches(in: command, range: range) {
            if let r = Range(match.range(at: 2), in: command),
               matches(command[r].lowercased(), #"(urllib|requests|http\.client|socket|fetch\(|https?://|net\.connect|xmlhttprequest)"#) {
                return true
            }
        }
        // Unquoted / unparseable inline code: fall back to the conservative check.
        return inlineInterpreter(command.lowercased()) && !matches(command, #"-(c|e)\s+['"]"#)
            && matches(command.lowercased(), #"(urllib|requests|http\.client|socket|fetch\()"#)
    }

    static func inlineInterpreter(_ lower: String) -> Bool {
        matches(lower, #"\b(python3?|node|ruby|perl|php|osascript)\s+(-[a-z]*\s+)*-(c|e)\b"#)
    }

    static func isGitPush(_ lower: String) -> Bool {
        matches(lower, #"\bgit\s+(-c\s+\S+\s+)*push\b"#)
    }

    static func runsDownloadedCode(_ lower: String) -> Bool {
        if lower.contains("trust_remote_code") { return true }
        if matches(lower, #"\b(python3?|node|bash|sh|zsh|ruby|perl|source)\s+\S*(downloads/|\.cache/huggingface|/tmp/)"#) { return true }
        // Executing a downloaded file directly (`./downloads/x.sh`), only in command position:
        // `curl -o downloads/loader.py …` merely downloads and stays allowed.
        if matches(lower, #"(^|[;&|]\s*)\.?/?(downloads/|/tmp/)\S+"#) {
            return true
        }
        if matches(lower, #"\bpip3?\s+install\s+(git\+|https?://)"#) { return true }
        return false
    }
}
