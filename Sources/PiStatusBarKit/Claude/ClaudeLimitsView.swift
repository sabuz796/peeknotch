import Cocoa

extension NSColor {
    static let claude = NSColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)
    // The blue of Pi's logo, a little stronger: as a bar the original reads grey.
    static let pi = NSColor(srgbRed: 0x3A / 255, green: 0x8F / 255, blue: 0xC7 / 255, alpha: 1)
}

// Both of Claude's limits, below the sessions in the notch bar and the Now view.
final class ClaudeLimitsView: NSStackView {
    let rows = [ClaudeLimitRow(.session, "Claude 5-hour"), ClaudeLimitRow(.weekly, "Claude weekly")]

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 8
        edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)
        let line = SeparatorView()
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        for v in [line] + rows as [NSView] {
            addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: widthAnchor, constant: -32).isActive = true
        }
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ limits: [ClaudeLimit], now: Double = Date().timeIntervalSince1970) {
        for row in rows { row.show(limits.first { $0.kind == row.kind }, now: now) }
    }
}

final class ClaudeLimitRow: NSView {
    let kind: ClaudeLimit.Kind
    let reset = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular), color: .secondaryLabelColor)
    let percent = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
    private var part: CGFloat = 0

    init(_ kind: ClaudeLimit.Kind, _ title: String) {
        self.kind = kind
        super.init(frame: .zero)
        let name = panelLabel(title, font: .systemFont(ofSize: 12, weight: .medium))
        percent.alignment = .right
        [name, reset, percent].forEach(addSubview)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 23),
            name.leadingAnchor.constraint(equalTo: leadingAnchor),
            name.topAnchor.constraint(equalTo: topAnchor),
            percent.trailingAnchor.constraint(equalTo: trailingAnchor),
            percent.topAnchor.constraint(equalTo: topAnchor),
            percent.widthAnchor.constraint(equalToConstant: 40),
            reset.trailingAnchor.constraint(equalTo: percent.leadingAnchor),
            reset.topAnchor.constraint(equalTo: topAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title + " limit")
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ limit: ClaudeLimit?, now: Double) {
        isHidden = limit == nil
        guard let limit else { return }
        reset.stringValue = ClaudeLimits.resetText(limit.resetsAt, now: now)
        percent.stringValue = "\(Int(limit.percent.rounded()))%"
        setAccessibilityValue(SessionReading.joined([percent.stringValue + " used", reset.stringValue], separator: ", "))
        if part != limit.percent / 100 {
            part = limit.percent / 100
            needsDisplay = true
        }
    }

    // The bar under the words. Drawn, so it follows light and dark.
    override func draw(_ dirtyRect: NSRect) {
        for (width, color) in [(bounds.width, NSColor.labelColor.withAlphaComponent(0.15)), (bounds.width * part, .claude)] where width > 0 {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(4, width), height: 4), xRadius: 2, yRadius: 2).fill()
        }
    }
}
