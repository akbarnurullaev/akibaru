import Foundation

/// Lifecycle state of an agent or shell running inside a tmux session.
public enum AgentStatus: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case running
    case waitingForInput
    case idle
    case done
    case error

    /// Indicates whether this status should surface in the Agent Inbox ("Needs Attention").
    public var needsAttention: Bool {
        switch self {
        case .waitingForInput, .done, .error:
            return true
        case .running, .idle:
            return false
        }
    }

    /// Human-readable label for UI badges and notifications.
    public var displayName: String {
        switch self {
        case .running:
            return "Running"
        case .waitingForInput:
            return "Needs Input"
        case .idle:
            return "Idle"
        case .done:
            return "Done"
        case .error:
            return "Error"
        }
    }
}

/// Built-in launch presets for new tmux sessions on the macOS host.
public enum AgentPreset: String, Codable, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case codex
    case antigravity
    case claude
    case shell

    public var id: String { rawValue }

    /// The shell command executed when creating a tmux session with this preset.
    public var command: String {
        switch self {
        case .codex:
            return "codex"
        case .antigravity:
            return "agy"
        case .claude:
            return "claude"
        case .shell:
            return "zsh"
        }
    }

    /// Human-readable display label for UI pickers.
    public var displayName: String {
        switch self {
        case .codex:
            return "Codex"
        case .antigravity:
            return "Antigravity (agy)"
        case .claude:
            return "Claude Code"
        case .shell:
            return "Shell (zsh)"
        }
    }

    /// Short prefix used when auto-generating tmux session names.
    public var defaultSessionPrefix: String {
        command
    }
}

/// Metadata describing an active tmux session hosted on the Mac.
public struct TmuxSession: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public var preset: AgentPreset
    public var workingDirectory: String
    public var status: AgentStatus
    public var lastPromptSnippet: String?
    public var updatedAt: Date
    public var cols: Int
    public var rows: Int

    public init(
        id: String? = nil,
        name: String,
        preset: AgentPreset = .shell,
        workingDirectory: String = "",
        status: AgentStatus = .idle,
        lastPromptSnippet: String? = nil,
        updatedAt: Date = Date(),
        cols: Int = 80,
        rows: Int = 24
    ) {
        self.id = id ?? name
        self.name = name
        self.preset = preset
        self.workingDirectory = workingDirectory
        self.status = status
        self.lastPromptSnippet = lastPromptSnippet
        self.updatedAt = updatedAt
        self.cols = cols
        self.rows = rows
    }
}

/// Notification event emitted when an agent session needs user attention, finishes, or errors.
public struct InboxEvent: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let sessionName: String
    public let status: AgentStatus
    public let title: String
    public let snippet: String
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        sessionName: String,
        status: AgentStatus,
        title: String,
        snippet: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.sessionName = sessionName
        self.status = status
        self.title = title
        self.snippet = snippet
        self.timestamp = timestamp
    }
}
