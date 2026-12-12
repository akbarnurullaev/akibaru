import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SharedKit

/// Settings window for configuring direct APNs `.p8` credentials, rotating the pairing token,
/// copying Antigravity/Codex hook snippets, and inspecting live Diagnostics & Logs.
public struct SettingsView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @Namespace private var filterNamespace

    @State private var keyID: String = ""
    @State private var teamID: String = ""
    @State private var bundleID: String = ""
    @State private var p8PEM: String = ""
    @State private var useSandbox: Bool = true
    @State private var saveMessage: String?
    @State private var isError: Bool = false
    @State private var selectedLogFilter: LogFilterOption = .all
    @State private var codexInstalled: Bool = false
    @State private var antigravityInstalled: Bool = false
    @State private var hookStatusMessage: String?
    @State private var hookStatusIsError: Bool = false

    private enum LogFilterOption: String, CaseIterable, Identifiable {
        case all = "All"
        case info = "Info+"
        case warning = "Warn+"
        case error = "Error"

        var id: String { rawValue }

        var minLevel: LogLevel? {
            switch self {
            case .all: return nil
            case .info: return .info
            case .warning: return .warning
            case .error: return .error
            }
        }
    }

    public init(controller: HostController) {
        self.controller = controller
        self.launchAtLogin = controller.launchAtLogin
    }

    public var body: some View {
        TabView {
            apnsTab
                .tabItem {
                    Label("APNs Push", systemImage: "bell.badge")
                }

            hooksTab
                .tabItem {
                    Label("Agent Hooks", systemImage: "terminal")
                }

            securityTab
                .tabItem {
                    Label("Pairing", systemImage: "qrcode")
                }

            diagnosticsTab
                .tabItem {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
        }
        .padding(16)
        .frame(width: 580, height: 480)
        .onAppear {
            loadAPNsConfig()
            refreshHookStatuses()
            launchAtLogin.refreshStatus()
            controller.refreshDiagnostics()
        }
    }

    // MARK: - APNs Push Tab

    private var apnsTab: some View {
        Form {
            Section("Apple Push Notification Service (.p8)") {
                TextField("Key ID (10 characters)", text: $keyID)
                TextField("Team ID (10 characters)", text: $teamID)
                TextField("iOS Bundle ID (e.g. com.yourname.akibaru)", text: $bundleID)
                Toggle("Use APNs Sandbox by default", isOn: $useSandbox)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("AuthKey .p8 Private Key (PEM)")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Button {
                            importP8File()
                        } label: {
                            Label("Import .p8 File…", systemImage: "folder")
                                .font(.caption)
                        }
                        .controlSize(.small)
                    }
                    TextEditor(text: $p8PEM)
                        .font(.system(.caption, design: .monospaced))
                        .frame(height: 110)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.secondary.opacity(0.28), lineWidth: 1)
                        )
                }

                HStack {
                    Button("Save APNs Config") {
                        saveAPNsConfig()
                    }
                    .buttonStyle(.borderedProminent)

                    if let saveMessage {
                        Label(saveMessage, systemImage: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(isError ? .red : .green)
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    }

                    Spacer()

                    Text("\(controller.registeredDeviceCount) iPhone\(controller.registeredDeviceCount == 1 ? "" : "s") registered")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: saveMessage)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Agent Hooks Tab

    private var hooksTab: some View {
        let shellSnippet = """
        # Waiting for approval:
        akibaru-notify waitingForInput "Approval needed" "Allow running command?"

        # Task finished:
        akibaru-notify done "Task complete" "All tests passed"
        """

        let curlSnippet = """
        curl -X POST http://127.0.0.1:\(controller.hookPort)/hook \\
          -H "Content-Type: application/json" \\
          -d '{"sessionName":"codex-1","status":"waitingForInput","title":"Approval","snippet":"Allow edit?"}'
        """

        return Form {
            Section("1-Click Hook Installer") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Codex CLI (~/.codex/config.toml)")
                            .font(.subheadline.weight(.medium))
                        Text(codexInstalled ? "Installed (backup saved to .akibaru.bak)" : "Not installed")
                            .font(.caption2)
                            .foregroundStyle(codexInstalled ? .green : .secondary)
                    }
                    Spacer()
                    Button(codexInstalled ? "Uninstall" : "Install") {
                        toggleCodexHook()
                    }
                    .controlSize(.small)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Antigravity (~/.gemini/antigravity/hooks.json)")
                            .font(.subheadline.weight(.medium))
                        Text(antigravityInstalled ? "Installed (backup saved to .akibaru.bak)" : "Not installed")
                            .font(.caption2)
                            .foregroundStyle(antigravityInstalled ? .green : .secondary)
                    }
                    Spacer()
                    Button(antigravityInstalled ? "Uninstall" : "Install") {
                        toggleAntigravityHook()
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Button {
                        sendTestHook()
                    } label: {
                        Label("Send Test Hook", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        publishDemoWidget()
                    } label: {
                        Label("Publish Demo Widget", systemImage: "chart.bar.xaxis")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if let hookStatusMessage {
                        Text(hookStatusMessage)
                            .font(.caption)
                            .foregroundStyle(hookStatusIsError ? .red : .green)
                            .lineLimit(2)
                    }
                }
            }

            Section("Local Hook Listener") {
                LabeledContent("Endpoint") {
                    HStack(spacing: 8) {
                        Text("http://127.0.0.1:\(controller.hookPort)/hook")
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        CopyablePillButton(
                            label: "Copy",
                            copiedLabel: "Copied",
                            valueToCopy: "http://127.0.0.1:\(controller.hookPort)/hook"
                        )
                    }
                }
                Text("Bound strictly to loopback (127.0.0.1) so Antigravity, Codex, and Claude Code hooks can emit exact status events without exposing an unauthenticated network port.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Shell Helper (Scripts/akibaru-notify)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        CopyablePillButton(label: "Copy Snippet", copiedLabel: "Copied", valueToCopy: shellSnippet)
                    }
                    Text(shellSnippet)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Direct HTTP POST Example")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        CopyablePillButton(label: "Copy cURL", copiedLabel: "Copied", valueToCopy: curlSnippet)
                    }
                    Text(curlSnippet)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Pairing & Security Tab

    private var securityTab: some View {
        Form {
            Section("Startup & Background") {
                Toggle("Launch AkibaruHost at Login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))
                .disabled(!launchAtLogin.isBundledApp)

                if let msg = launchAtLogin.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Pairing & Authentication") {
                LabeledContent("Host Name", value: controller.hostName)
                LabeledContent("Preferred Address") {
                    HStack(spacing: 8) {
                        Text("\(controller.addressInfo.address):\(controller.port)")
                            .font(.system(.body, design: .monospaced))
                        CopyablePillButton(
                            label: "Copy",
                            copiedLabel: "Copied",
                            valueToCopy: "\(controller.addressInfo.address):\(controller.port)"
                        )
                    }
                }
                LabeledContent(
                    "Network Interface",
                    value: controller.addressInfo.isTailscale
                        ? "Tailscale (\(controller.addressInfo.interfaceName))"
                        : controller.addressInfo.interfaceName
                )

                HStack {
                    Button("Rotate Pairing Token", role: .destructive) {
                        controller.rotatePairingToken()
                    }
                    Text("Existing paired devices will need to re-scan the QR code.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Diagnostics Tab

    private var diagnosticsTab: some View {
        let filteredLogs = controller.recentLogs.filter { entry in
            guard let min = selectedLogFilter.minLevel else { return true }
            return entry.level >= min
        }

        return VStack(alignment: .leading, spacing: 12) {
            // Permissions card
            VStack(spacing: 8) {
                permissionRow(
                    title: "Screen Recording",
                    subtitle: "Required for ScreenCaptureKit H.264 streaming",
                    granted: controller.screenRecordingGranted,
                    onRequest: { controller.requestScreenRecordingPermission() }
                )
                Divider()
                permissionRow(
                    title: "Accessibility",
                    subtitle: "Required for remote mouse, trackpad & keyboard control",
                    granted: controller.accessibilityGranted,
                    onRequest: { controller.requestAccessibilityPermission() }
                )
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            .specularCard(cornerRadius: 12)

            // Log file & diagnostics URL row
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Structured JSONL Log File")
                        .font(.caption.weight(.semibold))
                    Text(AkibaruLogger.defaultLogFileURL.path)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Spacer()

                Button("Reveal in Finder") {
                    let url = AkibaruLogger.defaultLogFileURL
                    if FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        NSWorkspace.shared.open(url.deletingLastPathComponent())
                    }
                }
                .controlSize(.small)

                CopyablePillButton(
                    label: "Health URL",
                    copiedLabel: "Copied",
                    valueToCopy: "http://127.0.0.1:\(controller.hookPort)/health",
                    systemImage: "heart.text.square"
                )
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            .specularCard(cornerRadius: 12)

            // Filter bar + refresh
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(LogFilterOption.allCases) { option in
                        let isSelected = selectedLogFilter == option
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                selectedLogFilter = option
                            }
                        } label: {
                            Text(option.rawValue)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(Color.accentColor.opacity(0.20))
                                            .matchedGeometryEffect(id: "logFilterPill", in: filterNamespace)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

                Spacer()

                Text("\(filteredLogs.count) entries")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())

                Button {
                    controller.refreshDiagnostics()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .controlSize(.small)
            }

            // Live structured log viewer
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if filteredLogs.isEmpty {
                        Text("No log entries match this filter.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    } else {
                        ForEach(filteredLogs.reversed()) { entry in
                            HStack(alignment: .top, spacing: 6) {
                                Text(entry.level.rawValue.uppercased())
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(logColor(entry.level))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(logColor(entry.level).opacity(0.15)))

                                Text(entry.category.rawValue)
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)

                                Text(entry.message)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 1)
                        }
                    }
                }
                .padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.07)))
            .specularCard(cornerRadius: 10)
        }
    }

    private func permissionRow(
        title: String,
        subtitle: String,
        granted: Bool,
        onRequest: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            BreathingStatusDot(
                color: granted ? .green : .orange,
                isPulsing: !granted,
                size: 8
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("Granted", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.green.opacity(0.14)))
            } else {
                Button("Grant Access", action: onRequest)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }

    private func logColor(_ level: LogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func loadAPNsConfig() {
        let cfg = controller.apnsClient.currentConfiguration()
        keyID = cfg.keyID
        teamID = cfg.teamID
        bundleID = cfg.bundleID
        p8PEM = cfg.p8PrivateKeyPEM
        useSandbox = cfg.useSandboxByDefault
    }

    private func saveAPNsConfig() {
        let cfg = APNsConfiguration(
            p8PrivateKeyPEM: p8PEM,
            keyID: keyID.trimmingCharacters(in: .whitespacesAndNewlines),
            teamID: teamID.trimmingCharacters(in: .whitespacesAndNewlines),
            bundleID: bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
            useSandboxByDefault: useSandbox
        )
        do {
            try controller.apnsClient.updateConfiguration(cfg)
            isError = false
            saveMessage = cfg.isConfigured ? "Saved & verified .p8 key" : "Cleared APNs config"
        } catch {
            isError = true
            saveMessage = error.localizedDescription
        }
    }

    private func importP8File() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "p8") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url,
           let contents = try? String(contentsOf: url, encoding: .utf8) {
            p8PEM = contents
        }
    }

    private func refreshHookStatuses() {
        codexInstalled = controller.hookInstaller.isCodexHookInstalled
        antigravityInstalled = controller.hookInstaller.isAntigravityHookInstalled
    }

    private func toggleCodexHook() {
        do {
            if codexInstalled {
                try controller.hookInstaller.uninstallCodexHook()
                hookStatusMessage = "Removed Codex hook"
            } else {
                try controller.hookInstaller.installCodexHook()
                hookStatusMessage = "Installed Codex hook & akibaru-notify"
            }
            hookStatusIsError = false
            refreshHookStatuses()
        } catch {
            hookStatusIsError = true
            hookStatusMessage = error.localizedDescription
        }
    }

    private func toggleAntigravityHook() {
        do {
            if antigravityInstalled {
                try controller.hookInstaller.uninstallAntigravityHook()
                hookStatusMessage = "Removed Antigravity hook"
            } else {
                try controller.hookInstaller.installAntigravityHook()
                hookStatusMessage = "Installed Antigravity hook & akibaru-notify"
            }
            hookStatusIsError = false
            refreshHookStatuses()
        } catch {
            hookStatusIsError = true
            hookStatusMessage = error.localizedDescription
        }
    }

    private func sendTestHook() {
        Task {
            do {
                try await controller.hookInstaller.sendTestHook(port: controller.hookPort)
                hookStatusIsError = false
                hookStatusMessage = "Test hook delivered to 127.0.0.1:\(controller.hookPort)/hook"
            } catch {
                hookStatusIsError = true
                hookStatusMessage = "Test hook failed: \(error.localizedDescription)"
            }
        }
    }

    private func publishDemoWidget() {
        do {
            let demo = try controller.publishDemoWidget()
            hookStatusIsError = false
            hookStatusMessage = "Published '\(demo.title)' (v\(demo.version)) to iPhone!"
        } catch {
            hookStatusIsError = true
            hookStatusMessage = "Failed: \(error.localizedDescription)"
        }
    }
}
