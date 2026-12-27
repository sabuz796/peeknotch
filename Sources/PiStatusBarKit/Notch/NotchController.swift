import Cocoa

// The black bar at the top centre of the screen, around the notch or in its
// place. Closed it shows the bot and how many sessions are working; the mouse
// opens it on the sessions, a click on one opens its card, and a risky command
// opens it by itself, as does a finished turn for half a minute. It never takes
// the keyboard: the terminal keeps it, and the same question is there. When Pi
// has long been idle it is away: off the screen until the mouse rests where it was.
final class NotchController: NSObject {
    private lazy var panel = makePanel()
    private lazy var content = NotchView()
    private(set) var isOn = false
    private(set) var isHovered = false
    private(set) var isCovered = false // the panel hangs from the closed bar
    var isAway = false { didSet { if isOn { settle() } } }
    private var menu: NSMenu? // open under the bot; the bar stays open behind it
    private(set) var ask: NotchRules.Ask?
    private(set) var hasNews = false // a Claude limit started over
    private(set) var guide: Guide? // nothing to show yet, and how to begin
    private(set) var done: NotchRules.Card? // a turn just finished
    var limits: [ClaudeLimit] = [] // shown with the next update
    var update = UpdateState() // as well
    private var shownAt: TimeInterval = 0
    private var target: NSRect = .zero
    private var picked: String? // the session whose card was opened from the list
    private var rows: [MenuPanelViewController.SessionRow] = []
    private var waiting = 0

