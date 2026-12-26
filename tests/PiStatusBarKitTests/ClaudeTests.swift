import Cocoa
import XCTest
@testable import PiStatusBarKit

// Claude Code beside Pi: its session files, its limits, and a reset.
final class ClaudeTests: XCTestCase {
    private let now: Double = 1_700_000_000

    private func file(_ status: String, entrypoint: String = "cli", prompted: Bool = true) -> [String: Any] {
        var f: [String: Any] = ["pid": 4242, "status": status, "entrypoint": entrypoint, "name": "Dark mode", "cwd": "/Volumes/disk/my-shop",
                                "statusUpdatedAt": 1_700_000_000_500, "hostSessionId": "local_0a1b-2c"]
        if prompted { f["promptedAt"] = 1_699_999_990_000 }
        return f
    }

    // MARK: sessions

    func testAFileOfClaudesReadsAsASession() throws {
        let s = try XCTUnwrap(Session(claude: file("busy"), id: "4242"))
        XCTAssertEqual(s.id, "claude-4242")
        XCTAssertEqual(s.state, "thinking")
        XCTAssertEqual(s.sessionName, "Dark mode")
        XCTAssertEqual(s.project, "my-shop")
        XCTAssertEqual(s.pid, 4242)
        XCTAssertEqual(s.startedAt, 1_699_999_990)
        XCTAssertEqual(s.ts, 1_700_000_000.5)
        XCTAssertEqual(s.source, .claudeCLI)
        XCTAssertEqual(Session(claude: file("waiting"), id: "1")?.state, "permission")
        XCTAssertEqual(Session(claude: file("waiting"), id: "1")?.label, "Awaiting input", "the text beside the menu bar bot")
        XCTAssertEqual(Session(claude: file("busy"), id: "1")?.label, "")
        XCTAssertEqual(Session(claude: file("idle"), id: "1")?.state, "done", "so finishing work earns the green tick")
        XCTAssertEqual(Session(claude: file("something new"), id: "1")?.state, "done")
        let unused = Session(claude: file("idle", prompted: false), id: "1")
        XCTAssertEqual(unused?.state, "idle")
        XCTAssertEqual(unused?.started, false, "opened, never used: no row")
        XCTAssertNil(Session(claude: file("busy", entrypoint: "sdk-cli"), id: "1"), "a script, or this app's own question")
        XCTAssertNil(Session(claude: [:], id: "1"))
    }

    func testOnlyASafeIdBecomesALink() {
        func link(_ id: Any) -> String? {
            var f = file("idle", entrypoint: "claude-desktop")
            f["hostSessionId"] = id
            return Session(claude: f, id: "1")?.claudeLink?.absoluteString
        }
        XCTAssertEqual(link("local_0a1b-2c"), "claude://code/continue?session=local_0a1b-2c")
        XCTAssertEqual(link("local_x&folder=/"), "claude://code/main-window")
        XCTAssertEqual(link(7), "claude://code/main-window")
    }

    // Claude writes nothing while it works, so without this a long run would
    // turn idle after three minutes.
    func testALongRunStaysWorkingWhileItsProcessLives() throws {
        let start = try XCTUnwrap(SessionRules.processStartTime(getpid()))
        var f = file("busy")
        f["pid"] = Int(getpid())
        f["statusUpdatedAt"] = (start + 1) * 1000
        var s = try XCTUnwrap(Session(claude: f, id: "1"))
        s.refreshClaude(now: start + 9000)
        XCTAssertEqual(SessionReading.read(s, previous: nil, now: start + 9000).effective, "thinking")
        s.refreshClaude(now: start + 18000)
        XCTAssertEqual(SessionReading.read(s, previous: nil, now: start + 18000).effective, "thinking")

        f["statusUpdatedAt"] = (start - 100) * 1000
        var other = try XCTUnwrap(Session(claude: f, id: "1"))
        other.refreshClaude(now: start + 9000)
        XCTAssertEqual(other.ts, start - 100, "a newer process with the same number is not Claude")
    }

