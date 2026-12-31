import AppKit
import XCTest
@testable import PiStatusBarKit

// The Now view across ticks: StatusController.panelRows orders the rows, and
// MenuPanelViewController.refreshSessions updates them in place until the
// order changes.
final class MenuPanelTests: XCTestCase {
    private let now: Double = 1_700_000_000
    private var base = ""

    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "pistatusbar-menupanel-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: base + "/sessions", withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: base)
    }

    private func session(_ id: String, _ state: String, ts: Double) -> Session {
        Session(json: ["state": state, "ts": ts, "sessionName": id, "startedAt": ts, "pid": 4242], id: id)
    }

    private func row(_ id: String, _ bot: BotState, _ activity: String, _ elapsed: String,
                     name: String? = nil, focusHint: String = "",
                     badge: BotBadge? = nil, orb: Look = .idle, isOld: Bool = false) -> MenuPanelViewController.SessionRow {
        (bot, name ?? id, activity, elapsed, id, focusHint, badge, orb, .pi, isOld)
    }

    // MARK: panelRows

    func testWaitingFirstThenWorkThenIdleAcrossTwoTicks() {
        let sessions = [
            session("alpha", "thinking", ts: now - 10),
            session("beta", "idle", ts: now),
            session("gamma", "permission", ts: now - 100),
        ]

        let first = StatusController.panelRows(sessions, now: now)
        XCTAssertEqual(first.map(\.id), ["gamma", "alpha", "beta"])
        XCTAssertEqual(first.map(\.bot), [.waiting, .working, .idle])
        XCTAssertEqual(first.map(\.activity), ["Awaiting input", "Misting…", "Idle · just now"])
        XCTAssertEqual(first.map(\.elapsed), ["", "10s", ""])

        // Second tick, same files: alpha's heartbeat is past the 3 minute cap,
        // so it rests and sorts behind the more recent idle session.
        let second = StatusController.panelRows(sessions, now: now + 200)
        XCTAssertEqual(second.map(\.id), ["gamma", "beta", "alpha"])
        XCTAssertEqual(second.map(\.bot), [.waiting, .idle, .idle])
        XCTAssertEqual(second.map(\.elapsed), ["", "", ""])
        XCTAssertEqual(second.map(\.activity), ["Awaiting input", "Idle · 3m", "Idle · 3m"])
    }

    // Open counts, used or not: Pi writes this file as it opens, Claude the other.
    func testAnOpenSessionHasARowBeforeItsFirstPrompt() throws {
        let pi = Session(json: ["state": "idle", "project": "shop", "ts": now - 2700, "pid": 4242, "started": false], id: "p")
        let claude = try XCTUnwrap(Session(claude: ["entrypoint": "cli", "status": "idle", "cwd": "/w/site", "pid": 4243,
                                                    "statusUpdatedAt": (now - 2800) * 1000], id: "1"))
        for (at, piRest, claudeRest) in [(now, "45m", "46m"), (now + 3600, "1h", "1h")] {
            let working = session("busy", "thinking", ts: at)
            let rows = StatusController.panelRows([pi, claude, working], now: at)
            XCTAssertEqual(rows.map(\.id), ["busy", "p", "claude-1"])
            XCTAssertEqual(rows.map(\.name), ["busy", "shop", "site"])
            XCTAssertEqual(rows.dropFirst().map(\.activity), ["Idle · " + piRest, "Claude CLI · site · Idle · " + claudeRest])
        }
    }

    func testEachStateHasItsOrb() {
        func orb(_ state: String, _ label: String = "", at: Double) -> Look {
            StatusController.panelRows([Session(json: ["state": state, "ts": now, "label": label], id: "a")], now: at)[0].orb
        }
        XCTAssertEqual(orb("thinking", at: now), .reasoning)
        XCTAssertEqual(orb("tool", "Running command", at: now), .working)
        XCTAssertEqual(orb("tool", "Editing", at: now), .workingGyro)
        XCTAssertEqual(orb("tool", "Writing", at: now), .workingGyro)
        XCTAssertEqual(orb("tool", "Searching", at: now), .searching)
        XCTAssertEqual(orb("tool", "Searching the web", at: now), .searching)
        XCTAssertEqual(orb("tool", "Shortening the chat", at: now), .compacting)
        XCTAssertEqual(orb("tool", "Using the browser", at: now), .usingTap)
        XCTAssertEqual(orb("tool", "Using browser_click", at: now), .usingTap, "a tool of Pi's own")
        XCTAssertEqual(orb("tool", "Using todo", at: now), .working)
        XCTAssertEqual(orb("permission", at: now), .waiting)
        XCTAssertEqual(orb("done", at: now), .idle)
        XCTAssertEqual(orb("thinking", at: now + 200), .idle, "a stale session rests")
    }

    func testAnOrbInAClosedPartOfAWindowDoesNotAnimate() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 60, height: 60)), orb = OrbView(state: .working)
        holder.isHidden = true
        holder.addSubview(orb)
        window.contentView?.addSubview(holder)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        XCTAssertFalse(orb.isSeen)
        XCTAssertFalse(orb.isRunning)
    }

    func testRowsCarryTheBadgeAcrossTicks() {
        let sessions = [session("ask", "permission", ts: now), session("fin", "done", ts: now),
                        session("old", "idle", ts: now - 50)]
        let finishedAt = ["fin": now - 1]
        let first = StatusController.panelRows(sessions, finishedAt: finishedAt, now: now)
        XCTAssertEqual(first.map(\.id), ["ask", "fin", "old"])
        XCTAssertEqual(first.map(\.badge), [.attention, .done, nil])

        // Second tick, four seconds after the finish: the tick is gone.
        let second = StatusController.panelRows(sessions, finishedAt: finishedAt, now: now + 3)
        XCTAssertEqual(second.map(\.badge), [.attention, nil, nil])
    }

    func testFocusHintFollowsTheTerminalTarget() {
        let pane = Session(json: ["state": "idle", "ts": now, "terminalApp": "tmux",
                                  "terminalWindowId": "%3", "term_program": "iTerm.app"], id: "pane")
        let app = Session(json: ["state": "idle", "ts": now, "term_program": "iTerm.app"], id: "app")
        let none = Session(json: ["state": "idle", "ts": now, "term_program": "Calculator"], id: "none")
        XCTAssertEqual(StatusController.focusHint(pane), "Focus this session in tmux", "a pane id wins")
        XCTAssertEqual(StatusController.focusHint(app), "Bring iTerm to the front")
        XCTAssertEqual(StatusController.focusHint(none), "", "no known target, no hint")
        XCTAssertEqual(StatusController.panelRows([pane], now: now).map(\.focusHint),
                       ["Focus this session in tmux"])
        // Its app has no link to one session, the others' have.
        var agents = Session(json: ["state": "idle", "ts": now], id: "x")
        agents.source = .antigravityApp
        XCTAssertEqual(StatusController.focusHint(agents), "Open Antigravity")
        agents.source = .openCodeApp
        agents.appLink = URL(string: "opencode://session/ses_1")
        XCTAssertEqual(StatusController.focusHint(agents), "Open this session in OpenCode")
    }

    // MARK: refreshSessions

    func testRefreshUpdatesRowsInPlaceUntilTheOrderChanges() throws {
        let vc = MenuPanelViewController(store: DashboardStore(cachePath: base + "/cache.json",
                                                               sessionRoot: base + "/sessions"))
        var current = [row("a", .working, "Running bash", "5s"), row("b", .idle, "Idle", "")]
        vc.rows = { current }
        _ = vc.view
        XCTAssertEqual(vc.sessionOrder, ["a", "b"])
        let firstRow = try XCTUnwrap(vc.sessionViews["a"]?.row)
        XCTAssertNil(firstRow.toolTip, "no target, no tooltip")

        // Second tick, same order: the same views, new text and a new target.
        current = [row("a", .working, "Reading file", "6s", name: "renamed",
                       focusHint: "Focus this session in tmux"),
                   row("b", .waiting, "Awaiting input", "", badge: .attention, orb: .waiting)]
        vc.refreshSessions(current)
        XCTAssertEqual(vc.sessionViews["b"]?.mark.badge, .attention, "the badge updates in place")
        XCTAssertNil(vc.sessionViews["a"]?.mark.badge)
        XCTAssertEqual(vc.sessionViews["b"]?.mark.state, .waiting, "the orb changes in place")
        let a = try XCTUnwrap(vc.sessionViews["a"])
        XCTAssertTrue(a.row === firstRow, "an unchanged order keeps the row")
        XCTAssertEqual(a.name.stringValue, "renamed")
        XCTAssertEqual(a.row.toolTip, "Focus this session in tmux")
        XCTAssertEqual(a.row.accessibilityLabel(), "renamed")
        XCTAssertEqual(a.row.accessibilityHelp(), "Focus this session in tmux")
        XCTAssertEqual(a.activity.stringValue, "Reading file")
        XCTAssertEqual(a.elapsed.stringValue, "6s")
        XCTAssertEqual(a.row.accessibilityValue() as? String, "Reading file, 6s")
        XCTAssertEqual(vc.sessionViews["b"]?.activity.stringValue, "Awaiting input")
        XCTAssertEqual(vc.sessionViews["b"]?.row.accessibilityValue() as? String, "Awaiting input")

        // Third tick, the waiting session moves up: the rows are rebuilt.
        current = [current[1], current[0]]
        vc.refreshSessions(current)
        XCTAssertEqual(vc.sessionOrder, ["b", "a"])
        XCTAssertFalse(vc.sessionViews["a"]?.row === firstRow, "a new order rebuilds the rows")
        XCTAssertEqual(vc.sessionViews["a"]?.activity.stringValue, "Reading file")
    }

    func testAnUnnamedSessionShowsItsFirstPromptAndProject() {
        let now: Double = 1_700_000_000
        func row(_ name: String, _ first: String) -> MenuPanelViewController.SessionRow {
            StatusController.panelRows([Session(json: ["state": "idle", "ts": now, "sessionName": name, "project": "testing",
                                                       "firstMessage": first], id: "a")], now: now)[0]
        }
        XCTAssertEqual(row("", "how many sessions?").name, "how many sessions?")
        XCTAssertEqual(row("", "how many sessions?").activity, "testing · Idle · just now")
        XCTAssertEqual(row("my fix", "how many sessions?").name, "my fix", "a name wins")
        XCTAssertEqual(row("my fix", "how many sessions?").activity, "Idle · just now")
        XCTAssertEqual(row("", "").name, "testing", "nothing said yet: the folder")
        XCTAssertEqual(row("", "").activity, "Idle · just now")
    }

    func testOnlyIdleSessionsFold() {
        func above(_ bots: BotState...) -> Int { SessionListView.above(bots.map { row("a", $0, "", "") }) }
        XCTAssertEqual(above(), 0)
        XCTAssertEqual(above(.idle, .idle, .idle), 3)
        XCTAssertEqual(above(.idle, .idle, .idle, .idle), 4, "one left over shows")
        XCTAssertEqual(above(.idle, .idle, .idle, .idle, .idle), 3)
        XCTAssertEqual(above(.waiting, .working, .idle, .idle, .idle), 3)
        XCTAssertEqual(above(.waiting, .working, .working, .working, .working), 5, "none that works or waits is hidden")
        XCTAssertEqual(above(.waiting, .working, .working, .working, .idle, .idle), 4)
    }

    func testAnIdleSessionHidesAfterTwoHoursAndGoesAfterADay() {
        let list = SessionListView()
        let idle = [session("new", "idle", ts: now), session("noon", "idle", ts: now - 3600), session("early", "idle", ts: now - 7199),
                    session("yesterday", "idle", ts: now - 86_399)]
        func shown(_ at: Double) -> [String] {
            let rows = StatusController.panelRows(idle + [session("asks", "permission", ts: at - 10)], now: at)
            if !list.update(rows) { list.rebuild(rows) }
            return list.sessionOrder + (list.fold.superview == nil ? [] : [list.fold.accessibilityLabel() ?? ""])
        }
        XCTAssertEqual(shown(now), ["asks", "new", "noon", "2 more idle sessions"], "three rows at most, as before")
        XCTAssertEqual(shown(now + 1), ["asks", "new", "noon", "1 more idle sessions"], "a day old: gone")
        XCTAssertEqual(shown(now + 3599), ["asks", "new", "noon", "1 more idle sessions"])
        for _ in 1...2 { XCTAssertEqual(shown(now + 3600), ["asks", "new", "2 more idle sessions"], "two hours") }
        XCTAssertEqual(shown(now + 7200), ["asks", "3 more idle sessions"])
        XCTAssertEqual(StatusController.panelRows(idle, now: now + 7200).map(\.id), ["new", "noon", "early"], "a click still shows them")
        XCTAssertEqual(shown(now + 86_400), ["asks"])
    }

    // The click hands over only the id; StatusController reads the session's
    // current terminal target at that moment.
    func testClickingARowRequestsFocusById() throws {
        let vc = MenuPanelViewController(store: DashboardStore(cachePath: base + "/cache.json",
                                                               sessionRoot: base + "/sessions"))
        vc.rows = { [self.row("a", .idle, "Idle", "")] }
        var requested: [String] = []
        vc.focusSessionRequested = { requested.append($0) }
        _ = vc.view
        try XCTUnwrap(vc.sessionViews["a"]?.row.activate)()
        XCTAssertEqual(requested, ["a"])
    }

    func testALongListScrollsInThePanel() throws {
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame.height
        let vc = MenuPanelViewController(store: DashboardStore(cachePath: base + "/cache.json", sessionRoot: base + "/sessions"))
        var count = 60
        vc.rows = { (0..<count).map { self.row("s\($0)", .idle, "Idle", "") } }
        _ = vc.view
        XCTAssertEqual(vc.sessionOrder, ["s0", "s1", "s2"])
        let short = vc.preferredContentSize.height
        let fold = try XCTUnwrap(vc.sessionViews["s0"]?.row.superview as? SessionListView).fold
        try XCTUnwrap(fold.activate)()
        XCTAssertEqual(vc.sessionOrder.count, 60)
        XCTAssertLessThan(vc.preferredContentSize.height, screen)
        let long = vc.preferredContentSize.height
        XCTAssertGreaterThan(long, short)
        vc.refreshSessions(vc.rows())
        XCTAssertEqual(vc.sessionOrder.count, 60, "a tick leaves it open")
        vc.willShow()
        XCTAssertEqual(vc.preferredContentSize.height, short, "opened again it is short again")
        count = 2
        vc.rebuildNow()
        XCTAssertLessThan(vc.preferredContentSize.height, long)
        XCTAssertGreaterThan(vc.preferredContentSize.height, 88 + 44)
    }

    // MARK: colours before the first click

    // The colour at a point, 1 pt per pixel, y from the top.
    private func color(_ view: NSView, _ x: Int, _ y: Int) throws -> [Int] {
        let r = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width), pixelsHigh: Int(view.bounds.height),
                                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        view.cacheDisplay(in: view.bounds, to: r)
        let c = try XCTUnwrap(r.colorAt(x: x, y: y))
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { Int(($0 * 10).rounded()) }
    }

    func testThePickedSegmentHasItsColourWithoutAClick() throws {
        let control = PanelSegments(labels: ["One", "Two"])
        control.fill = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        control.selectedSegment = 1
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 50), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView?.addSubview(control)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isKeyWindow)
        XCTAssertEqual(try color(control, Int(control.bounds.maxX) - 5, 12), [10, 0, 0, 10])
        XCTAssertNotEqual(try color(control, 5, 12), [10, 0, 0, 10])
        XCTAssertEqual(control.buttons.map { $0.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor },
                       [.labelColor, .white])
    }

    func testAClickPicksASegmentAndASecondOneKeepsIt() {
        final class Target: NSObject {
            var log: [Int] = []
            @objc func picked(_ sender: PanelSegments) { log.append(sender.selectedSegment) }
        }
        let control = PanelSegments(labels: ["One", "Two"]), target = Target()
        control.target = target
        control.action = #selector(Target.picked(_:))
        control.selectedSegment = 0
        XCTAssertEqual(target.log, [], "only a click tells")
        for _ in 1...2 {
            control.buttons[1].performClick(nil)
            XCTAssertEqual(control.selectedSegment, 1)
            XCTAssertEqual(control.buttons.map(\.state), [.off, .on])
        }
        XCTAssertEqual(target.log, [1, 1])
    }

    func testThePanelHasASolidBackgroundInItsOwnShape() throws {
        let back = PanelBackground(frame: NSRect(x: 0, y: 0, width: 340, height: 111))
        XCTAssertEqual(try color(back, 170, 60), [0, 0, 0, 10], "black like the notch, on a light Mac too")
        XCTAssertEqual(try color(back, 1, 109)[3], 0, "round corners")
        XCTAssertEqual(try color(back, 60, 4)[3], 0, "nothing beside the arrow")
    }

    // MARK: settings

    private func settingsPanel() -> MenuPanelViewController {
        MenuPanelViewController(store: DashboardStore(cachePath: base + "/cache.json", sessionRoot: base + "/sessions"))
    }
    // "-" for a line, "✓" for on, brackets for greyed out.
    private func lines(_ menu: NSMenu?) -> [String] {
        (menu?.items ?? []).map {
            $0.isSeparatorItem ? "-" : ($0.state == .on ? "✓ " : "") + ($0.isEnabled ? $0.title : "(\($0.title))")
        }
    }

    func testTheMenuIsShortAndKeepsEverySetting() throws {
        let panel = settingsPanel()
        var settings = MenuPanelViewController.Settings.off
        settings.notch = true
        settings.hideWhenIdle = true
        settings.permission = true
        settings.openAtLogin = true
        panel.settings = { settings }
        XCTAssertEqual(lines(panel.settingsMenu()), ["Bot", "Sessions", "Limits", "Sounds", "-", "✓ Open at Login", "Help", "-", "Quit PeekNotch"])
        func sessions(_ installed: Set<SessionSource>, _ followed: Set<SessionSource>) -> [String] {
            (settings.installed, settings.followed) = (installed, followed)
            let items = panel.settingsMenu().item(withTitle: "Sessions")?.submenu?.items ?? []
            guard #available(macOS 14.0, *) else { return [] }
            return items.map { ($0.state == .on ? "✓ " : "") + ($0.isEnabled ? $0.title : "(\($0.title))") + ($0.badge?.stringValue.map { " " + $0 } ?? "") }
        }
        if #available(macOS 14.0, *) {
            XCTAssertEqual(sessions([], []), ["(Pi) Not Installed", "(Claude CLI) Not Installed", "(Claude App) Not Installed",
                                             "(Codex CLI) Not Installed", "(Codex App) Not Installed",
                                             "(OpenCode CLI) Not Installed", "(OpenCode App) Not Installed",
                            "(Antigravity CLI) Not Installed", "(Antigravity App) Not Installed"])
            XCTAssertEqual(sessions([.pi], [.pi]), ["✓ (Pi) Only One On", "(Claude CLI) Not Installed", "(Claude App) Not Installed",
                                                   "(Codex CLI) Not Installed", "(Codex App) Not Installed",
                                             "(OpenCode CLI) Not Installed", "(OpenCode App) Not Installed",
                            "(Antigravity CLI) Not Installed", "(Antigravity App) Not Installed"])
            XCTAssertEqual(sessions([.pi, .claudeApp, .codexApp], [.pi, .claudeApp]),
                           ["✓ Pi", "(Claude CLI) Not Installed", "✓ Claude App", "(Codex CLI) Not Installed", "Codex App",
                            "(OpenCode CLI) Not Installed", "(OpenCode App) Not Installed",
                            "(Antigravity CLI) Not Installed", "(Antigravity App) Not Installed"])
        }

        settings.installed = Set(SessionSource.allCases)
        settings.followed = [.claudeCLI]
        settings.confetti = true
        settings.touchBar = .init(on: false, showText: true, showTimer: false)
        let menu = panel.settingsMenu()
        XCTAssertEqual(lines(menu), ["Bot", "Sessions", "Limits", "Touch Bar", "Sounds", "-", "✓ Open at Login", "Help", "-", "Quit PeekNotch"])
        func sub(_ title: String) -> [String] { lines(menu.item(withTitle: title)?.submenu) }
        XCTAssertEqual(sub("Bot"), ["✓ In the Notch", "In the Menu Bar", "-", "✓ Hide After 5 Minutes"], "no text settings for the notch")
        XCTAssertEqual(sub("Sessions"), ["Pi", "✓ (Claude CLI)", "Claude App", "Codex CLI", "Codex App", "OpenCode CLI", "OpenCode App", "Antigravity CLI", "Antigravity App"], "the last one stays on")
        let logos = menu.item(withTitle: "Sessions")?.submenu?.items.map(\.image) ?? []
        XCTAssertEqual(logos.map { $0?.size }, Array(repeating: NSSize(width: 14, height: 14), count: 9), "each agent has its logo")
        XCTAssertEqual(LanguageMarks.pi?.image.size, NSSize(width: 24, height: 24), "the shared one keeps its size")
        XCTAssertEqual(Set([0, 1, 3, 5, 7].map { logos[$0]?.tiffRepresentation }).count, 5, "each its own")
        XCTAssertEqual(menu.item(withTitle: "Limits")?.submenu?.items.first?.title, "Show Limits For")
        XCTAssertEqual(Array(sub("Limits").dropFirst()), ["(Pi)", "Claude", "(Codex)", "(OpenCode)", "(Antigravity)", "-", "✓ (Confetti at Reset)"], "only what Sessions follows")
        let agents = menu.item(withTitle: "Limits")?.submenu?.items[1...5] ?? []
        XCTAssertEqual(agents.map { $0.image?.size }, Array(repeating: NSSize(width: 14, height: 14), count: 5))
        if #available(macOS 14.4, *) {
            XCTAssertEqual(agents.map(\.subtitle), ["Today's tokens and cost", "5-hour and weekly", "5-hour and weekly, or monthly if free",
                                                    "5-hour, weekly and monthly with Go, or today's use", "Weekly, for the Gemini models"])
            XCTAssertEqual(agents.map { $0.badge?.stringValue }, ["Off in Sessions", nil, "Off in Sessions", "Off in Sessions", "Off in Sessions"])
        }
        (settings.followed, settings.limits) = ([.pi, .claudeCLI, .codexApp], [.claude, .openCode])
        XCTAssertEqual(Array(lines(panel.settingsMenu().item(withTitle: "Limits")?.submenu).dropFirst()),
                       ["Pi", "✓ Claude", "Codex", "(OpenCode)", "(Antigravity)", "-", "✓ Confetti at Reset"])
        XCTAssertEqual(sub("Touch Bar"), ["Show in Touch Bar", "✓ (Show Activity Text)", "(Show Timer)"])
        XCTAssertEqual(sub("Sounds"), ["✓ When Waiting", "When Done", "(With Confetti)"], "no limits, no confetti")
        func sounds() -> [String] { lines(panel.settingsMenu().item(withTitle: "Sounds")?.submenu) }
        settings.confettiSound = true
        XCTAssertEqual(sounds(), ["✓ When Waiting", "When Done", "✓ With Confetti"])
        settings.confetti = false
        XCTAssertEqual(sounds(), ["✓ When Waiting", "When Done", "✓ (With Confetti)"], "confetti is off")
        XCTAssertEqual(sub("Help"), ["(Check for Updates…)", "(Check Every Day)", "-", "Report a Bug…", "About PeekNotch"], "a copy without the key")
        (settings.canUpdate, settings.checksDaily) = (true, true)
        XCTAssertEqual(lines(panel.settingsMenu().item(withTitle: "Help")?.submenu),
                       ["Check for Updates…", "✓ Check Every Day", "-", "Report a Bug…", "About PeekNotch"])
        XCTAssertEqual(menu.items.filter { !$0.isSeparatorItem && $0.image == nil }.map(\.title), [], "each symbol exists")

        settings.notch = false
        settings.showText = true
        XCTAssertEqual(lines(panel.settingsMenu().item(withTitle: "Bot")?.submenu),
                       ["In the Notch", "✓ In the Menu Bar", "-", "✓ Show Activity Text", "Show Timer", "-", "✓ Hide After 5 Minutes"])
    }

    func testEachLineDoesItsOwnThing() throws {
        let panel = settingsPanel()
        var settings = MenuPanelViewController.Settings.off, log: [String] = []
        settings.installed = Set(SessionSource.allCases)
        settings.followed = settings.installed
        (settings.limits, settings.confetti) = ([.claude], true)
        settings.touchBar = .init(on: true, showText: true, showTimer: true)
        panel.settings = { settings }
        panel.toggled = { log.append($0) }
        panel.reportRequested = { log.append("report") }
        panel.aboutRequested = { log.append("about") }
        panel.quitRequested = { log.append("quit") }
        func pickAll(_ menu: NSMenu) {
            for (n, i) in menu.items.enumerated() where !i.isSeparatorItem {
                if let sub = i.submenu { pickAll(sub) } else { menu.performActionForItem(at: n) }
            }
        }
        pickAll(panel.settingsMenu())
        // The bot is in the menu bar, so picking that place again changes nothing.
        XCTAssertEqual(log, ["notchBar", "showLabel", "showTimer", "hideWhenIdle", "showPi", "showClaudeCLI", "showClaudeApp", "showCodexCLI", "showCodexApp",
                             "showOpenCodeCLI", "showOpenCodeApp", "showAntigravityCLI", "showAntigravityApp",
                             "piLimits", "claudeLimits", "codexLimits", "opencodeLimits", "antigravityLimits", "confetti", "touchBar", "touchBarText", "touchBarTimer", "permissionSound", "doneSound", "confettiSound",
                             "openAtLogin", "report", "about", "quit"])
    }
}
