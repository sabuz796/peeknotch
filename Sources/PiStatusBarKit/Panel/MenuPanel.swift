import Cocoa

// The one popover under the menu bar bot. A segmented control switches between Now
// (the live sessions) and Dashboard (usage). Settings, Report, About and Quit sit in a
// standard menu behind the ⋯ button, so the popover itself shows only what
// changes. The panel never takes the keyboard (see togglePanel), so every
// control in it accepts the first click.

// Full-row hover highlight and click target for a session row.
final class PanelHoverRow: NSView {
    var isHovered = false { didSet { needsDisplay = true } }

    // VoiceOver reaches the row through its accessibility action. For the
    // mouse, the whole highlighted row is the target.
    var activate: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Labels and stack views would swallow the click; route all of it to the row.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    // Act on release inside the row, like a menu item.
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { activate?() }
    }

    override func accessibilityPerformPress() -> Bool {
        activate?()
        return activate != nil
    }

    // Our own tracking area: a row.toolTip makes AppKit add an internal one,
    // so "trackingAreas is empty" cannot tell whether ours exists.
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverArea {
            if area.rect == bounds { return }
            removeTrackingArea(area)
        }
        // activeAlways: the panel is not key until clicked, so key-window
        // tracking would leave the first hover unhighlighted.
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    // A quiet neutral fill, resolved at draw time so light and dark both work.
    override func draw(_ dirtyRect: NSRect) {
        guard isHovered else { return }
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 7, yRadius: 7).fill()
    }
}

// The panel is not key until something inside it is clicked, so AppKit would
// spend the first click on activating the app. These controls take it directly.
final class PanelButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Drawn here, not by the system: the panel is not key until something in it is
// clicked, and until then macOS fades the picked segment, on 27 to a blank white.
final class PanelSegments: NSView {
    weak var target: AnyObject?
    var action: Selector?
    var fill = NSColor.controlAccentColor { didSet { needsDisplay = true } }
    let buttons: [NSButton]
    var selectedSegment = -1 {
        didSet {
            for (i, b) in buttons.enumerated() { b.state = i == selectedSegment ? .on : .off }
            needsDisplay = true
        }
    }

    init(labels: [String], small: Bool = false) {
        buttons = labels.map { PanelSegment($0, size: small ? 11 : 13) }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        let row = NSStackView(views: buttons)
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        for (i, b) in buttons.enumerated() {
            b.tag = i
            b.target = self
            b.action = #selector(pick(_:))
            b.heightAnchor.constraint(equalTo: heightAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: small ? 20 : 24),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    @objc private func pick(_ sender: NSButton) {
        selectedSegment = sender.tag // also when it was already on, which the click turned off
        if let action { NSApp.sendAction(action, to: target, from: self) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        for (i, b) in buttons.enumerated() {
            let r = convert(b.bounds, from: b)
            if i == selectedSegment {
                fill.setFill()
                NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            } else if i > 0, i - 1 != selectedSegment {
                NSColor.separatorColor.setFill()
                NSRect(x: r.minX, y: r.minY + 5, width: 1, height: r.height - 10).fill()
            }
        }
    }
}

private final class PanelSegment: NSButton {
    convenience init(_ title: String, size: CGFloat) {
        self.init(title: title, target: nil, action: nil)
        setButtonType(.pushOnPushOff)
        isBordered = false
        (cell as? NSButtonCell)?.showsStateBy = []
        (cell as? NSButtonCell)?.highlightsBy = []
        font = .systemFont(ofSize: size)
        imagePosition = .imageLeading
        imageHugsTitle = true
        setAccessibilityRole(.radioButton)
        paint()
    }
    override var state: NSControl.StateValue { didSet { paint() } }
    private func paint() {
        attributedTitle = NSAttributedString(string: title, attributes: [.font: font ?? .systemFont(ofSize: 13),
                                                                         .foregroundColor: state == .on ? NSColor.white : .labelColor])
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: (attributedTitle.size().width + (image?.size.width ?? 0)).rounded(.up) + 20, height: NSView.noIntrinsicMetric)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// The notch's black in the popover's own shape, arrow included. Its glass is pale
// until the panel is clicked, too pale for white text.
// shortcut: the shape is copied from macOS 26 and 27, redraw it if theirs changes.
final class PanelBackground: NSView {
    static let arrow: CGFloat = 11
    var pointsAt: CGFloat = 0 { didSet { needsDisplay = true } } // the bot's middle, on the screen

    override func draw(_ dirtyRect: NSRect) {
        var body = bounds
        body.size.height -= Self.arrow
        let shape = NSBezierPath(roundedRect: body, xRadius: 20, yRadius: 20)
        if let window {
            let x = convert(window.convertPoint(fromScreen: NSPoint(x: pointsAt, y: 0)), from: nil).x, y = body.maxY
            shape.move(to: NSPoint(x: x - 20, y: y))
            shape.curve(to: NSPoint(x: x, y: bounds.maxY), controlPoint1: NSPoint(x: x - 10, y: y), controlPoint2: NSPoint(x: x - 6, y: bounds.maxY))
            shape.curve(to: NSPoint(x: x + 20, y: y), controlPoint1: NSPoint(x: x + 6, y: bounds.maxY), controlPoint2: NSPoint(x: x + 10, y: y))
            shape.close()
        }
        NSColor.black.setFill()
        shape.fill()
    }
}

// Painted rather than a layer color: a CGColor freezes the appearance it was
// made in, so a light/dark switch would leave the hairline the wrong shade.
final class SeparatorView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.fill()
    }
}

func panelLabel(_ text: String, font: NSFont = .systemFont(ofSize: 13),
                color: NSColor = .labelColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = font
    label.textColor = color
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
}

// The orb on a row: what that one session is doing. The bot stays the mark of
// the app as a whole, so a list never shows the same mark twice.
final class SessionMarkView: NSView {
    private let orb: OrbView

    init(state: Look, badge: BotBadge? = nil) {
        orb = OrbView(state: state)
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(orb)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 22),
        ])
        setAccessibilityElement(false)
        show(state, badge: badge)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    var badge: BotBadge? { orb.badge }
    var state: Look { orb.state }

