import PhotosUI
import SharedKit
import SwiftUI
import UniformTypeIdentifiers

struct TerminalScreen: View {
    @ObservedObject var connection: AkibaruConnection
    let initialSessionName: String
    var onShowDebugLogs: () -> Void = {}

    @AppStorage("akibaru.terminalFontSize") private var fontSize: Double = 13.0
    @AppStorage("akibaru.terminalWidthMode") private var widthModeRaw: String = TerminalWidthMode.auto.rawValue

    @State private var currentSessionName: String
    @State private var inputMode: TerminalInputMode = .composer
    @State private var composerDraft: String = ""
    @FocusState private var isComposerFocused: Bool

    @State private var isPureFullscreen: Bool = false
    @State private var pinchBaseFontSize: Double?
    @State private var lastHapticFontPt: Int = 13
    @State private var showFontSizeHUD: Bool = false
    @State private var fontHUDDismissTask: Task<Void, Never>?

    @State private var showingPhotoPicker: Bool = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showingFileImporter: Bool = false
    @State private var showingReaderSheet: Bool = false

    private let minFontSize: Double = 9.0
    private let maxFontSize: Double = 20.0

    init(
        connection: AkibaruConnection,
        initialSessionName: String,
        onShowDebugLogs: @escaping () -> Void = {}
    ) {
        self.connection = connection
        self.initialSessionName = initialSessionName
        self.onShowDebugLogs = onShowDebugLogs
        _currentSessionName = State(initialValue: initialSessionName)
    }

    private var widthMode: TerminalWidthMode {
        TerminalWidthMode(rawValue: widthModeRaw) ?? .auto
    }

    private var widthModeBinding: Binding<TerminalWidthMode> {
        Binding(
            get: { widthMode },
            set: { widthModeRaw = $0.rawValue }
        )
    }

    private var currentSession: TmuxSession? {
        connection.sessions.first { $0.name == currentSessionName }
    }

