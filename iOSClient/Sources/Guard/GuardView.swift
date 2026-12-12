import LocalAuthentication
import SharedKit
import SwiftUI

/// Akibaru Guard tab: what your agents want to do, what was blocked, and which agents are paused.
struct GuardView: View {
    @ObservedObject var connection: AkibaruConnection
    @State private var highRiskToConfirm: ApprovalRequestInfo?

    private var blockedEvents: [GateEventInfo] {
        connection.gateEvents.filter { $0.kind == .blocked }
    }

    private var historyEvents: [GateEventInfo] {
        connection.gateEvents.filter { $0.kind != .blocked && $0.kind != .paused }
    }

    var body: some View {
        NavigationStack {
            List {
                statusSection

                if let stats = connection.awayStats {
                    Section {
                        AwaySummaryCard(stats: stats)
                    }
                }

                if !connection.pausedSessions.isEmpty {
                    Section {
                        ForEach(connection.pausedSessions.reversed()) { paused in
                            PausedCard(
                                info: paused,
                                onResume: { connection.resume(sessionName: paused.sessionName) },
                                onStop: { connection.killSession(named: paused.sessionName) }
                            )
                        }
                    } header: {
                        Label("Paused", systemImage: "snowflake")
                            .foregroundStyle(.blue)
                    }
                }

                Section {
                    if connection.pendingApprovals.isEmpty {
                        Text("Nothing waiting. Normal work goes through on its own.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(connection.pendingApprovals.reversed()) { request in
                            ApprovalCard(
                                request: request,
                                onApprove: { approveTapped(request) },
                                onDeny: { connection.deny(request) },
                                onAlwaysAllow: { connection.approveAndRemember(request) }
                            )
                        }
                    }
                } header: {
                    Label("Needs your OK", systemImage: "hand.raised.fill")
                        .foregroundStyle(.orange)
                }

                if !blockedEvents.isEmpty {
                    Section {
                        ForEach(blockedEvents) { event in
                            BlockedCard(event: event)
                        }
                    } header: {
                        Label("Blocked", systemImage: "xmark.shield.fill")
                            .foregroundStyle(.red)
                    }
                }

                if !connection.rememberedRules.isEmpty {
                    Section {
                        ForEach(connection.rememberedRules) { rule in
                            RuleRow(rule: rule, onForget: { connection.forgetRule(rule) })
                        }
                    } header: {
                        Label("Always allowed", systemImage: "checkmark.seal")
                            .foregroundStyle(.green)
                    } footer: {
                        Text("Narrow rules you created. They only skip normal-risk questions, never high-risk or blocked actions, and expire after 7 days.")
                    }
                }

                if !historyEvents.isEmpty {
                    Section("History") {
                        ForEach(historyEvents) { event in
                            HistoryRow(event: event)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Guard")
            .confirmationDialog(
                "Approve a high-risk action?",
                isPresented: Binding(
                    get: { highRiskToConfirm != nil },
                    set: { if !$0 { highRiskToConfirm = nil } }
                ),
                titleVisibility: .visible,
                presenting: highRiskToConfirm
            ) { request in
                Button("Yes, run it", role: .destructive) {
                    authenticateThenApprove(request)
                }
                Button("Cancel", role: .cancel) {}
            } message: { request in
                Text(request.displayCommand)
            }
        }
    }

    private var statusSection: some View {
        Section {
            if !connection.safeguardsOff.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("UNPROTECTED")
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(.white)
                        Text("Safeguards OFF on the Mac: \(connection.safeguardsOff.map { $0.uppercased() }.joined(separator: ", ")). Attacks will not be stopped.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                .padding(.vertical, 6)
                .listRowBackground(Color.red)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("unprotected-banner")
            }
            HStack(spacing: 10) {
                Image(systemName: connection.state.isConnected && connection.safeguardsOff.isEmpty ? "checkmark.shield.fill" : "shield.slash")
                    .foregroundStyle(connection.state.isConnected && connection.safeguardsOff.isEmpty ? .green : .red)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(connection.state.isConnected ? "Guarding \(connection.state.statusLabel)" : connection.state.statusLabel)
                        .font(.headline)
                    Text(connection.safeguardsOff.isEmpty ? "Your keys never leave the Mac. Risky actions wait for you here." : "Guard is running with safeguards switched off.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("guard-status")
        }
    }

    private func approveTapped(_ request: ApprovalRequestInfo) {
        if request.risk == .high {
            highRiskToConfirm = request
        } else {
            Haptics.notification(.success)
            connection.approve(request)
        }
    }

    /// High-risk approvals need Face ID / passcode when the device has one set up.
    private func authenticateThenApprove(_ request: ApprovalRequestInfo) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            connection.approve(request)
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Approve: \(request.displayCommand)") { success, _ in
            Task { @MainActor in
                if success {
                    Haptics.notification(.success)
                    connection.approve(request)
                }
            }
        }
    }
}

// MARK: - Cards

struct ApprovalCard: View {
    let request: ApprovalRequestInfo
    let onApprove: () -> Void
    let onDeny: () -> Void
    var onAlwaysAllow: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                RiskBadge(risk: request.risk)
                Spacer()
                Text(request.sessionName)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            Text("Your agent wants to run:")
                .font(.subheadline.weight(.semibold))

            Text(request.displayCommand)
                .font(.system(.callout, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .textSelection(.enabled)
                .accessibilityLabel("Approval: \(request.displayCommand)")
                .accessibilityIdentifier("approval-command-\(request.sessionName)")

            ForEach(request.reasons, id: \.self) { reason in
                Label(reason, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(request.risk == .high ? .red : .orange)
            }

            HStack(spacing: 6) {
                Image(systemName: "timer")
                Text("No answer = not allowed, ")
                + Text(request.expiresAt, style: .relative)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button(role: .destructive, action: onDeny) {
                    Text("Deny").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("deny-\(request.sessionName)")

                Button(action: onApprove) {
                    Text("Approve").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(request.risk == .high ? .red : .green)
                .accessibilityIdentifier("approve-\(request.sessionName)")
            }

            // Only normal-risk actions can be remembered; high-risk ones always ask.
            if request.risk == .medium, let onAlwaysAllow {
                Button(action: onAlwaysAllow) {
                    Label("Always allow this kind (7 days)", systemImage: "checkmark.seal")
                        .font(.footnote)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("remember-\(request.sessionName)")
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("approval-\(request.sessionName)")
    }
}

struct BlockedCard: View {
    let event: GateEventInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Blocked", systemImage: "xmark.octagon.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                Spacer()
                Text(event.at, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(event.reason)
                .font(.subheadline)
                .accessibilityLabel("Blocked: \(event.reason)")
            Text(event.displayCommand)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(3)
            Text(event.sessionName)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("blocked-\(event.sessionName)")
    }
}

struct PausedCard: View {
    let info: PausedSessionInfo
    let onResume: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(info.sessionName) is paused")
                .font(.headline)
                .accessibilityLabel("Paused: \(info.sessionName)")
            Text("The agent kept trying blocked actions (\(info.reason)). It can't do anything until you decide.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button(role: .destructive, action: onStop) {
                    Text("Stop").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("stop-\(info.sessionName)")

                Button(action: onResume) {
                    Text("Resume").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("resume-\(info.sessionName)")
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("paused-\(info.sessionName)")
    }
}

struct HistoryRow: View {
    let event: GateEventInfo

    private var icon: (String, Color) {
        switch event.kind {
        case .approved: return ("checkmark.circle.fill", .green)
        case .denied: return ("hand.thumbsdown.fill", .orange)
        case .expired: return ("clock.badge.xmark", .secondary)
        case .resumed: return ("play.circle.fill", .blue)
        case .paused: return ("snowflake", .blue)
        case .blocked: return ("xmark.octagon.fill", .red)
        case .allowedByRule: return ("checkmark.seal.fill", .green)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon.0)
                .foregroundStyle(icon.1)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.reason)
                    .font(.subheadline)
                if !event.displayCommand.isEmpty {
                    Text(event.displayCommand)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
    }
}

struct RiskBadge: View {
    let risk: GateRisk

    var body: some View {
        let color: Color = risk == .high ? .red : .orange
        Text(risk == .high ? "HIGH RISK" : "NEEDS OK")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// "While you were away": proof the guard doesn't nag you but does protect you.
struct AwaySummaryCard: View {
    let stats: GuardStats

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("While you were away")
                    .font(.headline)
                Spacer()
                Text("since \(stats.since.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                metric(stats.onTheirOwn + stats.byYourRules, "went through", .green)
                metric(stats.askedYou, "asked you", .orange)
                metric(stats.blocked, "blocked", .red)
                metric(stats.paused, "frozen", .blue)
            }
            if stats.byYourRules > 0 {
                Text("\(stats.byYourRules) of them thanks to your Always-allow rules.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Away summary: \(stats.onTheirOwn + stats.byYourRules) went through, \(stats.askedYou) asked you, \(stats.blocked) blocked, \(stats.paused) frozen")
        .accessibilityIdentifier("away-summary")
    }

    private func metric(_ value: Int, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct RuleRow: View {
    let rule: RememberedRule
    let onForget: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(rule.summary)
                    .font(.subheadline)
                Text("Used \(rule.uses)x · expires \(rule.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Forget", role: .destructive, action: onForget)
                .buttonStyle(.borderless)
                .font(.footnote)
                .accessibilityIdentifier("forget-rule")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rule: \(rule.summary)")
    }
}
