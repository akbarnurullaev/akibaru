import SwiftUI
import UIKit

/// Native iOS Reader / Copy sheet for `tmux` scrollback captured via `ClientMessage.capturePane`.
/// Supports native iOS text selection, clickable URLs, search highlighting, and 1-tap Copy All.
struct TerminalReaderSheet: View {
    @Environment(\.dismiss) private var dismiss

    let sessionName: String
    let content: String?
    let isLoading: Bool
    var onRefresh: () -> Void

    @State private var searchQuery: String = ""
    @State private var copiedFeedback: Bool = false

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && content == nil {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Capturing scrollback…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let content, !content.isEmpty {
                    SelectableMonospaceTextView(text: content, searchQuery: searchQuery)
                        .ignoresSafeArea(.container, edges: .bottom)
                } else {
                    ContentUnavailableView(
                        "No Output Captured",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("The tmux pane currently has no captured scrollback text.")
                    )
                }
            }
            .navigationTitle("Reader · \(sessionName)")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search output")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Haptics.impact(.light)
                        onRefresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)

                    Button {
                        guard let content, !content.isEmpty else { return }
                        UIPasteboard.general.string = content
                        Haptics.notification(.success)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedFeedback = false
                        }
                    } label: {
                        Label(
                            copiedFeedback ? "Copied" : "Copy All",
                            systemImage: copiedFeedback ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .disabled(content?.isEmpty ?? true)
                }
            }
        }
    }
}

private struct SelectableMonospaceTextView: UIViewRepresentable {
    let text: String
    let searchQuery: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.dataDetectorTypes = [.link]
        textView.backgroundColor = .systemBackground
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 24, right: 10)
        textView.alwaysBounceVertical = true
        applyStyledText(to: textView)
        context.coordinator.lastText = text
        context.coordinator.lastQuery = searchQuery

        // Auto-scroll to bottom on initial load so latest agent output is immediately visible
        DispatchQueue.main.async {
            let length = (textView.text as NSString).length
            if length > 0 {
                textView.scrollRangeToVisible(NSRange(location: max(length - 1, 0), length: 1))
            }
        }
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        guard context.coordinator.lastText != text || context.coordinator.lastQuery != searchQuery else {
            return
        }
        let textChanged = context.coordinator.lastText != text
        context.coordinator.lastText = text
        context.coordinator.lastQuery = searchQuery
        applyStyledText(to: uiView)

        if let firstMatch = firstMatchRange(in: text, query: searchQuery) {
            uiView.scrollRangeToVisible(firstMatch)
        } else if textChanged {
            let length = (uiView.text as NSString).length
            if length > 0 {
                uiView.scrollRangeToVisible(NSRange(location: max(length - 1, 0), length: 1))
            }
        }
    }

    private func applyStyledText(to textView: UITextView) {
        let baseFont = UIFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: baseFont,
                .foregroundColor: UIColor.label
            ]
        )

        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            let nsText = text as NSString
            var searchRange = NSRange(location: 0, length: nsText.length)
            while searchRange.location < nsText.length {
                let found = nsText.range(of: trimmedQuery, options: [.caseInsensitive], range: searchRange)
                if found.location == NSNotFound { break }
                attributed.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.35), range: found)
                let nextLocation = found.location + max(found.length, 1)
                searchRange = NSRange(location: nextLocation, length: nsText.length - nextLocation)
            }
        }

        textView.attributedText = attributed
    }

    private func firstMatchRange(in text: String, query: String) -> NSRange? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let found = (text as NSString).range(of: trimmed, options: [.caseInsensitive])
        return found.location == NSNotFound ? nil : found
    }

    final class Coordinator {
        var lastText: String = ""
        var lastQuery: String = ""
    }
}
