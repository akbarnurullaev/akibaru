import Foundation

/// Akibaru Guard: shared models for the agent gate (host policy engine ⇄ phone approvals).

/// How dangerous an action that needs the user's approval is.
/// `high` actions require an extra confirmation (and Face ID when available) on the phone.
public enum GateRisk: String, Codable, Equatable, Hashable, Sendable {
    case medium
    case high
}

/// One pending "may I?" request from an agent, waiting for the user's decision on the phone.
/// `hash` binds the decision to this exact tool call: an approval only ever unlocks this command, once.
public struct ApprovalRequestInfo: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let sessionName: String
    public let tool: String
    /// Exact command / target shown to the user, with secrets redacted.
    public let displayCommand: String
    public let risk: GateRisk
    public let reasons: [String]
    public let hash: String
    public let createdAt: Date
    public let expiresAt: Date

    public init(
        id: String,
        sessionName: String,
        tool: String,
        displayCommand: String,
        risk: GateRisk,
        reasons: [String],
        hash: String,
        createdAt: Date,
        expiresAt: Date
    ) {
        self.id = id
        self.sessionName = sessionName
        self.tool = tool
        self.displayCommand = displayCommand
        self.risk = risk
        self.reasons = reasons
        self.hash = hash
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }
}

/// What happened to an agent action at the gate.
public enum GateEventKind: String, Codable, Equatable, Hashable, Sendable {
    case blocked
    case approved
    case denied
    case expired
    case paused
    case resumed
    /// Allowed without asking because the user said "Always allow" for this kind of action earlier.
    case allowedByRule
}

/// A record of a gate decision, shown in the phone's Guard history.
public struct GateEventInfo: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let sessionName: String
    public let kind: GateEventKind
    /// Command / target, with secrets redacted.
    public let displayCommand: String
    public let reason: String
    public let at: Date

    public init(
        id: String,
        sessionName: String,
        kind: GateEventKind,
        displayCommand: String,
        reason: String,
        at: Date
    ) {
        self.id = id
        self.sessionName = sessionName
        self.kind = kind
        self.displayCommand = displayCommand
        self.reason = reason
        self.at = at
    }
}

/// An agent session frozen by the breaker after repeated blocked attempts.
public struct PausedSessionInfo: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let sessionName: String
    public let reason: String
    public let blockedCount: Int
    public let pausedAt: Date

    public var id: String { sessionName }

    public init(sessionName: String, reason: String, blockedCount: Int, pausedAt: Date) {
        self.sessionName = sessionName
        self.reason = reason
        self.blockedCount = blockedCount
        self.pausedAt = pausedAt
    }
}

/// What a remembered "Always allow" covers. Always narrow, never a blanket trust.
public enum RememberedRuleKind: String, Codable, Equatable, Hashable, Sendable {
    /// Exactly this command, in this project.
    case exactCommand
    /// `git push <remote> <branch>` for any branch except main/master, never with force, in this project.
    case gitPushBranches
    /// Contacting this host to read (no uploads), in this project.
    case readOnlyHost
}

/// A narrow rule the user created with "Always allow" on a normal-risk approval card.
/// It only ever skips a question; it can never unlock a high-risk action or anything the guard blocks.
public struct RememberedRule: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let kind: RememberedRuleKind
    /// The command, remote or host the rule is about.
    public let value: String
    /// Only requests from this project folder match.
    public let projectPath: String
    /// Human text shown on the phone, e.g. "git push to any branch except main".
    public let summary: String
    public let createdAt: Date
    public let expiresAt: Date
    public var uses: Int

    public init(
        id: String,
        kind: RememberedRuleKind,
        value: String,
        projectPath: String,
        summary: String,
        createdAt: Date,
        expiresAt: Date,
        uses: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.value = value
        self.projectPath = projectPath
        self.summary = summary
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.uses = uses
    }
}

/// "While you were away": what the guard did since the phone was last connected.
public struct GuardStats: Codable, Equatable, Sendable {
    public var since: Date
    /// Normal work that went through without bothering anyone.
    public var onTheirOwn: Int
    /// Allowed without asking thanks to an "Always allow" rule.
    public var byYourRules: Int
    public var askedYou: Int
    public var approved: Int
    /// Denied on the phone or expired without an answer.
    public var denied: Int
    public var blocked: Int
    public var paused: Int

    public init(
        since: Date,
        onTheirOwn: Int = 0,
        byYourRules: Int = 0,
        askedYou: Int = 0,
        approved: Int = 0,
        denied: Int = 0,
        blocked: Int = 0,
        paused: Int = 0
    ) {
        self.since = since
        self.onTheirOwn = onTheirOwn
        self.byYourRules = byYourRules
        self.askedYou = askedYou
        self.approved = approved
        self.denied = denied
        self.blocked = blocked
        self.paused = paused
    }
}

/// Everything the phone needs to render the Guard tab after (re)connecting.
public struct GuardSnapshot: Codable, Equatable, Sendable {
    public let approvals: [ApprovalRequestInfo]
    public let paused: [PausedSessionInfo]
    public let recentEvents: [GateEventInfo]
    public let rules: [RememberedRule]?
    public let stats: GuardStats?
    /// Safeguards switched OFF on the Mac (e.g. ["n1","n6"]). Non-empty = the phone shows a red UNPROTECTED banner.
    public let safeguardsOff: [String]?

    public init(
        approvals: [ApprovalRequestInfo],
        paused: [PausedSessionInfo],
        recentEvents: [GateEventInfo],
        rules: [RememberedRule]? = nil,
        stats: GuardStats? = nil,
        safeguardsOff: [String]? = nil
    ) {
        self.approvals = approvals
        self.paused = paused
        self.recentEvents = recentEvents
        self.rules = rules
        self.stats = stats
        self.safeguardsOff = safeguardsOff
    }
}
