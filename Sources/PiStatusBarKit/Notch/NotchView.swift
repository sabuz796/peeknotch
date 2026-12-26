import Cocoa

// The notch bar's contents: a top strip that is always there (bot and count),
// and below it the question and the sessions, laid out at the open width so
// nothing reflows while the bar grows.
final class NotchView: NSView {
    // Pure white like the bar's text, and never dimmed: it is the only thing
    // on an idle bar.
    let mark = BotView(ink: .white)
    let count = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold))
    let list = SessionListView()
    let card = NSStackView()
    let deny = NotchButton("Deny", fill: NSColor(white: 0.2, alpha: 1), text: .white)
    let allow = NotchButton("Allow", fill: .white, text: .black)

    var hoverChanged: (Bool) -> Void = { _ in }
    var answerClicked: (Bool) -> Void = { _ in }

    private let title = panelLabel("", font: .systemFont(ofSize: 14, weight: .semibold))
    private let note = panelLabel("", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let command = NSTextField(wrappingLabelWithString: "")
    private let scroll = NSScrollView()
    private let empty = panelLabel("No Pi sessions", color: .secondaryLabelColor)
    private let body = NSStackView()
    private var stripHeight: NSLayoutConstraint!
    private var commandHeight: NSLayoutConstraint!
    private static let inner = NotchRules.openWidth - 32
    private static let commandMax: CGFloat = 150

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .black
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner] // the bottom two

        let strip = NSView()
        strip.translatesAutoresizingMaskIntoConstraints = false
        mark.translatesAutoresizingMaskIntoConstraints = false
        [mark, count].forEach(strip.addSubview)
        body.orientation = .vertical
        body.alignment = .centerX
        body.spacing = 6
        body.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 12, right: 0)
        body.translatesAutoresizingMaskIntoConstraints = false
        buildCard()
        for v in [card, list, empty] as [NSView] { body.addArrangedSubview(v) }
        [strip, body].forEach(addSubview)
        stripHeight = strip.heightAnchor.constraint(equalToConstant: 24)
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: topAnchor),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor),
            stripHeight,
            mark.widthAnchor.constraint(equalToConstant: BotShape.canvas),
            mark.heightAnchor.constraint(equalToConstant: BotShape.canvas),
            mark.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 9),
            mark.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            count.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -12),
            count.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            body.topAnchor.constraint(equalTo: strip.bottomAnchor),
            body.centerXAnchor.constraint(equalTo: centerXAnchor),
            body.widthAnchor.constraint(equalToConstant: NotchRules.openWidth),
            list.widthAnchor.constraint(equalTo: body.widthAnchor),
            card.widthAnchor.constraint(equalToConstant: Self.inner),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func mouseEntered(with event: NSEvent) { hoverChanged(true) }
    override func mouseExited(with event: NSEvent) { hoverChanged(false) }

    var openHeight: CGFloat {
        body.layoutSubtreeIfNeeded()
        return body.fittingSize.height
    }

    func setOpen(_ open: Bool, listShown: Bool, barHeight: CGFloat) {
        stripHeight.constant = barHeight
        layer?.cornerRadius = open ? 22 : 10
        body.isHidden = !open
        list.isHidden = !listShown || list.sessionOrder.isEmpty
        empty.isHidden = !listShown || !list.sessionOrder.isEmpty
    }

    func show(_ rows: [MenuPanelViewController.SessionRow]) {
        if !list.update(rows) { list.rebuild(rows) }
        let working = rows.filter { $0.bot == .working }.count
        let waiting = rows.contains { $0.bot == .waiting }
        count.stringValue = waiting ? "!" : working > 0 ? String(working) : ""
        count.textColor = waiting ? .systemRed : .systemBlue
        count.setAccessibilityLabel(waiting ? "Pi is waiting for you" : "\(working) working")
    }

    // MARK: the question

    // Changed in place: replacing a button between mouse down and up would
    // lose the click.
    func show(_ ask: NotchRules.Ask?, waiting: Int) {
        card.isHidden = ask == nil
        guard let ask else { return }
        title.stringValue = "\(ask.name) wants to run a risky command"
        let text = NotchRules.visible(ask.command)
        if command.stringValue != text {
            command.stringValue = text
            let width = Self.inner - 24
            let height = command.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 100_000)).height ?? 0
            command.frame = NSRect(x: 12, y: 10, width: width, height: height)
            scroll.documentView?.frame = NSRect(x: 0, y: 0, width: Self.inner, height: height + 20)
            scroll.documentView?.scroll(.zero)
            commandHeight.constant = min(height + 20, Self.commandMax)
        }
        note.stringValue = SessionReading.joined([
            waiting > 1 ? "1 of \(waiting) waiting" : "",
            (scroll.documentView?.frame.height ?? 0) > Self.commandMax ? "Long command: scroll to read all of it" : "",
        ], separator: " · ")
        note.isHidden = note.stringValue.isEmpty
    }

    private func buildCard() {
        card.orientation = .vertical
        card.alignment = .leading
        card.spacing = 8
        card.setHuggingPriority(.required, for: .vertical)
        command.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        command.textColor = .white
        command.lineBreakMode = .byCharWrapping
        let page = FlippedView()
        page.addSubview(command)
        scroll.documentView = page
        scroll.hasVerticalScroller = true
        scroll.backgroundColor = NSColor(white: 0.12, alpha: 1)
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 9
        scroll.layer?.masksToBounds = true
        commandHeight = scroll.heightAnchor.constraint(equalToConstant: 40)
        let buttons = NSStackView(views: [deny, allow])
        buttons.distribution = .fillEqually
        buttons.spacing = 8
        for v in [title, note, scroll, buttons] as [NSView] { card.addArrangedSubview(v) }
        NSLayoutConstraint.activate([
            commandHeight,
            title.widthAnchor.constraint(lessThanOrEqualTo: card.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: card.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: card.widthAnchor),
        ])
        for b in [deny, allow] {
            b.target = self
            b.action = #selector(answer(_:))
        }
    }

    @objc private func answer(_ sender: NSButton) { answerClicked(sender === allow) }
}

// A flat filled button. The bar is never key, so it takes the first click.
final class NotchButton: NSButton {
    convenience init(_ title: String, fill: NSColor, text: NSColor) {
        self.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = fill.cgColor
        layer?.cornerRadius = 9
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: text, .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
        ])
        heightAnchor.constraint(equalToConstant: 32).isActive = true
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
