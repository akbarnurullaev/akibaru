import SwiftUI
import UIKit

struct DebugLogsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var logger = AkibaruLogger.shared

    enum LevelFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case info = "Info+"
        case warning = "Warn+"
        case error = "Errors"

        var id: String { rawValue }

        var minimumLevel: AkibaruLogLevel? {
            switch self {
            case .all: return nil
            case .info: return .info
            case .warning: return .warning
            case .error: return .error
            }
        }
    }

    @State private var selectedFilter: LevelFilter = .all
    @State private var copiedFeedback = false

    private var filteredEntries: [AkibaruLogEntry] {
        let base: [AkibaruLogEntry]
        if let minLevel = selectedFilter.minimumLevel {
            base = logger.entries.filter { $0.level >= minLevel }
        } else {
            base = logger.entries
        }
        return base.reversed()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Level Filter", selection: $selectedFilter) {
                    ForEach(LevelFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 10)
                .onChange(of: selectedFilter) { _, _ in
                    Haptics.selection()
                }

                if filteredEntries.isEmpty {
                    ContentUnavailableView(
                        "No Log Entries",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("Connection, PTY, APNs, and screen stream events will appear here.")
                    )
                } else {
                    List(filteredEntries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(entry.level.label)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(levelColor(entry.level).opacity(0.14), in: Capsule())
                                    .foregroundStyle(levelColor(entry.level))

                                Text(entry.category.rawValue.uppercased())
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)

                                Spacer()

                                Text(entry.timestamp, format: .dateTime.hour().minute().second())
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }

                            Text(entry.message)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 2)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Debug Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        let text = logger.exportText(minimumLevel: selectedFilter.minimumLevel)
                        UIPasteboard.general.string = text
                        Haptics.notification(.success)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedFeedback = false
                        }
                    } label: {
                        Label(
                            copiedFeedback ? "Copied" : "Copy",
                            systemImage: copiedFeedback ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .disabled(filteredEntries.isEmpty)

                    Button(role: .destructive) {
                        Haptics.notification(.warning)
                        logger.clear()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(logger.entries.isEmpty)
                }
            }
        }
    }

    private func levelColor(_ level: AkibaruLogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }
}
