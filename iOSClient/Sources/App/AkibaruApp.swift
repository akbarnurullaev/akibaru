import SharedKit
import SwiftUI

@main
struct AkibaruApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var connection = AkibaruConnection.shared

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
                if let payload = PairingPayload(url: url) {
                    connection.pair(with: payload)
                }
            }
        }
    }
}

private struct MainTabView: View {
    @ObservedObject var connection: AkibaruConnection
    @State private var selectedTab: Int = 0
    @State private var showingDebugLogs = false

    var body: some View {
        TabView(selection: $selectedTab) {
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
