import SharedKit
import SwiftUI

/// Horizontally scrollable 3-column Kanban board (**Needs You** / **Working** / **Done**)
/// using native iOS grouped surfaces and zero heavy shaders or continuous animations.
struct KanbanBoardView: View {
    @ObservedObject var connection: AkibaruConnection

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(KanbanColumn.allCases) { column in
                    let columnSessions = sessions(for: column)
                    KanbanColumnView(
                        column: column,
                        sessions: columnSessions,
                        onOpen: { session in
                            Haptics.impact(.light)
                            connection.activeSessionName = session.name
                        },
                        onKill: { session in
                            Haptics.notification(.warning)
                            connection.killSession(named: session.name)
                        }
                    )
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollTargetBehavior(.viewAligned)
        .background(AkibaruTheme.groupedBackground.ignoresSafeArea())
    }

    private func sessions(for column: KanbanColumn) -> [TmuxSession] {
        connection.sortedSessions.filter { KanbanColumn.column(for: $0.status) == column }
    }
}

private struct KanbanColumnView: View {
    let column: KanbanColumn
    let sessions: [TmuxSession]
    var onOpen: (TmuxSession) -> Void
    var onKill: (TmuxSession) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusDot(color: columnColor, size: 8)
                Text(column.displayName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(sessions.count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .contentTransition(.numericText())
                    .foregroundStyle(columnColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(columnColor.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 4)

            if sessions.isEmpty {
                VStack(spacing: 6) {
                    Text("No sessions")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(
                    AkibaruTheme.secondaryGroupedBackground.opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 10) {
                        ForEach(sessions) { session in
                            KanbanSessionCard(
                                session: session,
                                onOpen: { onOpen(session) },
                                onKill: { onKill(session) }
                            )
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .frame(width: 296)
    }

    private var columnColor: Color {
        switch column {
        case .needsYou: return .orange
        case .working: return .blue
        case .done: return .green
        }
    }
}

private struct KanbanSessionCard: View {
    let session: TmuxSession
    var onOpen: () -> Void
    var onKill: () -> Void

    private var projectFolderName: String {
        let trimmed = session.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "General" }
        let last = (trimmed as NSString).lastPathComponent
        return last.isEmpty ? trimmed : last
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    StatusDot(color: statusColor, size: 8)
                    Text(session.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Text(session.preset.command)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(projectFolderName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text(session.updatedAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                if let snippet = session.lastPromptSnippet, !snippet.isEmpty {
                    Text(snippet)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(
                            Color(uiColor: .tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AkibaruTheme.secondaryGroupedBackground,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onOpen()
            } label: {
                Label("Open Terminal", systemImage: "terminal")
            }
            Button(role: .destructive) {
                onKill()
            } label: {
                Label("Kill Session", systemImage: "trash")
            }
        }
    }

    private var statusColor: Color {
        switch session.status {
        case .running: return .blue
        case .waitingForInput: return .orange
        case .done: return .green
        case .error: return .red
        case .idle: return .secondary
        }
    }
}