    func show(_ state: Look, badge: BotBadge? = nil) {
        orb.show(state)
        orb.badge = badge
    }
}

// One row per live session, the idle ones past the third behind one line. The
// panel's Now view and the notch show the same list.
final class SessionListView: NSStackView {
    typealias RowViews = (mark: SessionMarkView, name: NSTextField, activity: NSTextField,
                          elapsed: NSTextField, row: PanelHoverRow)

    static let rowHeight: CGFloat = 44
    var focusRequested: (String) -> Void = { _ in }
    private(set) var sessionViews: [String: RowViews] = [:]
    private(set) var sessionOrder: [String] = [] // the rows there are, so without the folded ones

    // The line stays where it is and the rest opens below it: under a line that
    // moved up, the bar would shrink away from the mouse and close.
    let fold = PanelHoverRow()
    static let foldHeight: CGFloat = 30
    var isExpanded = false
    var foldClicked: () -> Void = {} // show the rows again
    private let foldText = panelLabel("", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let foldArrow = NSImageView()
    private var above = 0, folded = 0
    var height: CGFloat { CGFloat(sessionOrder.count) * Self.rowHeight + (folded > 0 ? Self.foldHeight : 0) }

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        buildFold()
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    // How many rows always show: all that work or wait, and up to three with the idle
    // ones that are not old. A single row left over shows too, unless it is old; the
    // line would save next to nothing.
    static func above(_ sessions: [MenuPanelViewController.SessionRow]) -> Int {
        let n = max(3, sessions.filter { $0.bot != .idle }.count), new = sessions.filter { !$0.isOld }.count
        return new == n + 1 && new == sessions.count ? new : min(n, new)
    }

    func rebuild(_ sessions: [MenuPanelViewController.SessionRow]) {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        sessionViews.removeAll()
        above = Self.above(sessions)
        folded = sessions.count - above
        let shown = isExpanded ? sessions : Array(sessions.prefix(above))
        sessionOrder = shown.map { $0.id }
        var views = shown.map(sessionRow)
        if folded > 0 {
            foldText.stringValue = "\(folded) more idle"
            foldArrow.image = NSImage(systemSymbolName: isExpanded ? "chevron.up" : "chevron.down", accessibilityDescription: nil)
            fold.setAccessibilityLabel("\(folded) more idle sessions")
            fold.setAccessibilityExpanded(isExpanded)
            views.insert(fold, at: above)
        }
        for row in views {
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }

    private func buildFold() {
        fold.translatesAutoresizingMaskIntoConstraints = false
        fold.activate = { [weak self] in
            self?.isExpanded.toggle()
            self?.foldClicked()
        }
        fold.setAccessibilityElement(true)
        fold.setAccessibilityRole(.button)
        foldArrow.translatesAutoresizingMaskIntoConstraints = false
        foldArrow.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        foldArrow.contentTintColor = .secondaryLabelColor
        [foldText, foldArrow].forEach(fold.addSubview)
        NSLayoutConstraint.activate([
            fold.heightAnchor.constraint(equalToConstant: Self.foldHeight),
            foldText.leadingAnchor.constraint(equalTo: fold.leadingAnchor, constant: 46), // under the names
            foldText.centerYAnchor.constraint(equalTo: fold.centerYAnchor),
            foldArrow.leadingAnchor.constraint(equalTo: foldText.trailingAnchor, constant: 5),
            foldArrow.centerYAnchor.constraint(equalTo: fold.centerYAnchor),
        ])
    }

    // Name, activity text, mark, clock and focus hint move together, in place,
    // on every tick. Returns false, changing nothing, when the sessions, their
    // order or the fold differ: that needs a rebuild.
    func update(_ sessions: [MenuPanelViewController.SessionRow]) -> Bool {
        let n = Self.above(sessions)
        guard n == above, sessions.count - n == folded,
              sessions.prefix(isExpanded ? sessions.count : n).map({ $0.id }) == sessionOrder else { return false }
        for s in sessions {
            guard let v = sessionViews[s.id] else { continue }
            v.mark.show(s.orb, badge: s.badge)
            v.name.stringValue = s.name
            v.activity.stringValue = s.activity
            v.activity.textColor = s.bot == .waiting ? .labelColor : .secondaryLabelColor
            v.elapsed.stringValue = s.elapsed
            describe(v.row, s)
        }
        return true
    }

    private func spoken(_ s: MenuPanelViewController.SessionRow) -> String {
        SessionReading.joined([s.activity, s.elapsed], separator: ", ")
    }

    private func describe(_ row: PanelHoverRow, _ s: MenuPanelViewController.SessionRow) {
        row.toolTip = s.focusHint.isEmpty ? nil : s.focusHint
        row.setAccessibilityLabel(s.name)
        row.setAccessibilityValue(spoken(s))
        row.setAccessibilityHelp(row.toolTip)
    }

    private func sessionRow(_ s: MenuPanelViewController.SessionRow) -> NSView {
        let row = PanelHoverRow()
        row.translatesAutoresizingMaskIntoConstraints = false
        let id = s.id
        row.activate = { [weak self] in self?.focusRequested(id) }
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.button)
        describe(row, s)

        let mark = SessionMarkView(state: s.orb, badge: s.badge)
        let name = panelLabel(s.name, font: .systemFont(ofSize: 13, weight: .medium))
        let activity = panelLabel(s.activity, font: .systemFont(ofSize: 12),
                                  color: s.bot == .waiting ? .labelColor : .secondaryLabelColor)
        let elapsed = panelLabel(s.elapsed, font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                                 color: .secondaryLabelColor)
        elapsed.setContentCompressionResistancePriority(.required, for: .horizontal)
        elapsed.setContentHuggingPriority(.required, for: .horizontal)
        for v in [name, activity] {
            v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        [mark, name, activity, elapsed].forEach(row.addSubview)
        var nameStart = name.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 10)
        if let image = LanguageMarks.mark(of: s.agent)?.image {
            let logo = NSImageView(image: image)
            logo.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(logo)
            nameStart = name.leadingAnchor.constraint(equalTo: logo.trailingAnchor, constant: 5)
            NSLayoutConstraint.activate([
                logo.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 10),
                logo.centerYAnchor.constraint(equalTo: name.centerYAnchor),
                logo.widthAnchor.constraint(equalToConstant: 12),
                logo.heightAnchor.constraint(equalToConstant: 12),
            ])
        }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            mark.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
            mark.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            nameStart,
            name.bottomAnchor.constraint(equalTo: row.centerYAnchor, constant: 1),
            name.trailingAnchor.constraint(lessThanOrEqualTo: elapsed.leadingAnchor, constant: -8),
            activity.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 10),
            activity.topAnchor.constraint(equalTo: row.centerYAnchor, constant: 1),
            activity.trailingAnchor.constraint(lessThanOrEqualTo: elapsed.leadingAnchor, constant: -8),
            elapsed.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            elapsed.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        sessionViews[s.id] = (mark, name, activity, elapsed, row)
        return row
    }
}

