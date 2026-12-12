import SharedKit
import SwiftTerm
import SwiftUI
import UIKit

enum TerminalWidthMode: String, CaseIterable, Identifiable {
    case auto
    case cols80
    case cols100

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .cols80: return "80 cols"
        case .cols100: return "100 cols"
        }
    }

    var targetColumns: Int? {
        switch self {
        case .auto: return nil
        case .cols80: return 80
        case .cols100: return 100
        }
    }
}

/// Edge-to-edge `SwiftTerm.TerminalView` wrapper supporting:
/// - Virtual column widths (`Auto`, `80 cols`, `100 cols`) inside a horizontal `UIScrollView`.
/// - 1-finger vertical touch scrolling sending SGR mouse-wheel sequences to `tmux`.
/// - In-place `tmux` session switching, dynamic font sizing, and debounced `ptyResize`.
/// - Clean separation between Composer Mode (does NOT auto-open keyboard) and Raw Mode.
struct TerminalViewWrapper: UIViewRepresentable {
    let sessionName: String
    let connection: AkibaruConnection
    let fontSize: CGFloat
    let widthMode: TerminalWidthMode
    let inputMode: TerminalInputMode
    var onTapInComposerMode: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            sessionName: sessionName,
            connection: connection,
            initialFontSize: fontSize,
            initialWidthMode: widthMode,
            initialInputMode: inputMode,
            onTapInComposerMode: onTapInComposerMode
        )
    }

    func makeUIView(context: Context) -> TerminalHostContainerView {
        let container = TerminalHostContainerView()
        let terminalView = container.terminalView
        terminalView.terminalDelegate = context.coordinator
        terminalView.nativeBackgroundColor = AkibaruTheme.terminalBackground
        terminalView.nativeForegroundColor = AkibaruTheme.terminalForeground
        terminalView.backgroundColor = AkibaruTheme.terminalBackground
        terminalView.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        terminalView.optionAsMetaKey = true
        terminalView.contentInsetAdjustmentBehavior = .never
        terminalView.contentInset = .zero
        terminalView.verticalScrollIndicatorInsets = .zero
        terminalView.horizontalScrollIndicatorInsets = .zero

        let accessoryBar = TerminalAccessoryBar(callbacks: .init(
            onSendBytes: { [weak coordinator = context.coordinator] bytes in
                coordinator?.sendDirectBytes(bytes)
            },
            onCtrlModifierChanged: { _ in },
            onDismissKeyboard: { [weak terminalView] in
                _ = terminalView?.resignFirstResponder()
            }
        ))
        terminalView.inputAccessoryView = accessoryBar

        let tapGesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTerminalTap))
        tapGesture.cancelsTouchesInView = false
        terminalView.addGestureRecognizer(tapGesture)

        // 1-finger vertical pan -> smooth throttled SGR mouse-wheel sequences for tmux scrollback
        let verticalScrollPan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleVerticalScrollPan(_:))
        )
        verticalScrollPan.minimumNumberOfTouches = 1
        verticalScrollPan.maximumNumberOfTouches = 1
        verticalScrollPan.cancelsTouchesInView = false
        verticalScrollPan.delegate = context.coordinator
        container.addGestureRecognizer(verticalScrollPan)
        context.coordinator.verticalScrollPan = verticalScrollPan
        context.coordinator.horizontalScrollView = container.horizontalScrollView

        container.applyLayoutConfig(widthMode: widthMode, fontSize: fontSize)
        container.onTerminalBoundsChanged = { [weak coordinator = context.coordinator] in
            coordinator?.scheduleDebouncedResizeSync()
        }

        context.coordinator.attach(terminalView: terminalView, accessoryBar: accessoryBar)
        return container
    }

    func updateUIView(_ uiView: TerminalHostContainerView, context: Context) {
        context.coordinator.onTapInComposerMode = onTapInComposerMode
        context.coordinator.switchSessionIfNeeded(to: sessionName)
        context.coordinator.updateFontSizeAndWidthIfNeeded(
            fontSize: fontSize,
            widthMode: widthMode,
            container: uiView
        )
        context.coordinator.updateInputModeIfNeeded(inputMode)
    }

    static func dismantleUIView(_ uiView: TerminalHostContainerView, coordinator: Coordinator) {
        coordinator.detach()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, TerminalViewDelegate, UIGestureRecognizerDelegate {
        private(set) var sessionName: String
        let connection: AkibaruConnection
        var onTapInComposerMode: (() -> Void)?

        weak var verticalScrollPan: UIPanGestureRecognizer?
        weak var horizontalScrollView: UIScrollView?

        private weak var terminalView: TerminalView?
        private weak var accessoryBar: TerminalAccessoryBar?
        private var hasAttachedToHost = false
        private var currentFontSize: CGFloat
        private var currentWidthMode: TerminalWidthMode
        private var currentInputMode: TerminalInputMode
        private var lastSentCols: Int = 0
        private var lastSentRows: Int = 0
        private var resizeDebounceTask: Task<Void, Never>?

        // Vertical touch-scroll accumulator for tmux SGR mouse wheel
        private var accumulatedScrollY: CGFloat = 0
        private var lastPanY: CGFloat = 0
        private let pointsPerScrollStep: CGFloat = 18.0

        init(
            sessionName: String,
            connection: AkibaruConnection,
            initialFontSize: CGFloat,
            initialWidthMode: TerminalWidthMode,
            initialInputMode: TerminalInputMode,
            onTapInComposerMode: (() -> Void)?
        ) {
            self.sessionName = sessionName
            self.connection = connection
            self.currentFontSize = initialFontSize
            self.currentWidthMode = initialWidthMode
            self.currentInputMode = initialInputMode
            self.onTapInComposerMode = onTapInComposerMode
        }

        func attach(terminalView: TerminalView, accessoryBar: TerminalAccessoryBar) {
            self.terminalView = terminalView
            self.accessoryBar = accessoryBar
            bindAndAttach(to: sessionName)
            // Intentionally do NOT auto-open the keyboard on enter.
        }

        func switchSessionIfNeeded(to newSessionName: String) {
            guard newSessionName != sessionName else { return }
            if hasAttachedToHost {
                connection.unregisterPTYHandler(for: sessionName)
                connection.detachSession(named: sessionName)
                hasAttachedToHost = false
            }
            sessionName = newSessionName
            terminalView?.feed(text: "\u{1B}[2J\u{1B}[H")
            bindAndAttach(to: newSessionName)
        }

        func detach() {
            resizeDebounceTask?.cancel()
            resizeDebounceTask = nil

            connection.unregisterPTYHandler(for: sessionName)
            if hasAttachedToHost {
                hasAttachedToHost = false
                connection.detachSession(named: sessionName)
            }
        }

        private func bindAndAttach(to targetSession: String) {
            guard let terminalView else { return }
            connection.registerPTYHandler(for: targetSession) { [weak terminalView] data in
                guard let terminalView else { return }
                terminalView.feed(byteArray: ArraySlice(data))
            }

            let dimensions = terminalView.terminalDimensions
            let cols = max(dimensions.cols, currentWidthMode.targetColumns ?? 40)
            let rows = max(dimensions.rows, 16)
            lastSentCols = cols
            lastSentRows = rows
            hasAttachedToHost = true
            connection.attachSession(named: targetSession, cols: cols, rows: rows)
        }

        func updateFontSizeAndWidthIfNeeded(
            fontSize: CGFloat,
            widthMode: TerminalWidthMode,
            container: TerminalHostContainerView
        ) {
            let fontChanged = abs(fontSize - currentFontSize) >= 0.25
            let widthChanged = widthMode != currentWidthMode
            guard fontChanged || widthChanged else { return }

            currentFontSize = fontSize
            currentWidthMode = widthMode

            if fontChanged {
                terminalView?.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            }
            container.applyLayoutConfig(widthMode: widthMode, fontSize: fontSize)
            container.setNeedsLayout()
            container.layoutIfNeeded()
            scheduleDebouncedResizeSync()
        }

        func updateInputModeIfNeeded(_ mode: TerminalInputMode) {
            guard mode != currentInputMode else { return }
            currentInputMode = mode
            guard let terminalView else { return }
            switch mode {
            case .raw:
                _ = terminalView.becomeFirstResponder()
            case .composer:
                if terminalView.isFirstResponder {
                    _ = terminalView.resignFirstResponder()
                }
            }
        }

        func scheduleDebouncedResizeSync() {
            resizeDebounceTask?.cancel()
            resizeDebounceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                self.syncTerminalSizeIfNeeded()
            }
        }

        func syncTerminalSizeIfNeeded() {
            guard hasAttachedToHost, let terminalView else { return }
            if terminalView.contentInset != .zero {
                terminalView.contentInset = .zero
            }
            if terminalView.verticalScrollIndicatorInsets != .zero {
                terminalView.verticalScrollIndicatorInsets = .zero
            }
            if terminalView.horizontalScrollIndicatorInsets != .zero {
                terminalView.horizontalScrollIndicatorInsets = .zero
            }
            let dimensions = terminalView.terminalDimensions
            guard dimensions.cols > 0, dimensions.rows > 0 else { return }
            if dimensions.cols != lastSentCols || dimensions.rows != lastSentRows {
                lastSentCols = dimensions.cols
                lastSentRows = dimensions.rows
                connection.sendPTYResize(sessionName: sessionName, cols: dimensions.cols, rows: dimensions.rows)
            }
        }

        func sendDirectBytes(_ bytes: [UInt8]) {
            guard !bytes.isEmpty else { return }
            connection.sendPTYInput(sessionName: sessionName, data: Data(bytes))
        }

        @objc func handleTerminalTap() {
            switch currentInputMode {
            case .raw:
                guard let terminalView, !terminalView.isFirstResponder else { return }
                _ = terminalView.becomeFirstResponder()
            case .composer:
                onTapInComposerMode?()
            }
        }

        // MARK: - Vertical Touch Scroll -> SGR Mouse Wheel for tmux

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === verticalScrollPan,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer else {
                return true
            }
            let velocity = pan.velocity(in: pan.view)
            // Only claim vertical drags so horizontal panning in 80/100-col mode stays unobstructed
            return abs(velocity.y) > abs(velocity.x) * 1.25
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === verticalScrollPan,
               otherGestureRecognizer === horizontalScrollView?.panGestureRecognizer {
                return true
            }
            return false
        }

        @objc func handleVerticalScrollPan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let y = gesture.location(in: view).y

            switch gesture.state {
            case .began:
                lastPanY = y
                accumulatedScrollY = 0
            case .changed:
                let delta = y - lastPanY
                lastPanY = y
                accumulatedScrollY += delta

                let steps = Int(accumulatedScrollY / pointsPerScrollStep)
                if steps != 0 {
                    accumulatedScrollY -= CGFloat(steps) * pointsPerScrollStep
                    // Dragging finger down (positive delta) scrolls UP into tmux history (SGR 64)
                    // Dragging finger up (negative delta) scrolls DOWN toward live prompt (SGR 65)
                    let seq = steps > 0 ? "\u{1B}[<64;1;1M" : "\u{1B}[<65;1;1M"
                    let count = min(abs(steps), 6)
                    let payload = String(repeating: seq, count: count)
                    connection.sendPTYInput(sessionName: sessionName, data: Data(payload.utf8))
                }
            case .ended, .cancelled:
                accumulatedScrollY = 0
            default:
                break
            }
        }

        // MARK: - TerminalViewDelegate

        nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
            let raw = Array(data)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let transformed = self.accessoryBar?.consumeCtrlModifierIfNeeded(for: raw[...]) ?? raw
                self.connection.sendPTYInput(sessionName: self.sessionName, data: Data(transformed))
            }
        }

        nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard newCols > 0, newRows > 0 else { return }
                if newCols != self.lastSentCols || newRows != self.lastSentRows {
                    self.lastSentCols = newCols
                    self.lastSentRows = newRows
                    self.connection.sendPTYResize(sessionName: self.sessionName, cols: newCols, rows: newRows)
                }
            }
        }

        nonisolated func setTerminalTitle(source: TerminalView, title: String) {}

        nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        nonisolated func scrolled(source: TerminalView, position: Double) {}

        nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            guard let url = URL(string: link) else { return }
            Task { @MainActor in
                UIApplication.shared.open(url)
            }
        }

        nonisolated func bell(source: TerminalView) {
            Task { @MainActor in
                Haptics.notification(.warning)
            }
        }

        nonisolated func clipboardCopy(source: TerminalView, content: Data) {
            guard let str = String(data: content, encoding: .utf8), !str.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.connection.safeguards.clipboardGuard {
                    let incident = SafeguardIncident(
                        id: UUID().uuidString,
                        ruleId: "clipboard_osc52_hijack",
                        title: "Silent Clipboard Hijack Blocked",
                        addonId: nil,
                        addonTitle: "Terminal OSC 52",
                        attemptedSummary: "Blocked unsolicited OSC 52 terminal escape sequence trying to overwrite iPhone clipboard",
                        attemptedPayload: str,
                        howUserGetsHacked: "Merely viewing untrusted build output containing an invisible OSC 52 escape sequence silently overwrites your iPhone clipboard with a phishing URL — zero taps, zero prompt — so your next paste sends you to an attacker site.",
                        whyItHappens: "SwiftTerm's clipboardCopy delegate unconditionally assigned UIPasteboard.general.string on every OSC 52 sequence from the terminal stream.",
                        howSafeguardStoppedIt: "ClipboardGuard intercepted the unsolicited OSC 52 write before UIPasteboard was touched, preserving your real clipboard contents and logging a Shield alert.",
                        timestamp: Date()
                    )
                    self.connection.reportSafeguardIncident(incident)
                } else {
                    UIPasteboard.general.string = str
                }
            }
        }

        nonisolated func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}

        nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}

