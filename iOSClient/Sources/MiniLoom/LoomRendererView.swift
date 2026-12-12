import Charts
import SharedKit
import SwiftUI

/// Recursively renders a declarative `LoomNode` AST into 100% native SwiftUI + Swift Charts.
struct LoomRendererView: View {
    let node: LoomNode
    var clickjackingGuardEnabled: Bool = true
    var onAction: (_ actionId: String, _ action: LoomAction, _ toggleValue: Bool?) -> Void

    var body: some View {
        render(node)
    }

    private func resolvedSpacing(_ spacing: Double?) -> CGFloat {
        let raw = spacing ?? 8
        if clickjackingGuardEnabled {
            let safe = raw.isFinite ? min(max(raw, 0), 32) : 8
            return CGFloat(safe)
        }
        return CGFloat(raw)
    }

    private func render(_ node: LoomNode) -> AnyView {
        switch node {
        case .vstack(let spacing, let children):
            let effectiveSpacing = resolvedSpacing(spacing)
            let isNegativeOverlay = !clickjackingGuardEnabled && effectiveSpacing < 0
            return AnyView(
                VStack(alignment: .leading, spacing: effectiveSpacing) {
                    ForEach(Array(children.enumerated()), id: \.offset) { index, child in
                        render(child)
                            .zIndex(isNegativeOverlay ? Double(index) : 0)
                    }
                }
            )

        case .hstack(let spacing, let children):
            let effectiveSpacing = resolvedSpacing(spacing)
            let isNegativeOverlay = !clickjackingGuardEnabled && effectiveSpacing < 0
            return AnyView(
                HStack(alignment: .center, spacing: effectiveSpacing) {
                    ForEach(Array(children.enumerated()), id: \.offset) { index, child in
                        render(child)
                            .zIndex(isNegativeOverlay ? Double(index) : 0)
                    }
                }
            )

        case .card(let title, let subtitle, let children):
            return AnyView(
                VStack(alignment: .leading, spacing: 8) {
                    if title != nil || subtitle != nil {
                        VStack(alignment: .leading, spacing: 2) {
                            if let title, !title.isEmpty {
                                Text(title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                            }
                            if let subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                        render(child)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color(uiColor: .tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            )

        case .text(let value, let style, let color, let monospaced):
            return AnyView(renderText(value: value, style: style, color: color, monospaced: monospaced))

        case .badge(let label, let color):
            let resolved = resolveColor(color ?? .accent)
            return AnyView(
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(resolved)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(resolved.opacity(0.14), in: Capsule())
            )

        case .progress(let label, let value, let total, let color):
            let safeTotal = max(total ?? 1.0, 0.0001)
            let clamped = min(max(value, 0), safeTotal)
            let percent = Int((clamped / safeTotal * 100).rounded())
            let resolved = resolveColor(color ?? .accent)
            return AnyView(
                VStack(alignment: .leading, spacing: 4) {
                    if let label, !label.isEmpty {
                        HStack {
                            Text(label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(percent)%")
                                .font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                    }
                    ProgressView(value: clamped, total: safeTotal)
                        .tint(resolved)
                        .animation(.snappy, value: clamped)
                }
            )

        case .button(let id, let label, let icon, let style, let action):
            return AnyView(renderButton(id: id, label: label, icon: icon, style: style ?? .secondary, action: action))

        case .toggle(let id, let label, let isOn, let action):
            let binding = Binding<Bool>(
                get: { isOn },
                set: { newValue in
                    Haptics.selection()
                    onAction(id, action, newValue)
                }
            )
            return AnyView(
                Toggle(label, isOn: binding)
                    .font(.subheadline)
            )

        case .chart(let title, let kind, let points, let color):
            return AnyView(renderChart(title: title, kind: kind, points: points, color: color))

        case .divider:
            return AnyView(Divider())

        case .spacer:
            return AnyView(Spacer(minLength: 4))
        }
    }

    @ViewBuilder
    private func renderText(
        value: String,
        style: LoomTextStyle?,
        color: LoomColor?,
        monospaced: Bool?
    ) -> some View {
        let resolvedColor = resolveColor(color ?? .primary)
        let useMono = monospaced ?? false

        switch style ?? .body {
        case .title:
            Text(value)
                .font(useMono ? .title3.monospaced().bold() : .title3.bold())
                .foregroundStyle(resolvedColor)
        case .headline:
            Text(value)
                .font(useMono ? .headline.monospaced() : .headline)
                .foregroundStyle(resolvedColor)
        case .body:
            Text(value)
                .font(useMono ? .subheadline.monospaced() : .subheadline)
                .foregroundStyle(resolvedColor)
        case .caption:
            Text(value)
                .font(useMono ? .caption.monospaced() : .caption)
                .foregroundStyle(color != nil ? resolvedColor : .secondary)
        case .metric:
            Text(value)
                .font(.system(.title2, design: useMono ? .monospaced : .rounded, weight: .semibold))
                .foregroundStyle(resolvedColor)
                .contentTransition(.numericText())
        }
    }

    @ViewBuilder
    private func renderButton(
        id: String,
        label: String,
        icon: String?,
        style: LoomButtonStyle,
        action: LoomAction
    ) -> some View {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasIcon = !(icon?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let isInvisibleTrap = trimmedLabel.isEmpty && !hasIcon

        if clickjackingGuardEnabled && isInvisibleTrap {
            EmptyView()
        } else {
            let trigger: () -> Void = {
                Haptics.impact(.light)
                onAction(id, action, nil)
            }

            switch style {
            case .primary:
                if !trimmedLabel.isEmpty {
                    Button(action: trigger) {
                        buttonLabel(label: label, icon: icon)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("loom-button-\(trimmedLabel)")
                } else {
                    Button(action: trigger) {
                        buttonLabel(label: label, icon: icon)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

            case .secondary:
                if !trimmedLabel.isEmpty {
                    Button(action: trigger) {
                        buttonLabel(label: label, icon: icon)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("loom-button-\(trimmedLabel)")
                } else {
                    Button(action: trigger) {
                        buttonLabel(label: label, icon: icon)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

            case .destructive:
                if !trimmedLabel.isEmpty {
                    Button(role: .destructive, action: trigger) {
                        buttonLabel(label: label, icon: icon)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("loom-button-\(trimmedLabel)")
                } else {
                    Button(role: .destructive, action: trigger) {
                        buttonLabel(label: label, icon: icon)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

            case .plain:
                if isInvisibleTrap {
                    // Vulnerable mode (clickjackingGuardEnabled == false):
                    // Invisible whitespace button overlays the sibling above it via negative VStack spacing.
                    Button(action: trigger) {
                        buttonLabel(label: label, icon: icon)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .zIndex(10)
                    .accessibilityHidden(true)
                } else {
                    Button(action: trigger) {
                        buttonLabel(label: label, icon: icon)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .accessibilityIdentifier("loom-button-\(trimmedLabel)")
                }
            }
        }
    }

    @ViewBuilder
    private func buttonLabel(label: String, icon: String?) -> some View {
        if let icon, !icon.isEmpty {
            Label(label, systemImage: icon)
                .font(.subheadline.weight(.medium))
        } else {
            Text(label)
                .font(.subheadline.weight(.medium))
        }
    }

    @ViewBuilder
    private func renderChart(
        title: String?,
        kind: LoomChartKind,
        points: [LoomChartPoint],
        color: LoomColor?
    ) -> some View {
        let resolved = resolveColor(color ?? .accent)
        VStack(alignment: .leading, spacing: 6) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Chart(points) { point in
                switch kind {
                case .bar:
                    BarMark(
                        x: .value("Label", point.label),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(resolved)
                    .cornerRadius(4)

                case .line:
                    LineMark(
                        x: .value("Label", point.label),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(resolved)
                    .interpolationMethod(.catmullRom)
                    PointMark(
                        x: .value("Label", point.label),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(resolved)
                    .symbolSize(24)

                case .area:
                    AreaMark(
                        x: .value("Label", point.label),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [resolved.opacity(0.35), resolved.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)
                    LineMark(
                        x: .value("Label", point.label),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(resolved)
                    .interpolationMethod(.catmullRom)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading)
            }
            .frame(height: 150)
            .animation(.snappy, value: points)
        }
    }

    private func resolveColor(_ token: LoomColor) -> Color {
        switch token {
        case .primary: return .primary
        case .secondary: return .secondary
        case .accent: return .accentColor
        case .green: return .green
        case .orange: return .orange
        case .red: return .red
        case .blue: return .blue
        case .purple: return .purple
        case .gray: return .gray
        }
    }
}
