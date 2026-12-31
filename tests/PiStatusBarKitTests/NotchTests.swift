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
        (bot, id, "Editing", "", id, "", nil, .idle, .pi, false)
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

    func testACardSaysWhoseItIs() {
        let tool = card(["state": "tool", "label": "Editing", "startedAt": 938, "lastMessage": "On it"])
        XCTAssertEqual([tool.name, tool.project, tool.status, tool.message], ["fix the login", "my-shop", "Working 1m 2s", "On it"])
        XCTAssertEqual(tool.state, .working)
        let asks = card(["state": "permission"])
        XCTAssertEqual([asks.status, asks.message], ["Needs you", "No reply yet"])
        let done = card(["state": "done"], finishedAt: 999)
        XCTAssertEqual(done.status, "Finished")
        XCTAssertEqual(done.state, .done)
        XCTAssertEqual(card(["state": "done"], finishedAt: 999, now: 1000 + 130).status, "Idle")
        XCTAssertEqual(card(["state": "idle"]).status, "Idle", "stopped with Esc: not finished")
        XCTAssertEqual(card(["firstMessage": ""]).project, "", "the folder is already the name")
    }

    func testAFinishedCardNamesWhereToGoBack() throws {
        func label(_ o: [String: Any]) -> String? { NotchRules.finished(Session(json: o, id: "s"), now: 1000).terminal }
        XCTAssertEqual(label(["term_program": "Apple_Terminal"]), "Pi")
        XCTAssertEqual(label(["term_program": "ghostty"]), "Pi")
        for app in ["cmux", "tmux", "Rex"] { XCTAssertEqual(label(["terminalApp": app, "terminalWindowId": "1"]), "Pi") }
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
            XCTAssertEqual([v.name.stringValue, v.status.stringValue, v.message.stringValue, v.open.label], ["a", "● Finished", "All set", "Open Pi"])
            XCTAssertEqual([v.session.isHidden, v.list.isHidden, v.back.isHidden], [false, true, true], "only this session")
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

    func testARowGoesStraightToItsApp() throws {
        let (bar, _, _) = makeBar()
        var opened: [String] = []
        bar.focusRequested = { opened.append($0) }
        bar.card = { NotchRules.card(Session(json: ["project": $0, "term_program": "rex"], id: $0), finishedAt: nil, now: 0) }
        let v = bar.view
        bar.mouse = { v.window.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero }
        for rows in [[row("b", .idle)], [row("a", .working), row("b", .idle)]] { // one session as well
            bar.update(rows: rows, asks: [])
            bar.setHovered(true)
            for _ in 1...2 {
                XCTAssertEqual([v.list.isHidden, v.header.isHidden, v.session.isHidden, v.back.isHidden], [false, true, true, true])
                bar.update(rows: rows, asks: [])
            }
            try XCTUnwrap(v.list.sessionViews["b"]?.row.activate)()
            XCTAssertFalse(bar.isOpen)
        }
        XCTAssertEqual(opened, ["b", "b"])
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
        func height(_ said: String) -> CGFloat {
            bar.update(rows: [row("a", .idle)], asks: [])
            bar.finish(NotchRules.finished(Session(json: ["state": "done", "project": "a", "lastMessage": said], id: "a"), now: 0))
            return bar.view.openHeight
        }
        let short = height("Ok")
        XCTAssertEqual(height(String(repeating: "a long reply with `code` ", count: 12)), short)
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
        // Empty lines must not push what comes after them out of reach.
        bar.update(rows: [], asks: [.init(id: "b", session: "s", command: "ls" + String(repeating: "\n", count: 9999) + "rm -rf ~")])
        func field(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.stringValue.hasSuffix("rm -rf ~") ? $0 : nil } ?? v.subviews.lazy.compactMap(field).first }
        XCTAssertEqual(field(bar.view)?.frame.height ?? 0, 160_000, accuracy: 100)
    }

    func testALongListScrollsAndLeavesTheLimitsOnScreen() {
        func rows(_ n: Int) -> [MenuPanelViewController.SessionRow] {
            (0..<n).map { (.idle, "s\($0)", "Idle", "", "s\($0)", "", nil, .idle, .claude, false) }
        }
        let bar = NotchController()
        bar.mouse = { bar.view.window.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero }
        bar.setOn(true)
        defer { bar.setOn(false) }
        bar.limits = [PlanLimit(kind: .session, percent: 11, resetsAt: nil)]
        bar.update(rows: rows(3), asks: [])
        bar.setHovered(true)
        XCTAssertEqual(bar.view.listBox.height, 132, "all three")
        let rest = bar.view.openHeight - 132
        bar.update(rows: rows(60), asks: [])
        XCTAssertEqual(bar.view.listBox.height, 162, "three and the line")
        bar.view.list.fold.activate?()
        for _ in 1...2 {
            bar.update(rows: rows(60), asks: [])
            XCTAssertEqual(bar.view.listBox.height, 316, "six rows and a half with the line; a second tick changes nothing")
            XCTAssertEqual(bar.view.openHeight, 316 + rest, accuracy: 0.5)
        }
        let room = bar.view.room
        bar.view.room = rest + 200
        XCTAssertEqual(bar.view.openHeight, bar.view.room, accuracy: 0.5, "less on a small screen")
        bar.view.room = room
        XCTAssertEqual(bar.view.openHeight, 316 + rest, accuracy: 0.5)
        bar.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.view.list.frame.height, 2670, "every row and the line are there to scroll to")
        XCTAssertFalse(bar.view.limits.isHidden)
        XCTAssertEqual(bar.view.listBox.verticalScroller?.isHidden, false, "the scroll bar stays")
        bar.view.listBox.scrollerStyle = .overlay // as macOS does
        XCTAssertEqual(bar.view.listBox.scrollerStyle, .legacy)
        bar.update(rows: rows(3), asks: [])
        bar.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.view.listBox.verticalScroller?.isHidden, true)
        XCTAssertEqual(bar.view.listBox.height, 132)
    }

    func testTheRestIsOneClickAwayAndFoldsWhenTheMouseLeaves() {
        func rows(_ bots: BotState...) -> [MenuPanelViewController.SessionRow] { bots.enumerated().map { row("s\($0)", $1) } }
        let (bar, _, _) = makeBar()
        let v = bar.view, six = rows(.idle, .idle, .idle, .idle, .idle, .idle)
        bar.mouse = { v.window.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero }
        bar.update(rows: six, asks: [])
        bar.setHovered(true)
        for _ in 1...2 {
            for _ in 1...2 {
                XCTAssertEqual(v.list.sessionOrder, ["s0", "s1", "s2"])
                XCTAssertEqual(v.list.fold.accessibilityLabel(), "3 more idle sessions")
                XCTAssertEqual(v.listBox.height, 162)
                bar.update(rows: six, asks: [])
            }
            v.list.fold.activate?()
            for _ in 1...2 {
                XCTAssertEqual(v.list.sessionOrder, ["s0", "s1", "s2", "s3", "s4", "s5"])
                XCTAssertTrue(v.list.arrangedSubviews[3] === v.list.fold, "the line stays under the mouse")
                XCTAssertEqual(v.listBox.height, 294)
                bar.update(rows: six, asks: [])
            }
            bar.setHovered(false)
            bar.setHovered(true) // short again
        }
        v.list.fold.activate?()
        v.list.fold.activate?()
        XCTAssertEqual(v.list.sessionOrder.count, 3, "a second click folds it")

        bar.update(rows: rows(.idle, .idle, .idle, .idle, .idle), asks: [])
        XCTAssertEqual(v.list.fold.accessibilityLabel(), "2 more idle sessions")
        bar.update(rows: rows(.working, .working, .working, .working, .idle, .idle), asks: [])
        XCTAssertEqual(v.list.sessionOrder, ["s0", "s1", "s2", "s3"])
        bar.update(rows: rows(.idle, .idle, .idle, .idle), asks: [])
        XCTAssertEqual(v.list.sessionOrder.count, 4)
        XCTAssertNil(v.list.fold.superview, "nothing to fold")
        XCTAssertEqual(v.listBox.height, 176)
    }

    func testFoldingAScrolledListShowsItsTop() {
        let (bar, _, _) = makeBar()
        let v = bar.view, many = (0..<60).map { row("s\($0)", .idle) }
        bar.mouse = { v.window.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero }
        bar.update(rows: many, asks: [])
        bar.setHovered(true)
        v.list.fold.activate?()
        v.window?.layoutIfNeeded()
        v.listBox.contentView.scroll(to: NSPoint(x: 0, y: 900))
        XCTAssertEqual(v.listBox.contentView.bounds.minY, 900)
        v.list.fold.activate?()
        v.window?.layoutIfNeeded()
        XCTAssertEqual(v.listBox.contentView.bounds.minY, 0)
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
