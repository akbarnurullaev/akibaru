import Foundation
import SharedKit

public enum TmuxError: Error, LocalizedError, Sendable {
    case tmuxNotFound
    case commandFailed(status: Int32, stderr: String)
    case invalidSessionName(String)

    public var errorDescription: String? {
        switch self {
        case .tmuxNotFound:
            return "tmux binary not found. Install via `brew install tmux`."
        case .commandFailed(let status, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "tmux exited with status \(status)" : "tmux error (\(status)): \(trimmed)"
        case .invalidSessionName(let name):
            return "Invalid tmux session name: '\(name)'"
        }
    }
}

/// Manages `tmux` sessions on macOS (`list-sessions`, `new-session`, `kill-session`, `attach-session`)
/// and infers `AgentPreset` metadata for Codex, Antigravity (`agy`), and Shell (`zsh`).
public final class TmuxManager: @unchecked Sendable {
    /// Printable ASCII delimiter that `tmux` never sanitizes to `_` even under POSIX C locale (GUI `.app` launches).
    public static let formatDelimiter = "|||"
    public static let listSessionsFormat = "#{session_name}|||#{pane_current_path}|||#{pane_current_command}|||#{session_activity}|||#{window_width}|||#{window_height}"

    private let explicitTmuxPath: String?

    public init(tmuxPath: String? = nil) {
        self.explicitTmuxPath = tmuxPath
    }

    /// Resolves the `tmux` executable path from explicit override, common Homebrew/system paths, or `PATH`.
    public func resolveTmuxPath() -> String? {
        if let explicitTmuxPath, FileManager.default.isExecutableFile(atPath: explicitTmuxPath) {
            return explicitTmuxPath
        }
        let candidates = [
            "/opt/homebrew/bin/tmux",
            "/usr/local/bin/tmux",
            "/usr/bin/tmux"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":") {
                let candidate = "\(dir)/tmux"
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    /// Lists all active tmux sessions. Returns an empty array if no tmux server is currently running.
    public func listSessions() throws -> [TmuxSession] {
        guard let tmux = resolveTmuxPath() else {
            throw TmuxError.tmuxNotFound
        }
        let result = try runProcess(
            executable: tmux,
            arguments: ["list-sessions", "-F", Self.listSessionsFormat]
        )
        if result.exitCode != 0 {
            let lower = result.stderr.lowercased()
            if lower.contains("no server running") || lower.contains("no sessions") || lower.contains("error connecting to") {
                return []
            }
            throw TmuxError.commandFailed(status: result.exitCode, stderr: result.stderr)
        }
        return Self.parseListSessionsOutput(result.stdout)
    }

    /// Creates a new detached tmux session (`tmux new-session -d -s <name> -c <dir> <cmd>`).
    @discardableResult
    public func createSession(
        name: String?,
        preset: AgentPreset,
        workingDirectory: String? = nil,
        environment: [String: String] = [:]
    ) throws -> TmuxSession {
        guard let tmux = resolveTmuxPath() else {
            throw TmuxError.tmuxNotFound
        }

        let resolvedName = Self.sanitizeSessionName(name) ?? Self.generateSessionName(for: preset)
        guard !resolvedName.isEmpty else {
            throw TmuxError.invalidSessionName(name ?? "")
        }

        let resolvedDir: String
        if let workingDirectory, !workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedDir = (workingDirectory as NSString).expandingTildeInPath
        } else {
            resolvedDir = NSHomeDirectory()
        }

        var args = ["new-session", "-d", "-s", resolvedName, "-c", resolvedDir]
        for (key, value) in environment.sorted(by: { $0.key < $1.key }) {
            args.append(contentsOf: ["-e", "\(key)=\(value)"])
        }
        // For shell preset, let tmux launch zsh (or user login shell); for codex/agy, launch the command inside login shell so PATH resolves.
        switch preset {
        case .shell:
            args.append(preset.command)
        case .codex, .antigravity:
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            args.append(contentsOf: [shell, "-lc", preset.command])
        }

        let result = try runProcess(executable: tmux, arguments: args)
        if result.exitCode != 0 {
            throw TmuxError.commandFailed(status: result.exitCode, stderr: result.stderr)
        }

        // Best-effort enable mouse mode so iPhone touch scroll works natively in tmux scrollback.
        _ = try? runProcess(executable: tmux, arguments: ["set-option", "-t", resolvedName, "mouse", "on"])

        return TmuxSession(
            name: resolvedName,
            preset: preset,
            workingDirectory: resolvedDir,
            status: .running,
            updatedAt: Date()
        )
    }

    /// Kills a tmux session by name (`tmux kill-session -t <name>`).
    public func killSession(name: String) throws {
        guard let tmux = resolveTmuxPath() else {
            throw TmuxError.tmuxNotFound
        }
        let result = try runProcess(executable: tmux, arguments: ["kill-session", "-t", name])
        if result.exitCode != 0 {
            let lower = result.stderr.lowercased()
            if lower.contains("can't find session") || lower.contains("no server running") {
                return
            }
            throw TmuxError.commandFailed(status: result.exitCode, stderr: result.stderr)
        }
    }

    /// Spawns a live `PTYSession` running `tmux attach-session -t <name>`.
    public func attachSession(name: String, cols: Int = 80, rows: Int = 24) throws -> PTYSession {
        guard let tmux = resolveTmuxPath() else {
            throw TmuxError.tmuxNotFound
        }
        let safeCols = UInt16(clamping: max(cols, 1))
        let safeRows = UInt16(clamping: max(rows, 1))
        return try PTYSession(
            sessionName: name,
            executable: tmux,
            arguments: ["attach-session", "-t", name],
            cols: safeCols,
            rows: safeRows
        )
    }

    /// Sends literal text (without pressing Enter) to a tmux session via `tmux send-keys -t <name> -l -- <text>`.
    public func sendLiteralText(_ text: String, toSession name: String) throws {
        guard !text.isEmpty else { return }
        guard let tmux = resolveTmuxPath() else {
            throw TmuxError.tmuxNotFound
        }
        let result = try runProcess(executable: tmux, arguments: ["send-keys", "-t", name, "-l", "--", text])
        if result.exitCode != 0 {
            throw TmuxError.commandFailed(status: result.exitCode, stderr: result.stderr)
        }
    }

    /// Sends raw PTY input (e.g., `"y\r"`, `"n\r"`, `"deploy now\r"`) to an unattached tmux session
    /// by splitting literal text and trailing CR/LF into `tmux send-keys -l` + `Enter`.
    public func sendRawPTYInput(_ data: Data, toSession name: String) throws {
        guard let tmux = resolveTmuxPath() else {
            throw TmuxError.tmuxNotFound
        }
        guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else {
            return
        }

        // Normalize CRLF -> LF and split lines while preserving trailing Enter presses.
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let parts = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, part) in parts.enumerated() {
            if !part.isEmpty {
                try sendLiteralText(String(part), toSession: name)
            }
            if index < parts.count - 1 {
                let enterResult = try runProcess(executable: tmux, arguments: ["send-keys", "-t", name, "Enter"])
                if enterResult.exitCode != 0 {
                    throw TmuxError.commandFailed(status: enterResult.exitCode, stderr: enterResult.stderr)
                }
            }
        }
    }

