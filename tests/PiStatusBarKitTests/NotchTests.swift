import Cocoa
import XCTest
@testable import PiStatusBarKit

final class NotchTests: XCTestCase {
    private let idA = "0b0e8f3a-52a7-4c0e-9d5c-1f2a3b4c5d6e"
    private let idB = "7c1d2e3f-0a1b-4c2d-8e3f-4a5b6c7d8e9f"

    private func session(_ id: String, request: Any?, state: String = "permission", ts: Double = 1000) -> Session {
        var o: [String: Any] = ["state": state, "project": id, "ts": ts, "pid": 1]
        o["request"] = request
        return Session(json: o, id: id)
    }

    // MARK: the request in the state file

    func testRequestIsReadFromTheStateFile() {
        let s = session("a", request: ["id": idA, "command": "rm -rf build"])
        XCTAssertEqual(s.request?.id, idA)
        XCTAssertEqual(s.request?.command, "rm -rf build")
    }

    func testABadRequestIsDropped() {
        for bad: Any in [["id": "../../evil", "command": "x"], ["id": idA + "/..", "command": "x"], ["id": 5, "command": "x"],
                         ["id": idA], ["id": idA, "command": ""], ["id": idA, "command": 7], "text", NSNull()] {
            XCTAssertNil(session("a", request: bad).request, "\(bad)")
        }
    }

    // MARK: rules

    func testPendingListsOnlyOpenRequestsOldestFirst() {
        let sessions = [
            session("new", request: ["id": idB, "command": "sudo b"], ts: 1005),
            session("old", request: ["id": idA, "command": "rm -r a"], ts: 1000),
            session("dialog", request: nil),
            session("moved-on", request: ["id": idA, "command": "x"], state: "tool"),
        ]
        XCTAssertEqual(NotchRules.pending(sessions, answered: [], now: 1010), [
            .init(id: idA, session: "old", command: "rm -r a"), .init(id: idB, session: "new", command: "sudo b"),
        ])
        XCTAssertEqual(NotchRules.pending(sessions, answered: [idA], now: 1010).map(\.session), ["new"])
        XCTAssertEqual(NotchRules.pending(sessions, answered: [], now: 1005 + 7201), [], "two hours old: stale")
    }

    func testTheQuestionOnScreenStaysUntilAnswered() {
        let a = NotchRules.Ask(id: "a", session: "s", command: "x"), b = NotchRules.Ask(id: "b", session: "s", command: "y")
        XCTAssertEqual(NotchRules.current(shown: nil, asks: [a, b]), a)
        XCTAssertEqual(NotchRules.current(shown: "b", asks: [a, b]), b, "an older one does not push it away")
        XCTAssertEqual(NotchRules.current(shown: "b", asks: [a]), a)
        XCTAssertNil(NotchRules.current(shown: "b", asks: []))
    }

    func testHiddenCharactersAreSpelledOut() {
        XCTAssertEqual(NotchRules.visible("rm -rf a\n\tb é"), "rm -rf a\n\tb é")
        XCTAssertEqual(NotchRules.visible("rm \u{202E}x\u{200B}\u{1B}[2K\r"), "rm \\u{202E}x\\u{200B}\\u{1B}[2K\\u{D}")
    }

