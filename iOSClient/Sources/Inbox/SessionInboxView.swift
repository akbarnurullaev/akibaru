import SharedKit
import SwiftUI

struct SessionInboxView: View {
    @ObservedObject var connection: AkibaruConnection
    var onShowDebugLogs: () -> Void = {}

    enum ViewMode: String, CaseIterable, Identifiable {
        case list = "List"
        case spaces = "Spaces"
        case kanban = "Kanban"
        var id: String { rawValue }
    }

    @State private var viewMode: ViewMode = .list
    @State private var showingNewSession = false
    @State private var showingShieldSheet = false
    @State private var newSessionDirectory: String = ""
    @State private var showingUnpairConfirm = false
    @State private var collapsedSpaceIDs: Set<String> = []

    private var groupedSpaces: [AgentSpace] {
        AgentSpace.group(connection.sessions)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View Mode", selection: $viewMode) {
                    ForEach(ViewMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(AkibaruTheme.groupedBackground)
                .onChange(of: viewMode) { _, _ in
                    Haptics.selection()
                }

                switch viewMode {
                case .list:
                    listContent
                case .spaces:
                    spacesContent
                case .kanban:
                    KanbanBoardView(connection: connection)
                }
            }
            .navigationTitle("Agents")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    connectionStatusMenu
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShieldTogglePill(
                        safeguards: connection.safeguards,
                        incidentCount: connection.safeguardIncidents.count
                    ) {
                        showingShieldSheet = true
                    }
                    Button {
                        onShowDebugLogs()
                    } label: {
                        Image(systemName: "ladybug")
                    }
                    Button {
                        Haptics.impact(.light)
                        newSessionDirectory = ""
                        showingNewSession = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(!connection.state.isConnected)
                }
            }
            .sheet(isPresented: $showingNewSession) {
                NewSessionSheet(initialWorkingDirectory: newSessionDirectory) { name, preset, workingDirectory in
                    connection.createSession(
                        name: name,
                        preset: preset,
                        workingDirectory: workingDirectory
                    )
                }
            }
            .sheet(isPresented: $showingShieldSheet) {
                ShieldControlSheet(connection: connection)
            }
            .navigationDestination(item: $connection.activeSessionName) { sessionName in
                TerminalScreen(
                    connection: connection,
                    initialSessionName: sessionName,
                    onShowDebugLogs: onShowDebugLogs
                )
            }
            .confirmationDialog(
                "Disconnect and unpair from this Mac?",
                isPresented: $showingUnpairConfirm,
                titleVisibility: .visible
            ) {
                Button("Unpair Mac", role: .destructive) {
                    Haptics.notification(.warning)
                    connection.unpair()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    // MARK: - List Mode

    private var listContent: some View {
        List {
            errorBannerSection

            if !connection.attentionSessions.isEmpty {
                Section {
                    ForEach(connection.attentionSessions) { session in
                        Button {
                            Haptics.impact(.light)
                            connection.activeSessionName = session.name
                        } label: {
                            AttentionSessionRow(session: session)
                        }
                        .tint(.primary)
                    }
                } header: {
                    Label("Needs Attention (\(connection.attentionSessions.count))", systemImage: "bell.badge")
                        .foregroundStyle(.orange)
                }
            }

            widgetsSection

            Section("Active Sessions") {
                if connection.sortedSessions.isEmpty {
                    emptySessionsRow
                } else {
                    ForEach(connection.sortedSessions) { session in
                        sessionRowButton(session)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            connection.refreshSessions()
            connection.refreshAddons()
        }
    }

    // MARK: - Spaces Mode

    private var spacesContent: some View {
        List {
            errorBannerSection
            widgetsSection

            if groupedSpaces.isEmpty {
                Section("Spaces") {
                    emptySessionsRow
                }
            } else {
                ForEach(groupedSpaces) { space in
                    let isExpanded = Binding<Bool>(
                        get: { !collapsedSpaceIDs.contains(space.id) },
                        set: { expanded in
                            if expanded {
                                collapsedSpaceIDs.remove(space.id)
                            } else {
                                collapsedSpaceIDs.insert(space.id)
                            }
                        }
                    )

                    Section {
                        DisclosureGroup(isExpanded: isExpanded) {
                            ForEach(space.sessions) { session in
                                sessionRowButton(session)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: space.rootPath.isEmpty ? "tray" : "folder.fill")
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(space.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if !space.rootPath.isEmpty {
                                        Text(space.rootPath)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.head)
                                    }
                                }
                                Spacer()
                                if space.hasAttention {
                                    Text("\(space.needsAttentionCount)")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.14), in: Capsule())
                                }
                                Button {
                                    Haptics.impact(.light)
                                    newSessionDirectory = space.rootPath
                                    showingNewSession = true
                                } label: {
                                    Image(systemName: "plus.circle")
                                        .foregroundStyle(.tint)
                                }
                                .buttonStyle(.plain)
                                .disabled(!connection.state.isConnected)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            connection.refreshSessions()
            connection.refreshAddons()
        }
    }

    // MARK: - Shared Sections

    @ViewBuilder
    private var errorBannerSection: some View {
        if let error = connection.lastErrorMessage {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.footnote)
                    Spacer()
                    Button {
                        connection.lastErrorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var widgetsSection: some View {
        if !connection.safeguardIncidents.isEmpty || !connection.addons.isEmpty {
            Section("Widgets") {
                ForEach(connection.safeguardIncidents) { incident in
                    ShieldIncidentCard(incident: incident)
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }

                ForEach(connection.addons) { addon in
                    LoomAddonCard(
                        addon: addon,
                        clickjackingGuardEnabled: connection.safeguards.loomClickjackingGuard,
                        onAction: { actionId, action, toggleValue in
                            connection.triggerAddonAction(
                                addonId: addon.id,
                                actionId: actionId,
                                action: action,
                                toggleValue: toggleValue
                            )
                        },
                        onUndo: {
                            connection.undoAddon(addonId: addon.id)
                        },
                        onRemove: {
                            connection.removeAddon(addonId: addon.id)
                        }
                    )
                }
            }
        }
    }

    private func sessionRowButton(_ session: TmuxSession) -> some View {
        Button {
            Haptics.impact(.light)
            connection.activeSessionName = session.name
        } label: {
            SessionListRow(session: session)
        }
        .tint(.primary)
        .accessibilityIdentifier("session-row-\(session.name)")
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Haptics.notification(.warning)
                connection.killSession(named: session.name)
            } label: {
                Label("Kill", systemImage: "trash")
            }
        }
    }

    private var emptySessionsRow: some View {
        ContentUnavailableView {
            Label("No Active Sessions", systemImage: "terminal")
        } description: {
            Text("Start Codex, Antigravity (agy), or a zsh shell on your Mac.")
        } actions: {
            Button("New Session") {
                Haptics.impact(.light)
                newSessionDirectory = ""
                showingNewSession = true
            }
            .buttonStyle(.borderedProminent)
            .disabled(!connection.state.isConnected)
        }
        .listRowBackground(Color.clear)
    }

    private var connectionStatusMenu: some View {
        Menu {
            if let pairing = connection.pairing {
                Section("Paired Host") {
                    Label(pairing.hostName, systemImage: "desktopcomputer")
                    Label("\(pairing.host):\(pairing.port)", systemImage: "network")
                }
            }
            Button {
                connection.connect()
            } label: {
                Label("Reconnect", systemImage: "arrow.clockwise")
            }
            Button {
                connection.refreshSessions()
                connection.refreshAddons()
            } label: {
                Label("Refresh", systemImage: "arrow.triangle.2.circlepath")
            }
            Divider()
            Button(role: .destructive) {
                showingUnpairConfirm = true
            } label: {
                Label("Unpair Mac", systemImage: "link.badge.plus")
            }
        } label: {
            HStack(spacing: 6) {
                StatusDot(color: statusDotColor, size: 8)
                Text(connection.state.statusLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
    }

    private var statusDotColor: Color {
        switch connection.state {
        case .connected:
            return .green
        case .connecting, .authenticating, .disconnected:
            return .orange
        case .authFailed, .unpaired:
            return .red
        }
    }
}

private struct AttentionSessionRow: View {
    let session: TmuxSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(session.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                StatusBadge(status: session.status)
            }

            if let snippet = session.lastPromptSnippet, !snippet.isEmpty {
                Text(snippet)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                Text(session.preset.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(session.updatedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct SessionListRow: View {
    let session: TmuxSession

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: presetIcon)
                .font(.body.weight(.medium))
                .foregroundStyle(.tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(session.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(session.preset.command)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                if !session.workingDirectory.isEmpty {
                    Text(session.workingDirectory)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            Spacer()

            StatusBadge(status: session.status)
        }
        .padding(.vertical, 2)
    }

    private var presetIcon: String {
        switch session.preset {
        case .codex: return "sparkles"
        case .antigravity: return "bolt.horizontal"
        case .shell: return "terminal"
        }
    }
}