    var answered: (NotchRules.Ask, Bool) -> Void = { _, _ in }
    var focusRequested: (String) -> Void = { _ in }
    var dashboardRequested: () -> Void = {}
    var claudeRequested: () -> Void = {}
    var guideClicked: (Guide.Button) -> Void = { _ in }
    var guideEnded: () -> Void = {} // by itself
    var settingsRequested: () -> Void = {}
    var popUp: (NSMenu, NSPoint) -> Void = { $0.popUp(positioning: nil, at: $1, in: nil) }
    var card: (String) -> NotchRules.Card? = { _ in nil }
    var mouse: () -> NSPoint = { NSEvent.mouseLocation }
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    var isOpen: Bool { isHovered || opensItself }
    private var opensItself: Bool { ask != nil || hasNews || done != nil || (guide != nil && !isCovered) }
    var view: NotchView { content }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        if on {
            content.hoverChanged = { [weak self] inside in self?.mouse(inside: inside) }
            content.answerClicked = { [weak self] allow in self?.clicked(allow: allow) }
            content.list.focusRequested = { [weak self] id in
                guard let self else { return }
                if self.ask == nil, self.card(id) != nil { self.pick(id) } else { self.open(id) }
            }
            content.backClicked = { [weak self] in self?.pick(nil) }
            content.openClicked = { [weak self] id in self?.open(id) }
            content.dashboardClicked = { [weak self] in self?.dashboardRequested() }
            content.newsClicked = { [weak self] open in
                self?.dropNews()
                if open { self?.claudeRequested() }
            }
            content.guideButtons.clicked = { [weak self] button in
                if button == .ok || button == .login { self?.show(guide: nil) }
                self?.guideClicked(button)
            }
            content.updateLine.clicked = { [weak self] in self?.guideClicked($0) }
            content.settingsClicked = { [weak self] in self?.settingsRequested() }
            render(animated: false)
            panel.orderFrontRegardless()
        } else {
            isHovered = false
            picked = nil
            ask = nil
            hasNews = false
            done = nil
            guide = nil
            panel.orderOut(nil)
        }
    }

    func showLead(_ bot: BotState, badge: BotBadge?) {
        guard isOn else { return }
        content.mark.show(bot)
        content.mark.badge = badge
    }

    func update(rows: [MenuPanelViewController.SessionRow], asks: [NotchRules.Ask]) {
        guard isOn else { return }
        let next = NotchRules.current(shown: ask?.id, asks: asks)
        if next?.id != ask?.id {
            shownAt = clock()
            if next != nil { menu?.cancelTracking() } // it would hide part of the question
        }
        ask = next
        if ask != nil { hasNews = false }
        // Back at work, or gone: it is no longer finished.
        if ask != nil || rows.first(where: { $0.id == done?.id })?.bot != .idle { done = nil }
        waiting = asks.count
        // A click opens the card. Under a question there is no room for one, and
        // Claude's sessions have none, so there it goes to the terminal, as in the panel.
        self.rows = ask != nil ? rows : rows.map { var row = $0; if !row.claude { row.focusHint = "Show this session" }; return row }
        // An exit can be missed while the bar changes size under the mouse.
        // The top row of pixels reports a point on the edge, hence the margin.
        if isHovered, menu == nil, panel.isVisible, !isUnderMouse {
            isHovered = false
            picked = nil
            done = nil
            dropReady()
        }
        // Off the screen it gets no mouse events, and lets clicks through.
        if isAway, !panel.isVisible, isUnderMouse { perform(#selector(arrive), with: nil, afterDelay: 0.2) }
        render(animated: true)
    }

    private func pick(_ id: String?) {
        picked = id
        done = nil
        render(animated: true)
    }

    private func open(_ id: String) {
        focusRequested(id)
        isHovered = false
        picked = nil
        done = nil
        render(animated: true)
    }

    private func render(animated: Bool) {
        let shown = NotchRules.shownSession(asking: ask?.session, picked: picked, sessions: rows.map(\.id))
        let now = Date().timeIntervalSince1970
        content.show(rows, claudeBackAt: ClaudeLimits.backAt(limits, now: now), now: now)
        content.show(limits, now: now)
        content.show(update)
        content.show(done ?? shown.flatMap(card), ask: ask, waiting: waiting)
        layout(animated: animated)
    }

    private func clicked(allow: Bool) {
        guard let ask, NotchRules.acceptsClick(shownAt: shownAt, now: clock()) else { return }
        answered(ask, allow)
    }

    // Opens by itself for a few seconds, unless a question or the panel is there.
    func tell(title: String, text: String) {
        guard isOn, ask == nil, guide == nil, !isCovered else { return }
        content.showNews(title: title, text: text)
        hasNews = true
        done = nil
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(dropNews), object: nil)
        perform(#selector(dropNews), with: nil, afterDelay: 7)
        render(animated: true)
    }
    @objc private func dropNews() {
        guard hasNews else { return }
        hasNews = false
        render(animated: true)
    }

    // Opens by itself on the finished session alone; the others are a hover away.
    // Not under the mouse, which is on something else, nor over a question or
    // news. Leaving it closes it; until then the mouse holds it open.
    func finish(_ card: NotchRules.Card) {
        guard isOn, ask == nil, guide == nil, !hasNews, !isCovered, !isHovered else { return }
        done = card
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(dropDone), object: nil)
        perform(#selector(dropDone), with: nil, afterDelay: 30)
        render(animated: true)
    }
    @objc private func dropDone() {
        guard done != nil, !isHovered else { return }
        done = nil
        render(animated: true)
    }

    // The one that says what to start goes by itself, unless the mouse is on it.
    // The welcome stays until something is installed.
    func show(guide new: Guide?) {
        guard isOn, new != guide else { return }
        guide = new
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(guideIsOver), object: nil)
        if let new {
            hasNews = false
            content.show(guide: new)
            if !new.stays { perform(#selector(guideIsOver), with: nil, afterDelay: 10) }
        }
        render(animated: true)
    }
    @objc private func guideIsOver() {
        guard !isHovered else { return }
        dropReady()
        render(animated: true)
    }
    private func dropReady() {
        guard guide?.stays == false else { return }
        guide = nil
        guideEnded()
    }

    // MARK: hover

    private var isUnderMouse: Bool { target.insetBy(dx: -2, dy: -2).contains(mouse()) }

    // Still there a moment later: not a mouse passing by.
    @objc private func arrive() { if isAway, isUnderMouse { setHovered(true) } }

    // Leaving waits a moment, so brushing past the edge does not close it.
    private func mouse(inside: Bool) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(leave), object: nil)
        if inside { setHovered(true) } else { perform(#selector(leave), with: nil, afterDelay: 0.25) }
    }
    @objc private func leave() { if menu == nil { setHovered(false) } }

    func setHovered(_ hovered: Bool) {
        guard isOn, hovered != isHovered, !(hovered && isCovered) else { return }
        isHovered = hovered
        if !hovered {
            picked = nil
            done = nil
            dropReady()
        }
        render(animated: true)
    }

    // The bar closes at once, so the panel hangs from its final place, and stays
    // closed until the panel goes; then the mouse may already be on it.
    func setCovered(_ covered: Bool) {
        isCovered = covered
        guard isOn else { return }
        if covered {
            isHovered = false
            picked = nil
            hasNews = false
            done = nil
            dropReady()
            render(animated: false)
        } else if isUnderMouse {
            setHovered(true)
        }
    }

    // Under the bot's place in the open bar, which a quick click gets ahead of.
    // Returns when the menu closes.
    func show(_ menu: NSMenu) {
        guard isOn, self.menu == nil else { return }
        setHovered(true)
        self.menu = menu
        content.settings.isLit = true
        popUp(menu, NSPoint(x: target.minX + 5, y: target.maxY - content.barHeight - 4))
        content.settings.isLit = false
        self.menu = nil
        if !isUnderMouse { setHovered(false) }
    }

    // MARK: window

    private var isWanted: Bool { isOn && (!isAway || isOpen || isCovered || menu != nil) }

    private func settle() {
        if isWanted {
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else if panel.isVisible {
            perform(#selector(vanish), with: nil, afterDelay: 0.25) // once it has closed
        }
    }
    @objc private func vanish() { if !isWanted { panel.orderOut(nil) } }

    // The screen with a notch, else the one with the menu bar. Read on every
    // tick, so plugging in a display moves the bar without an observer.
    private func layout(animated: Bool) {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        var bar: CGFloat = 0, notch: CGFloat = 0
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            bar = screen.safeAreaInsets.top
            notch = screen.frame.width - left.width - right.width
        }
        let capsule = notch == 0 && !isOpen
        if notch == 0 { bar = NotchRules.capsuleHeight(menuBar: screen.frame.maxY - screen.visibleFrame.maxY) }
        content.room = screen.frame.maxY - bar - screen.visibleFrame.minY
        content.setOpen(isOpen, hovered: isHovered, news: ask == nil && (hasNews || guide != nil), done: done != nil, capsule: capsule, barHeight: bar)
        settle()
        // Over a full-screen app only when it opens by itself.
        let spaces: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let wanted = opensItself ? spaces.union(.fullScreenAuxiliary) : spaces
        if panel.collectionBehavior != wanted { panel.collectionBehavior = wanted }

        let frame = NotchRules.frame(screen: screen.frame, barHeight: bar, notchWidth: notch,
                                     hasCount: !content.count.stringValue.isEmpty, isWide: content.countsDown, hasArrow: update.hasArrow,
                                     openHeight: isOpen ? content.openHeight : nil)
        guard frame != target else { return }
        target = frame
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.25
                c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1)
                panel.animator().setFrame(frame, display: true)
                content.setMargins(capsule: capsule, animated: true)
            }
        } else {
            content.setMargins(capsule: capsule, animated: false)
            // Replaces a resize still under way, which would win over setFrame.
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0
                panel.animator().setFrame(frame, display: true)
            }
            panel.setFrame(frame, display: true)
        }
    }

    private func makePanel() -> NSPanel {
        let p = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        // Black like the notch in light and dark, so its text is always light.
        p.appearance = NSAppearance(named: .darkAqua)
        p.contentView = content
        return p
    }
}

// AppKit moves windows out from under the menu bar; this one belongs there.
private final class NotchPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
}
