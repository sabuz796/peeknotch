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
        XCTAssertNil(Session(claude: file("busy", entrypoint: "sdk-cli"), id: "1"), "a script, or this app's own question")
        XCTAssertNil(Session(claude: [:], id: "1"))
    }

    func testOnlyASafeIdBecomesALink() {
        func link(_ id: Any) -> String? {
            var f = file("idle", entrypoint: "claude-desktop")
            f["hostSessionId"] = id
            return Session(claude: f, id: "1")?.appLink?.absoluteString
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

    // MARK: what a busy one does

    private func said(_ id: String, _ tools: (id: String, name: String)..., side: Bool = false) -> String {
        let parts = tools.isEmpty ? #"{"type":"text","text":"hi"}"# : tools.map { #"{"type":"tool_use","id":"\#($0.id)","name":"\#($0.name)","input":{"command":"secret"}}"# }.joined(separator: ",")
        return #"{"type":"assistant","isSidechain":\#(side),"message":{"id":"\#(id)","content":[\#(parts)]}}"# + "\n"
    }
    private func result(_ id: String) -> String { #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"x"}]}}"# + "\n" }
    private let prompt = #"{"type":"user","message":{"content":"do it"}}"# + "\n"

    func testTheRunningToolIsTheOneWithoutAResult() {
        func tool(_ lines: String...) -> String? { ClaudeActivity.runningTool(inEnd: Data(lines.joined().utf8)) }
        let bash = said("m1", ("t1", "Bash"))
        XCTAssertNil(tool())
        XCTAssertNil(tool(prompt))
        XCTAssertEqual(tool(prompt, bash), "Bash")
        XCTAssertEqual(tool(prompt, bash, #"{"type":"last-prompt"}"# + "\n", "{\"type\":\"user\",\"mess"), "Bash", "other lines, and one half written")
        XCTAssertNil(tool(prompt, bash, result("t1")), "it is over: thinking again")
        XCTAssertNil(tool(prompt, bash, result("t1"), said("m2")))
        XCTAssertEqual(tool(prompt, bash, result("t1"), said("m2", ("t2", "Edit"))), "Edit")
        XCTAssertNil(tool(prompt, bash, prompt), "stopped, and asked something new")
        XCTAssertEqual(tool(said("m1", ("t1", "Read")), said("m1", ("t2", "Grep")), result("t2")), "Read", "two at once, one is over")
        XCTAssertNil(tool(bash, said("m2")), "only the last message counts")
        XCTAssertEqual(tool(bash, said("m9", ("t9", "Read"), side: true)), "Bash", "a helper's own steps are not this session's")
        XCTAssertNil(tool(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":7,"name":["x"]}]}}"#), "not the shape we know")
    }

    func testAToolHasPlainWords() {
        let tools = ["Bash", "Read", "Grep", "WebFetch", "Edit", "Write", "Agent", "mcp__Claude_Browser__computer", "mcp__claude-in-chrome__find",
                     "mcp__computer-use__app_click", "mcp__Claude_Code_iOS_Simulator__control", "mcp__other__browse", "Computer"]
        XCTAssertEqual(tools.map(ClaudeActivity.label), ["Running command", "Reading", "Searching", "Searching the web", "Editing", "Writing", "Running an agent",
                                                         "Using the browser", "Using the browser", "Using the computer", "Using the simulator", "Using a tool", "Using a tool"])
    }

    func testTheEndOfALongTranscriptIsReadWhenItGrows() throws {
        let root = NSTemporaryDirectory() + "pistatusbar-activity-\(UUID().uuidString)", id = "0a1b2c3d-0000-4000-8000-000000000001"
        defer { try? FileManager.default.removeItem(atPath: root) }
        let activity = ClaudeActivity()
        activity.root = root
        XCTAssertEqual(activity.label(for: id), "", "no transcript yet")
        try FileManager.default.createDirectory(atPath: root + "/-w-shop", withIntermediateDirectories: true)
        let path = root + "/-w-shop/\(id).jsonl"
        let long = #"{"type":"attachment","x":""# + String(repeating: "a", count: 400_000) + "\"}\n"
        try (said("m0", ("t0", "Write")) + long + said("m1", ("t1", "Bash"))).write(toFile: path, atomically: true, encoding: .utf8)
        for _ in 1...2 { XCTAssertEqual(activity.label(for: id), "Running command") }
        let file = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        defer { try? file.close() }
        for (line, label) in [(result("t1"), ""), (said("m2", ("t2", "Edit")), "Editing"), (long, "")] { // the last one hides it
            try file.seekToEnd()
            try file.write(contentsOf: Data(line.utf8))
            for _ in 1...2 { XCTAssertEqual(activity.label(for: id), label) }
        }
        try FileManager.default.removeItem(atPath: path)
        XCTAssertEqual(activity.label(for: id), "")
    }

    func testABusyClaudeShowsItsToolAcrossTicks() throws {
        var f = file("busy")
        f["pid"] = Int(getpid())
        f["sessionId"] = "0A1B2C3D-0000-4000-8000-000000000001"
        let start = try XCTUnwrap(SessionRules.processStartTime(getpid()))
        f["statusUpdatedAt"] = (start + 1) * 1000
        var s = try XCTUnwrap(Session(claude: f, id: "1"))
        XCTAssertEqual(s.claudeID, "0a1b2c3d-0000-4000-8000-000000000001")
        for tick in 1...3 {
            let now = start + 9000 * Double(tick)
            s.refreshClaude(now: now) // a long tool stays fresh as well
            s.show(claudeTool: tick < 3 ? "Editing" : "")
            let row = StatusController.panelRows([s], now: now)[0]
            XCTAssertEqual(row.orb, tick < 3 ? .workingGyro : .reasoning)
            XCTAssertEqual(row.activity.hasSuffix(" · Editing"), tick < 3)
        }
        s.show(claudeTool: "Editing")
        XCTAssertEqual(SessionReading.cue(from: s.state, to: "done"), .done, "a turn that ends on a tool still finishes")

        var idle = try XCTUnwrap(Session(claude: file("idle"), id: "2"))
        idle.show(claudeTool: "Editing")
        XCTAssertEqual(idle.state, "done", "only while it works")
        f["sessionId"] = "../../x"
        XCTAssertNil(try XCTUnwrap(Session(claude: f, id: "3")).claudeID, "never a path")
    }

    // MARK: work left in the background

    // Seconds after 2026-01-01 10:00:00 UTC.
    private let ten: Double = 1_767_261_600
    private func at(_ second: Int) -> String { String(format: "2026-01-01T10:%02d:%02d.000Z", second / 60, second % 60) }
    private func started(_ result: String, _ second: Int) -> String { #"{"type":"user","timestamp":"\#(at(second))","toolUseResult":{\#(result)}}"# + "\n" }
    private func ended(_ id: String, _ second: Int, status: String = "<status>completed</status>", operation: String = "enqueue") -> String {
        #"{"type":"queue-operation","operation":"\#(operation)","timestamp":"\#(at(second))","content":"<task-notification>\\n<task-id>\#(id)</task-id>\#(status)"}"# + "\n"
    }

    func testBackgroundWorkRunsUntilClaudeNotesItsEnd() {
        func runs(_ lines: String..., since: Double = 0, at second: Double = 100) -> Bool {
            var b = ClaudeActivity.Background()
            for l in lines { b.read(Data(l.utf8)) }
            return b.isRunning(processStart: ten + since, now: ten + second)
        }
        let command = started(#""backgroundTaskId":"b1""#, 10)
        XCTAssertFalse(runs())
        XCTAssertTrue(runs(command))
        XCTAssertFalse(runs(command, since: 11), "it died with the process before this one")
        XCTAssertFalse(runs(command, ended("b1", 50)))
        XCTAssertTrue(runs(command, ended("b1", 98)), "Claude is about to go on")
        XCTAssertFalse(runs(command, ended("b1", 97)))
        XCTAssertTrue(runs(command, ended("b2", 50)), "another one ended")
        XCTAssertTrue(runs(command, ended("b1", 50, status: "")), "only news from it")
        XCTAssertTrue(runs(command, ended("b1", 50, operation: "remove")))
        XCTAssertFalse(runs(command, started(#""task_id":"b1""#, 50)), "Claude stopped it")
        XCTAssertTrue(runs(command, started(#""backgroundTaskId":"b2""#, 20), ended("b1", 50)), "one of two")
        XCTAssertTrue(runs(started(#""isAsync":true,"agentId":"a1""#, 10)))
        XCTAssertFalse(runs(started(#""isAsync":false,"agentId":"a1""#, 10)), "an agent Claude waited for")
        XCTAssertTrue(runs(started(#""taskId":"m1","timeoutMs":1000"#, 10)))
        XCTAssertFalse(runs(#"{"type":"user","timestamp":7,"toolUseResult":{"backgroundTaskId":["x"]}}"#, started(#""backgroundTaskId":7"#, 10)), "not the shape we know")
        XCTAssertFalse(runs(#"{"type":"assistant","timestamp":"\#(at(10))","toolUseResult":{"backgroundTaskId":"b1"}}"#))
    }

    func testBackgroundWorkIsFollowedAsTheTranscriptGrows() throws {
        let root = NSTemporaryDirectory() + "pistatusbar-background-\(UUID().uuidString)", id = "0a1b2c3d-0000-4000-8000-000000000001"
        defer { try? FileManager.default.removeItem(atPath: root) }
        let activity = ClaudeActivity()
        activity.root = root
        func runs() -> Bool { activity.inBackground(id, processStart: ten, now: ten + 100) }
        XCTAssertFalse(runs())
        try FileManager.default.createDirectory(atPath: root + "/-w", withIntermediateDirectories: true)
        let path = root + "/-w/\(id).jsonl"
        try prompt.write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertFalse(runs())
        let file = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        defer { try? file.close() }
        let start = started(#""backgroundTaskId":"b1""#, 10), end = ended("b1", 50)
        let long = #"{"type":"attachment","x":""# + String(repeating: "a", count: 400_000) + "\"}\n"
        for (text, running) in [(String(start.prefix(40)), false), (String(start.dropFirst(40)), true), // written in two goes
                                (long, true), (String(end.prefix(60)), true), (String(end.dropFirst(60)), false)] {
            try file.seekToEnd()
            try file.write(contentsOf: Data(text.utf8))
            for _ in 1...2 { XCTAssertEqual(runs(), running) }
        }
    }

    func testATurnIsNotDoneWhileItsCommandRuns() throws {
        var f = file("idle")
        f["statusUpdatedAt"] = ten * 1000
        var s = try XCTUnwrap(Session(claude: f, id: "1"))
        for tick in 1...2 {
            s.show(claudeInBackground: true, now: ten + Double(tick))
            s.show(claudeTool: "") // not busy: no tool of its own
            let row = StatusController.panelRows([s], now: ten + Double(tick))[0]
            XCTAssertEqual(row.orb, .background)
            XCTAssertTrue(row.activity.hasSuffix(" · Running in background"), row.activity)
            XCTAssertNil(SessionReading.cue(from: "thinking", to: s.state), "no finish yet")
        }
        var over = s
        over.show(claudeInBackground: false, now: ten + 60)
        XCTAssertEqual(SessionReading.cue(from: s.state, to: over.state), .done)
        XCTAssertEqual(over.ts, ten)

        s.show(claudeInBackground: true, now: ten + 3599)
        XCTAssertEqual(s.state, "tool")
        for _ in 1...2 { // a server left on
            s.show(claudeInBackground: true, now: ten + 3600)
            XCTAssertEqual(s.state, "idle")
        }
        XCTAssertNil(SessionReading.cue(from: "tool", to: s.state))

        var busy = try XCTUnwrap(Session(claude: file("busy"), id: "2"))
        busy.show(claudeInBackground: false, now: ten)
        XCTAssertEqual(busy.state, "thinking", "a turn of its own")
    }

    func testARowSaysWhichClaude() throws {
        let cli = try XCTUnwrap(Session(claude: file("waiting"), id: "1")), app = try XCTUnwrap(Session(claude: file("idle", entrypoint: "claude-desktop"), id: "2"))
        let rows = StatusController.panelRows([app, cli], now: now + 1)
        XCTAssertEqual(rows.map(\.activity), ["Claude CLI · my-shop · Awaiting input", "Claude app · my-shop · Idle · just now"])
        XCTAssertEqual(rows.map(\.agent), [.claude, .claude])
        XCTAssertEqual(rows.map(\.focusHint), ["Bring its terminal to the front", "Open this session in Claude"])
    }

    // MARK: limits

    private func answer(_ limits: String) -> Data {
        Data(("{\"type\":\"system\"}\nnot json\n" + #"{"type":"assistant","usage_report":{"rate_limits":{"limits":\#(limits)}}}"# + "\n").utf8)
    }

    func testTheReportGivesBothLimits() {
        XCTAssertEqual(PlanLimits.parse(answer(#"""
        [{"kind":"session","percent":11,"resets_at":"2026-12-27T01:40:00+00:00"},{"kind":"weekly_all","percent":135.5,"resets_at":null},{"kind":"weekly_scoped","percent":3},{"kind":"session"}]
        """#)), [PlanLimit(kind: .session, percent: 11, resetsAt: 1_798_335_600), PlanLimit(kind: .weekly, percent: 100, resetsAt: nil)])
        XCTAssertNil(PlanLimits.parse(answer("null")), "no plan")
        XCTAssertNil(PlanLimits.parse(Data("{}".utf8)))
    }

    func testAResetIsATimePassedAndANewOneSet() {
        func five(_ at: Double?) -> [PlanLimit] { [PlanLimit(kind: .session, percent: 40, resetsAt: at)] }
        XCTAssertEqual(PlanLimits.resets(from: five(now - 5), to: five(now + 18000), now: now), [.session])
        XCTAssertEqual(PlanLimits.resets(from: five(now - 5), to: five(nil), now: now), [.session])
        XCTAssertEqual(PlanLimits.resets(from: five(now + 30), to: five(now + 18000), now: now), [.session], "passed while asking")
        XCTAssertEqual(PlanLimits.resets(from: five(now - 5), to: five(now - 5), now: now), [], "Claude has not moved on yet")
        XCTAssertEqual(PlanLimits.resets(from: five(now + 900), to: five(now + 905), now: now), [], "not due")
        XCTAssertEqual(PlanLimits.resets(from: [], to: five(now), now: now), [], "the first answer")
    }

    func testTheWordsForALimit() {
        let utc = TimeZone(identifier: "UTC")!, us = Locale(identifier: "en_US")
        func text(_ at: Double?) -> String {
            PlanLimits.resetText(at, now: now, timeZone: utc, locale: us).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertEqual(text(now + 3600), "Resets 11:13 PM")
        XCTAssertEqual(text(now + 7200), "Resets Wed 12:13 AM", "tomorrow")
        XCTAssertEqual(text(now + 3 * 86400), "Resets Fri 10:13 PM")
        XCTAssertEqual(text(now - 1), "Resetting…")
        XCTAssertEqual(text(nil), "")
        XCTAssertEqual([30, 3600, 7500, 97200].map(PlanLimits.countdown), ["1m", "1h 0m", "2h 5m", "1d 3h"])
        let full = [PlanLimit(kind: .session, percent: 100, resetsAt: now + 60), PlanLimit(kind: .weekly, percent: 99, resetsAt: now + 900)]
        XCTAssertEqual(PlanLimits.backAt(full, now: now), now + 60)
        XCTAssertNil(PlanLimits.backAt(full, now: now + 61))
    }

    // The words are only written again when they can have changed.
    func testALimitsRowFollowsAcrossTicks() {
        let view = LimitsView(), row = view.rows[0]
        func tick(_ percent: Double?, _ at: Double) -> String {
            view.show(percent.map { [PlanLimit(kind: .session, percent: $0, resetsAt: now + 60)] } ?? [], now: at)
            return row.isHidden ? "hidden" : row.percent.stringValue + " " + (row.reset.stringValue == "Resetting…" ? "resetting" : "resets")
        }
        XCTAssertEqual([tick(nil, now), tick(40, now), tick(40, now + 0.4), tick(41, now + 0.8), tick(41, now + 70.4), tick(nil, now + 70.8), tick(41, now + 71.2)],
                       ["hidden", "40% resets", "40% resets", "41% resets", "41% resetting", "hidden", "41% resetting"])
    }

    func testAResetIsToldOnceAndTheLastAnswerIsKept() {
        let usage = ClaudeUsage()
        var asked = 0, told: [[PlanLimit.Kind]] = [], reply: Data?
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
        bar.limits = [PlanLimit(kind: .session, percent: 11, resetsAt: soon)]
        bar.update(rows: [], asks: [])
        XCTAssertFalse(bar.view.limits.isHidden)
        XCTAssertEqual(bar.view.limits.rows.map(\.isHidden), [false, true, true, true, true, true, true, true, true])
        XCTAssertEqual(bar.view.limits.rows[0].percent.stringValue, "11%")
        XCTAssertEqual(bar.view.count.stringValue, "")
        bar.limits = [PlanLimit(kind: .session, percent: 100, resetsAt: soon)]
        bar.update(rows: [], asks: [])
        XCTAssertEqual(bar.view.count.stringValue, "2h 5m")
    }

    func testAChosenAgentWithoutLimitsShowsTodaysUse() {
        let claude = [PlanLimit(kind: .session, percent: 11, resetsAt: nil)]
        XCTAssertEqual(PlanLimits.shown(chosen: [:], limits: claude), [.claude], "nobody chose")
        XCTAssertEqual(PlanLimits.shown(chosen: [.claude: false, .openCode: true], limits: claude), [.openCode])
        let bar = bar()
        bar.update(rows: [], asks: [])
        bar.mouse = { NSPoint(x: bar.view.window!.frame.midX, y: bar.view.window!.frame.midY) }
        bar.setHovered(true)
        bar.todayUse = [.pi: "118.0K tokens · $0.59"]
        for _ in 1...2 {
            bar.update(rows: [], asks: [])
            XCTAssertFalse(bar.view.limits.isHidden)
            XCTAssertEqual(bar.view.limits.rows.filter { !$0.isHidden }.count, 0)
            XCTAssertEqual(bar.view.limits.use.filter { !$0.isHidden }.map(\.reset.stringValue), ["118.0K tokens · $0.59"])
        }
        bar.todayUse = [:]
        bar.update(rows: [], asks: [])
        XCTAssertTrue(bar.view.limits.isHidden)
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
        bar.update(rows: [(.idle, "Dark mode", "Claude CLI", "", "claude-1", "Bring its terminal to the front", nil, .idle, .claude, false)], asks: [])
        XCTAssertEqual(bar.view.list.sessionViews["claude-1"]?.row.toolTip, "Bring its terminal to the front")
        bar.view.list.sessionViews["claude-1"]?.row.activate?()
        XCTAssertEqual(went, ["claude-1"])
    }
}