    /// Builds `tmux capture-pane` arguments with `lines` clamped to `100...10000` and `-J` to join wrapped lines.
    public static func capturePaneArguments(sessionName: String, lines: Int) -> [String] {
        let clamped = min(max(lines, 100), 10_000)
        return ["capture-pane", "-t", sessionName, "-p", "-J", "-S", "-\(clamped)"]
    }

    /// Captures scrollback and visible pane text from a tmux session (`tmux capture-pane -t <name> -p -J -S -<lines>`).
    public func capturePane(sessionName: String, lines: Int = 2000) async throws -> String {
        guard let tmux = resolveTmuxPath() else {
            throw TmuxError.tmuxNotFound
        }
        let args = Self.capturePaneArguments(sessionName: sessionName, lines: lines)
        let result = try await Task.detached(priority: .userInitiated) { [self] in
            try self.runProcess(executable: tmux, arguments: args)
        }.value
        if result.exitCode != 0 {
            throw TmuxError.commandFailed(status: result.exitCode, stderr: result.stderr)
        }
        return result.stdout
    }

    /// Best-effort enables `mouse on` for the given tmux session so SGR mouse wheel sequences from iPhone scroll history natively.
    public func enableMouseMode(sessionName: String) async {
        guard let tmux = resolveTmuxPath() else { return }
        _ = await Task.detached(priority: .utility) { [self] in
            try? self.runProcess(executable: tmux, arguments: ["set-option", "-t", sessionName, "mouse", "on"])
        }.value
    }

    // MARK: - Pure Parsing Helpers (Unit-Testable without live tmux)

    /// Parses the output of `tmux list-sessions -F "#{session_name}\t#{pane_current_path}\t#{pane_current_command}\t#{session_activity}\t#{window_width}\t#{window_height}"`.
    public static func parseListSessionsOutput(_ output: String) -> [TmuxSession] {
        var sessions: [TmuxSession] = []
        let lines = output.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let fields = rawLine.components(separatedBy: formatDelimiter)
            guard !fields.isEmpty else { continue }

            let name = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            let workingDir = fields.count > 1 ? fields[1] : ""
            let command = fields.count > 2 ? fields[2] : ""
            let activityTimestamp = fields.count > 3 ? TimeInterval(fields[3]) : nil
            let cols = (fields.count > 4 ? Int(fields[4]) : nil) ?? 80
            let rows = (fields.count > 5 ? Int(fields[5]) : nil) ?? 24

            let preset = inferPreset(sessionName: name, currentCommand: command)
            let updatedAt = activityTimestamp.map { Date(timeIntervalSince1970: $0) } ?? Date()

            sessions.append(TmuxSession(
                name: name,
                preset: preset,
                workingDirectory: workingDir,
                status: .running,
                updatedAt: updatedAt,
                cols: cols,
                rows: rows
            ))
        }

        return sessions
    }

    public static func inferPreset(sessionName: String, currentCommand: String) -> AgentPreset {
        let cmd = currentCommand.lowercased()
        let name = sessionName.lowercased()

        if cmd.contains("codex") || name.hasPrefix("codex") {
            return .codex
        }
        if cmd == "agy" || cmd.contains("antigravity") || name.hasPrefix("agy") || name.hasPrefix("antigravity") {
            return .antigravity
        }
        return .shell
    }

    public static func sanitizeSessionName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // tmux forbids ':' and '.' in session names
        let cleaned = trimmed
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "-")
            .replacingOccurrences(of: " ", with: "-")
        return cleaned.isEmpty ? nil : cleaned
    }

    public static func generateSessionName(for preset: AgentPreset) -> String {
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        return "\(preset.defaultSessionPrefix)-\(suffix)"
    }

    private struct ProcessResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private func runProcess(executable: String, arguments: [String]) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        if env["LC_CTYPE"] == nil {
            env["LC_CTYPE"] = "UTF-8"
        }
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        process.waitUntilExit()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        return ProcessResult(
            exitCode: process.terminationStatus,
            stdout: String(data: stdoutData, encoding: .utf8) ?? "",
            stderr: String(data: stderrData, encoding: .utf8) ?? ""
        )
    }
}
