import SwiftUI
import AppKit
import SharedKit

/// Control Center-inspired Menu Bar popover displaying live server status,
/// quick-control tiles, QR pairing card, and hover-reactive tmux sessions.
public struct MenuBarPopoverView: View {
    @ObservedObject var controller: HostController
    @ObservedObject var keepAwake: KeepAwakeManager
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showQRCode: Bool = true
    @State private var refreshSpinCount: Int = 0

    public init(controller: HostController) {
        self.controller = controller
        self.keepAwake = controller.keepAwake
    }

    public var body: some View {
        ZStack {
            VisualEffectBackground(material: .popover, blendingMode: .behindWindow)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                heroHeaderCard
                controlCenterGrid
                pairingCard
                sessionsCard
                footerBar
            }
            .padding(14)
        }
        .frame(width: 356)
    }

    // MARK: - Hero Header Card

    private var heroHeaderCard: some View {
        HStack(spacing: 10) {
            BreathingStatusDot(
                color: controller.isServerRunning ? .green : .red,
                isPulsing: controller.isServerRunning,
                size: 9
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("AkibaruHost")
                        .font(.system(size: 14.5, weight: .semibold))

                    if controller.isScreenStreaming {
                        HStack(spacing: 4) {
                            BreathingStatusDot(color: .red, isPulsing: true, size: 5)
                            Text("LIVE")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.red)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.red.opacity(0.18)))
                        .transition(.scale.combined(with: .opacity))
                    }
                }

                if controller.isServerRunning {
                    HStack(spacing: 4) {
                        Text("Port \(controller.port)")
                        Text("•")
                        Text("\(controller.connectedClients)")
                            .contentTransition(.numericText())
                        Text(controller.connectedClients == 1 ? "client" : "clients")
                        Text("•")
                        Text("\(controller.sessions.count)")
                            .contentTransition(.numericText())
                        Text(controller.sessions.count == 1 ? "session" : "sessions")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: controller.connectedClients)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: controller.sessions.count)
                } else {
                    Text(controller.serverError ?? "Server stopped")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                refreshSpinCount += 1
                controller.refreshNetworkAndSessions()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : refreshSpinCount)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(SpringTileButtonStyle())
            .help("Refresh network address and tmux sessions")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            AuroraHeaderBackground(
                isLive: controller.isScreenStreaming,
                isRunning: controller.isServerRunning
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        )
        .specularCard(cornerRadius: 14, accentTint: controller.isScreenStreaming ? .red : .blue)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: controller.isScreenStreaming)
    }

    // MARK: - 2-Column Control Center Grid

    private var controlCenterGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ControlCenterTile(
                title: "Keep Awake",
                subtitle: keepAwake.isEnabled ? "Active" : "Off",
                systemImage: keepAwake.isEnabled ? "bolt.fill" : "bolt.slash",
                tint: .orange,
                isActive: keepAwake.isEnabled
            ) {
                keepAwake.toggle()
            }

            ControlCenterTile(
                title: "Screen Stream",
                subtitle: controller.isScreenStreaming
                    ? "Streaming"
                    : (controller.screenRecordingGranted ? "Ready" : "Needs Access"),
                systemImage: "display",
                tint: controller.isScreenStreaming ? .red : .blue,
                isActive: controller.isScreenStreaming || controller.screenRecordingGranted
            ) {
                if !controller.screenRecordingGranted {
                    controller.requestScreenRecordingPermission()
                } else {
                    openSettingsWindow()
                }
            }

            ControlCenterTile(
                title: "APNs Push",
                subtitle: controller.apnsClient.isConfigured
                    ? "\(controller.registeredDeviceCount) iPhone\(controller.registeredDeviceCount == 1 ? "" : "s")"
                    : "Not Configured",
                systemImage: controller.apnsClient.isConfigured ? "bell.badge.fill" : "bell.slash",
                tint: .indigo,
                isActive: controller.apnsClient.isConfigured
            ) {
                openSettingsWindow()
            }

            ControlCenterTile(
                title: "Diagnostics",
                subtitle: (controller.screenRecordingGranted && controller.accessibilityGranted)
                    ? "All Ready"
                    : "Check Perms",
                systemImage: "stethoscope",
                tint: .teal,
                isActive: controller.screenRecordingGranted && controller.accessibilityGranted
            ) {
                openSettingsWindow()
            }
        }
    }

    // MARK: - QR Pairing Card

    private var pairingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(
                    controller.addressInfo.isTailscale ? "Tailscale" : "LAN (\(controller.addressInfo.interfaceName))",
                    systemImage: controller.addressInfo.isTailscale ? "network.badge.shield.half.filled" : "wifi"
                )
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(controller.addressInfo.isTailscale ? Color.blue : Color.secondary)

                Spacer()

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        showQRCode.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(showQRCode ? "Hide QR" : "Show QR")
                        Image(systemName: showQRCode ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                Text("\(controller.addressInfo.address):\(controller.port)")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)

                Spacer()

                if let pairingURL = controller.pairingPayload.pairingURL?.absoluteString {
                    CopyablePillButton(
                        label: "Copy URI",
                        copiedLabel: "Copied",
                        valueToCopy: pairingURL,
                        systemImage: "link"
                    )
                }
            }

            if showQRCode, let qrImage = controller.qrCodeImage {
                VStack(spacing: 6) {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 146, height: 146)
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white)
                                .shadow(color: Color.black.opacity(0.20), radius: 8, x: 0, y: 3)
                        )

                    Text("Scan in Akibaru iPhone app to pair")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            SpecularShimmerBorder(
                cornerRadius: 14,
                accent: controller.addressInfo.isTailscale ? .blue : .indigo
            )
        )
    }

    // MARK: - Active Sessions Card

    private var sessionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 5) {
                    Text("Active Sessions")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("\(controller.sessions.count)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.10)))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Menu {
                    ForEach(AgentPreset.allCases) { preset in
                        Button {
                            controller.createSession(preset: preset)
                        } label: {
                            Label("New \(preset.displayName)", systemImage: presetIcon(preset))
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text("New")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                    .foregroundStyle(Color.accentColor)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if !controller.tmuxAvailable {
                Label("tmux not found. Install via `brew install tmux`.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .padding(.vertical, 4)
            } else if controller.sessions.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .foregroundStyle(.tertiary)
                    Text("No active tmux sessions")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 10)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(controller.sessions) { session in
                            SessionRowView(
                                session: session,
                                statusColor: statusColor(session.status),
                                presetIcon: presetIcon(session.preset)
                            ) {
                                controller.killSession(name: session.name)
                            }
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .top)),
                                removal: .opacity.combined(with: .scale(scale: 0.95))
                            ))
                        }
                    }
                }
                .frame(maxHeight: 155)
                .animation(.spring(response: 0.35, dampingFraction: 0.82), value: controller.sessions)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .specularCard(cornerRadius: 14)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack {
            Button {
                openSettingsWindow()
            } label: {
                Label("Settings…", systemImage: "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()

            Button("Quit AkibaruHost") {
                controller.stopServices()
                NSApplication.shared.terminate(nil)
            }
            .font(.system(size: 11.5))
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    private func openSettingsWindow() {
        openSettings()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func statusColor(_ status: AgentStatus) -> Color {
        switch status {
        case .running: return .green
        case .waitingForInput: return .orange
        case .done: return .blue
        case .error: return .red
        case .idle: return .gray
        }
    }

    private func presetIcon(_ preset: AgentPreset) -> String {
        switch preset {
        case .codex: return "sparkles"
        case .antigravity: return "cpu"
        case .claude: return "asterisk"
        case .shell: return "terminal"
        }
    }
}

// MARK: - Hover-Reactive Session Row

private struct SessionRowView: View {
    let session: TmuxSession
    let statusColor: Color
    let presetIcon: String
    let onKill: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            BreathingStatusDot(
                color: statusColor,
                isPulsing: session.status == .waitingForInput || session.status == .running || session.status == .error,
                size: 7
            )

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(session.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)

                    HStack(spacing: 3) {
                        Image(systemName: presetIcon)
                            .font(.system(size: 8.5))
                        Text(session.preset.command)
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.09)))
                    .foregroundStyle(.secondary)
                }

                if let snippet = session.lastPromptSnippet, !snippet.isEmpty {
                    Text(snippet)
                        .font(.system(size: 10.5))
                        .foregroundStyle(session.status.needsAttention ? statusColor : .secondary)
                        .lineLimit(1)
                } else {
                    Text(session.status.displayName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            Button(action: onKill) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(isHovered ? Color.red.opacity(0.85) : Color.secondary.opacity(0.45))
            }
            .buttonStyle(.plain)
            .opacity(isHovered ? 1.0 : 0.45)
            .help("Kill tmux session \(session.name)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.09) : Color.clear)
        )
        .offset(x: isHovered ? 2 : 0)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
