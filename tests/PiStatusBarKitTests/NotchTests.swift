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
            .init(id: idA, name: "old", command: "rm -r a"), .init(id: idB, name: "new", command: "sudo b"),
        ])
        XCTAssertEqual(NotchRules.pending(sessions, answered: [idA], now: 1010).map(\.name), ["new"])
        XCTAssertEqual(NotchRules.pending(sessions, answered: [], now: 1005 + 7201), [], "two hours old: stale")
    }

    func testAQuestionNamesTheProjectNotTheFirstPrompt() {
        let s = Session(json: ["state": "permission", "ts": 1000, "project": "testing", "firstMessage": "clean it up",
                               "request": ["id": idA, "command": "rm -r a"]], id: "a")
        XCTAssertEqual(NotchRules.pending([s], answered: [], now: 1010).map(\.name), ["testing"])
    }

    func testTheQuestionOnScreenStaysUntilAnswered() {
        let a = NotchRules.Ask(id: "a", name: "a", command: "x"), b = NotchRules.Ask(id: "b", name: "b", command: "y")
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
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 25, notchWidth: 0, hasCount: false, openHeight: nil),
                       CGRect(x: 700, y: 875, width: 40, height: 25), "just the bot")
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 25, notchWidth: 0, hasCount: true, openHeight: nil),
                       CGRect(x: 688, y: 875, width: 64, height: 25))
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 24, notchWidth: 0, hasCount: true, openHeight: 100),
                       CGRect(x: 520, y: 776, width: 400, height: 124))
        XCTAssertEqual(NotchRules.frame(screen: screen, barHeight: 32, notchWidth: 200, hasCount: false, openHeight: nil),
                       CGRect(x: 580, y: 868, width: 280, height: 32), "40 pt on each side of a real notch")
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
        (bot, id, "Editing", "", id, "", nil, .idle)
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
        let a = NotchRules.Ask(id: "a", name: "my-app", command: "rm -rf x"), b = NotchRules.Ask(id: "b", name: "api", command: "sudo y")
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
        let a = NotchRules.Ask(id: "a", name: "my-app", command: "rm -rf x")
        bar.update(rows: [row("s", .waiting)], asks: [a])
        XCTAssertTrue(bar.view.list.isHidden)
        let button = bar.view.allow, parent = bar.view.allow.superview
        bar.setHovered(true)
        XCTAssertFalse(bar.view.list.isHidden)
        XCTAssertTrue(bar.view.allow === button && button.superview === parent && button.window != nil)
        XCTAssertFalse(bar.view.card.isHidden)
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
        let long = NotchRules.Ask(id: "a", name: "a", command: (1...60).map { "rm -rf dir\($0)" }.joined(separator: "\n"))
        bar.update(rows: [], asks: [long])
        XCTAssertLessThan(bar.view.openHeight, 300)
        XCTAssertGreaterThan(bar.view.openHeight, 200)
    }

    func testTurnedOffItShowsAndAnswersNothing() {
        let (bar, log, pass) = makeBar()
        bar.setOn(false)
        bar.update(rows: [], asks: [.init(id: "a", name: "a", command: "x")])
        pass(1)
        bar.view.allow.performClick(nil)
        XCTAssertEqual(log(), [])
        XCTAssertFalse(bar.isOpen)
    }
}