    func testARowSaysWhichClaude() throws {
        let cli = try XCTUnwrap(Session(claude: file("waiting"), id: "1")), app = try XCTUnwrap(Session(claude: file("idle", entrypoint: "claude-desktop"), id: "2"))
        let rows = StatusController.panelRows([app, cli], now: now + 1)
        XCTAssertEqual(rows.map(\.activity), ["Claude CLI · my-shop · Awaiting input", "Claude app · my-shop · Idle"])
        XCTAssertEqual(rows.map(\.claude), [true, true])
        XCTAssertEqual(rows.map(\.focusHint), ["Bring its terminal to the front", "Open this session in Claude"])
    }

    // MARK: limits

    private func answer(_ limits: String) -> Data {
        Data(("{\"type\":\"system\"}\nnot json\n" + #"{"type":"assistant","usage_report":{"rate_limits":{"limits":\#(limits)}}}"# + "\n").utf8)
    }

    func testTheReportGivesBothLimits() {
        XCTAssertEqual(ClaudeLimits.parse(answer(#"""
        [{"kind":"session","percent":11,"resets_at":"2026-12-27T01:40:00+00:00"},{"kind":"weekly_all","percent":135.5,"resets_at":null},{"kind":"weekly_scoped","percent":3},{"kind":"session"}]
        """#)), [ClaudeLimit(kind: .session, percent: 11, resetsAt: 1_798_335_600), ClaudeLimit(kind: .weekly, percent: 100, resetsAt: nil)])
        XCTAssertNil(ClaudeLimits.parse(answer("null")), "no plan")
        XCTAssertNil(ClaudeLimits.parse(Data("{}".utf8)))
    }

    func testAResetIsATimePassedAndANewOneSet() {
        func five(_ at: Double?) -> [ClaudeLimit] { [ClaudeLimit(kind: .session, percent: 40, resetsAt: at)] }
        XCTAssertEqual(ClaudeLimits.resets(from: five(now - 5), to: five(now + 18000), now: now), [.session])
        XCTAssertEqual(ClaudeLimits.resets(from: five(now - 5), to: five(nil), now: now), [.session])
        XCTAssertEqual(ClaudeLimits.resets(from: five(now + 30), to: five(now + 18000), now: now), [.session], "passed while asking")
        XCTAssertEqual(ClaudeLimits.resets(from: five(now - 5), to: five(now - 5), now: now), [], "Claude has not moved on yet")
        XCTAssertEqual(ClaudeLimits.resets(from: five(now + 900), to: five(now + 905), now: now), [], "not due")
        XCTAssertEqual(ClaudeLimits.resets(from: [], to: five(now), now: now), [], "the first answer")
    }

    func testTheWordsForALimit() {
        let utc = TimeZone(identifier: "UTC")!, us = Locale(identifier: "en_US")
        func text(_ at: Double?) -> String {
            ClaudeLimits.resetText(at, now: now, timeZone: utc, locale: us).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertEqual(text(now + 3600), "Resets 11:13 PM")
        XCTAssertEqual(text(now + 7200), "Resets Wed 12:13 AM", "tomorrow")
        XCTAssertEqual(text(now + 3 * 86400), "Resets Fri 10:13 PM")
        XCTAssertEqual(text(now - 1), "Resetting…")
        XCTAssertEqual(text(nil), "")
        XCTAssertEqual([30, 3600, 7500, 97200].map(ClaudeLimits.countdown), ["1m", "1h 0m", "2h 5m", "1d 3h"])
        let full = [ClaudeLimit(kind: .session, percent: 100, resetsAt: now + 60), ClaudeLimit(kind: .weekly, percent: 99, resetsAt: now + 900)]
        XCTAssertEqual(ClaudeLimits.backAt(full, now: now), now + 60)
        XCTAssertNil(ClaudeLimits.backAt(full, now: now + 61))
    }

    func testAResetIsToldOnceAndTheLastAnswerIsKept() {
        let usage = ClaudeUsage()
        var asked = 0, told: [[ClaudeLimit.Kind]] = [], reply: Data?
        usage.ask = { asked += 1; $0(reply) }
        usage.wasReset = { told.append($0) }
        let start = 1_798_335_600.0 // 01:40
        reply = answer(#"[{"kind":"session","percent":90,"resets_at":"2026-12-27T01:40:00Z"}]"#)
        usage.tick(now: start - 200, watched: false)
        usage.tick(now: start - 199, watched: false)
        XCTAssertEqual(asked, 1)
        usage.tick(now: start - 140, watched: true)
        XCTAssertEqual(asked, 2, "every minute while someone looks")
        usage.tick(now: start + 6, watched: false)
        XCTAssertEqual(asked, 3, "a reset is due")
        XCTAssertEqual(told, [], "Claude has not confirmed it")
        reply = nil
        usage.tick(now: start + 40, watched: false)
        XCTAssertEqual(usage.limits.map(\.percent), [90], "offline")
        reply = answer(#"[{"kind":"session","percent":1,"resets_at":"2026-12-27T06:40:00Z"}]"#)
        usage.tick(now: start + 75, watched: false)
        XCTAssertEqual(told, [[.session]])
        usage.tick(now: start + 400, watched: false)
        XCTAssertEqual(asked, 6)
        XCTAssertEqual(told, [[.session]], "the next answer does not tell it again")
    }

    func testAResetThatIsNotConfirmedIsAskedForLessAndLess() {
        let usage = ClaudeUsage()
        var asked = 0, reply: Data?
        usage.ask = { asked += 1; $0(reply) }
        let reset = 1_798_335_600.0 // 01:40
        reply = answer(#"[{"kind":"session","percent":90,"resets_at":"2026-12-27T01:40:00Z"}]"#)
        usage.tick(now: reset - 10, watched: false)
        reply = nil // signed out
        for s in stride(from: 0.0, through: 3600, by: 10) { usage.tick(now: reset + 10 + s, watched: false) }
        XCTAssertEqual(asked, 17, "the first, 5 quick ones, then one every 5 minutes")
        reply = answer(#"[{"kind":"session","percent":1,"resets_at":"2026-12-27T06:40:00Z"}]"#)
        usage.tick(now: reset + 4000, watched: false)
        usage.tick(now: reset + 4300, watched: false)
        XCTAssertEqual(asked, 19)
        usage.tick(now: reset + 18010, watched: false)
        usage.tick(now: reset + 18040, watched: false)
        XCTAssertEqual(asked, 21, "quick again for the next reset")
    }

    func testAnAnswerAfterLimitsWereTurnedOffIsNotTaken() {
        let usage = ClaudeUsage()
        var replies: [(Data?) -> Void] = [], told = 0
        usage.ask = { replies.append($0) }
        usage.wasReset = { _ in told += 1 }
        let one = answer(#"[{"kind":"session","percent":90,"resets_at":"2026-12-27T01:40:00Z"}]"#)
        usage.tick(now: 1000, watched: false)
        usage.forget()
        replies[0](one)
        XCTAssertEqual(usage.limits, [])
        XCTAssertEqual(told, 0)
        usage.tick(now: 1001, watched: false)
        XCTAssertEqual(replies.count, 2, "turned on again: asked at once")
        replies[1](one)
        XCTAssertEqual(usage.limits.map(\.percent), [90])
    }

    func testClaudeIsLookedForWhereNodeManagersPutIt() throws {
        let home = NSTemporaryDirectory() + "claude-home-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: home) }
        for v in ["v9.1.0", "v22.4.0"] {
            try FileManager.default.createDirectory(atPath: home + "/.nvm/versions/node/" + v, withIntermediateDirectories: true)
        }
        XCTAssertEqual(ClaudeUsage.folders(home: home), [
            home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", home + "/.claude/local", home + "/.volta/bin",
            home + "/.bun/bin", home + "/.npm-global/bin", home + "/.nvm/versions/node/v22.4.0/bin", home + "/.nvm/versions/node/v9.1.0/bin"])
        XCTAssertEqual(ClaudeUsage.folders(home: "/nowhere").count, 7)
    }

    // MARK: on screen

    func testTheSignFallsWithoutPaperAndOverFullScreenApps() throws {
        Confetti.fall(title: "Your weekly limit just reset", paper: false)
        let w = try XCTUnwrap(Confetti.window)
        defer { w.orderOut(nil) }
        XCTAssertEqual(w.contentView?.subviews.first?.subviews.compactMap { ($0 as? NSTextField)?.stringValue }, ["Your weekly limit just reset"])
        XCTAssertEqual(w.contentView?.layer?.sublayers?.contains { $0 is CAEmitterLayer } ?? false, false)
        XCTAssertTrue(w.collectionBehavior.contains(.fullScreenAuxiliary))
    }

    private func bar() -> NotchController {
        let bar = NotchController()
        bar.mouse = { NSPoint(x: -500, y: -500) }
        bar.setOn(true)
        addTeardownBlock { bar.setOn(false) }
        return bar
    }

    func testTheBarShowsLimitsAndCountsDownWhenOneIsUsedUp() {
        let bar = bar(), soon = Date().timeIntervalSince1970 + 7490
        bar.update(rows: [], asks: [])
        bar.mouse = { NSPoint(x: bar.view.window!.frame.midX, y: bar.view.window!.frame.midY) }
        bar.setHovered(true)
        XCTAssertTrue(bar.view.limits.isHidden, "nothing known")
        bar.limits = [ClaudeLimit(kind: .session, percent: 11, resetsAt: soon)]
        bar.update(rows: [], asks: [])
        XCTAssertFalse(bar.view.limits.isHidden)
        XCTAssertEqual(bar.view.limits.rows.map(\.isHidden), [false, true])
        XCTAssertEqual(bar.view.limits.rows[0].percent.stringValue, "11%")
        XCTAssertEqual(bar.view.count.stringValue, "")
        bar.limits = [ClaudeLimit(kind: .session, percent: 100, resetsAt: soon)]
        bar.update(rows: [], asks: [])
        XCTAssertEqual(bar.view.count.stringValue, "2h 5m")
    }

    func testNewsOpensTheBarUntilOKAndNeverOverAQuestion() {
        let bar = bar()
        bar.update(rows: [], asks: [])
        bar.tell(title: "Your 5-hour limit just reset", text: "x")
        XCTAssertTrue(bar.isOpen)
        XCTAssertFalse(bar.view.news.isHidden)
        XCTAssertEqual(bar.view.window?.collectionBehavior.contains(.fullScreenAuxiliary), true, "also over a full-screen app")
        bar.update(rows: [], asks: [])
        XCTAssertTrue(bar.isOpen, "a tick leaves it open")
        bar.view.dismiss.performClick(nil)
        XCTAssertFalse(bar.isOpen)
        XCTAssertEqual(bar.view.window?.collectionBehavior.contains(.fullScreenAuxiliary), false)
        bar.tell(title: "x", text: "x")
        bar.update(rows: [], asks: [.init(id: "a", session: "s", command: "sudo x")])
        XCTAssertTrue(bar.view.news.isHidden)
        bar.tell(title: "x", text: "x")
        XCTAssertFalse(bar.hasNews)
    }

    func testAClickOnAClaudeRowGoesThere() {
        let bar = bar()
        var went: [String] = []
        bar.focusRequested = { went.append($0) }
        bar.update(rows: [(.idle, "Dark mode", "Claude CLI", "", "claude-1", "Bring its terminal to the front", nil, .idle, true)], asks: [])
        XCTAssertEqual(bar.view.list.sessionViews["claude-1"]?.row.toolTip, "Bring its terminal to the front")
        bar.view.list.sessionViews["claude-1"]?.row.activate?()
        XCTAssertEqual(went, ["claude-1"])
    }
}
