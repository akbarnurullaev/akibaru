import SharedKit
import SwiftUI

/// Native iOS card displaying a live Mini-Loom widget with version tag and 1-click Undo / Remove menu.
struct LoomAddonCard: View {
    let addon: LoomAddon
    var clickjackingGuardEnabled: Bool = true
    var onAction: (_ actionId: String, _ action: LoomAction, _ toggleValue: Bool?) -> Void
    var onUndo: () -> Void
    var onRemove: () -> Void

    var body: some View {
        let cardContent = VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let icon = addon.icon, !icon.isEmpty {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(addon.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let subtitle = addon.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Text("v\(addon.version)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())

                Menu {
                    Button {
                        Haptics.selection()
                        onUndo()
                    } label: {
                        Label("Undo Change", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!addon.canUndo)

                    Divider()

                    Button(role: .destructive) {
                        Haptics.notification(.warning)
                        onRemove()
                    } label: {
                        Label("Remove Widget", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            LoomRendererView(
                node: addon.root,
                clickjackingGuardEnabled: clickjackingGuardEnabled,
                onAction: onAction
            )
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("loom-card-\(addon.id)")

        if clickjackingGuardEnabled {
            cardContent.clipped()
        } else {
            cardContent
        }
    }
}
