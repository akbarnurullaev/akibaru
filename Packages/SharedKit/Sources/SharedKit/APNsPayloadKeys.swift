import Foundation

/// Shared APNs `userInfo` dictionary keys used by both `MacHost` (sender)
/// and `iOSClient` (deep-link receiver) so push payloads always stay in sync.
public enum APNsPayloadKeys {
    /// The target tmux session name to open when the user taps the notification.
    public static let sessionName = "akibaruSessionName"
    /// The `AgentStatus.rawValue` describing why the notification was sent.
    public static let eventType = "akibaruEventType"
    /// The `InboxEvent.id` identifier for deduplication or tracking.
    public static let eventId = "akibaruEventId"
    /// The display name of the Mac host that emitted the notification.
    public static let hostName = "akibaruHostName"
    /// Optional short prompt or output snippet.
    public static let snippet = "akibaruSnippet"

    /// Extracts the target session name from an APNs `userInfo` dictionary.
    public static func extractSessionName(from userInfo: [AnyHashable: Any]) -> String? {
        guard let value = userInfo[sessionName] as? String, !value.isEmpty else {
            return nil
        }
        return value
    }

    /// Extracts the `AgentStatus` from an APNs `userInfo` dictionary.
    public static func extractEventType(from userInfo: [AnyHashable: Any]) -> AgentStatus? {
        guard let raw = userInfo[eventType] as? String else {
            return nil
        }
        return AgentStatus(rawValue: raw)
    }
}

/// Shared APNs notification category identifiers registered on iOS and emitted by `MacHost`.
public enum APNsNotificationCategory {
    /// Interactive lock-screen category for `waitingForInput` agent prompts (Approve / Deny / Reply).
    public static let agentPrompt = "AKIBARU_AGENT_PROMPT"
}

/// Shared APNs notification action identifiers for `APNsNotificationCategory.agentPrompt`.
public enum APNsActionIdentifier {
    public static let approve = "AKIBARU_APPROVE"
    public static let deny = "AKIBARU_DENY"
    public static let reply = "AKIBARU_REPLY"
}
