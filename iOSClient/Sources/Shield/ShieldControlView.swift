import SharedKit
import SwiftUI

/// Compact live Shield status pill rendered in the SessionInboxView header.
struct ShieldTogglePill: View {
    let safeguards: SafeguardConfig
    var incidentCount: Int = 0
    var action: () -> Void

    private enum ShieldLevel {
        case allOn
        case partial
        case allOff

        var label: String {
            switch self {
            case .allOn: return "Shield ON"
            case .partial: return "Shield Partial"
            case .allOff: return "Shield OFF"
            }
        }

        var icon: String {
            switch self {
            case .allOn: return "shield.lefthalf.filled"
            case .partial: return "exclamationmark.shield.fill"
            case .allOff: return "shield.slash.fill"
            }
        }

        var color: Color {
            switch self {
            case .allOn: return .green
            case .partial: return .orange
            case .allOff: return .red
            }
        }
    }

    private var level: ShieldLevel {
        let activeFlags = [
            safeguards.loomClickjackingGuard,
            safeguards.crossSpaceGuard,
            safeguards.secretRedactionGuard,
            safeguards.clipboardGuard
        ]
        let enabledCount = activeFlags.filter { $0 }.count
        switch enabledCount {
        case 4: return .allOn
        case 0: return .allOff
        default: return .partial
        }
    }

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: level.icon)
                    .font(.caption.weight(.bold))
                Text(level.label)
                    .font(.caption.weight(.bold))
                    .fixedSize()
                if incidentCount > 0 {
                    Text("\(incidentCount)")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.red, in: Capsule())
                }
            }
            .foregroundStyle(level.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                level.color.opacity(0.15),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(level.color.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shield-toggle-pill")
    }
}

/// Interactive Shield control sheet for toggling runtime safeguards and inspecting blocked incidents.
struct ShieldControlSheet: View {
    @ObservedObject var connection: AkibaruConnection
    @Environment(\.dismiss) private var dismiss

    private var enabledCoreGuardCount: Int {
        [
            connection.safeguards.loomClickjackingGuard,
            connection.safeguards.crossSpaceGuard,
            connection.safeguards.secretRedactionGuard,
            connection.safeguards.clipboardGuard
        ].filter { $0 }.count
    }

    private var bannerIcon: String {
        switch enabledCoreGuardCount {
        case 4: return "checkmark.shield.fill"
        case 0: return "shield.slash.fill"
        default: return "exclamationmark.shield.fill"
        }
    }

    private var bannerColor: Color {
        switch enabledCoreGuardCount {
        case 4: return .green
        case 0: return .red
        default: return .orange
        }
    }

    private var bannerTitle: String {
        switch enabledCoreGuardCount {
        case 4: return "Akibaru Shield Active"
        case 0: return "All Core Guards Disabled"
        default: return "Shield Partially Active (\(enabledCoreGuardCount)/4)"
        }
    }

    private var bannerSubtitle: String {
        switch enabledCoreGuardCount {
        case 4:
            return "Clickjacking, Cross-Space isolation, Secret Redaction, and Clipboard (OSC 52) are all enforcing."
        case 0:
            return "Vulnerable demo mode: widgets, cross-space calls, logs, and clipboard are unprotected."
        default:
            return "One or more core guards are disabled for testing."
        }
    }

    private func toggleBinding(_ keyPath: WritableKeyPath<SafeguardConfig, Bool>) -> Binding<Bool> {
        Binding<Bool>(
            get: { connection.safeguards[keyPath: keyPath] },
            set: { newValue in
                Haptics.selection()
                var updated = connection.safeguards
                updated[keyPath: keyPath] = newValue
                connection.setSafeguards(updated)
            }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                // Status summary banner
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: bannerIcon)
                            .font(.title2)
                            .foregroundStyle(bannerColor)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(bannerTitle)
                                .font(.headline)
                                .foregroundStyle(enabledCoreGuardCount == 4 ? Color.primary : bannerColor)
                            Text(bannerSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                // Live Core Guard Toggles
                Section("Active Safeguards") {
                    guardToggleRow(
                        title: "Clickjacking Guard",
                        subtitle: "Blocks negative-spacing overlays, invisible whitespace buttons, and dangerous sendKeys payloads in Mini-Loom widgets.",
                        icon: "hand.raised.fill",
                        tint: .green,
                        identifier: "toggle-clickjacking-guard",
                        isOn: toggleBinding(\.loomClickjackingGuard)
                    )

                    guardToggleRow(
                        title: "Cross-Space Guard",
                        subtitle: "Enforces per-session secret tokens so an untrusted Space cannot send commands to or kill a Production Space.",
                        icon: "shield.slash.fill",
                        tint: .green,
                        identifier: "toggle-cross-space-guard",
                        isOn: toggleBinding(\.crossSpaceGuard)
                    )

                    guardToggleRow(
                        title: "Secret Redaction Guard",
                        subtitle: "Scans and masks API keys, database URLs, and private keys before Mini-Loom widgets or MacHost logs leave the host.",
                        icon: "eye.slash.fill",
                        tint: .green,
                        identifier: "toggle-secret-redaction-guard",
                        isOn: toggleBinding(\.secretRedactionGuard)
                    )

                    guardToggleRow(
                        title: "Clipboard Guard (OSC 52)",
                        subtitle: "Blocks unsolicited terminal OSC 52 escape sequences from silently overwriting your iPhone clipboard.",
                        icon: "doc.on.clipboard.fill",
                        tint: .green,
                        identifier: "toggle-clipboard-guard",
                        isOn: toggleBinding(\.clipboardGuard)
                    )
                }

                // Additional / Optional Guard
                Section("Additional Guards") {
                    guardToggleRow(
                        title: "Terminal Link Guard",
                        subtitle: "Blocks suspicious OSC 8 hyperlinks and auto-open schemes in terminal views.",
                        icon: "link.badge.plus",
                        tint: .blue,
                        identifier: "toggle-terminal-link-guard",
                        isOn: toggleBinding(\.terminalLinkGuard)
                    )
                }

                // Recent Security Incident Reports
                Section {
                    if connection.safeguardIncidents.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle")
                                .foregroundStyle(.green)
                            Text("No threats blocked in this session.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(connection.safeguardIncidents) { incident in
                            ShieldIncidentCard(incident: incident)
                                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                                .listRowBackground(Color.clear)
                        }
                    }
                } header: {
                    HStack {
                        Text("Security Incident Reports (\(connection.safeguardIncidents.count))")
                        Spacer()
                        if !connection.safeguardIncidents.isEmpty {
                            Button("Clear") {
                                Haptics.selection()
                                connection.clearSafeguardIncidents()
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Akibaru Shield")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func guardToggleRow(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        identifier: String,
        isOn: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: isOn) {
                Label(title, systemImage: icon)
                    .font(.body.weight(.semibold))
            }
            .tint(tint)
            .accessibilityIdentifier(identifier)

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
