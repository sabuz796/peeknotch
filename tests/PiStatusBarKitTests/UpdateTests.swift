import Sparkle
import XCTest
@testable import PiStatusBarKit

// What an update shows, and what each click answers Sparkle.
final class UpdateTests: XCTestCase {
    private let notes = """
    ## [0.2.0]

    - Now called **PeekNotch**. Your settings carry over.
    - Opens `~/.pi` too.
    - One long change that goes on for a while, longer than a line of the card is.
    Not a list line.
    - A fourth one.
    """

    func testWhatsNew() {
        XCTAssertEqual(UpdateState.news(from: notes),
                       ["• Now called PeekNotch", "• Opens ~/.pi too", "• One long change that goes on for a while, longer…"])
        XCTAssertEqual(UpdateState.news(from: "- " + String(repeating: "a", count: 60)), ["• " + String(repeating: "a", count: 51) + "…"], "one long word")
        XCTAssertEqual(UpdateState.news(from: "- e" + String(repeating: "\u{301}", count: 100_000))[0].unicodeScalars.count, 502, "one character, many marks")
        XCTAssertEqual(UpdateState.news(from: nil), [])
    }

    func testWhatEachStageSays() {
        func at(_ stage: UpdateState.Stage, open: Bool = true) -> UpdateState {
            UpdateState(stage: stage, version: "0.2.0", news: ["One", "Two"], isCardOpen: open)
        }
        XCTAssertNil(at(.found, open: false).card, "nothing opens by itself")
        XCTAssertEqual(at(.found, open: false).line, .init(title: "PeekNotch 0.2.0", text: "New version", button: .update))
        XCTAssertEqual(at(.loading(percent: 40)).card,
                       Guide(title: "Getting PeekNotch 0.2.0 · 40%", text: "One\nTwo", buttons: [.cancel], progress: 40))
        XCTAssertEqual(at(.ready).card, Guide(title: "PeekNotch 0.2.0 is ready", text: "One\nTwo", buttons: [.install, .later]))
        XCTAssertEqual(at(.ready).line, .init(title: "PeekNotch 0.2.0", text: "Downloaded", button: .relaunch))
        XCTAssertEqual(at(.stopped).card?.buttons, [.retry, .later])
        XCTAssertEqual(at(.updated).card?.stays, false)
        XCTAssertNil(UpdateState().line)
        let stages: [UpdateState.Stage] = [.none, .checking, .found, .loading(percent: 1), .ready, .installing, .updated, .stopped, .current, .unreachable]
        XCTAssertEqual(stages.filter { at($0).hasArrow }, [.found, .ready, .stopped])
        XCTAssertEqual(stages.filter { at($0).isBusy }, [.checking, .loading(percent: 1), .installing])
    }

    @MainActor func testTheDownloadUpToTheInstall() {
        let updater = Updater()
        updater.logPath = "/dev/null" // not the user's own log
        updater.showDownloadInitiated {}
        XCTAssertEqual(updater.state.stage, .loading(percent: 0))
        updater.showDownloadDidReceiveData(ofLength: 10)
        XCTAssertEqual(updater.state.stage, .loading(percent: 0), "the server did not say how much")
        updater.showDownloadDidReceiveExpectedContentLength(200)
        updater.showDownloadDidReceiveData(ofLength: 40)
        XCTAssertEqual(updater.state.stage, .loading(percent: 25))
        updater.showDownloadDidReceiveData(ofLength: 900)
        XCTAssertEqual(updater.state.stage, .loading(percent: 100), "more than it said")

        var answers: [SPUUserUpdateChoice] = []
        updater.showReady { answers.append($0) }
        defer { UserDefaults.standard.removeObject(forKey: "updatingTo") }
        updater.click(.later)
        XCTAssertEqual(updater.state.line?.button, .relaunch)
        XCTAssertNil(updater.state.card)
        XCTAssertEqual(answers, [], "later is not no")
        updater.click(.ok) // the OK of another card
        XCTAssertEqual(updater.state.stage, .ready)
        updater.click(.relaunch)
        updater.click(.relaunch)
        XCTAssertEqual(answers, [.install], "once")
        XCTAssertEqual(updater.state.stage, .installing)
    }

    @MainActor func testCancelKeepsTheArrow() {
        let updater = Updater()
        updater.logPath = "/dev/null" // not the user's own log
        var cancelled = 0
        updater.showDownloadInitiated { cancelled += 1 }
        updater.click(.cancel)
        XCTAssertEqual(cancelled, 1)
        updater.dismissUpdateInstallation()
        XCTAssertEqual(updater.state.stage, .found)
        XCTAssertNil(updater.state.card)

        updater.showDownloadInitiated {}
        updater.showUpdaterError(URLError(.notConnectedToInternet)) {}
        updater.dismissUpdateInstallation()
        XCTAssertEqual(updater.state.card?.title, "The update stopped")
        updater.click(.retry)
        XCTAssertTrue(updater.installsWhenFound)
        updater.click(.cancel)
        XCTAssertFalse(updater.installsWhenFound, "a later daily check must not download it")
    }

    func testTheArrowAndTheLineInTheNotchBar() {
        let bar = NotchController()
        bar.mouse = { bar.view.window.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero }
        bar.setOn(true)
        defer { bar.setOn(false) }
        var clicks: [Guide.Button] = []
        bar.guideClicked = { clicks.append($0) }
        let rows: [MenuPanelViewController.SessionRow] = [(.idle, "a", "Idle", "", "a", "", nil, .idle, .claude, false)]
        func look() -> [Bool] { [!bar.view.arrow.isHidden, !bar.view.updateLine.isHidden, bar.isOpen] }
        bar.update(rows: rows, asks: [])
        XCTAssertEqual(look(), [false, false, false])
        bar.update = UpdateState(stage: .found, version: "0.2.0")
        for _ in 1...2 {
            bar.update(rows: rows, asks: [])
            XCTAssertEqual(look(), [true, false, false], "the arrow, and nothing opens")
        }
        bar.setHovered(true)
        XCTAssertEqual(look(), [false, true, true])
        bar.view.updateLine.button.performClick(nil)
        XCTAssertEqual(clicks, [.update])
        bar.update = UpdateState()
        bar.update(rows: rows, asks: [])
        XCTAssertEqual(look(), [false, false, true])
    }

    @MainActor func testCheckForUpdatesAnswers() {
        let updater = Updater()
        updater.logPath = "/dev/null" // not the user's own log
        updater.showUserInitiatedUpdateCheck {}
        XCTAssertEqual(updater.state.card?.title, "Checking for updates…")
        updater.showUpdaterError(URLError(.notConnectedToInternet)) {}
        updater.dismissUpdateInstallation()
        XCTAssertEqual(updater.state.card?.title, "Could not check for updates")
        updater.showUserInitiatedUpdateCheck {}
        updater.showUpdateNotFoundWithError(URLError(.unknown)) {}
        updater.dismissUpdateInstallation()
        XCTAssertEqual(updater.state.card?.title, "PeekNotch is up to date")
        updater.closeCard()
        XCTAssertEqual(updater.state, UpdateState())
        updater.showUserInitiatedUpdateCheck {}
        updater.click(.cancel)
        XCTAssertEqual(updater.state, UpdateState())
    }
}
