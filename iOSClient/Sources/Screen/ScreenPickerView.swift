import SharedKit
import SwiftUI

struct ScreenPickerView: View {
    @ObservedObject var connection: AkibaruConnection
    var onShowDebugLogs: () -> Void
    var onSelectTarget: ((ScreenTarget) -> Void)?

    private var displays: [ScreenTarget] {
        connection.screenTargets.filter { $0.kind == .display }
    }

    private var windows: [ScreenTarget] {
        connection.screenTargets.filter { $0.kind == .window }
    }

    var body: some View {
        List {
            if let error = connection.lastErrorMessage {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(error)
                            .font(.footnote)
                        Spacer()
                        Button {
                            connection.lastErrorMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if connection.isLoadingScreenTargets && connection.screenTargets.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Loading displays and windows…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if connection.screenTargets.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("No Displays or Windows", systemImage: "display")
                    } description: {
                        Text("Grant Screen Recording permission to AkibaruHost on your Mac, then tap Refresh.")
                    } actions: {
                        Button("Refresh") {
                            connection.listScreenTargets()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!connection.state.isConnected)
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                if !displays.isEmpty {
                    Section("Mac Displays") {
                        ForEach(displays) { target in
                            Button {
                                Haptics.impact(.light)
                                startTarget(target)
                            } label: {
                                targetRow(target)
                            }
                            .tint(.primary)
                        }
                    }
                }

                if !windows.isEmpty {
                    Section("Open Windows") {
                        ForEach(windows) { target in
                            Button {
                                Haptics.impact(.light)
                                startTarget(target)
                            } label: {
                                targetRow(target)
                            }
                            .tint(.primary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            connection.listScreenTargets()
        }
        .navigationTitle("Mac Screen")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    onShowDebugLogs()
                } label: {
                    Image(systemName: "ladybug")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    connection.listScreenTargets()
                } label: {
                    if connection.isLoadingScreenTargets {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(!connection.state.isConnected)
            }
        }
        .onAppear {
            if connection.state.isConnected {
                connection.listScreenTargets()
            }
        }
        .onChange(of: connection.state.isConnected) { _, isConnected in
            if isConnected {
                connection.listScreenTargets()
            }
        }
    }

    private func startTarget(_ target: ScreenTarget) {
        if let onSelectTarget {
            onSelectTarget(target)
        } else {
            connection.startScreenStream(target: target)
        }
    }

    @ViewBuilder
    private func targetRow(_ target: ScreenTarget) -> some View {
        HStack(spacing: 12) {
            Image(systemName: target.kind == .display ? "display" : "macwindow")
                .font(.body.weight(.medium))
                .foregroundStyle(.tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(target.displayTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if case .display(_, _, _, _, let isMain) = target, isMain {
                        Text("Main")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(.tint)
                    }
                }

                HStack(spacing: 6) {
                    if case .window(_, _, let appName, _, _, _) = target {
                        Text(appName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                    }
                    Text("\(target.width) × \(target.height)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}
