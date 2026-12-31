import XCTest
@testable import PiStatusBarKit

final class TouchBarTextTests: XCTestCase {
    func testActivityAndTimerWithoutTheSessionName() {
        XCTAssertEqual(TouchBarController.text(activity: "Running bash", elapsed: "1m 2s", showText: true, showTimer: true),
                       "Running bash   1m 2s")
    }

    func testEachSettingHidesItsOwnPart() {
        XCTAssertEqual(TouchBarController.text(activity: "Running bash", elapsed: "1m 2s", showText: false, showTimer: true),
                       "1m 2s")
        XCTAssertEqual(TouchBarController.text(activity: "Running bash", elapsed: "1m 2s", showText: true, showTimer: false),
                       "Running bash")
        XCTAssertEqual(TouchBarController.text(activity: "Running bash", elapsed: "1m 2s", showText: false, showTimer: false),
                       "", "both off: only the bot")
    }

    func testNoClockWhenNotWorking() {
        XCTAssertEqual(TouchBarController.text(activity: "Idle", elapsed: "", showText: true, showTimer: true), "Idle")
    }

    func testTheBotGoesLeftWhenASessionStarts() {
        func side(_ old: Set<String>, _ new: Set<String>) -> TouchBarController.Side? { TouchBarController.side(from: old, to: new) }
        XCTAssertEqual(side([], ["a"]), .left)
        XCTAssertNil(side(["a"], ["a"]), "the next tick leaves it where you put it")
        XCTAssertEqual(side(["a"], ["a", "b"]), .left)
        XCTAssertEqual(side(["a"], ["b"]), .left)
        XCTAssertNil(side(["a", "b"], ["a"]), "one ended, one goes on")
        XCTAssertEqual(side(["a"], []), .right, "nothing left to say")
        XCTAssertNil(side([], []))
    }

    func testNoSession() {
        XCTAssertEqual(TouchBarController.text(activity: nil, elapsed: "", showText: true, showTimer: true), "No sessions")
        XCTAssertEqual(TouchBarController.text(activity: nil, elapsed: "", showText: false, showTimer: true), "")
    }
}
