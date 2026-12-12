import SharedKit
import SwiftUI

struct RemoteScreenView: View {
    @ObservedObject var connection: AkibaruConnection
    let stream: ActiveScreenStream

    @State private var pointerMode: RemotePointerMode = .trackpad
    @State private var currentZoomScale: CGFloat = 1.0
    @State private var resetZoomTrigger: Int = 0
    @State private var showingKeyboardBar = false
    @State private var keyboardText = ""
    @State private var showingWindowPicker = false
    @FocusState private var isKeyboardFocused: Bool

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            H264StreamRenderer(
                connection: connection,
                videoWidth: stream.width,
                videoHeight: stream.height,
                pointerMode: pointerMode,
                resetZoomTrigger: resetZoomTrigger,
                onRemoteInput: { event in
                    connection.sendRemoteInput(event)
                },
                onZoomScaleChanged: { scale in
                    currentZoomScale = scale
                }
            )
            .id(stream.targetId)
            .ignoresSafeArea(.container, edges: .bottom)

            VStack(spacing: 10) {
                topHUD
                if let toast = connection.statusToastMessage {
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }
                Spacer()
                if showingKeyboardBar {
                    keyboardInputBar
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingWindowPicker) {
            NavigationStack {
                ScreenPickerView(
                    connection: connection,
                    onShowDebugLogs: {},
                    onSelectTarget: { target in
                        showingWindowPicker = false
                        connection.startScreenStream(target: target)
                    }
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { showingWindowPicker = false }
                    }
                }
            }
        }
    }

    private var topHUD: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.selection()
                pointerMode = (pointerMode == .trackpad) ? .directTap : .trackpad
            } label: {
                Label(
                    pointerMode.rawValue,
                    systemImage: pointerMode == .trackpad ? "hand.draw" : "hand.tap"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                Haptics.impact(.light)
                showingKeyboardBar.toggle()
                isKeyboardFocused = showingKeyboardBar
            } label: {
                Image(systemName: "keyboard")
                    .font(.subheadline)
                    .foregroundStyle(showingKeyboardBar ? .blue : .white)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)

            if currentZoomScale > 1.02 {
                Button {
                    Haptics.impact(.light)
                    resetZoomTrigger += 1
                } label: {
                    Text("\(String(format: "%.1f", currentZoomScale))×")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.blue.opacity(0.85), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            Text("\(connection.streamFPS) FPS")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

            Menu {
                Button {
                    Haptics.impact(.light)
                    connection.pullMacClipboard()
                } label: {
                    Label("Pull Mac Clipboard", systemImage: "arrow.down.doc")
                }
                Button {
                    Haptics.impact(.light)
                    connection.pushClipboardToMac()
                } label: {
                    Label("Push iPhone Clipboard", systemImage: "arrow.up.doc")
                }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
            }

            Button {
                Haptics.impact(.light)
                showingWindowPicker = true
            } label: {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)

            Button {
                Haptics.notification(.warning)
                connection.stopScreenStream()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
    }

    private var keyboardInputBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                quickKeyButton("Cmd+C") {
                    Haptics.impact(.light)
                    connection.sendRemoteInput(.keyPress(keyCode: 8, modifiers: [.command]))
                }
                quickKeyButton("Cmd+V") {
                    Haptics.impact(.light)
                    connection.sendRemoteInput(.keyPress(keyCode: 9, modifiers: [.command]))
                }
                quickKeyButton("Esc") {
                    Haptics.impact(.light)
                    connection.sendRemoteInput(.keyPress(keyCode: 53, modifiers: []))
                }
                quickKeyButton("Enter") {
                    Haptics.impact(.light)
                    connection.sendRemoteInput(.keyPress(keyCode: 36, modifiers: []))
                }
                Spacer()
            }

            HStack(spacing: 8) {
                TextField("Type text to send to Mac…", text: $keyboardText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isKeyboardFocused)
                    .submitLabel(.send)
                    .onSubmit {
                        sendTypedText(appendReturn: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .foregroundStyle(.white)

                Button {
                    Haptics.impact(.light)
                    sendTypedText(appendReturn: false)
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.subheadline)
                        .padding(9)
                        .background(Color.blue, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)
                }
                .disabled(keyboardText.isEmpty)
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func quickKeyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.monospaced().weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private func sendTypedText(appendReturn: Bool) {
        if !keyboardText.isEmpty {
            connection.sendRemoteInput(.textInput(keyboardText))
            keyboardText = ""
        }
        if appendReturn {
            connection.sendRemoteInput(.keyPress(keyCode: 36, modifiers: []))
        }
    }
}
