import Cocoa

// The notch bar's contents: a top strip that is always there (bot and count),
// and below it one session's card or question and the list, laid out at the
// open width so nothing reflows while the bar grows.
final class NotchView: NSView {
    // Pure white like the bar's text, and never dimmed: it is the only thing
    // on an idle bar.
    let mark = BotView(ink: .white)
    let count = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold))
    let listBox = SessionListBox()
    var list: SessionListView { listBox.list }
    let back = NotchButton("‹ All", fill: .clear, text: .secondaryLabelColor, font: .systemFont(ofSize: 12), height: 24)
    let dashboard = NotchButton("Dashboard", fill: NSColor(white: 1, alpha: 0.18), text: .white,
                                font: .systemFont(ofSize: 11.5, weight: .semibold), height: 20,
                                icon: NotchView.bars, hover: NSColor(white: 1, alpha: 0.3))
    let settings = NotchButton("", fill: .clear, text: .white, height: 22, hover: NSColor(white: 1, alpha: 0.2)) // behind the bot
    let header = NSView() // whose card or question this is
    let session = NSStackView() // what Pi said and is doing, and the way there
    let open = NotchButton("", fill: .white, text: .black)
    let message = NSTextField(wrappingLabelWithString: "")
    let live = panelLabel("", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    let name = panelLabel("", font: .systemFont(ofSize: 13, weight: .medium))
    let status = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 12, weight: .semibold))
    let question = NSStackView()
    let deny = NotchButton("Deny", fill: NSColor(white: 0.2, alpha: 1), text: .white)
    let allow = NotchButton("Allow", fill: .white, text: .black)

    // Three rising bars. The system's chart symbol is wider, and too wide
    // beside a real notch. The empty right edge is the gap to the text.
    private static let bars: NSImage = {
        let image = NSImage(size: NSSize(width: 14, height: 11), flipped: false) { _ in
            for (x, height) in [(0, 5), (4, 8), (8, 11)] as [(CGFloat, CGFloat)] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: 3, height: height), xRadius: 0.8, yRadius: 0.8).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()

    var hoverChanged: (Bool) -> Void = { _ in }
    let limits = ClaudeLimitsView()
    let news = NSStackView() // a Claude limit started over, or how to begin
    let guideButtons = GuideButtons()
    let progress = ProgressBar()
    let updateLine = UpdateLineView() // below the sessions
    let arrow = NSImageView() // an update waits
    private let ear = NSStackView()
    private var hasUpdate = false, hasArrow = false
    let openClaude = NotchButton("Open Claude", fill: .white, text: .black)
    let dismiss = NotchButton("OK", fill: NSColor(white: 0.2, alpha: 1), text: .white)
    private(set) var countsDown = false

    var newsClicked: (Bool) -> Void = { _ in }
    var answerClicked: (Bool) -> Void = { _ in }
    var backClicked: () -> Void = {}
    var openClicked: (String) -> Void = { _ in }
    var dashboardClicked: () -> Void = {}
    var settingsClicked: () -> Void = {}

    private var card: NotchRules.Card?
    private var asking = false
    private let mini = SessionMarkView(state: .idle)
    private let project = panelLabel("", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let newsTitle = panelLabel("", font: .systemFont(ofSize: 15, weight: .semibold))
    private let newsText = NSTextField(wrappingLabelWithString: "")
    private let newsButtons = NSStackView()
    private var hasLimits = false
    private let title = panelLabel("Wants to run a risky command", font: .systemFont(ofSize: 14, weight: .semibold))
    private let note = panelLabel("", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let command = NSTextField(wrappingLabelWithString: "")
    private let scroll = NSScrollView()
    private let empty = panelLabel("No sessions", color: .secondaryLabelColor)
    private let body = NSStackView()
    private var stripHeight: NSLayoutConstraint!
    private var markLeading: NSLayoutConstraint!
    private var countTrailing: NSLayoutConstraint!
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

        // The bot slides left as the bar opens, away from a quick click, so the
        // whole strip counts as the bot.
        let strip = NotchStrip(except: [back, dashboard]) { [weak self] in self?.settingsClicked() }
        strip.translatesAutoresizingMaskIntoConstraints = false
        mark.translatesAutoresizingMaskIntoConstraints = false
        ear.spacing = 5
        ear.translatesAutoresizingMaskIntoConstraints = false
        [count, arrow].forEach(ear.addArrangedSubview)
        arrow.image = UpdateLineView.arrow(size: 14)
        arrow.contentTintColor = .white
        arrow.setAccessibilityLabel("An update is available")
        [settings, mark, back, dashboard, ear].forEach(strip.addSubview)
        body.orientation = .vertical
        body.alignment = .centerX
        body.spacing = 6
        body.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 12, right: 0)
        body.translatesAutoresizingMaskIntoConstraints = false
        buildHeader()
        buildSession()
        buildQuestion()
        buildNews()
        for v in [news, header, session, question, listBox, empty, limits, updateLine] as [NSView] { body.addArrangedSubview(v) }
        [strip, body].forEach(addSubview)
        stripHeight = strip.heightAnchor.constraint(equalToConstant: 24)
        markLeading = mark.leadingAnchor.constraint(equalTo: strip.leadingAnchor)
        countTrailing = ear.trailingAnchor.constraint(equalTo: strip.trailingAnchor)
        setMargins(capsule: false, animated: false)
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: topAnchor),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor),
            stripHeight,
            mark.widthAnchor.constraint(equalToConstant: BotShape.canvas),
            mark.heightAnchor.constraint(equalToConstant: BotShape.canvas),
            markLeading,
            mark.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            settings.centerXAnchor.constraint(equalTo: mark.centerXAnchor),
            settings.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            settings.widthAnchor.constraint(equalToConstant: 30),
            // Up here because the list can be shorter than a card: lower down, the
            // click would leave the mouse outside the bar, and close it. Short,
            // to fit beside a real notch.
            back.leadingAnchor.constraint(equalTo: settings.trailingAnchor),
            back.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            dashboard.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -8),
            dashboard.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            countTrailing,
            ear.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            body.topAnchor.constraint(equalTo: strip.bottomAnchor),
            body.centerXAnchor.constraint(equalTo: centerXAnchor),
            body.widthAnchor.constraint(equalToConstant: NotchRules.openWidth),
            listBox.widthAnchor.constraint(equalTo: body.widthAnchor),
            header.widthAnchor.constraint(equalTo: body.widthAnchor),
            limits.widthAnchor.constraint(equalTo: body.widthAnchor),
            updateLine.widthAnchor.constraint(equalTo: body.widthAnchor),
            news.widthAnchor.constraint(equalToConstant: Self.inner),
            session.widthAnchor.constraint(equalToConstant: Self.inner),
            question.widthAnchor.constraint(equalToConstant: Self.inner),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func mouseEntered(with event: NSEvent) { hoverChanged(true) }
    override func mouseExited(with event: NSEvent) { hoverChanged(false) }

    var barHeight: CGFloat { stripHeight.constant }

    var room: CGFloat = .infinity // for the open bar, down to the bottom of the screen

    // The list gives way, so the limits below it stay on the screen.
    var openHeight: CGFloat {
        body.layoutSubtreeIfNeeded()
        let rest = body.fittingSize.height - (listBox.isHidden ? 0 : listBox.height)
        listBox.fit(room - rest)
        return rest + (listBox.isHidden ? 0 : listBox.height)
    }

    func setOpen(_ open: Bool, hovered: Bool, news isNews: Bool, done: Bool, capsule: Bool, barHeight: CGFloat) {
        stripHeight.constant = barHeight
        layer?.cornerRadius = open ? 22 : capsule ? 13 : 10
        body.isHidden = !open
        let many = list.sessionOrder.count > 1, none = list.sessionOrder.isEmpty
        news.isHidden = !isNews
        header.isHidden = isNews || card == nil
        question.isHidden = !asking
        session.isHidden = isNews || asking || card == nil || !(hovered || done)
        live.isHidden = done // the header says so
        back.isHidden = session.isHidden || !many || !hovered
        dashboard.isHidden = !hovered || asking // a question comes first
        count.isHidden = !dashboard.isHidden // it takes the count's place; the sessions below say the same
        arrow.isHidden = !hasArrow || open
        [settings, dashboard].forEach { $0.findMouse() }
        // Beside a question the list is there for the other sessions.
        list.isHidden = isNews || !hovered || !(asking ? many : card == nil && !none)
        listBox.isHidden = list.isHidden
        empty.isHidden = isNews || !hovered || asking || card != nil || !none
        limits.isHidden = isNews || !hovered || asking || !hasLimits
        updateLine.isHidden = isNews || !hovered || asking || !hasUpdate
    }

    // The closed capsule keeps the bot away from its edges; beside a real notch
    // and in the open bar there is less to spare. Moves along with the window.
    func setMargins(capsule: Bool, animated: Bool) {
        (animated ? markLeading.animator() : markLeading).constant = capsule ? 21 : 9
        (animated ? countTrailing.animator() : countTrailing).constant = capsule ? -22 : -12
    }

    func show(_ limits: [ClaudeLimit], now: Double) {
        hasLimits = !limits.isEmpty
        self.limits.show(limits, now: now)
    }

    func show(_ update: UpdateState) {
        (hasUpdate, hasArrow) = (update.line != nil, update.hasArrow)
        if let line = update.line { updateLine.show(line) }
    }

    func show(_ rows: [MenuPanelViewController.SessionRow], claudeBackAt: Double? = nil, now: Double = 0) {
        if !list.update(rows) { list.rebuild(rows) }
        let working = rows.filter { $0.bot == .working }.count
        let waiting = rows.contains { $0.bot == .waiting }
        // While Claude's limit is used up, when it works again says more than the count.
        let back = waiting ? nil : claudeBackAt.map { ClaudeLimits.countdown($0 - now) }
        countsDown = back != nil
        count.stringValue = back ?? (waiting ? "!" : working > 0 ? String(working) : "")
        count.textColor = back != nil ? .claude : waiting ? .systemRed : .systemBlue
        count.setAccessibilityLabel(back.map { "Claude is back in " + $0 }
            ?? (waiting ? "A session is waiting for you" : "\(working) working"))
    }

    // MARK: one session

    // Changed in place: replacing a button between mouse down and up would
    // lose the click.
    func show(_ card: NotchRules.Card?, ask: NotchRules.Ask?, waiting: Int) {
        if let card, card != self.card {
            mini.show(card.orb, badge: card.badge)
            name.stringValue = card.name
            project.stringValue = card.project
            status.stringValue = "● " + card.status
            status.setAccessibilityLabel(card.status)
            status.textColor = switch card.state {
            case .waiting: .systemRed
            case .working: .systemBlue
            case .done: .systemGreen
            default: .secondaryLabelColor
            }
            message.attributedStringValue = Self.styled(card.message)
            message.isHidden = card.message.isEmpty
            let line = NSMutableAttributedString(string: SessionReading.joined([card.live, card.detail], separator: " "))
            let tail = (card.detail as NSString).length
            line.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                              range: NSRange(location: line.length - tail, length: tail))
            live.attributedStringValue = line
            open.label = card.terminal.map { "Open \($0)" } ?? ""
            open.isHidden = card.terminal == nil
        }
        self.card = card
        asking = ask != nil
        if let ask { show(ask, waiting: waiting) }
    }

    // Pi's `code` and **bold**, on one line each as they came. Nothing in the
    // text can load or open anything: links are only their words here.
    static func styled(_ text: String) -> NSAttributedString {
        let parsed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            let kind = run.inlinePresentationIntent ?? []
            let font: NSFont = kind.contains(.code) ? .monospacedSystemFont(ofSize: 12, weight: .regular)
                : .systemFont(ofSize: 13, weight: kind.contains(.stronglyEmphasized) ? .semibold : .regular)
            out.append(NSAttributedString(string: String(parsed[run.range].characters),
                                          attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        }
        return out
    }

    private func buildHeader() {
        header.translatesAutoresizingMaskIntoConstraints = false
        [mini, name, project, status].forEach(header.addSubview)
        status.setContentCompressionResistancePriority(.required, for: .horizontal)
        for v in [name, project] { v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        // The same places as on a row, so opening a card keeps the name still.
        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant: 44),
            mini.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 14),
            mini.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            name.leadingAnchor.constraint(equalTo: mini.trailingAnchor, constant: 10),
            name.bottomAnchor.constraint(equalTo: header.centerYAnchor, constant: 1),
            name.trailingAnchor.constraint(lessThanOrEqualTo: status.leadingAnchor, constant: -8),
            project.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            project.topAnchor.constraint(equalTo: header.centerYAnchor, constant: 1),
            project.trailingAnchor.constraint(lessThanOrEqualTo: status.leadingAnchor, constant: -8),
            status.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            status.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])
    }

    // Always the same height, however much Pi says, so the button never moves
    // away from the mouse.
    private func buildSession() {
        message.maximumNumberOfLines = 3
        message.cell?.truncatesLastVisibleLine = true
        message.isSelectable = false
        message.preferredMaxLayoutWidth = Self.inner
        for v in [message, live] { v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let foot = NSView()
        open.translatesAutoresizingMaskIntoConstraints = false
        foot.addSubview(open)
        session.orientation = .vertical
        session.alignment = .leading
        session.spacing = 8
        for v in [message, live, foot] as [NSView] {
            session.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: session.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            message.heightAnchor.constraint(equalToConstant: 50),
            live.heightAnchor.constraint(equalToConstant: 16),
            foot.heightAnchor.constraint(equalToConstant: 32),
            open.trailingAnchor.constraint(equalTo: foot.trailingAnchor),
            open.topAnchor.constraint(equalTo: foot.topAnchor),
        ])
        back.setAccessibilityLabel("All sessions")
        settings.setAccessibilityLabel("Settings")
        settings.toolTip = "Settings"
        for (button, action) in [(open, #selector(openTerminal)), (back, #selector(goBack)),
                                 (dashboard, #selector(showDashboard)), (settings, #selector(showSettings))] {
            button.target = self
            button.action = action
        }
    }

    @objc private func openTerminal() { if let card { openClicked(card.id) } }
    @objc private func goBack() { backClicked() }
    @objc private func showDashboard() { dashboardClicked() }
    @objc private func showSettings() { settingsClicked() }

    // MARK: a Claude limit started over

    func showNews(title: String, text: String) {
        newsTitle.stringValue = title
        newsText.stringValue = text
        (newsButtons.isHidden, guideButtons.isHidden, progress.isHidden) = (false, true, true)
        newsText.isHidden = text.isEmpty
        openClaude.isHidden = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeAppID) == nil
    }

    func show(guide: Guide) {
        newsTitle.stringValue = guide.title
        newsText.stringValue = guide.text
        newsText.isHidden = guide.text.isEmpty
        guideButtons.show(guide.buttons)
        (newsButtons.isHidden, guideButtons.isHidden, progress.isHidden) = (true, false, guide.progress == nil)
        progress.percent = guide.progress ?? 0
    }

    private func buildNews() {
        news.orientation = .vertical
        news.alignment = .leading
        news.spacing = 4
        newsText.font = .systemFont(ofSize: 13)
        newsText.textColor = .secondaryLabelColor
        newsText.isSelectable = false
        newsText.preferredMaxLayoutWidth = Self.inner
        [openClaude, dismiss].forEach(newsButtons.addArrangedSubview)
        newsButtons.spacing = 8
        for v in [newsTitle, newsText, progress, newsButtons, guideButtons] as [NSView] { news.addArrangedSubview(v) }
        news.setCustomSpacing(12, after: progress)
        progress.widthAnchor.constraint(equalTo: news.widthAnchor).isActive = true
        news.setCustomSpacing(12, after: newsText)
        for b in [openClaude, dismiss] {
            b.target = self
            b.action = #selector(closeNews(_:))
        }
    }
    @objc private func closeNews(_ sender: NSButton) { newsClicked(sender === openClaude) }

    // MARK: the question

    private func show(_ ask: NotchRules.Ask, waiting: Int) {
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

    private func buildQuestion() {
        question.orientation = .vertical
        question.alignment = .leading
        question.spacing = 8
        question.setHuggingPriority(.required, for: .vertical)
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
        for v in [title, note, scroll, buttons] as [NSView] { question.addArrangedSubview(v) }
        NSLayoutConstraint.activate([
            commandHeight,
            title.widthAnchor.constraint(lessThanOrEqualTo: question.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: question.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: question.widthAnchor),
        ])
        for b in [deny, allow] {
            b.target = self
            b.action = #selector(answer(_:))
        }
    }

    @objc private func answer(_ sender: NSButton) { answerClicked(sender === allow) }
}

// The top strip: one click target around its real buttons. It acts on the press,
// as menus do.
private final class NotchStrip: NSView {
    private let others: [NSView]
    private let clicked: () -> Void

    init(except others: [NSView], clicked: @escaping () -> Void) {
        self.others = others
        self.clicked = clicked
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point).map { hit in others.contains(hit) ? hit : self }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked() }
}