    private var latestClipboardIncident: SafeguardIncident? {
        guard let latest = connection.safeguardIncidents.first,
              latest.ruleId == "clipboard_osc52_hijack" else {
            return nil
        }
        return latest
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            AkibaruTheme.terminalBackgroundColor
                .ignoresSafeArea()

            VStack(spacing: 0) {
                if !connection.state.isConnected {
                    reconnectBanner
                }

                if let incident = latestClipboardIncident {
                    terminalShieldBanner(incident)
                }

                TerminalViewWrapper(
                    sessionName: currentSessionName,
                    connection: connection,
                    fontSize: CGFloat(fontSize),
                    widthMode: widthMode,
                    inputMode: inputMode,
                    onTapInComposerMode: {
                        isComposerFocused = false
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .simultaneousGesture(pinchToZoomFontGesture)

                if !isPureFullscreen {
                    TerminalComposerBar(
                        draft: $composerDraft,
                        inputMode: $inputMode,
                        isComposerFocused: $isComposerFocused,
                        onSendBytes: { bytes in
                            connection.sendPTYInput(sessionName: currentSessionName, data: Data(bytes))
                        },
                        onSendComposerDraft: { text in
                            sendComposerText(text)
                        },
                        onAttachPhoto: {
                            showingPhotoPicker = true
                        },
                        onAttachFile: {
                            showingFileImporter = true
                        },
                        onPullClipboard: {
                            Haptics.impact(.light)
                            connection.pullMacClipboard()
                        },
                        onPushClipboard: {
                            Haptics.impact(.light)
                            connection.pushClipboardToMac()
                        },
                        onToggleRawMode: {
                            if inputMode == .composer {
                                isComposerFocused = false
                                inputMode = .raw
                            } else {
                                inputMode = .composer
                            }
                        }
                    )
                }
            }
            .ignoresSafeArea(.container, edges: isPureFullscreen ? .bottom : [])

            if isPureFullscreen {
                Button {
                    Haptics.selection()
                    isPureFullscreen = false
                } label: {
                    HStack(spacing: 5) {
                        StatusDot(color: statusColor, size: 6)
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)
                }
                .padding(.top, 6)
                .padding(.trailing, 10)
            }

            if let toast = connection.statusToastMessage {
                VStack {
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .environment(\.colorScheme, .dark)
                        .padding(.top, 8)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
            }

            if showFontSizeHUD {
                VStack {
                    Spacer()
                    Text("\(Int(fontSize.rounded()))pt")
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .environment(\.colorScheme, .dark)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar(isPureFullscreen ? .hidden : .visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(AkibaruTheme.terminalBackgroundColor, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .statusBarHidden(isPureFullscreen)
        .toolbar {
            ToolbarItem(placement: .principal) {
                sessionSwitcherMenu
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Haptics.impact(.light)
                    isComposerFocused = false
                    connection.capturePane(sessionName: currentSessionName, lines: 2000)
                    showingReaderSheet = true
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Reader & Copy")

                actionsMenu
            }
        }
        .sheet(isPresented: $showingReaderSheet) {
            TerminalReaderSheet(
                sessionName: currentSessionName,
                content: connection.capturedPaneContent[currentSessionName],
                isLoading: connection.isCapturingPane,
                onRefresh: {
                    connection.capturePane(sessionName: currentSessionName, lines: 2000)
                }
            )
        }
        .photosPicker(
            isPresented: $showingPhotoPicker,
            selection: $selectedPhotoItem,
            matching: .images
        )
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            selectedPhotoItem = nil
            handleSelectedPhoto(newItem)
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.item]
        ) { result in
            handleImportedFile(result)
        }
    }

    // MARK: - Shield Alert Banner

    private func terminalShieldBanner(_ incident: SafeguardIncident) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.red)

                Text("🛡️ \(incident.title)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("CLIPBOARD PROTECTED")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.red, in: Capsule())
            }

            HStack(spacing: 6) {
                Text("Blocked OSC 52 payload:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.red.opacity(0.95))
                Text(incident.attemptedPayload)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.red.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            LinearGradient(
                colors: [Color.red.opacity(0.32), Color.orange.opacity(0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.red.opacity(0.55))
                .frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("terminal-shield-banner")
    }

    // MARK: - Hybrid Multi-line Composer Dispatch

    private func sendComposerText(_ text: String) {
        let targetSession = currentSessionName
        if text.contains("\n") {
            // Bracketed paste delivers multi-line prompts as one block, then Enter submits
            let bracketed = "\u{1B}[200~\(text)\u{1B}[201~"
            connection.sendPTYInput(sessionName: targetSession, data: Data(bracketed.utf8))
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                connection.sendPTYInput(sessionName: targetSession, data: Data("\r".utf8))
            }
        } else {
            connection.sendPTYInput(sessionName: targetSession, data: Data("\(text)\r".utf8))
        }
    }

    // MARK: - Navigation Menus

    private var sessionSwitcherMenu: some View {
        Menu {
            Section("Switch tmux Session") {
                ForEach(connection.sortedSessions) { session in
                    Button {
                        guard session.name != currentSessionName else { return }
                        Haptics.selection()
                        currentSessionName = session.name
                    } label: {
                        HStack {
                            Text(session.name)
                            if session.name == currentSessionName {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                StatusDot(color: statusColor, size: 7)
                Text(currentSessionName)
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if connection.sessions.count > 1 {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var actionsMenu: some View {
        Menu {
            Picker("Width: \(widthMode.displayName)", selection: widthModeBinding) {
                ForEach(TerminalWidthMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Button {
                Haptics.selection()
                if inputMode == .composer {
                    isComposerFocused = false
                    inputMode = .raw
                } else {
                    inputMode = .composer
                }
            } label: {
                Label(
                    inputMode == .composer ? "Switch to Raw Terminal" : "Switch to Composer",
                    systemImage: inputMode == .composer ? "terminal" : "text.bubble"
                )
            }

            Button {
                Haptics.selection()
                isComposerFocused = false
                isPureFullscreen.toggle()
            } label: {
                Label(
                    isPureFullscreen ? "Exit Fullscreen" : "Fullscreen",
                    systemImage: isPureFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                )
            }

            Section("Font Size (\(Int(fontSize.rounded()))pt)") {
                Button {
                    adjustFontSize(by: 1)
                } label: {
                    Label("Larger Text", systemImage: "textformat.size.larger")
                }
                Button {
                    adjustFontSize(by: -1)
                } label: {
                    Label("Smaller Text", systemImage: "textformat.size.smaller")
                }
                Button {
                    setFontSize(13.0)
                } label: {
                    Label("Reset (13pt)", systemImage: "arrow.counterclockwise")
                }
            }

            Divider()

            Button {
                connection.connect()
            } label: {
                Label("Reconnect", systemImage: "arrow.clockwise")
            }

            Button {
                onShowDebugLogs()
            } label: {
                Label("Debug Logs", systemImage: "ladybug")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.white)
        }
    }

    private var reconnectBanner: some View {
        HStack(spacing: 8) {
            StatusDot(color: .orange, size: 7)
            Text(connection.state.statusLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
            Spacer()
            Button("Reconnect") {
                Haptics.impact(.light)
                connection.connect()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.16))
    }

    private var pinchToZoomFontGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                let base = pinchBaseFontSize ?? fontSize
                if pinchBaseFontSize == nil {
                    pinchBaseFontSize = base
                }
                let nextSize = min(max(base * Double(scale), minFontSize), maxFontSize)
                let roundedPt = Int(nextSize.rounded())
                if roundedPt != lastHapticFontPt {
                    lastHapticFontPt = roundedPt
                    Haptics.selection()
                }
                fontSize = nextSize
                flashFontSizeHUD()
            }
            .onEnded { _ in
                pinchBaseFontSize = nil
                fontSize = fontSize.rounded()
                flashFontSizeHUD()
            }
    }

    private func adjustFontSize(by delta: Double) {
        Haptics.selection()
        setFontSize(fontSize + delta)
    }

    private func setFontSize(_ value: Double) {
        fontSize = min(max(value.rounded(), minFontSize), maxFontSize)
        lastHapticFontPt = Int(fontSize)
        flashFontSizeHUD()
    }

    private func flashFontSizeHUD() {
        fontHUDDismissTask?.cancel()
        showFontSizeHUD = true
        fontHUDDismissTask = Task {
            try? await Task.sleep(for: .seconds(1.0))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                showFontSizeHUD = false
            }
        }
    }

    private func handleSelectedPhoto(_ item: PhotosPickerItem) {
        let targetSession = currentSessionName
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self), !data.isEmpty else {
                    await MainActor.run {
                        connection.showToast("Could not load photo data")
                    }
                    return
                }
                let contentType = item.supportedContentTypes.first
                let ext = contentType?.preferredFilenameExtension ?? "jpg"
                let mimeType = contentType?.preferredMIMEType ?? "image/jpeg"
                let fileName = "photo_\(Int(Date().timeIntervalSince1970)).\(ext)"

                await MainActor.run {
                    connection.uploadFile(
                        sessionName: targetSession,
                        fileName: fileName,
                        mimeType: mimeType,
                        data: data,
                        insertPathIntoTerminal: true
                    )
                }
            } catch {
                await MainActor.run {
                    AkibaruLogger.shared.error(.pty, "Photo load failed: \(error.localizedDescription)")
                    connection.showToast("Photo load failed")
                }
            }
        }
    }

    private func handleImportedFile(_ result: Result<URL, Error>) {
        let targetSession = currentSessionName
        switch result {
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                let data = try Data(contentsOf: url)
                let fileName = url.lastPathComponent
                let utType = UTType(filenameExtension: url.pathExtension)
                let mimeType = utType?.preferredMIMEType ?? "application/octet-stream"
                connection.uploadFile(
                    sessionName: targetSession,
                    fileName: fileName,
                    mimeType: mimeType,
                    data: data,
                    insertPathIntoTerminal: true
                )
            } catch {
                AkibaruLogger.shared.error(.pty, "File import read failed: \(error.localizedDescription)")
                connection.showToast("Could not read file")
            }
        case .failure(let error):
            AkibaruLogger.shared.error(.pty, "File importer error: \(error.localizedDescription)")
        }
    }

    private var statusColor: Color {
        guard connection.state.isConnected else { return .orange }
        switch currentSession?.status {
        case .running: return .blue
        case .waitingForInput: return .orange
        case .done: return .green
        case .error: return .red
        case .idle, .none: return .green
        }
    }
}