// The list in a box of the line with six rows and a half, or less where there is no room; a longer
// one scrolls. The half row and the scroll bar, which stays, say that there is more.
final class SessionListBox: NSScrollView {
    static let tallest = SessionListView.foldHeight + 6.5 * SessionListView.rowHeight
    let list = SessionListView()
    // macOS sets this again when a mouse is plugged in.
    override var scrollerStyle: NSScroller.Style { get { super.scrollerStyle } set { super.scrollerStyle = .legacy } }
    private final class Bar: NSScroller {
        override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {} // only the knob, on black
    }
    private lazy var tall = heightAnchor.constraint(equalToConstant: 0)
    var height: CGFloat { tall.constant }

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        verticalScroller = Bar()
        verticalScroller?.controlSize = .mini
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .legacy
        verticalScrollElasticity = .none
        let page = FlippedView()
        for v in [self, page, list] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
        page.addSubview(list)
        documentView = page
        NSLayoutConstraint.activate([
            tall,
            page.topAnchor.constraint(equalTo: contentView.topAnchor),
            page.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            list.topAnchor.constraint(equalTo: page.topAnchor),
            list.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: page.bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func fit(_ room: CGFloat) {
        let height = min(list.height, Self.tallest, max(SessionListView.rowHeight, room))
        if tall.constant != height { tall.constant = height }
    }
}

enum PanelTab: Int {
    case now, dashboard
}

final class MenuPanelViewController: NSViewController {
    // bot is SessionReading.botState of the session's effective state; activity
    // is the reading's one-line text; focusHint is the row's tooltip, empty
    // when the session has no terminal to focus; badge is the red ! or green tick;
    // orb is the row's mark; agent picks the logo before the name;
    // isOld hides it behind the line.
    typealias SessionRow = (bot: BotState, name: String, activity: String, elapsed: String, id: String,
                            focusHint: String, badge: BotBadge?, orb: Look, agent: Agent, isOld: Bool)

    struct TouchBarSettings {
        var on: Bool
        var showText: Bool
        var showTimer: Bool
    }

    struct Settings {
        var openAtLogin = false
        var showTimer: Bool
        var showText: Bool
        var hideWhenIdle: Bool
        var notch: Bool
        var permission: Bool
        var finish: Bool
        var installed: Set<SessionSource> = []
        var followed: Set<SessionSource> = []
        var limits: Set<Agent> = [] // whose show
        var confetti = false, confettiSound = false
        var canUpdate = false // this copy has the key that updates are checked with
        var checksDaily = false
        // nil on a Mac without a Touch Bar, and then its section is not offered.
        var touchBar: TouchBarSettings?

        static let off = Settings(showTimer: false, showText: false, hideWhenIdle: false, notch: false,
                                  permission: false, finish: false, touchBar: nil)
    }

    // Data and actions come from StatusController; the panel owns no state,
    // so every rebuild reads current truth.
    var rows: () -> [SessionRow] = { [] }
    var limits: () -> [PlanLimit] = { [] }
    var todayUse: () -> [Agent: String] = { [:] }
    var settings: () -> Settings = { .off }
    var guideClicked: (Guide.Button) -> Void = { _ in }
    var updateLine: () -> UpdateState.Line? = { nil }
    var toggled: (String) -> Void = { _ in }
    var focusSessionRequested: (String) -> Void = { _ in }
    var reportRequested: () -> Void = {}
    var aboutRequested: () -> Void = {}
    var quitRequested: () -> Void = {}

    private let store: DashboardStore
    let background = PanelBackground()
    private let stack = NSStackView()
    private let tabs = PanelSegments(labels: ["Now", "Dashboard"])
    private let nowView = NSStackView()
    private let stats: StatsView
    private var statsTimer: Timer?
    private let sessionBox = SessionListBox()
    private var sessionList: SessionListView { sessionBox.list }
    private let limitsView = LimitsView()
    private let updateView = UpdateLineView()
    var sessionViews: [String: SessionListView.RowViews] { sessionList.sessionViews }
    var sessionOrder: [String] { sessionList.sessionOrder }

    init(store: DashboardStore) {
        self.store = store
        self.stats = StatsView(store: store)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func loadView() {
        let container = NSView()
        if #available(macOS 26.0, *) {
            background.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(background)
            NSLayoutConstraint.activate([
                background.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                background.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                background.topAnchor.constraint(equalTo: container.topAnchor, constant: -PanelBackground.arrow),
                background.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.widthAnchor.constraint(equalToConstant: 340),
        ])

        nowView.orientation = .vertical
        nowView.alignment = .leading
        nowView.spacing = 0
        for part in [topBar(), nowView, stats] as [NSView] {
            stack.addArrangedSubview(part)
            part.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        updateView.clicked = { [weak self] in self?.guideClicked($0) }
        sessionList.focusRequested = { [weak self] id in self?.focusSessionRequested(id) }
        sessionList.foldClicked = { [weak self] in self?.rebuildNow() }
        view = container
        select(.now)
    }

    // MARK: showing

    func willShow() {
        _ = view
        sessionList.isExpanded = false
        select(.now)
        // The footer reads today's numbers from the store; refresh them on open.
        store.refresh { [weak self] _ in self?.rebuildNow() }
    }

    func didClose() {
        statsTimer?.invalidate()
        statsTimer = nil
    }

    func select(_ tab: PanelTab) {
        tabs.selectedSegment = tab.rawValue
        nowView.isHidden = tab != .now
        stats.isHidden = tab != .dashboard
        statsTimer?.invalidate()
        statsTimer = nil
        if tab == .dashboard {
            stats.apply(store.snapshot)
            store.refresh { [weak self] snapshot in self?.stats.apply(snapshot) }
            let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.store.refresh { [weak self] snapshot in self?.stats.apply(snapshot) }
            }
            RunLoop.main.add(t, forMode: .common)
            statsTimer = t
        } else {
            rebuildNow()
        }
        fitSize()
    }

    // NSPopover follows preferredContentSize and animates the change.
    private func fitSize() {
        stack.layoutSubtreeIfNeeded()
        preferredContentSize = NSSize(width: 340, height: stack.fittingSize.height)
    }

    @objc private func tabChanged(_ sender: PanelSegments) {
        select(PanelTab(rawValue: sender.selectedSegment) ?? .now)
    }

    // MARK: top bar

    private func topBar() -> NSView {
        let bar = NSView()
        tabs.target = self
        tabs.action = #selector(tabChanged(_:))
        tabs.setAccessibilityLabel("View")
        let more = PanelButton()
        more.isBordered = false
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More")
        more.contentTintColor = .secondaryLabelColor
        more.toolTip = "Settings and more"
        more.target = self
        more.action = #selector(showMenu(_:))
        for v in [tabs, more] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(v)
        }
        NSLayoutConstraint.activate([
            bar.heightAnchor.constraint(equalToConstant: 44),
            tabs.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 14),
            tabs.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            more.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            more.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            more.widthAnchor.constraint(equalToConstant: 24),
            more.heightAnchor.constraint(equalToConstant: 24),
        ])
        return bar
    }

    // A real NSMenu: checkmarks, separators and ⌘Q come from the system.
    @objc private func showMenu(_ sender: NSButton) {
        let below = sender.isFlipped ? sender.bounds.maxY + 4 : -4
        settingsMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: sender)
    }

