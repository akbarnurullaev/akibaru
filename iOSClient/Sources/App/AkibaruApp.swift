import SharedKit
import SwiftUI

@main
struct AkibaruApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var connection = AkibaruConnection.shared
    @State private var replacementPairing: PairingPayload?

    var body: some Scene {
        WindowGroup {
            Group {
                if connection.pairing == nil {
                    PairingView(connection: connection)
                } else {
                    MainTabView(connection: connection)
                }
            }
            .onOpenURL { url in
                guard let payload = PairingPayload(url: url) else { return }
                if connection.pairing == nil {
                    connection.pair(with: payload)
                } else {
                    // Akibaru Guard: a link must never silently swap your Mac for someone else's
                    // (a fake host could then send fake approval cards).
                    replacementPairing = payload
                }
            }
            .alert(
                "Replace your paired Mac?",
                isPresented: Binding(
                    get: { replacementPairing != nil },
                    set: { if !$0 { replacementPairing = nil } }
                ),
                presenting: replacementPairing
            ) { payload in
                Button("Replace", role: .destructive) {
                    connection.pair(with: payload)
                }
                Button("Cancel", role: .cancel) {}
            } message: { payload in
                Text("A link wants to pair this phone with \(payload.hostName) (\(payload.host)). Only continue if you scanned this code yourself.")
            }
        }
    }
}

private struct MainTabView: View {
    @ObservedObject var connection: AkibaruConnection
    @State private var selectedTab: Int = 2
    @State private var showingDebugLogs = false

    var body: some View {
        TabView(selection: $selectedTab) {
            GuardView(connection: connection)
                .tabItem {
                    Label("Guard", systemImage: "checkmark.shield")
                }
                .badge(connection.pendingApprovals.count + connection.pausedSessions.count)
                .tag(2)

            SessionInboxView(
                connection: connection,
                onShowDebugLogs: { showingDebugLogs = true }
            )
            .tabItem {
                Label("Agents", systemImage: "terminal")
            }
            .badge(connection.attentionSessions.count)
            .tag(0)

            Group {
                if let activeStream = connection.activeScreenStream {
                    RemoteScreenView(connection: connection, stream: activeStream)
                } else {
                    NavigationStack {
                        ScreenPickerView(
                            connection: connection,
                            onShowDebugLogs: { showingDebugLogs = true }
                        )
                    }
                }
            }
            .tabItem {
                Label("Mac Screen", systemImage: "display")
            }
            .tag(1)
        }
        .sheet(isPresented: $showingDebugLogs) {
            DebugLogsView()
        }
        .onChange(of: connection.activeSessionName) { _, newValue in
            if newValue != nil {
                selectedTab = 0
            }
        }
    }
}
