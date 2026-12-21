import SSHCore
import UIKit

/// The key bar above the keyboard: Esc, Ctrl, Tab, arrows, | ~ / -, and a button that hides
/// the keyboard. Every key is the same size.
/// Ctrl stays lit until the next key uses it.
@MainActor
final class KeyBarAccessory: UIInputView {
    private weak var session: TerminalSession?
    private var ctrlButton: UIButton?

    init(session: TerminalSession) {
        self.session = session
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: 40), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        for key in KeyBarKey.allCases {
            let isWord = key == .esc || key == .ctrl
            let button = Self.button(title: key == .tab ? nil : key.label, image: key == .tab ? "arrow.right.to.line" : nil,
                                     width: isWord ? Self.wordWidth : Self.symbolWidth,
                                     accessibility: Self.spoken(key)) { [weak self] in
                self?.session?.press(key)
                self?.refresh()
            }
            if key == .ctrl { ctrlButton = button }
            stack.addArrangedSubview(button)
        }
        let hide = Self.button(title: nil, image: "keyboard.chevron.compact.down", width: Self.symbolWidth, accessibility: "Hide Keyboard") { [weak self] in
            self?.session?.view.resignFirstResponder()
        }
        stack.addArrangedSubview(hide)
        scroll.addSubview(stack)
        addSubview(scroll)
        // Keys keep their kind's proportions (every symbol key as wide as the first one, words
        // wider by the same ratio) and grow together until the bar fills the screen, so no
        // space is left at the right. Narrower screens scroll.
        let keys = stack.arrangedSubviews
        if let first = keys.first(where: { $0 !== ctrlButton && $0 !== keys.first }) {
            for key in keys where key !== first {
                let isWord = key === keys.first || key === ctrlButton
                key.widthAnchor.constraint(equalTo: first.widthAnchor, multiplier: isWord ? Self.wordWidth / Self.symbolWidth : 1).isActive = true
            }
            first.widthAnchor.constraint(lessThanOrEqualToConstant: Self.symbolWidth * 1.6).isActive = true
            let fill = stack.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -8)
            fill.priority = .defaultHigh
            fill.isActive = true
        }
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 40),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -4),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { nil }

    /// Lights Ctrl while it waits for its key.
    func refresh() {
        guard let ctrlButton else { return }
        let on = session?.ctrl ?? false
        ctrlButton.configuration = Self.configuration(title: KeyBarKey.ctrl.label, image: nil, lit: on)
    }

    /// One height, corner and font for every key; one width per kind, small
    /// enough that all keys fit on an iPhone. Esc and Ctrl are words; the rest
    /// (Tab, arrows, | ~ / -, Hide Keyboard) are symbols.
    static let wordWidth: CGFloat = 32
    static let symbolWidth: CGFloat = 26

    private static func configuration(title: String?, image: String?, lit: Bool = false) -> UIButton.Configuration {
        var configuration: UIButton.Configuration = lit ? .borderedProminent() : .gray()
        configuration.cornerStyle = .medium
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        if let title {
            var text = AttributedString(title)
            text.font = UIFont.systemFont(ofSize: 14, weight: .medium)
            configuration.attributedTitle = text
        }
        configuration.image = image.flatMap { UIImage(systemName: $0) }
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        configuration.titleLineBreakMode = .byClipping
        return configuration
    }

    private static func button(title: String?, image: String? = nil, width: CGFloat, accessibility: String,
                               action: @escaping @MainActor () -> Void) -> UIButton {
        let button = UIButton(configuration: configuration(title: title, image: image), primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = accessibility
        button.translatesAutoresizingMaskIntoConstraints = false
        // At least the base width; the bar stretches keys to fill wider screens (see init).
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: width).isActive = true
        let preferred = button.widthAnchor.constraint(equalToConstant: width)
        preferred.priority = .defaultLow
        preferred.isActive = true
        return button
    }

    private static func spoken(_ key: KeyBarKey) -> String {
        switch key {
        case .esc: "Escape"
        case .ctrl: "Control"
        case .tab: "Tab"
        case .left: "Left Arrow"
        case .up: "Up Arrow"
        case .down: "Down Arrow"
        case .right: "Right Arrow"
        case .pipe: "Pipe"
        case .tilde: "Tilde"
        case .slash: "Slash"
        case .dash: "Dash"
        }
    }
}
