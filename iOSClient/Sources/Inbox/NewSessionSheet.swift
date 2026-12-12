import SharedKit
import SwiftUI

struct NewSessionSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPreset: AgentPreset = .codex
    @State private var sessionName: String = ""
    @State private var workingDirectory: String

    var onCreate: (_ name: String?, _ preset: AgentPreset, _ workingDirectory: String?) -> Void

    init(
        initialWorkingDirectory: String = "",
        onCreate: @escaping (_ name: String?, _ preset: AgentPreset, _ workingDirectory: String?) -> Void
    ) {
        _workingDirectory = State(initialValue: initialWorkingDirectory)
        self.onCreate = onCreate
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Preset") {
                    ForEach(AgentPreset.allCases) { preset in
                        Button {
                            Haptics.selection()
                            selectedPreset = preset
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: iconName(for: preset))
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.tint)
                                    .frame(width: 24)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.displayName)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("Runs `\(preset.command)` inside tmux")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if selectedPreset == preset {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .tint(.primary)
                    }
                }

                Section("Options") {
                    TextField("Session Name (e.g. \(selectedPreset.defaultSessionPrefix)-1)", text: $sessionName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField("Working Directory (e.g. ~/Projects/app)", text: $workingDirectory)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("New Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Launch") {
                        Haptics.notification(.success)
                        onCreate(sessionName, selectedPreset, workingDirectory)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func iconName(for preset: AgentPreset) -> String {
        switch preset {
        case .codex: return "sparkles"
        case .antigravity: return "bolt.horizontal"
        case .claude: return "asterisk"
        case .shell: return "terminal"
        }
    }
}