    func testFramesHugTheTopCentre() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 30, notchWidth: 0, hasCount: false, openHeight: nil),
                       CGRect(x: 688, y: 870, width: 64, height: 30), "just the bot")
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 30, notchWidth: 0, hasCount: true, openHeight: nil),
                       CGRect(x: 675, y: 870, width: 90, height: 30))
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 24, notchWidth: 0, hasCount: true, openHeight: 100),
                       CGRect(x: 520, y: 776, width: 400, height: 124))
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 32, notchWidth: 200, hasCount: false, openHeight: nil),
                       CGRect(x: 580, y: 868, width: 280, height: 32), "40 pt on each side of a real notch")
        func arrow(notch: CGFloat, count: Bool) -> CGFloat {
            NotchRules.frame(screen: screen, barHeight: 32, notchWidth: notch, hasCount: count, hasArrow: true, openHeight: nil).width
        }
        XCTAssertEqual([arrow(notch: 0, count: false), arrow(notch: 0, count: true)], [88, 114], "room for the arrow of an update")
        XCTAssertEqual([arrow(notch: 200, count: false), arrow(notch: 200, count: true)], [280, 324])
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 32, notchWidth: 220, hasCount: false, openHeight: 100),
                       CGRect(x: 503, y: 768, width: 434, height: 132), "open: 107 pt on each side")
    }

    func testTheCapsuleIsAsTallAsTheMenuBar() {
        XCTAssertEqual(NotchRules.capsuleHeight(menuBar: 30), 30)
        XCTAssertEqual(NotchRules.capsuleHeight(menuBar: 37), 37)
        XCTAssertEqual(NotchRules.capsuleHeight(menuBar: 24), 25, "never tighter than the bot needs")
        XCTAssertEqual(NotchRules.capsuleHeight(menuBar: 0), 30, "a menu bar that hides itself")
    }

    // MARK: the answer file

    func testAnswerFileHoldsTheDecisionAndIsPrivate() throws {
        let root = NSTemporaryDirectory() + "notch-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: root) }
        let dir = root + "/answers.d"
        XCTAssertTrue(writePermissionAnswer(id: idA, allow: true, dir: dir))
        XCTAssertTrue(writePermissionAnswer(id: idB, allow: false, dir: dir))
        XCTAssertEqual(try String(contentsOfFile: dir + "/\(idA).json", encoding: .utf8), #"{"decision":"allow"}"#)
        XCTAssertEqual(try String(contentsOfFile: dir + "/\(idB).json", encoding: .utf8), #"{"decision":"deny"}"#)
        let mode = try FileManager.default.attributesOfItem(atPath: dir)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700)
    }

    func testAnUnwritableAnswerIsReported() throws {
        let file = NSTemporaryDirectory() + "notch-" + UUID().uuidString
        try Data().write(to: URL(fileURLWithPath: file))
        defer { try? FileManager.default.removeItem(atPath: file) }
        XCTAssertFalse(writePermissionAnswer(id: idA, allow: true, dir: file + "/answers.d"))
    }

    // MARK: the bar

    private func row(_ id: String, _ bot: BotState) -> MenuPanelViewController.SessionRow {
        (bot, id, "Editing", "", id, "", nil, .idle, false)
    }

    private func makeBar() -> (NotchController, () -> [String], (Double) -> Void) {
        let bar = NotchController()
        var log: [String] = [], now = 100.0
        bar.clock = { now }
        bar.answered = { log.append("\($0.id) \($1)") }
        bar.setOn(true)
        addTeardownBlock { bar.setOn(false) }
        return (bar, { log }, { now += $0 })
    }

    func testAQuestionOpensTheBarAndIsAnsweredOnce() {
        let (bar, log, pass) = makeBar()
        let a = NotchRules.Ask(id: "a", session: "s", command: "rm -rf x"), b = NotchRules.Ask(id: "b", session: "s", command: "sudo y")
        bar.update(rows: [row("s", .working)], asks: [])
        XCTAssertFalse(bar.isOpen)
        bar.update(rows: [row("s", .waiting)], asks: [a, b])
        XCTAssertTrue(bar.isOpen)
        bar.view.allow.performClick(nil)
        XCTAssertEqual(log(), [], "too soon: meant for whatever was there before")
        pass(0.6)
        bar.update(rows: [row("s", .waiting)], asks: [a, b])
        bar.view.allow.performClick(nil)
        XCTAssertEqual(log(), ["a true"], "a second tick does not restart the guard")
        bar.update(rows: [row("s", .waiting)], asks: [b])
        bar.view.allow.performClick(nil)
        XCTAssertEqual(log(), ["a true"], "a double click does not answer the next question")
        pass(0.6)
        bar.view.deny.performClick(nil)
        XCTAssertEqual(log(), ["a true", "b false"])
        bar.update(rows: [row("s", .working)], asks: [])
        XCTAssertFalse(bar.isOpen)
    }

    // The demo lost clicks because the first mouse movement rebuilt the buttons.
    func testHoverKeepsTheButtonsInPlace() {
        let (bar, _, _) = makeBar()
        let a = NotchRules.Ask(id: "a", session: "s", command: "rm -rf x")
        bar.update(rows: [row("s", .waiting), row("t", .idle)], asks: [a])
        XCTAssertTrue(bar.view.list.isHidden)
        let button = bar.view.allow, parent = bar.view.allow.superview
        bar.setHovered(true)
        XCTAssertFalse(bar.view.list.isHidden)
        XCTAssertTrue(bar.view.allow === button && button.superview === parent && button.window != nil)
        XCTAssertFalse(bar.view.question.isHidden)
    }

    // MARK: the card

    private func card(_ o: [String: Any], finishedAt: Double? = nil, now: Double = 1000) -> NotchRules.Card {
        NotchRules.card(Session(json: ["ts": 1000, "project": "my-shop", "firstMessage": "fix the login"]
            .merging(o) { $1 }, id: "s"), finishedAt: finishedAt, now: now)
    }

    func testACardSaysWhatTheSessionIsDoing() {
        let tool = card(["state": "tool", "label": "Editing", "detail": "a.ts", "startedAt": 938, "lastMessage": "On it"])
        XCTAssertEqual([tool.name, tool.project, tool.status, tool.message, tool.live, tool.detail],
                       ["fix the login", "my-shop", "Working 1m 2s", "On it", "Editing", "a.ts"])
        XCTAssertEqual(tool.state, .working)
        let asks = card(["state": "permission", "detail": "a.ts"])
        XCTAssertEqual([asks.status, asks.live, asks.detail, asks.message], ["Needs you", "Answer it in the terminal", "", "No reply yet"])
        let done = card(["state": "done"], finishedAt: 999)
        XCTAssertEqual([done.status, done.live], ["Finished", "Finished just now"])
        XCTAssertEqual(done.state, .done)
        let later = card(["state": "done"], finishedAt: 999, now: 1000 + 130)
        XCTAssertEqual([later.status, later.live], ["Idle", "Finished 2 min ago"])
        XCTAssertEqual([card(["state": "idle"]).status, card(["state": "idle"]).live], ["Idle", ""], "stopped with Esc: not finished")
        XCTAssertEqual(card(["firstMessage": ""]).project, "", "the folder is already the name")
        XCTAssertEqual(NotchRules.ago(7300), "2 hr ago")
    }

    func testAFinishedCardNamesWhereToGoBack() throws {
        func label(_ o: [String: Any]) -> String? { NotchRules.finished(Session(json: o, id: "s"), now: 1000).terminal }
        XCTAssertEqual(label(["term_program": "Apple_Terminal"]), "Terminal")
        XCTAssertEqual(label(["term_program": "ghostty"]), "Terminal")
        for app in ["cmux", "tmux", "Rex"] { XCTAssertEqual(label(["terminalApp": app, "terminalWindowId": "1"]), "Terminal") }
        XCTAssertNil(label([:]), "nowhere to go: no button")
        for entry in ["cli", "claude-desktop"] {
            let s = try XCTUnwrap(Session(claude: ["entrypoint": entry, "status": "idle", "promptedAt": 900_000, "statusUpdatedAt": 1_000_000, "name": "Dark mode"], id: "1"))
            let c = NotchRules.finished(s, now: 1000)
            XCTAssertEqual([c.name, c.status, c.message, c.terminal], ["Dark mode", "Finished", "", "Claude"])
        }
    }

    func testAFinishedTurnOpensTheBar() throws {
        let (bar, _, _) = makeBar()
        var opened: [String] = []
        bar.focusRequested = { opened.append($0) }
        bar.card = { NotchRules.card(Session(json: ["project": $0], id: $0), finishedAt: nil, now: 0) }
        func done(_ id: String) -> NotchRules.Card {
            NotchRules.finished(Session(json: ["state": "done", "project": id, "term_program": "ghostty", "lastMessage": "All set"], id: id), now: 0)
        }
        let v = bar.view, rows = [row("b", .working), row("a", .idle)]
        bar.update(rows: [row("b", .working), row("a", .working)], asks: [])
        bar.finish(done("a"))
        for _ in 1...2 { // a tick leaves it open
            XCTAssertTrue(bar.isOpen)
            XCTAssertEqual([v.name.stringValue, v.status.stringValue, v.message.stringValue, v.open.label], ["a", "● Finished", "All set", "Open Terminal"])
            XCTAssertEqual([v.session.isHidden, v.list.isHidden, v.live.isHidden, v.back.isHidden], [false, true, true, true], "only this session")
            bar.update(rows: rows, asks: [])
        }
        XCTAssertEqual(v.window?.collectionBehavior.contains(.fullScreenAuxiliary), true)
        v.open.performClick(nil)
        XCTAssertEqual(opened, ["a"])
        XCTAssertFalse(bar.isOpen)

        let time = Selector(("dropDone"))
        bar.finish(done("a"))
        bar.perform(time)
        XCTAssertFalse(bar.isOpen, "it closes by itself")
        bar.finish(done("a"))
        bar.setHovered(true)
        bar.perform(time)
        XCTAssertEqual(v.name.stringValue, "a", "the mouse does not change it")
        bar.finish(done("b"))
        XCTAssertEqual(v.name.stringValue, "a", "nor does another one under the mouse")
        XCTAssertEqual([v.session.isHidden, v.list.isHidden, v.back.isHidden], [false, true, false])
        v.back.performClick(nil)
        XCTAssertEqual([v.session.isHidden, v.list.isHidden], [true, false], "‹ All shows every session")
        XCTAssertEqual(v.list.sessionOrder, ["b", "a"])
        bar.setHovered(false)
        XCTAssertFalse(bar.isOpen)
        bar.setHovered(true)
        XCTAssertFalse(v.list.isHidden, "afterwards the mouse opens the list as before")
    }

    func testAFinishedTurnGivesWay() {
        let (bar, _, _) = makeBar()
        let done = NotchRules.finished(Session(json: ["state": "done"], id: "a"), now: 0)
        let idle = [row("a", .idle)], ask = NotchRules.Ask(id: "q", session: "b", command: "sudo x")
        bar.update(rows: idle, asks: [])
        bar.finish(done)
        bar.update(rows: [row("a", .working)], asks: [])
        XCTAssertFalse(bar.isOpen, "it is working again")
        bar.finish(done)
        bar.update(rows: [], asks: [])
        XCTAssertFalse(bar.isOpen, "it is gone")
        bar.update(rows: idle, asks: [])
        bar.finish(done)
        bar.setCovered(true)
        XCTAssertFalse(bar.isOpen, "the panel is there")
        bar.finish(done)
        XCTAssertNil(bar.done)
        bar.setCovered(false)
        bar.finish(done)
        bar.update(rows: idle + [row("b", .waiting)], asks: [ask])
        XCTAssertNil(bar.done, "a question comes first")
        bar.finish(done)
        XCTAssertNil(bar.done)
    }

    func testWhoseCardIsShown() {
        XCTAssertNil(NotchRules.shownSession(asking: nil, picked: nil, sessions: ["a", "b"]), "several: the list")
        XCTAssertEqual(NotchRules.shownSession(asking: nil, picked: nil, sessions: ["a"]), "a")
        XCTAssertEqual(NotchRules.shownSession(asking: nil, picked: "b", sessions: ["a", "b"]), "b")
        XCTAssertNil(NotchRules.shownSession(asking: nil, picked: "gone", sessions: ["a", "b"]))
        XCTAssertEqual(NotchRules.shownSession(asking: "a", picked: "b", sessions: ["a", "b"]), "a", "a question comes first")
    }

    func testARowOpensItsCardAndBackReturnsToTheList() throws {
        let (bar, _, _) = makeBar()
        var opened: [String] = []
        bar.focusRequested = { opened.append($0) }
        bar.card = { id in
            NotchRules.card(Session(json: ["project": id, "term_program": id == "b" ? "ghostty" : ""], id: id), finishedAt: nil, now: 0)
        }
        let v = bar.view, two = [row("a", .working), row("b", .idle)]
        bar.update(rows: two, asks: [])
        bar.setHovered(true)
        XCTAssertEqual([v.list.isHidden, v.header.isHidden, v.session.isHidden, v.back.isHidden], [false, true, true, true])

        try XCTUnwrap(v.list.sessionViews["b"]?.row.activate)()
        XCTAssertEqual([v.list.isHidden, v.header.isHidden, v.session.isHidden, v.back.isHidden], [true, false, false, false])
        XCTAssertEqual(v.name.stringValue, "b")
        XCTAssertEqual(v.open.label, "Open Ghostty")
        XCTAssertEqual(opened, [], "the row does not leave for the terminal")

        v.back.performClick(nil)
        XCTAssertEqual([v.list.isHidden, v.session.isHidden], [false, true])
        XCTAssertTrue(bar.isOpen)

        try XCTUnwrap(v.list.sessionViews["a"]?.row.activate)()
        XCTAssertTrue(v.open.isHidden, "an unknown terminal has nothing to open")
        v.back.performClick(nil)
        try XCTUnwrap(v.list.sessionViews["b"]?.row.activate)()
        v.open.performClick(nil)
        XCTAssertEqual(opened, ["b"])
        XCTAssertFalse(bar.isOpen)
        bar.setHovered(true)
        XCTAssertFalse(v.list.isHidden, "the next visit starts at the list")
    }

    func testTheDashboardButtonShowsOnHoverButNotBesideAQuestion() {
        let (bar, _, _) = makeBar()
        var asked = 0
        bar.dashboardRequested = { asked += 1 }
        bar.update(rows: [row("s", .idle)], asks: [])
        XCTAssertTrue(bar.view.dashboard.isHidden, "closed")
        XCTAssertFalse(bar.view.count.isHidden)
        bar.setHovered(true)
        XCTAssertFalse(bar.view.dashboard.isHidden)
        XCTAssertTrue(bar.view.count.isHidden, "the button takes its place")
        XCTAssertNotNil(bar.view.dashboard.image)
        XCTAssertLessThanOrEqual(bar.view.dashboard.intrinsicContentSize.width + 8, 107, "it fits beside a real notch")
        bar.view.dashboard.performClick(nil)
        XCTAssertEqual(asked, 1)
        bar.update(rows: [row("s", .waiting)], asks: [.init(id: "a", session: "s", command: "rm -rf x")])
        XCTAssertTrue(bar.view.dashboard.isHidden)
        XCTAssertFalse(bar.view.count.isHidden, "the red ! is back")
    }

    private final class SpyMenu: NSMenu {
        var cancelled = 0
        override func cancelTracking() { cancelled += 1 }
    }

    func testTheBarStaysOpenBehindTheSettingsMenuAndAQuestionClosesIt() {
        let (bar, _, _) = makeBar()
        let menu = SpyMenu(), one = [row("s", .idle)]
        var shown = 0
        bar.settingsRequested = { bar.show(menu) }
        bar.popUp = { _, _ in
            shown += 1
            XCTAssertTrue(bar.view.settings.isLit)
            for _ in 1...2 { bar.update(rows: one, asks: []) } // the mouse is on the menu, not the bar
            XCTAssertTrue(bar.isHovered)
            XCTAssertEqual(menu.cancelled, 0)
            for _ in 1...2 { bar.update(rows: one, asks: [.init(id: "a", session: "s", command: "rm -rf x")]) }
            XCTAssertEqual(menu.cancelled, 1)
        }
        bar.update(rows: one, asks: [])
        bar.view.settings.performClick(nil)
        XCTAssertEqual(shown, 1)
        XCTAssertFalse(bar.view.settings.isLit)
    }

    func testTheWholeStripIsTheBotExceptItsButtons() throws {
        let (bar, _, _) = makeBar()
        bar.update(rows: [row("s", .idle)], asks: [])
        bar.setHovered(true)
        let v = bar.view
        v.setFrameSize(NSSize(width: 400, height: 200))
        v.layoutSubtreeIfNeeded()
        let strip = try XCTUnwrap(v.settings.superview)
        XCTAssertTrue(v.hitTest(NSPoint(x: 20, y: 188)) === strip, "the bot")
        XCTAssertTrue(v.hitTest(NSPoint(x: 200, y: 188)) === strip, "where the closed bot was")
        XCTAssertTrue(v.hitTest(NSPoint(x: 350, y: 188)) === v.dashboard)
        XCTAssertFalse(v.hitTest(NSPoint(x: 200, y: 100)) === strip)
    }

    func testTheBarStaysClosedUnderThePanelButAQuestionOpensIt() {
        let (bar, _, _) = makeBar()
        bar.update(rows: [row("s", .idle)], asks: [])
        bar.setHovered(true)
        bar.setCovered(true)
        XCTAssertFalse(bar.isOpen)
        bar.setHovered(true)
        bar.update(rows: [row("s", .idle)], asks: [])
        XCTAssertFalse(bar.isOpen, "the mouse passes over the bar while the panel is up")
        bar.update(rows: [row("s", .waiting)], asks: [.init(id: "a", session: "s", command: "rm -rf x")])
        XCTAssertTrue(bar.isOpen)
        bar.update(rows: [row("s", .idle)], asks: [])
        bar.setCovered(false)
        bar.setHovered(true)
        XCTAssertTrue(bar.isOpen)
    }

    // A click on Dashboard while the bar was still growing left it at full size.
    func testThePanelStopsTheBarWhileItGrows() throws {
        let (bar, _, _) = makeBar()
        bar.update(rows: [row("s", .idle)], asks: [])
        let window = try XCTUnwrap(bar.view.window), closed = window.frame
        bar.setHovered(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        bar.setCovered(true)
        XCTAssertEqual(window.frame, closed)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(window.frame, closed)
    }

    // MARK: away

    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testAnAwayBarLeavesTheScreenAndOpensWhereTheMouseRests() throws {
        let (bar, _, _) = makeBar()
        var mouse = NSPoint(x: -500, y: -500)
        bar.mouse = { mouse }
        let one = [row("s", .idle)]
        bar.update(rows: one, asks: [])
        let window = try XCTUnwrap(bar.view.window), place = NSPoint(x: window.frame.midX, y: window.frame.midY)
        XCTAssertTrue(window.isVisible)
        bar.isAway = true
        wait(0.4)
        XCTAssertFalse(window.isVisible)
        bar.update(rows: one, asks: [])
        wait(0.4)
        XCTAssertFalse(window.isVisible, "a tick does not bring it back")

        mouse = place
        bar.update(rows: one, asks: [])
        mouse = NSPoint(x: -500, y: -500)
        wait(0.4)
        XCTAssertFalse(window.isVisible, "the mouse only passed by")

        mouse = place
        bar.update(rows: one, asks: [])
        wait(0.4)
        XCTAssertTrue(window.isVisible && bar.isOpen)
        bar.update(rows: one, asks: [])
        XCTAssertTrue(window.isVisible && bar.isOpen, "a tick leaves it open")

        mouse = NSPoint(x: -500, y: -500)
        bar.update(rows: one, asks: [])
        wait(0.4)
        XCTAssertFalse(window.isVisible || bar.isOpen)
        bar.isAway = false
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(bar.isOpen)
    }

    func testAnAwayBarComesBackForThePanelAndForAQuestion() throws {
        let (bar, _, _) = makeBar()
        bar.mouse = { NSPoint(x: -500, y: -500) }
        bar.update(rows: [row("s", .idle)], asks: [])
        let window = try XCTUnwrap(bar.view.window)
        bar.isAway = true
        wait(0.4)
        bar.setCovered(true)
        XCTAssertTrue(window.isVisible, "the panel hangs from it")
        bar.setCovered(false)
        bar.update(rows: [row("s", .idle)], asks: [])
        wait(0.4)
        XCTAssertFalse(window.isVisible)
        bar.update(rows: [row("s", .waiting)], asks: [.init(id: "a", session: "s", command: "rm -rf x")])
        XCTAssertTrue(window.isVisible && bar.isOpen)
    }

    func testUnderAQuestionARowGoesToTheTerminal() throws {
        let (bar, _, _) = makeBar()
        var opened: [String] = []
        bar.focusRequested = { opened.append($0) }
        var other = row("b", .idle)
        other.focusHint = "Bring Ghostty to the front"
        bar.update(rows: [row("s", .waiting), other], asks: [.init(id: "a", session: "s", command: "rm -rf x")])
        bar.setHovered(true)
        try XCTUnwrap(bar.view.list.sessionViews["b"]?.row.activate)()
        XCTAssertEqual(opened, ["b"])
        XCTAssertFalse(bar.view.question.isHidden, "the question is still there")
    }

    func testACardKeepsItsHeightWhateverPiSays() {
        let (bar, _, _) = makeBar()
        var said = "Ok"
        bar.card = { NotchRules.card(Session(json: ["project": $0, "lastMessage": said], id: $0), finishedAt: nil, now: 0) }
        bar.update(rows: [row("a", .idle)], asks: [])
        bar.setHovered(true)
        XCTAssertFalse(bar.view.session.isHidden, "one session: straight to its card")
        XCTAssertTrue(bar.view.back.isHidden)
        let short = bar.view.openHeight
        said = String(repeating: "a long reply with `code` ", count: 12)
        bar.setHovered(false)
        bar.setHovered(true)
        XCTAssertEqual(bar.view.openHeight, short)
        XCTAssertTrue(bar.view.message.stringValue.hasPrefix("a long reply with code a long"))
    }

    func testReplyTextShowsCodeAndBoldAndNeverALink() {
        let s = NotchView.styled("Fixed `a.ts` and **b**, see [docs](https://example.test) 2 * 3")
        XCTAssertEqual(s.string, "Fixed a.ts and b, see docs 2 * 3")
        XCTAssertTrue((s.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)?.isFixedPitch == true)
        XCTAssertNil(s.attribute(.link, at: 23, effectiveRange: nil))
    }

    func testTheStripCountsWorkingSessionsAndFlagsWaiting() {
        let (bar, _, _) = makeBar()
        bar.update(rows: [row("a", .working), row("b", .working), row("c", .idle)], asks: [])
        XCTAssertEqual(bar.view.count.stringValue, "2")
        bar.update(rows: [row("a", .waiting), row("b", .working)], asks: [])
        XCTAssertEqual(bar.view.count.stringValue, "!")
        XCTAssertFalse(bar.isOpen, "another extension's dialog has no Allow to offer")
        bar.update(rows: [row("a", .idle)], asks: [])
        XCTAssertEqual(bar.view.count.stringValue, "")
    }

    func testALongCommandIsScrolledNotCut() {
        let (bar, _, _) = makeBar()
        let long = NotchRules.Ask(id: "a", session: "s", command: (1...60).map { "rm -rf dir\($0)" }.joined(separator: "\n"))
        bar.update(rows: [], asks: [long])
        XCTAssertLessThan(bar.view.openHeight, 300)
        XCTAssertGreaterThan(bar.view.openHeight, 200)
    }

    func testALongListScrollsAndLeavesTheLimitsOnScreen() {
        func rows(_ n: Int) -> [MenuPanelViewController.SessionRow] {
            (0..<n).map { (.idle, "s\($0)", "Idle", "", "s\($0)", "", nil, .idle, true) }
        }
        let bar = NotchController()
        bar.mouse = { bar.view.window.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero }
        bar.setOn(true)
        defer { bar.setOn(false) }
        bar.limits = [ClaudeLimit(kind: .session, percent: 11, resetsAt: nil)]
        bar.update(rows: rows(3), asks: [])
        bar.setHovered(true)
        XCTAssertEqual(bar.view.listBox.height, 132, "all three")
        let rest = bar.view.openHeight - 132
        for _ in 1...2 {
            bar.update(rows: rows(60), asks: [])
            XCTAssertEqual(bar.view.openHeight, bar.view.room, accuracy: 0.5, "a second tick changes nothing")
            XCTAssertEqual(bar.view.listBox.height, bar.view.room - rest, accuracy: 0.5)
        }
        bar.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.view.list.frame.height, 2640, "every row is there to scroll to")
        XCTAssertFalse(bar.view.limits.isHidden)
        bar.update(rows: rows(3), asks: [])
        XCTAssertEqual(bar.view.listBox.height, 132)
    }

    func testTurnedOffItShowsAndAnswersNothing() {
        let (bar, log, pass) = makeBar()
        bar.setOn(false)
        bar.update(rows: [], asks: [.init(id: "a", session: "s", command: "x")])
        pass(1)
        bar.view.allow.performClick(nil)
        XCTAssertEqual(log(), [])
        XCTAssertFalse(bar.isOpen)
    }
}