    // Short on purpose: each part keeps its settings one step away.
    func settingsMenu() -> NSMenu {
        let s = settings()
        func item(_ title: String, _ action: Selector?, key: String = "", on: Bool = false, tag: String = "",
                  enabled: Bool = true) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.representedObject = tag
            i.isEnabled = enabled
            i.state = on ? .on : .off
            return i
        }
        func toggle(_ title: String, _ tag: String, _ on: Bool, enabled: Bool = true) -> NSMenuItem {
            item(title, #selector(toggleItem(_:)), on: on, tag: tag, enabled: enabled)
        }
        func menu(_ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu()
            m.autoenablesItems = false
            m.items = items
            return m
        }
        func icon(_ image: NSImage?, _ i: NSMenuItem) -> NSMenuItem {
            i.image = image
            // macOS 27 hides menu icons unless asked (1 is .visible). By name, so an older Xcode builds it too.
            if i.responds(to: Selector(("setPreferredImageVisibility:"))) { i.setValue(1, forKey: "preferredImageVisibility") }
            return i
        }
        func icon(_ symbol: String, _ i: NSMenuItem) -> NSMenuItem {
            icon(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), i)
        }
        func sub(_ title: String, _ symbol: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let i = item(title, nil)
            i.submenu = menu(items)
            return icon(symbol, i)
        }

