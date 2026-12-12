import SharedKit
import SwiftUI

/// Visually prominent security report card shown when Akibaru Shield blocks or redacts a threat.
struct ShieldIncidentCard: View {
    let incident: SafeguardIncident
    var onDismiss: (() -> Void)? = nil

    private var style: IncidentStyle {
        let rule = incident.ruleId.lowercased()
        if rule == "clipboard_osc52_hijack" || rule.contains("clipboard") || rule.contains("osc52") {
            return IncidentStyle(
                icon: "doc.on.clipboard.fill",
                badgeLabel: "CLIPBOARD PROTECTED",
                accent: .red,
                targetPrefix: "Source",
                defaultSummary: "Blocked unsolicited OSC 52 terminal escape sequence:"
            )
        } else if rule.contains("secret") || rule.contains("redact") {
            return IncidentStyle(
                icon: "eye.slash.fill",
                badgeLabel: "DLP REDACTED",
                accent: .orange,
                targetPrefix: "Source",
                defaultSummary: "Sensitive secret redacted:"
            )
        } else if rule.contains("cross_space") || rule.contains("space") {
            return IncidentStyle(
                icon: "shield.slash.fill",
                badgeLabel: "SPACE ISOLATED",
                accent: .red,
                targetPrefix: "Cross-space hop",
                defaultSummary: "Unauthorized cross-space command blocked:"
            )
        } else {
            return IncidentStyle(
                icon: "hand.raised.fill",
                badgeLabel: "TRAP BLOCKED",
                accent: .red,
                targetPrefix: "Target widget",
                defaultSummary: "Hidden overlay button attempted:"
            )
        }
    }

    private var displayTitle: String {
        let trimmed = incident.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Clickjacking Trap Blocked" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                // Header
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: style.icon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(style.accent)
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("🛡️ \(displayTitle)")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(style.accent)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 6) {
                            Text(style.badgeLabel)
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(style.accent, in: Capsule())

                            if let target = incident.addonTitle ?? incident.addonId, !target.isEmpty {
                                Text("\(style.targetPrefix): \(target)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    if let onDismiss {
                        Button(action: onDismiss) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Visual Blocked Trap / Redacted Payload Callout (dashed box)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(style.accent)
                        Text(incident.attemptedSummary.isEmpty ? style.defaultSummary : incident.attemptedSummary)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(style.accent)
                    }

                    Text(incident.attemptedPayload)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(
                            Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .padding(10)
                .background(
                    style.accent.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            style.accent.opacity(0.75),
                            style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                        )
                )

                // Natural-Language Security Report
                VStack(alignment: .leading, spacing: 6) {
                    reportRow(
                        label: "How you'd get hacked:",
                        body: incident.howUserGetsHacked,
                        tint: .red
                    )
                    reportRow(
                        label: "Why it happens:",
                        body: incident.whyItHappens,
                        tint: .orange
                    )
                    reportRow(
                        label: "How we stopped it:",
                        body: incident.howSafeguardStoppedIt,
                        tint: .green
                    )
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shield-incident-card-\(incident.ruleId)")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [style.accent.opacity(0.09), Color.orange.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(style.accent.opacity(0.45), lineWidth: 1)
        )
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shield-incident-card")
    }

    @ViewBuilder
    private func reportRow(label: String, body: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(body)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct IncidentStyle {
    let icon: String
    let badgeLabel: String
    let accent: Color
    let targetPrefix: String
    let defaultSummary: String
}
