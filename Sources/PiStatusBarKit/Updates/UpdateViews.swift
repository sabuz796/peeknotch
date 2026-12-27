import Cocoa

// An update below the sessions, in the notch bar and the panel: which one, how
// far it is, and the next step.
final class UpdateLineView: NSView {
    var clicked: (Guide.Button) -> Void = { _ in }
    let title = panelLabel("", font: .systemFont(ofSize: 13, weight: .medium))
    let text = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular), color: .secondaryLabelColor)
    let button = NotchButton("", fill: .white, text: .black, font: .systemFont(ofSize: 12, weight: .semibold), height: 24)

    static func arrow(size: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let line = SeparatorView(), mark = NSImageView(), words = NSStackView(views: [title, text])
        mark.image = Self.arrow(size: 16)
        mark.contentTintColor = .labelColor
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        button.target = self
        button.action = #selector(click)
        for v in [line, mark, words, button] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),
            line.topAnchor.constraint(equalTo: topAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            line.heightAnchor.constraint(equalToConstant: 1),
            mark.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 25), // under the orbs
            mark.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
            words.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 46),
            words.centerYAnchor.constraint(equalTo: mark.centerYAnchor),
            words.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            button.centerYAnchor.constraint(equalTo: mark.centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ line: UpdateState.Line) {
        title.stringValue = line.title
        text.stringValue = line.text
        text.isHidden = line.text.isEmpty
        if button.label != line.button.rawValue { button.label = line.button.rawValue }
    }
    @objc private func click() { Guide.Button(rawValue: button.label).map(clicked) }
}

// White on black like the rest; the system's bar takes the accent colour.
final class ProgressBar: NSView {
    var percent = 0 {
        didSet {
            needsDisplay = true
            setAccessibilityValue("\(percent)%")
        }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 6).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("Download")
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.2, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
        guard percent > 0 else { return }
        var done = bounds
        done.size.width = max(6, bounds.width * CGFloat(min(100, percent)) / 100)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: done, xRadius: 3, yRadius: 3).fill()
    }
}
