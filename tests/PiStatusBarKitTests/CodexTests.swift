import XCTest
@testable import PiStatusBarKit

// Codex's sessions: what its logs say, which programs count, and what the
// Dashboard adds up. The lines have the shape of real ones, with made-up content.
final class CodexTests: XCTestCase {
    private var root = ""
    private let day = "/sessions/2026/12/30/", id = "00000000-0000-7000-8000-000000000001"
    private let now = 1_798_589_600.0 // 2026-12-30 00:13:20 UTC

    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "pistatusbar-codex-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root + day, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    // MARK: a log

    private func line(_ type: String, _ payload: String, at s: Double = 1_798_589_500) -> String {
        "{\"timestamp\":\"\(Date(timeIntervalSince1970: s).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))\",\"ordinal\":1,\"type\":\"\(type)\",\"payload\":\(payload)}\n"
    }
    private func meta(_ source: String = "\"cli\"", from origin: String = "codex-tui", id: String? = nil) -> String {
        line("session_meta", #"{"id":"\#(id ?? self.id)","cwd":"/w/shop","originator":"\#(origin)","source":\#(source)}"#)
    }
    private func context(_ reviewer: String = "user", policy: String = "on-request") -> String {
        line("turn_context", #"{"cwd":"/w/shop","approval_policy":"\#(policy)","approvals_reviewer":"\#(reviewer)","model":"gpt-6-luna"}"#)
    }
    private let start = #"{"type":"task_started","turn_id":"t","started_at":1798589500}"#
    private let end = #"{"type":"task_complete","turn_id":"t","last_agent_message":"SECRET","completed_at":1798589560}"#
    private func call(_ script: String, _ call: String = "c1", at s: Double = 1_798_589_510) -> String {
        let input = String(decoding: try! JSONEncoder().encode(script), as: UTF8.self)
        return line("response_item", #"{"type":"custom_tool_call","status":"completed","call_id":"\#(call)","name":"exec","input":\#(input)}"#, at: s)
    }
    private func output(_ call: String = "c1") -> String {
        line("response_item", #"{"type":"custom_tool_call_output","call_id":"\#(call)","output":"SECRET"}"#)
    }
    private func tokens(_ total: Int, used: Double = 11, reset: Double = 1_798_600_000, minutes: Int = 300, at s: Double = 1_798_589_550) -> String {
        line("event_msg", """
        {"type":"token_count","info":{"total_token_usage":{"total_tokens":\(total)},"last_token_usage":{"total_tokens":5}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":\(used),"window_minutes":\(minutes),"resets_at":\(Int(reset))},"secondary":null}}
        """, at: s)
    }

    private func path(_ id: String? = nil) -> String { root + day + "rollout-2026-12-30T01-11-40-\(id ?? self.id).jsonl" }
    private func write(_ text: String, id: String? = nil) { try! text.write(toFile: path(id), atomically: true, encoding: .utf8) }
    private func append(_ text: String) {
        let h = FileHandle(forWritingAtPath: path())!
        h.seekToEndOfFile()
        h.write(Data(text.utf8))
        try! h.close()
    }

    private func codex(terminal: Bool = true, logs: [String]? = nil, started: Double = 1_798_589_400) -> CodexSessions {
        let c = CodexSessions(), logs = logs ?? [path()]
        c.root = root
        c.processes = { _ in [CodexProcess(pid: 4242, start: started, hasTerminal: terminal, cwd: "/w/site", logs: logs, isSession: true)] }
        c.hasStarted = { _, _ in false }
        return c
    }

    // MARK: sessions

    func testATurnFromItsStartToItsEnd() throws {
        let codex = codex()
        func look() -> String { codex.sessions(now: now).map { "\($0.state)|\($0.label)" }.joined() }
        write(meta())
        XCTAssertEqual(look(), "idle|", "open, and nothing asked yet")
        append(line("event_msg", start) + context())
        XCTAssertEqual(look(), "thinking|")
        for (script, label) in [("const r = await tools.exec_command({cmd: \"ls\"});", "Running command"), ("await tools.apply_patch(p)", "Editing"),
                                ("tools.web__run({})", "Searching the web"), ("tools.view_image({})", "Reading"),
                                ("tools.mcp__browser__click({})", "Using the browser"), ("tools.spawn_agent({})", "Running an agent"),
                                ("tools.something_new({})", "Using a tool")] {
            append(call(script))
            XCTAssertEqual(look(), "tool|" + label)
            XCTAssertEqual(look(), "tool|" + label, "a second look changes nothing")
            append(output())
            XCTAssertEqual(look(), "thinking|")
        }
        append(String(line("event_msg", end).dropLast(20)))
        XCTAssertEqual(look(), "thinking|", "half a line is not read")
        append(String(line("event_msg", end).suffix(20)))
        XCTAssertEqual(look(), "done|")
        let s = try XCTUnwrap(codex.sessions(now: now).first)
        XCTAssertEqual([s.id, s.project, s.cwd, s.lastMessage, s.firstMessage], ["codex-4242", "shop", "/w/shop", "", ""])
        XCTAssertEqual([s.startedAt, s.ts], [1_798_589_500, 1_798_589_560])
        XCTAssertEqual(s.source, .codexCLI)
        XCTAssertNil(s.appLink)
        append(line("event_msg", start) + line("event_msg", #"{"type":"turn_aborted","reason":"interrupted","completed_at":1798589570}"#))
        XCTAssertEqual(look(), "idle|", "stopped by hand is not finished")
    }

    func testACommandThatNeedsAYesWaitsUntilItRuns() {
        let codex = codex(), ask = #"tools.exec_command({cmd: "x", sandbox_permissions: "require_escalated"})"#
        var runs = false
        codex.hasStarted = { pid, since in
            XCTAssertEqual(pid, 4242)
            XCTAssertEqual(since, 1_798_589_510)
            return runs
        }
        func state(_ now: Double) -> [String] { codex.sessions(now: now).map(\.state) }
        write(meta() + line("event_msg", start) + context() + call(ask))
        XCTAssertEqual(state(1_798_589_511), ["tool"], "one that is allowed already starts at once")
        XCTAssertEqual(state(1_798_589_512), ["permission"])
        XCTAssertEqual(state(1_798_589_600), ["permission"])
        runs = true
        XCTAssertEqual(state(1_798_589_601), ["tool"])
        runs = false
        XCTAssertEqual(state(1_798_589_602), ["tool"], "it ended, and its result is on the way: no second question")
        append(output())
        XCTAssertEqual(state(1_798_589_603), ["thinking"])
        // Codex's own reviewer, or nobody, is asked.
        for context in [context("auto_review"), context(policy: "never")] {
            write(meta() + line("event_msg", start) + context + call(ask))
            codex.forget()
            XCTAssertEqual(state(now), ["tool"])
        }
    }

    func testALongTurnIsReadBackToItsStart() {
        let filler = line("response_item", #"{"type":"message","text":"\#(String(repeating: "x", count: 1000))"}"#)
        write(meta() + line("event_msg", start) + context() + String(repeating: filler, count: 600))
        XCTAssertEqual(codex().sessions(now: now).map(\.state), ["thinking"])
        // Finished, its start is not looked for. It is still the one used last.
        let old = "00000000-0000-7000-8000-000000000004"
        write(meta(id: old) + line("event_msg", #"{"type":"task_started","started_at":1798589420}"#) + line("turn_context", #"{"cwd":"/w/old"}"#), id: old)
        write(meta() + line("event_msg", start) + context() + String(repeating: filler, count: 600) + line("event_msg", end))
        XCTAssertEqual(codex(logs: [path(old), path()]).sessions(now: now).map(\.cwd), ["/w/shop"])
    }

    func testOnlySomeonesOwnSessionsShow() {
        let helper = "00000000-0000-7000-8000-000000000002", other = "00000000-0000-7000-8000-000000000003"
        write(meta("\"vscode\"", from: "Codex Desktop") + line("event_msg", start))
        write(meta(#"{"subagent":{"other":"guardian"}}"#, id: helper) + line("event_msg", start), id: helper)
        write(meta("\"exec\"", from: "codex_exec", id: other), id: other)
        try! "{\"id\":\"\(id)\",\"thread_name\":\"Old\"}\nnot json\n{\"id\":\"\(id)\",\"thread_name\":\"Fix the cart\"}\n"
            .write(toFile: root + "/session_index.jsonl", atomically: true, encoding: .utf8)
        let logs = [path(), path(helper), path(other)]
        let app = codex(terminal: false, logs: logs).sessions(now: now)
        XCTAssertEqual(app.map(\.id), ["codex-" + id])
        XCTAssertEqual(app.map(\.sessionName), ["Fix the cart"])
        XCTAssertEqual(app.map(\.source), [.codexApp])
        XCTAssertEqual(app.first?.appLink?.absoluteString, "codex://threads/" + id)
        let rows = StatusController.panelRows(app, now: now)
        XCTAssertEqual(rows.map(\.name), ["Fix the cart"])
        XCTAssertTrue(rows[0].activity.hasPrefix("Codex app · shop · "))
        XCTAssertEqual(rows[0].focusHint, "Open this session in Codex")
        XCTAssertEqual(rows[0].agent, .codex)
        XCTAssertEqual(NotchRules.finished(app[0], now: now).terminal, "Codex")
        XCTAssertEqual(codex(logs: [path(other)]).sessions(now: now).count, 0, "a script in a terminal")
        write(meta(id: "../../etc"), id: "bad")
        XCTAssertEqual(codex(logs: [path("bad")]).sessions(now: now).count, 0, "the id must be one")
    }

    func testAnOpenCodexShowsBeforeItsFirstPrompt() {
        let codex = codex(logs: [])
        XCTAssertEqual(codex.sessions(now: 1_798_589_402).count, 0, "a script may still be starting")
        let s = codex.sessions(now: now)
        XCTAssertEqual(s.map(\.id), ["codex-4242"])
        XCTAssertEqual([s[0].state, s[0].project], ["idle", "site"])
        XCTAssertEqual(s[0].ts, 1_798_589_400)
        // Opened again on an old session: it rests since it was opened, or it
        // would pass for the file of a program that is gone.
        write(meta() + line("event_msg", start) + line("event_msg", end))
        XCTAssertEqual(self.codex(started: 1_798_589_590).sessions(now: now).map(\.ts), [1_798_589_590])
        codex.processes = { _ in [] }
        XCTAssertEqual(codex.sessions(now: now + 1).count, 1)
        XCTAssertEqual(codex.sessions(now: now + 2).count, 0, "closed")
    }

    // Since 0.180 one helper without a terminal keeps the sessions of every tab.
    func testTheHelpersSessionsShowInTheirTabs() {
        // Made at 1798589450, 1798589470 and, in another folder, 1798589480.
        let a = "01a2c449-0710-7000-8000-000000000001", b = "01a2c449-5530-7000-8000-000000000002", c = "01a2c449-7c40-7000-8000-000000000003"
        func tab(_ pid: Int32, _ start: Double, _ folder: String = "/w/shop") -> CodexProcess {
            CodexProcess(pid: pid, start: start, hasTerminal: true, cwd: folder, logs: [], isSession: true)
        }
        func helper(_ ids: [String]) -> CodexProcess {
            CodexProcess(pid: 9, start: 1_798_589_401, hasTerminal: false, cwd: "/", logs: ids.map { path($0) }, isSession: true, isHelper: true)
        }
        for (id, began) in [(a, 500.0), (b, 510), (c, 520)] {
            write(meta("\"vscode\"", id: id).replacingOccurrences(of: "/w/shop", with: id == c ? "/w/site" : "/w/shop")
                  + line("event_msg", #"{"type":"task_started","started_at":\#(Int(1_798_589_000 + began))}"#), id: id)
        }
        let codex = codex()
        func shown(_ programs: [CodexProcess], at tick: Double) -> [String] {
            codex.processes = { _ in programs }
            return codex.sessions(now: now + tick).map { "\($0.pid) \($0.source) \($0.state) \($0.project) \(Int($0.startedAt) - 1_798_589_000)" }.sorted()
        }
        let one = tab(1, 1_798_589_440), two = tab(2, 1_798_589_465), three = tab(3, 1_798_589_430, "/w/site")
        XCTAssertEqual(shown([helper([]), one, two, three], at: 0), ["1 codexCLI idle shop -1798589000", "2 codexCLI idle shop -1798589000", "3 codexCLI idle site -1798589000"],
                       "open, and nothing asked yet")
        for tick in [2.0, 4] {
            XCTAssertEqual(shown([helper([a, b, c]), one, two, three], at: tick),
                           ["1 codexCLI thinking shop 500", "2 codexCLI thinking shop 510", "3 codexCLI thinking site 520"])
        }
        XCTAssertEqual(shown([helper([a, b, c]), two, three], at: 6).count, 2, "a closed tab's session has no row")
        for folder in ["/w/shop", "/w/site"] {
            XCTAssertEqual(shown([helper([a]), tab(4, 1_798_589_590, folder)], at: folder == "/w/shop" ? 8 : 10).map { $0.suffix(11) }, ["-1798589000"], "a closed tab's is not the next one's")
        }
        XCTAssertEqual(shown([helper([a]), tab(4, 1_798_589_490)], at: 12), ["4 codexCLI thinking shop 500"], "an old session opened again and used")
        // The app can hold one that began in a terminal. It stays the app's.
        let app = CodexProcess(pid: 8, start: 1_798_589_401, hasTerminal: false, cwd: "/", logs: [path(a)], isSession: true)
        XCTAssertEqual(shown([app, one], at: 14), ["1 codexCLI idle shop -1798589000", "8 codexApp thinking shop 500"])
    }

    func testOneOpenedLaterIsFound() {
        let codex = codex(logs: []), open = codex.processes
        codex.processes = { _ in [] }
        for tick in 0..<25 { XCTAssertEqual(codex.sessions(now: now + Double(tick) * 0.4).count, 0) }
        codex.processes = open
        XCTAssertEqual((25..<32).map { codex.sessions(now: now + Double($0) * 0.4).count }.last, 1)
    }

    func testThisProgramIsNotCodexAndHoldsWhatItOpens() throws {
        XCTAssertFalse(CodexProcess.running(root: root).contains { $0.pid == getpid() })
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["5"]
        let before = Date().timeIntervalSince1970
        try p.run()
        defer { p.terminate() }
        XCTAssertTrue(CodexProcess.hasStartedCommand(getpid(), since: before))
        XCTAssertFalse(CodexProcess.hasStartedCommand(getpid(), since: before + 60))
    }

    // MARK: limits

    func testTheLimitsAreInTheLog() {
        func limits(_ json: String) -> [String]? {
            CodexLog.limits(try! JSONSerialization.jsonObject(with: Data(json.utf8)))?.map { "\($0.kind.agent.label) \($0.kind.span) \($0.percent) \($0.resetsAt ?? 0)" }
        }
        XCTAssertEqual(limits(#"{"limit_id":"codex","primary":{"used_percent":1.5,"window_minutes":300,"resets_at":1800977428},"secondary":{"used_percent":140,"window_minutes":10080,"resets_at":null}}"#),
                       ["Codex 5-hour 1.5 1800977428.0", "Codex weekly 100.0 0.0"])
        XCTAssertEqual(limits(#"{"primary":{"used_percent":1,"window_minutes":43200,"resets_at":1800977428},"secondary":null}"#), ["Codex monthly 1.0 1800977428.0"])
        XCTAssertEqual(limits(#"{"limit_id":"codex","plan_type":"pro","primary":{"used_percent":12,"window_minutes":10080,"resets_at":1800977428},"secondary":null}"#),
                       ["Codex weekly 12.0 1800977428.0"], "Pro has no 5-hour one")
        XCTAssertNil(limits(#"{"limit_id":"premium","primary":{"used_percent":1,"window_minutes":300}}"#))
        XCTAssertNil(limits(#"{"primary":{"used_percent":1,"window_minutes":7}}"#), "one we have no words for")
    }

    func testALimitStartsOverWhenItsTimePasses() {
        let codex = codex()
        var told: [[PlanLimit.Kind]] = []
        codex.wasReset = { told.append($0) }
        write(meta() + line("event_msg", start) + tokens(100, used: 90))
        codex.tickLimits(now: now)
        XCTAssertEqual(codex.limits, [PlanLimit(kind: .codexSession, percent: 90, resetsAt: 1_798_600_000)], "from the newest log, also with Codex closed")
        for _ in 1...2 {
            codex.tickLimits(now: 1_798_600_000)
            XCTAssertEqual(codex.limits, [PlanLimit(kind: .codexSession, percent: 0, resetsAt: nil)])
            _ = codex.sessions(now: 1_798_600_001) // the old answer does not come back
        }
        XCTAssertEqual(told, [[.codexSession]])
        append(tokens(200, used: 3, reset: 1_798_620_000, at: 1_798_600_100))
        _ = codex.sessions(now: 1_798_600_101)
        XCTAssertEqual(codex.limits.map(\.percent), [3])
        // Long past when the app opens: empty, and no news.
        let late = self.codex()
        late.wasReset = { _ in XCTFail("told late") }
        late.tickLimits(now: 1_799_000_000)
        XCTAssertEqual(late.limits.map(\.percent), [0])
    }

    // The log of an open session holds the limits too.
    func testLimitsThatAreTurnedOffStayAway() {
        let codex = codex()
        write(meta() + line("event_msg", start) + tokens(100, used: 90))
        for second in [0.0, 1] {
            XCTAssertEqual(codex.sessions(now: now + second, withLimits: false).count, 1, "its sessions still show")
            XCTAssertEqual(codex.limits, [])
        }
        _ = codex.sessions(now: now + 2, withLimits: true)
        XCTAssertEqual(codex.limits.map(\.percent), [90])
        codex.forgetLimits() // turned off again
        _ = codex.sessions(now: now + 3, withLimits: false)
        XCTAssertEqual(codex.limits, [])
        codex.tickLimits(now: now + 4) // and on
        XCTAssertEqual(codex.limits.map(\.percent), [90])
    }

    func testTheNewsNamesTheAgent() {
        XCTAssertEqual(PlanLimits.news([.session]).title, "Your 5-hour limit just reset")
        XCTAssertEqual(PlanLimits.news([.session, .weekly]).text, "You have the full 5-hour and weekly limits again.")
        XCTAssertEqual(PlanLimits.news([.codexMonthly]).title, "Your Codex monthly limit just reset")
        XCTAssertEqual(PlanLimits.news([.codexMonthly]).text, "A fresh month of Codex starts now.")
        XCTAssertEqual(PlanLimits.news([.weekly, .codexWeekly]).title, "Your limits just reset")
        XCTAssertEqual(PlanLimits.news([.weekly, .codexWeekly]).text, "Claude and Codex start fresh again.")
        XCTAssertEqual(PlanLimits.news([.openCodeWeekly, .codexWeekly, .weekly]).text, "Claude, Codex and OpenCode start fresh again.")
        XCTAssertEqual(PlanLimits.news([.openCodeSession]).title, "Your OpenCode 5-hour limit just reset")
        let far = PlanLimits.resetText(now + 20 * 86400, now: now, timeZone: TimeZone(identifier: "UTC")!, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(far, "Resets Jan 19", "a weekday would not say which")
    }

    func testTheBarCountsDownForCodexOnlyWithoutClaudesPlan() {
        let bar = NotchController(), soon = Date().timeIntervalSince1970 + 7490
        bar.mouse = { NSPoint(x: -500, y: -500) }
        bar.setOn(true)
        defer { bar.setOn(false) }
        let full = PlanLimit(kind: .codexMonthly, percent: 100, resetsAt: soon)
        bar.limits = [full]
        for _ in 1...2 {
            bar.update(rows: [], asks: [])
            XCTAssertEqual(bar.view.count.stringValue, "2h 5m")
        }
        XCTAssertEqual(bar.view.count.textColor, .codex)
        bar.limits = [PlanLimit(kind: .session, percent: 11, resetsAt: soon), full]
        bar.update(rows: [], asks: [])
        XCTAssertEqual(bar.view.count.stringValue, "", "Claude still works")
    }

    // MARK: the Dashboard

    private func item(_ item: String) -> String { line("event_msg", #"{"type":"item_completed","item":\#(item)}"#) }
    private func dashboard() -> DashboardStore {
        let s = DashboardStore(cachePath: root + "/cache.json", sessionRoot: root + "/pi", codexRoot: root + "/sessions")
        s.setAgents([.pi, .codex])
        return s
    }

    func testTheDashboardCountsCodex() throws {
        let helper = "00000000-0000-7000-8000-000000000002", script = "00000000-0000-7000-8000-000000000003"
        write(meta() + context() + tokens(100) + tokens(100)
            + item(#"{"type":"CommandExecution","status":"completed","command":["SECRET"]}"#)
            + item(#"{"type":"FileChange","status":"completed","changes":{"/w/shop/a.swift":{"type":"add","content":"let a\nlet b"},"/w/shop/b.md":{"type":"update","unified_diff":"@@ -1 +1,2 @@\n-old\n+new\n+more\n same"}}}"#)
            + item(#"{"type":"FileChange","status":"failed","changes":{"/w/shop/c.swift":{"type":"add","content":"no"}}}"#)
            + item(#"{"type":"Extension","kind":"web.search"}"#) + item(#"{"type":"AgentMessage"}"#))
        write(meta(#"{"subagent":{"other":"guardian"}}"#, id: helper) + context() + tokens(20), id: helper)
        write(meta("\"exec\"", from: "codex_exec", id: script) + context() + tokens(9000), id: script)
        let store = dashboard()
        store.runPassNow()
        var shot = store.lastPassSnapshot
        XCTAssertEqual([shot.tokens.total, shot.parts[.codex], shot.sessions], [120, 120, 1])
        XCTAssertEqual(shot.models.map { "\($0.label) \($0.tokens)" }, ["gpt-6-luna 120"])
        XCTAssertEqual(shot.projects.map(\.key), ["/w/shop"])
        XCTAssertEqual(shot.tools.map { "\($0.label) \($0.count)" }, ["Edit 2", "Bash 1", "WebSearch 1"])
        XCTAssertEqual(shot.languages, [LanguageEntry(name: "Markdown", lines: 2, parts: [.codex: 2]), LanguageEntry(name: "Swift", lines: 2, parts: [.codex: 2])])
        // It grows: only the rest is read, and only the growth is counted.
        append(tokens(100) + tokens(150))
        store.runPassNow()
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 170)
        store.saveNow()
        let saved = try String(contentsOfFile: root + "/cache.json", encoding: .utf8)
        XCTAssertFalse(saved.contains("SECRET"))
        // Codex packs an old log: its numbers stay.
        try FileManager.default.moveItem(atPath: path(), toPath: path() + ".zst")
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 170)
        // And come back once when it is unpacked.
        try FileManager.default.moveItem(atPath: path() + ".zst", toPath: path())
        store.runPassNow()
        store.runPassNow()
        shot = store.lastPassSnapshot
        XCTAssertEqual([shot.tokens.total, shot.sessions], [170, 1])
    }

    // A cache from before Codex keeps the totals whose files are long gone.
    func testAnOlderCacheIsStillRead() throws {
        let zone = DayKey.formatter.timeZone.identifier
        let gone = #"{"agent":"claude","cwd":"/w/old","child":false,"byDay":{"2026-11-01":{"tokens":{"total":77,"records":1},"cost":{"total":0},"byModel":{},"costByModel":{},"toolCalls":{},"linesByLanguage":{}}}}"#
        let old = "{\"version\":4,\"timeZoneIdentifier\":\(String(decoding: try JSONEncoder().encode(zone), as: UTF8.self)),\"range\":\"all\",\"savedAt\":0,\"cursors\":{},\"contributions\":{},\"archive\":{\"/gone.jsonl\":\(gone)},\"snapshot\":{\"claudeTokens\":77}}"
        try old.write(toFile: root + "/cache.json", atomically: true, encoding: .utf8)
        let store = DashboardStore(cachePath: root + "/cache.json", sessionRoot: root + "/pi", claudeRoot: root + "/claude", codexRoot: root + "/sessions")
        store.setAgents([.pi, .claude, .codex])
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.parts, [.claude: 77])
    }
}
