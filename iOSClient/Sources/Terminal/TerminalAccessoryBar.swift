import UIKit

/// Native-style horizontally scrollable iOS keyboard accessory bar (`44pt` tall)
/// with adaptive system keycaps, immediate terminal keys, swipe-right power keys,
/// and a pinned trailing Dismiss Keyboard button.
final class TerminalAccessoryBar: UIInputView {
    struct Callbacks {
        var onSendBytes: ([UInt8]) -> Void
        var onCtrlModifierChanged: (Bool) -> Void
        var onDismissKeyboard: () -> Void
    }

    private var callbacks: Callbacks
    private let scrollView = KeycapScrollView()
    private let stackView = UIStackView()
    private let trailingContainer = UIView()
    private var ctrlButton: UIButton?

    private(set) var isCtrlActive: Bool = false {
        didSet {
            updateCtrlButtonAppearance()
            callbacks.onCtrlModifierChanged(isCtrlActive)
        }
    }

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
        let frame = CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 44)
        super.init(frame: frame, inputViewStyle: .keyboard)
        allowsSelfSizing = true
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func consumeCtrlModifierIfNeeded(for data: ArraySlice<UInt8>) -> [UInt8] {
        guard isCtrlActive else {
            return Array(data)
        }
        defer { isCtrlActive = false }

        guard data.count == 1, let byte = data.first else {
            return Array(data)
        }

        let upper: UInt8
        if byte >= 97 && byte <= 122 {
            upper = byte - 32
        } else {
            upper = byte
        }

        if upper >= 64 && upper <= 95 {
            return [upper - 64]
        }
        return [byte]
    }

    func resetCtrlModifier() {
        if isCtrlActive {
            isCtrlActive = false
        }
    }

    private func setupViews() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        scrollView.contentInset = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 8)
        addSubview(scrollView)

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 6
        scrollView.addSubview(stackView)

        trailingContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingContainer)

        let verticalDivider = UIView()
        verticalDivider.translatesAutoresizingMaskIntoConstraints = false
        verticalDivider.backgroundColor = .separator
        trailingContainer.addSubview(verticalDivider)

        let dismissButton = makeIconKeycapButton(systemName: "keyboard.chevron.compact.down") { [weak self] in
            Haptics.impact(.light)
            self?.callbacks.onDismissKeyboard()
        }
        dismissButton.translatesAutoresizingMaskIntoConstraints = false
        trailingContainer.addSubview(dismissButton)

        let primaryKeys: [(title: String, minWidth: CGFloat, isCtrl: Bool, isPrimary: Bool, haptic: UIImpactFeedbackGenerator.FeedbackStyle?, action: () -> Void)] = [
            ("Esc", 40, false, false, .light, { [weak self] in self?.send([0x1B]) }),
            ("Tab", 40, false, false, .light, { [weak self] in self?.send([0x09]) }),
            ("Ctrl", 42, true, false, nil, { [weak self] in self?.toggleCtrl() }),
            ("↑", 38, false, false, .light, { [weak self] in self?.send([0x1B, 0x5B, 0x41]) }),
            ("↓", 38, false, false, .light, { [weak self] in self?.send([0x1B, 0x5B, 0x42]) }),
            ("←", 38, false, false, .light, { [weak self] in self?.send([0x1B, 0x5B, 0x44]) }),
            ("→", 38, false, false, .light, { [weak self] in self?.send([0x1B, 0x5B, 0x43]) }),
            ("Enter", 52, false, true, .light, { [weak self] in self?.send([0x0D]) }),
            ("y", 38, false, false, .light, { [weak self] in self?.sendCharacter("y") }),
            ("n", 38, false, false, .light, { [weak self] in self?.sendCharacter("n") })
        ]

        for item in primaryKeys {
            let button = makeKeycapButton(
                title: item.title,
                minWidth: item.minWidth,
                isPrimary: item.isPrimary,
                haptic: item.haptic,
                action: item.action
            )
            if item.isCtrl {
                ctrlButton = button
            }
            stackView.addArrangedSubview(button)
        }

        let groupDivider = UIView()
        groupDivider.translatesAutoresizingMaskIntoConstraints = false
        groupDivider.backgroundColor = .separator
        groupDivider.widthAnchor.constraint(equalToConstant: 0.5).isActive = true
        groupDivider.heightAnchor.constraint(equalToConstant: 22).isActive = true
        stackView.addArrangedSubview(groupDivider)

        let powerKeys: [(title: String, minWidth: CGFloat, haptic: UIImpactFeedbackGenerator.FeedbackStyle, action: () -> Void)] = [
            ("^C", 40, .medium, { [weak self] in self?.send([0x03]) }),
            ("^D", 40, .medium, { [weak self] in self?.send([0x04]) }),
            ("^Z", 40, .light, { [weak self] in self?.send([0x1A]) }),
            ("^L", 40, .light, { [weak self] in self?.send([0x0C]) }),
            ("^B", 40, .light, { [weak self] in self?.send([0x02]) }),
            ("Paste", 52, .light, { [weak self] in self?.pasteFromClipboard() }),
            ("/", 38, .light, { [weak self] in self?.sendCharacter("/") }),
            ("-", 38, .light, { [weak self] in self?.sendCharacter("-") }),
            ("|", 38, .light, { [weak self] in self?.sendCharacter("|") }),
            ("~", 38, .light, { [weak self] in self?.sendCharacter("~") }),
            ("`", 38, .light, { [weak self] in self?.sendCharacter("`") }),
            ("{", 38, .light, { [weak self] in self?.sendCharacter("{") }),
            ("}", 38, .light, { [weak self] in self?.sendCharacter("}") }),
            ("[", 38, .light, { [weak self] in self?.sendCharacter("[") }),
            ("]", 38, .light, { [weak self] in self?.sendCharacter("]") })
        ]

        for item in powerKeys {
            let button = makeKeycapButton(
                title: item.title,
                minWidth: item.minWidth,
                isPrimary: false,
                haptic: item.haptic,
                action: item.action
            )
            stackView.addArrangedSubview(button)
        }

        NSLayoutConstraint.activate([
            trailingContainer.topAnchor.constraint(equalTo: topAnchor),
            trailingContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            trailingContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailingContainer.widthAnchor.constraint(equalToConstant: 52),

            verticalDivider.leadingAnchor.constraint(equalTo: trailingContainer.leadingAnchor),
            verticalDivider.topAnchor.constraint(equalTo: trailingContainer.topAnchor, constant: 8),
            verticalDivider.bottomAnchor.constraint(equalTo: trailingContainer.bottomAnchor, constant: -8),
            verticalDivider.widthAnchor.constraint(equalToConstant: 0.5),

            dismissButton.centerXAnchor.constraint(equalTo: trailingContainer.centerXAnchor, constant: 1),
            dismissButton.centerYAnchor.constraint(equalTo: trailingContainer.centerYAnchor),
            dismissButton.widthAnchor.constraint(equalToConstant: 40),
            dismissButton.heightAnchor.constraint(equalToConstant: 34),

            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingContainer.leadingAnchor),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
    }

    private func makeKeycapButton(
        title: String,
        minWidth: CGFloat,
        isPrimary: Bool,
        haptic: UIImpactFeedbackGenerator.FeedbackStyle?,
        action: @escaping () -> Void
    ) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseBackgroundColor = isPrimary ? .systemBlue : .secondarySystemBackground
        config.baseForegroundColor = isPrimary ? .white : .label
        config.background.cornerRadius = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 9)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.monospacedSystemFont(ofSize: 13, weight: .medium)
            return outgoing
        }

        let button = UIButton(configuration: config, primaryAction: UIAction { _ in
            if let haptic {
                Haptics.impact(haptic)
            }
            action()
        })
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.22
        button.layer.shadowRadius = 0.5
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth).isActive = true
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return button
    }

    private func makeIconKeycapButton(systemName: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: systemName)
        config.baseBackgroundColor = .secondarySystemBackground
        config.baseForegroundColor = .label
        config.background.cornerRadius = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 7, bottom: 5, trailing: 7)

        let button = UIButton(configuration: config, primaryAction: UIAction { _ in
            action()
        })
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.22
        button.layer.shadowRadius = 0.5
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        return button
    }

    private func toggleCtrl() {
        Haptics.selection()
        isCtrlActive.toggle()
    }

    private func updateCtrlButtonAppearance() {
        guard let ctrlButton else { return }
        var config = ctrlButton.configuration
        config?.baseBackgroundColor = isCtrlActive ? .systemOrange : .secondarySystemBackground
        config?.baseForegroundColor = isCtrlActive ? .white : .label
        ctrlButton.configuration = config
    }

    private func pasteFromClipboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
        if isCtrlActive {
            isCtrlActive = false
        }
        callbacks.onSendBytes(Array(text.utf8))
    }

    private func send(_ bytes: [UInt8]) {
        if isCtrlActive {
            isCtrlActive = false
        }
        callbacks.onSendBytes(bytes)
    }

    private func sendCharacter(_ char: Character) {
        guard let ascii = char.asciiValue else { return }
        let transformed = consumeCtrlModifierIfNeeded(for: [ascii][...])
        callbacks.onSendBytes(transformed)
    }
}

/// Ensures horizontal drag gestures starting on top of a `UIButton` smoothly scroll the keycap bar.
private final class KeycapScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        if view is UIButton {
            return true
        }
        return super.touchesShouldCancel(in: view)
    }
}