// A flat filled button. The bar is never key, so it takes the first click.
final class NotchButton: NSButton {
    private var attributes: [NSAttributedString.Key: Any] = [:]
    private var height: CGFloat = 32
    private var fill = NSColor.clear
    private var hover: NSColor?
    private var hasMouse = false { didSet { paint() } }
    var isLit = false { didSet { paint() } } // its menu is open

    var label: String {
        get { title }
        set { attributedTitle = NSAttributedString(string: newValue, attributes: attributes) }
    }

    convenience init(_ title: String, fill: NSColor, text: NSColor,
                     font: NSFont = .systemFont(ofSize: 13, weight: .semibold), height: CGFloat = 32,
                     icon: NSImage? = nil, hover: NSColor? = nil) {
        self.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = min(9, height / 2)
        self.fill = fill
        self.hover = hover
        paint()
        if let icon {
            image = icon
            imagePosition = .imageLeading
            imageHugsTitle = true
            contentTintColor = text
        }
        if hover != nil {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
        attributes = [.foregroundColor: text, .font: font]
        self.height = height
        label = title
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: attributedTitle.size().width.rounded(.up) + (image.map { $0.size.width + 1 } ?? 0) + height,
               height: NSView.noIntrinsicMetric)
    }
    private func paint() { layer?.backgroundColor = ((hasMouse || isLit ? hover : nil) ?? fill).cgColor }
    override func mouseEntered(with event: NSEvent) { hasMouse = true }
    override func mouseExited(with event: NSEvent) { hasMouse = false }
    // The bar moves its buttons under a still mouse, which sends no exit.
    func findMouse() {
        hasMouse = window.map { !isHiddenOrHasHiddenAncestor
            && $0.convertToScreen(convert(bounds, to: nil)).contains(NSEvent.mouseLocation) } ?? false
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
