import SwiftUI
import UIKit

enum TerminalInputMode: String {
    case composer
    case raw
}

/// iMessage-style hybrid bottom dock for `TerminalScreen`:
/// - Row 1: Horizontally scrollable TUI quick-keys usable *without* opening the keyboard.
/// - Row 2: Native multi-line iOS composer (`axis: .vertical`, Return = newline, bracketed paste
///   for multi-line prompts) with `+` attachments/clipboard menu and Raw Terminal mode toggle.
struct TerminalComposerBar: View {
    @Binding var draft: String
    @Binding var inputMode: TerminalInputMode
    var isComposerFocused: FocusState<Bool>.Binding

    var onSendBytes: ([UInt8]) -> Void
    var onSendComposerDraft: (String) -> Void
    var onAttachPhoto: () -> Void
    var onAttachFile: () -> Void
    var onPullClipboard: () -> Void
    var onPushClipboard: () -> Void
    var onToggleRawMode: () -> Void

    private struct QuickKey: Identifiable {
        let id: String
        let title: String
        let isPrimary: Bool
        let action: () -> Void
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
                .overlay(Color.white.opacity(0.10))

            quickKeysRow

            if inputMode == .composer {
                composerRow
            } else {
                rawModeBanner
            }
        }
        .background(Color(red: 0.067, green: 0.075, blue: 0.098))
    }

    private var quickKeysRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                quickKeyPill("y") { sendText("y") }
                quickKeyPill("n") { sendText("n") }
                quickKeyPill("Enter", isPrimary: true) { send([0x0D]) }
                quickKeyPill("Esc") { send([0x1B]) }
                quickKeyPill("Tab") { send([0x09]) }
                quickKeyPill("↑") { send([0x1B, 0x5B, 0x41]) }
                quickKeyPill("↓") { send([0x1B, 0x5B, 0x42]) }
                quickKeyPill("←") { send([0x1B, 0x5B, 0x44]) }
                quickKeyPill("→") { send([0x1B, 0x5B, 0x43]) }
                quickKeyPill("^C") { send([0x03]) }
                quickKeyPill("^D") { send([0x04]) }
                quickKeyPill("^L") { send([0x0C]) }
                quickKeyPill("^B") { send([0x02]) }
                quickKeyPill("Paste") {
                    if let str = UIPasteboard.general.string, !str.isEmpty {
                        send(Array(str.utf8))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
    }

    private var composerRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Section("Attach to Terminal") {
                    Button(action: onAttachPhoto) {
                        Label("Attach Photo / Screenshot", systemImage: "photo")
                    }
                    Button(action: onAttachFile) {
                        Label("Attach File", systemImage: "doc")
                    }
                }
                Section("Clipboard Sync") {
                    Button(action: onPullClipboard) {
                        Label("Pull Mac Clipboard", systemImage: "arrow.down.doc")
                    }
                    Button(action: onPushClipboard) {
                        Label("Push iPhone Clipboard", systemImage: "arrow.up.doc")
                    }
                }
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 34)
            }
            .buttonStyle(.plain)

            TextField("Message agent…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .focused(isComposerFocused)
                .font(.body)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Color.white.opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                )
                .accessibilityIdentifier("composer-text-field")

            Button {
                Haptics.selection()
                draft = UIPasteboard.general.string ?? ""
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 32, height: 34)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Paste")
            .accessibilityIdentifier("composer-paste-button")

            Button {
                Haptics.selection()
                onToggleRawMode()
            } label: {
                Image(systemName: "terminal")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 34)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Switch to Raw Terminal Mode")

            let canSend = !draft.isEmpty
            Button {
                guard canSend else { return }
                let text = draft
                draft = ""
                Haptics.impact(.light)
                onSendComposerDraft(text)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(canSend ? Color.blue : Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .padding(.bottom, 1)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .padding(.top, 2)
    }

    private var rawModeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal.fill")
                .font(.caption)
                .foregroundStyle(.blue)
            Text("Raw Terminal Mode")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                Haptics.selection()
                onToggleRawMode()
            } label: {
                Label("Composer", systemImage: "text.bubble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.blue.opacity(0.85), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .padding(.top, 2)
    }

    private func quickKeyPill(_ title: String, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    isPrimary ? Color.blue : Color.white.opacity(0.12),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func send(_ bytes: [UInt8]) {
        onSendBytes(bytes)
    }

    private func sendText(_ text: String) {
        onSendBytes(Array(text.utf8))
    }
}