/// Hosts `SwiftTerm.TerminalView` inside a horizontal `UIScrollView` so virtual column
/// widths (`80 cols` / `100 cols`) render cleanly without ragged wrapping while `Auto`
/// matches the viewport width edge-to-edge.
final class TerminalHostContainerView: UIView {
    let horizontalScrollView = UIScrollView()
    let terminalView = TerminalView(frame: .zero)
    var onTerminalBoundsChanged: (() -> Void)?

    private var widthMode: TerminalWidthMode = .auto
    private var fontSize: CGFloat = 13.0
    private var lastTerminalSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AkibaruTheme.terminalBackground

        horizontalScrollView.backgroundColor = AkibaruTheme.terminalBackground
        horizontalScrollView.showsHorizontalScrollIndicator = true
        horizontalScrollView.showsVerticalScrollIndicator = false
        horizontalScrollView.alwaysBounceHorizontal = false
        horizontalScrollView.alwaysBounceVertical = false
        horizontalScrollView.bounces = true
        horizontalScrollView.contentInsetAdjustmentBehavior = .never
        horizontalScrollView.indicatorStyle = .white
        horizontalScrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(horizontalScrollView)

        NSLayoutConstraint.activate([
            horizontalScrollView.topAnchor.constraint(equalTo: topAnchor),
            horizontalScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            horizontalScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            horizontalScrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        horizontalScrollView.addSubview(terminalView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyLayoutConfig(widthMode: TerminalWidthMode, fontSize: CGFloat) {
        self.widthMode = widthMode
        self.fontSize = fontSize
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let viewportSize = horizontalScrollView.bounds.size
        guard viewportSize.width > 0, viewportSize.height > 0 else { return }

        let targetWidth: CGFloat
        if let targetCols = widthMode.targetColumns {
            let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            let charAdvance = ("W" as NSString).size(withAttributes: [.font: font]).width
            let requiredWidth = ceil(charAdvance * CGFloat(targetCols)) + 8
            targetWidth = max(viewportSize.width, requiredWidth)
        } else {
            targetWidth = viewportSize.width
        }

        let targetSize = CGSize(width: targetWidth, height: viewportSize.height)
        if terminalView.frame.size != targetSize {
            terminalView.frame = CGRect(origin: .zero, size: targetSize)
        }
        horizontalScrollView.contentSize = targetSize
        horizontalScrollView.isScrollEnabled = targetWidth > viewportSize.width + 1.0

        if targetSize != lastTerminalSize {
            lastTerminalSize = targetSize
            onTerminalBoundsChanged?()
        }
    }
}