        var bot = [item("In the Notch", #selector(chooseItem(_:)), on: s.notch, tag: "notchBar"),
                   item("In the Menu Bar", #selector(chooseItem(_:)), on: !s.notch, tag: "notchBar"), .separator()]
        // The bot has text beside it only in the menu bar.
        if !s.notch {
            bot += [toggle("Show Activity Text", "showLabel", s.showText), toggle("Show Timer", "showTimer", s.showTimer), .separator()]
        }
        bot.append(toggle("Hide After 5 Minutes", "hideWhenIdle", s.hideWhenIdle))

        // Why it is grey.
        func note(_ why: String, _ tip: String, _ i: NSMenuItem) -> NSMenuItem {
            i.toolTip = tip
            if #available(macOS 14.0, *) { i.badge = NSMenuItemBadge(string: why) } else { i.title += " (\(why))" }
            return i
        }
        func source(_ source: SessionSource) -> NSMenuItem {
            let on = s.followed.contains(source), last = s.followed == [source], missing = !s.installed.contains(source)
            let i = icon(LanguageMarks.mark(of: source.agent)?.sized(14), toggle(source.title, source.rawValue, on, enabled: !last && !missing))
            if missing { return note("Not Installed", "You can turn it on once it is installed.", i) }
            return last ? note("Only One On", "It stays on, or PeekNotch would have nothing to show.", i) : i
        }
        func limit(_ agent: Agent) -> NSMenuItem {
            let follows = s.followed.contains { $0.agent == agent }
            let i = icon(LanguageMarks.mark(of: agent)?.sized(14), toggle(agent.label, agent.rawValue + "Limits", follows && s.limits.contains(agent), enabled: follows))
            if #available(macOS 14.4, *) { i.subtitle = PlanLimits.offer(agent) } else { i.toolTip = PlanLimits.offer(agent) }
            if follows { return i }
            return s.installed.contains { $0.agent == agent } ? note("Off in Sessions", "Turn it on under Sessions first.", i)
                : note("Not Installed", "You can turn it on once it is installed.", i)
        }
        let heading: NSMenuItem
        if #available(macOS 14.0, *) { heading = .sectionHeader(title: "Show Limits For") } else { heading = item("Show Limits For", nil, enabled: false) }
        let hasConfetti = !s.limits.isSubset(of: [.pi])
        let limits = [heading] + [.pi, .claude, .codex, .openCode, .antigravity].map(limit)
            + [.separator(), toggle("Confetti at Reset", "confetti", s.confetti, enabled: hasConfetti)]

        var all = [sub("Bot", "face.smiling", bot),
                   sub("Sessions", "list.bullet", SessionSource.allCases.map(source)),
                   sub("Limits", "gauge", limits)]
        // The Touch Bar has its own text and timer settings; they only apply while it is on.
        if let tb = s.touchBar {
            all.append(sub("Touch Bar", "laptopcomputer", [toggle("Show in Touch Bar", "touchBar", tb.on),
                                                           toggle("Show Activity Text", "touchBarText", tb.showText, enabled: tb.on),
                                                           toggle("Show Timer", "touchBarTimer", tb.showTimer, enabled: tb.on)]))
        }
        all += [sub("Sounds", "speaker.wave.2", [toggle("When Waiting", "permissionSound", s.permission),
                                                 toggle("When Done", "doneSound", s.finish),
                                                 toggle("With Confetti", "confettiSound", s.confettiSound, enabled: hasConfetti && s.confetti)]),
                .separator(),
                icon("power", toggle("Open at Login", "openAtLogin", s.openAtLogin)),
                sub("Help", "questionmark.circle", [item("Check for Updates…", #selector(toggleItem(_:)), tag: "checkForUpdates", enabled: s.canUpdate),
                                                    toggle("Check Every Day", "checksDaily", s.checksDaily, enabled: s.canUpdate),
                                                    .separator(),
                                                    item("Report a Bug…", #selector(reportItem(_:))),
                                                    item("About PeekNotch", #selector(aboutItem(_:)))]),
                .separator(),
                icon("rectangle.portrait.and.arrow.right", item("Quit PeekNotch", #selector(quitItem(_:)), key: "q"))]
        return menu(all)
    }

    // Two choices behind one setting: the checked one is already so.
    @objc private func chooseItem(_ sender: NSMenuItem) {
        if sender.state == .off { toggleItem(sender) }
    }
    @objc private func toggleItem(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        toggled(key)
    }
    @objc private func reportItem(_ sender: NSMenuItem) { reportRequested() }
    @objc private func aboutItem(_ sender: NSMenuItem) { aboutRequested() }
    @objc private func quitItem(_ sender: NSMenuItem) { quitRequested() }

    // MARK: now

    func rebuildNow() {
        guard isViewLoaded else { return }
        nowView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let sessions = rows()
        sessionList.rebuild(sessions)
        let limits = limits(), use = todayUse()
        // The rest of the panel needs about 178 points, and 31 for each limit.
        sessionBox.fit(((view.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? .infinity) - 178 - 31 * CGFloat(limits.count + use.count))
        addToNow(sessions.isEmpty ? emptyState() : sessionBox)
        if !limits.isEmpty || !use.isEmpty {
            limitsView.show(limits, use: use)
            addToNow(limitsView)
        }
        if let line = updateLine() {
            updateView.show(line)
            addToNow(updateView)
        }
        addToNow(footer())
        if !nowView.isHidden { fitSize() }
    }

    private func addToNow(_ v: NSView) {
        nowView.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: nowView.widthAnchor).isActive = true
    }

    func refreshSessions(_ sessions: [SessionRow]) {
        guard isViewLoaded, !nowView.isHidden else { return }
        // A session that starts or ends, or a new order, needs a rebuild.
        // So does the first answer about the limits.
        let limits = limits(), use = todayUse()
        limitsView.show(limits, use: use)
        let line = updateLine()
        if let line { updateView.show(line) }
        if !sessionList.update(sessions) || (limits.isEmpty && use.isEmpty) != (limitsView.superview == nil)
            || (line == nil) != (updateView.superview == nil) { rebuildNow() }
    }

    private func emptyState() -> NSView {
        let holder = NSView()
        let mark = SessionMarkView(state: .idle)
        let guide = Guide(followed: settings().followed)
        let title = panelLabel(guide.isWelcome ? guide.title : "No sessions", font: .systemFont(ofSize: 13, weight: .medium))
        let hint = NSTextField(wrappingLabelWithString: guide.text)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.isSelectable = false
        hint.preferredMaxLayoutWidth = 280
        hint.translatesAutoresizingMaskIntoConstraints = false
        let buttons = GuideButtons()
        buttons.show(guide.isWelcome ? guide.buttons.filter { $0 != .quit } : []) // it is in the ⋯ menu
        buttons.clicked = { [weak self] in self?.guideClicked($0) }
        buttons.translatesAutoresizingMaskIntoConstraints = false
        [mark, title, hint, buttons].forEach(holder.addSubview)
        NSLayoutConstraint.activate([
            mark.topAnchor.constraint(equalTo: holder.topAnchor, constant: 14),
            mark.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            title.topAnchor.constraint(equalTo: mark.bottomAnchor, constant: 8),
            title.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            hint.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            hint.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            hint.widthAnchor.constraint(equalToConstant: 280),
            buttons.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: guide.isWelcome ? 12 : 0),
            buttons.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            buttons.heightAnchor.constraint(equalToConstant: guide.isWelcome ? 72 : 0),
            buttons.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -18),
        ])
        return holder
    }

    // Today's totals, whatever range and agent the Dashboard is set to.
    private func footer() -> NSView {
        let holder = NSView()
        let line = SeparatorView()
        line.translatesAutoresizingMaskIntoConstraints = false
        let s = store.snapshot, cost = Format.cost(s.todayCost.total)
        let left = panelLabel(s.isCounting ? "Counting…" : "Today " + Format.tokens(s.today.total) + " tokens",
                              font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                              color: .secondaryLabelColor)
        let right = panelLabel(s.todayCost.total <= 0 ? "" : s.agents.count == 1 ? cost : s.costOwner + " " + cost,
                               font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                               color: .secondaryLabelColor)
        [line, left, right].forEach(holder.addSubview)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: holder.topAnchor, constant: 6),
            line.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -14),
            line.heightAnchor.constraint(equalToConstant: 1),
            left.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 8),
            left.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 14),
            left.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -10),
            right.firstBaselineAnchor.constraint(equalTo: left.firstBaselineAnchor),
            right.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -16),
        ])
        return holder
    }
}
