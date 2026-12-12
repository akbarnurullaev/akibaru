import Foundation

/// Kanban board column mapping for Akibaru agent sessions.
public enum KanbanColumn: String, Codable, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case needsYou
    case working
    case done

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .needsYou:
            return "Needs You"
        case .working:
            return "Working"
        case .done:
            return "Done"
        }
    }

    /// Maps an `AgentStatus` to its corresponding Kanban column.
    public static func column(for status: AgentStatus) -> KanbanColumn {
        switch status {
        case .waitingForInput, .error:
            return .needsYou
        case .running:
            return .working
        case .done, .idle:
            return .done
        }
    }
}

/// A logical project Space grouping `tmux` sessions sharing the same working directory.
public struct AgentSpace: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let rootPath: String
    public var sessions: [TmuxSession]

    public init(
        id: String,
        name: String,
        rootPath: String,
        sessions: [TmuxSession]
    ) {
        self.id = id
        self.name = name
        self.rootPath = rootPath
        self.sessions = sessions
    }

    /// Number of sessions in this Space currently requiring user attention.
    public var needsAttentionCount: Int {
        sessions.filter { $0.status.needsAttention }.count
    }

    /// Whether any session in this Space requires user attention.
    public var hasAttention: Bool {
        needsAttentionCount > 0
    }

    /// Groups sessions by their normalized `workingDirectory`.
    /// Sessions without a working directory are grouped under `"General"` (`rootPath == ""`).
    /// Spaces with sessions needing attention are sorted first, then alphabetically by name.
    public static func group(_ sessions: [TmuxSession]) -> [AgentSpace] {
        var buckets: [String: [TmuxSession]] = [:]

        for session in sessions {
            let key = normalizePath(session.workingDirectory)
            buckets[key, default: []].append(session)
        }

        let spaces: [AgentSpace] = buckets.map { rootPath, groupedSessions in
            let name: String
            if rootPath.isEmpty {
                name = "General"
            } else if rootPath == "/" {
                name = "/"
            } else {
                let lastComponent = (rootPath as NSString).lastPathComponent
                name = lastComponent.isEmpty ? rootPath : lastComponent
            }

            let sortedSessions = groupedSessions.sorted { lhs, rhs in
                if lhs.status.needsAttention != rhs.status.needsAttention {
                    return lhs.status.needsAttention
                }
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }

            return AgentSpace(
                id: rootPath,
                name: name,
                rootPath: rootPath,
                sessions: sortedSessions
            )
        }

        return spaces.sorted { lhs, rhs in
            if lhs.hasAttention != rhs.hasAttention {
                return lhs.hasAttention
            }
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    private static func normalizePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed == "/" { return "/" }
        var normalized = trimmed
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }
}
