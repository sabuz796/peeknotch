import SQLite3
import XCTest
@testable import PiStatusBarKit

// OpenCode's sessions: what its database says, which programs count, and what the
// Dashboard adds up. The tables have the columns the app reads, with made-up content.
final class OpenCodeTests: XCTestCase {
    private var root = "", db: OpaquePointer?
    private let now = 1_798_589_600.0 // 2026-12-30 00:13:20 UTC
    private let cli = OpenCodeProcess(pid: 4242, start: 1_798_589_400, kind: .cli, cwd: "/w/shop")
    private let app = OpenCodeProcess(pid: 5353, start: 1_798_589_300, kind: .app)
    private let server = OpenCodeProcess(pid: 6464, start: 1_798_589_300, kind: .server)
    private var commandRuns = false

    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "pistatusbar-opencode-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        XCTAssertEqual(sqlite3_open(root + "/opencode.db", &db), SQLITE_OK)
        sql("""
        PRAGMA journal_mode = WAL;
        CREATE TABLE session_v2 (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT, title TEXT, time_updated INTEGER, time_archived INTEGER,
          time_busy INTEGER, time_idle INTEGER, idle_outcome TEXT);
        CREATE TABLE session_message (id TEXT PRIMARY KEY, session_id TEXT, type TEXT, seq INTEGER, time_created INTEGER, time_updated INTEGER, data TEXT);
        CREATE TABLE session_part (message_id TEXT, session_id TEXT, ordinal INTEGER, type TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE job (id TEXT, session_id TEXT, status TEXT, time_created INTEGER);
        CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT, time_updated INTEGER);
        CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE part (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
        """)
    }
    override func tearDown() {
        sqlite3_close(db)
        try? FileManager.default.removeItem(atPath: root)
    }

    private func sql(_ text: String, line: UInt = #line) {
        XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)), line: line)
    }
    private func ms(_ s: Double) -> Int { Int(s * 1000) }
    // Its last turn began so many seconds ago, and ended, or still runs.
    private func session(_ id: String = "ses_a", began: Double = 100, ended: Double? = nil, how: String = "succeeded", parent: String? = nil) {
        let end = ended.map { "\(ms(now - $0)), '\(how)'" } ?? "NULL, NULL"
        sql("""
        INSERT OR REPLACE INTO session_v2 VALUES ('\(id)', \(parent.map { "'\($0)'" } ?? "NULL"), '/w/shop', 'Fix the cart', \(ms(now - (ended ?? began))), NULL, \(ms(now - began)), \(end))
        """)
    }
    private var seq = 0
    private func message(_ type: String = "assistant", _ data: String = "{}", in id: String = "ses_a", ago: Double = 90) {
        seq += 1
        sql("INSERT INTO session_message VALUES ('msg_\(seq)', '\(id)', '\(type)', \(seq), \(ms(now - ago)), \(ms(now - ago)), '\(data)')")
    }
    // A tool of the newest message.
    private func tool(_ name: String, _ status: String = "running", ran: Double = 1, in id: String = "ses_a", more: String = "") {
        sql("DELETE FROM session_part WHERE session_id = '\(id)' AND message_id = 'msg_\(seq)'")
        sql("""
        INSERT INTO session_part VALUES ('msg_\(seq)', '\(id)', 0, 'tool', \(ms(now - ran)),
          '{"type":"tool","name":"\(name)","state":{"status":"\(status)"\(more)},"time":{"ran":\(ms(now - ran))}}')
        """)
    }
    private func tabs(_ ids: [String], in folder: String = "/w/shop", at s: Double = 0) throws {
        let list = ids.map { "{\"sessionID\":\"\($0)\",\"title\":\"x\"}" }.joined(separator: ",")
        try "{\"global\":{\"tabs\":[]},\"cwd\":{\"\(folder)\":{\"tabs\":[\(list)]}}}".write(toFile: root + "/tabs.json", atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now + s)], ofItemAtPath: root + "/tabs.json")
    }
    private func openCode(_ programs: [OpenCodeProcess]) -> OpenCodeSessions {
        let o = OpenCodeSessions()
        (o.root, o.tabsPath) = (root, root + "/tabs.json")
        o.processes = { programs }
        o.runsCommand = { [unowned self] _, _ in commandRuns }
        return o
    }

    // MARK: sessions

    func testATurnFromItsStartToItsEnd() throws {
        try tabs(["ses_a"])
        session()
        message("user")
        let o = openCode([server, cli])
        func look() -> String { o.sessions(now: now).map { "\($0.id)|\($0.source.title)|\($0.state)|\($0.label)" }.joined() }
        XCTAssertEqual(look(), "opencode-ses_a|OpenCode CLI|thinking|")
        XCTAssertEqual(look(), "opencode-ses_a|OpenCode CLI|thinking|", "a second look changes nothing")
        message()
        for (name, label) in [("shell", "Running command"), ("read", "Reading"), ("grep", "Searching"), ("webfetch", "Searching the web"),
                              ("edit", "Editing"), ("write", "Writing"), ("subagent", "Running an agent"),
                              ("chrome_click", "Using the browser"), ("skill", "Using a tool")] {
            tool(name)
            XCTAssertEqual(look(), "opencode-ses_a|OpenCode CLI|tool|" + label)
        }
        tool("shell", "completed")
        XCTAssertEqual(look(), "opencode-ses_a|OpenCode CLI|thinking|")
        message("compaction", #"{"status":"running"}"#)
        XCTAssertEqual(look(), "opencode-ses_a|OpenCode CLI|tool|Shortening the chat")
        session(ended: 5)
        XCTAssertEqual(look(), "opencode-ses_a|OpenCode CLI|done|")
        let s = try XCTUnwrap(o.sessions(now: now).first)
        XCTAssertEqual([s.sessionName, s.project, s.cwd], ["Fix the cart", "shop", "/w/shop"])
        XCTAssertEqual([s.startedAt, s.ts], [now - 100, now - 5])
        XCTAssertEqual(s.pid, 4242)
        XCTAssertNil(s.appLink)
        // The command it left running holds the news back.
        sql("INSERT INTO job VALUES ('j', 'ses_a', 'running', \(ms(now - 6)))")
        XCTAssertEqual(look(), "opencode-ses_a|OpenCode CLI|tool|Running in background")
        session(began: 5000, ended: 3700)
        let old = OpenCodeProcess(pid: 4242, start: now - 6000, kind: .cli, cwd: "/w/shop")
        XCTAssertEqual(openCode([old]).sessions(now: now).map(\.state), ["idle"], "after an hour it is a server left on")
        sql("DELETE FROM job")
        session(ended: 5, how: "interrupted")
        XCTAssertEqual(look(), "opencode-ses_a|OpenCode CLI|idle|", "stopping it is not finishing")
    }

    // The app looks every 0.4 seconds, long before OpenCode is opened.
    func testOneOpenedLaterIsFound() {
        let o = openCode([])
        var looks = 0, programs: [OpenCodeProcess] = []
        o.processes = { looks += 1; return programs }
        func shown(_ from: Double, _ to: Double) -> Int { stride(from: from, to: to, by: 0.4).map { o.sessions(now: now + $0).count }.last ?? -1 }
        XCTAssertEqual(shown(0, 10), 0)
        XCTAssertEqual(looks, 5, "every two seconds, not each time")
        for _ in 1...2 { // and opened again
            programs = [OpenCodeProcess(pid: 4242, start: now, kind: .cli, cwd: "/w/shop")]
            XCTAssertEqual(shown(10, 13), 1)
            programs = [OpenCodeProcess(pid: 4243, start: now, kind: .server)]
            XCTAssertEqual(shown(13, 16), 0, "its server stays on")
        }
    }

    func testWhatNeedsAYesWaits() throws {
        try tabs(["ses_a"])
        session()
        message()
        let o = openCode([server, cli])
        func look(_ later: Double = 0) -> String { o.sessions(now: now + later).map { "\($0.state)|\($0.label)" }.joined() }
        tool("question")
        XCTAssertEqual(look(), "permission|Awaiting input")
        tool("edit", ran: 1)
        XCTAssertEqual(look(), "tool|Editing", "it takes no time")
        XCTAssertEqual(look(0.5), "permission|Awaiting input", "unless it asks")
        tool("edit", "streaming", ran: 60)
        XCTAssertEqual(look(), "tool|Editing", "a long file is still being written")
        tool("webfetch", ran: 60)
        XCTAssertEqual(look(), "tool|Searching the web", "that can be slow")
        tool("shell", ran: 1)
        XCTAssertEqual(look(), "tool|Running command")
        XCTAssertEqual(look(1), "permission|Awaiting input", "no command is there")
        commandRuns = true
        XCTAssertEqual(look(60), "tool|Running command")
        commandRuns = false
        XCTAssertEqual(look(61), "tool|Running command", "it just ended")
        XCTAssertEqual(look(62), "permission|Awaiting input", "the next one asks")
        // An agent it started asks.
        tool("subagent", ran: 60)
        session("ses_b", parent: "ses_a")
        message(in: "ses_b")
        tool("write", ran: 30, in: "ses_b")
        XCTAssertEqual(look(63), "permission|Awaiting input")
    }

    func testWhichProgramASessionIsIn() throws {
        try tabs(["ses_a"])
        session(ended: 5)
        session("ses_b", began: 50, ended: 20)
        session("ses_old", began: 9000, ended: 8000)
        func look(_ o: OpenCodeSessions, _ later: Double = 0) -> [String] { o.sessions(now: now + later).map { "\($0.source.title) \($0.id)" }.sorted() }
        XCTAssertEqual(look(openCode([server, cli, app])), ["OpenCode App opencode-ses_b", "OpenCode CLI opencode-ses_a"])
        XCTAssertEqual(look(openCode([server, app])), ["OpenCode App opencode-ses_b"], "the CLI that had it is closed")
        XCTAssertEqual(look(openCode([server])), [], "the server alone is nobody's session")
        XCTAssertEqual(openCode([server, app]).sessions(now: now).first?.appLink?.absoluteString, "opencode://session/ses_b")

        // The app goes on with it, and then it stays the app's.
        let o = openCode([server, app])
        session(began: 3)
        XCTAssertEqual(look(o), ["OpenCode App opencode-ses_a", "OpenCode App opencode-ses_b"])
        session(began: 3, ended: 1)
        XCTAssertEqual(look(o), ["OpenCode App opencode-ses_a", "OpenCode App opencode-ses_b"])
        // Its tab in the CLI appears a moment after the session does, and may be closed later.
        let both = openCode([server, cli, app])
        session("ses_c", began: 2)
        XCTAssertTrue(look(both).contains("OpenCode App opencode-ses_c"))
        try tabs(["ses_a", "ses_c"], at: 1)
        XCTAssertTrue(look(both, 0.4).contains("OpenCode CLI opencode-ses_c"))
        session("ses_c", began: 2, ended: 1)
        try tabs(["ses_a"], at: 2)
        XCTAssertFalse(look(both, 0.8).joined().contains("ses_c"), "not the app's now")
        // Nothing asked yet.
        try tabs([], at: 3)
        XCTAssertEqual(look(openCode([server, cli])), ["OpenCode CLI opencode-4242"])
        XCTAssertEqual(openCode([server, cli]).sessions(now: cli.start + 1).count, 0, "it may bring a prompt with it")
    }

    func testWhatIsNoOpenSession() throws {
        session("ses_b", parent: "ses_x") // an agent of another
        session("ses_c")
        sql("UPDATE session_v2 SET time_archived = 1 WHERE id = 'ses_c'")
        session("ses_d/../x")
        session("ses_e", began: 400) // the server that did this has ended
        XCTAssertEqual(openCode([server, app]).sessions(now: now).map(\.id), [])
        // It goes on where the last server stopped.
        message(in: "ses_e", ago: 2)
        sql("UPDATE session_v2 SET time_updated = \(ms(now)) WHERE id = 'ses_e'")
        let late = OpenCodeProcess(pid: 5353, start: now - 500, kind: .app)
        XCTAssertEqual(openCode([server, late]).sessions(now: now).map(\.state), ["thinking"])
        // Another OpenCode's database, or none at all: the CLI is open, no more is known.
        sql("DROP TABLE session_v2")
        XCTAssertEqual(openCode([server, cli]).sessions(now: now).map(\.state), ["idle"])
        let o = openCode([cli])
        o.root = "/nonexistent"
        XCTAssertEqual(o.sessions(now: now).map(\.id), ["opencode-4242"])
    }

    func testProgramsBelowThisOne() throws {
        XCTAssertFalse(OpenCodeProcess.running().contains { $0.pid == getpid() })
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["5"]
        let before = Date().timeIntervalSince1970
        try p.run()
        defer { p.terminate() }
        XCTAssertEqual(Processes.firstArgument(p.processIdentifier), "5")
        XCTAssertTrue(OpenCodeProcess.runsCommand([getpid()], since: before))
        XCTAssertFalse(OpenCodeProcess.runsCommand([getpid()], since: before + 60))
    }

    func testHowAProgramWasStarted() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "sleep 5; :", "x", "--model", "-print=why the -q option"]
        try p.run()
        defer { p.terminate() }
        for (name, there) in ["c": true, "print": true, "x": false, "q": false, "PATH": false] {
            XCTAssertEqual(Processes.hasOption(p.processIdentifier, [name]), there, name)
        }
        XCTAssertNil(Processes.firstArgument(-1))
        // A folder that is a link to another, as the kernel names it.
        let link = NSTemporaryDirectory() + "pistatusbar-link-\(UUID().uuidString)"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "/usr/bin")
        defer { unlink(link) }
        XCTAssertEqual(Processes.real(link), "/usr/bin")
        XCTAssertEqual(Processes.real("/nonexistent"), "/nonexistent")
    }

    // MARK: limits

    private func go(_ rolling: Double, resets: Double) -> Data {
        Data("""
        {"location":{"directory":"/w"},"data":{"workspace":{"id":"w","usageURL":"u"},"budgets":[],"go":{
          "rolling":{"percent":\(rolling),"limited":false,"resetsAt":\(ms(resets))},
          "weekly":{"percent":140,"limited":true,"resetsAt":1799020800000},"monthly":{"percent":7.5,"limited":false,"resetsAt":1800000000000}}}}
        """.utf8)
    }

    func testThePaidPlansLimits() {
        XCTAssertEqual(PlanLimits.parse(openCode: go(38, resets: now + 60)), [
            PlanLimit(kind: .openCodeSession, percent: 38, resetsAt: now + 60), PlanLimit(kind: .openCodeWeekly, percent: 100, resetsAt: 1_799_020_800),
            PlanLimit(kind: .openCodeMonthly, percent: 7.5, resetsAt: 1_800_000_000)])
        XCTAssertNil(PlanLimits.parse(openCode: go(0, resets: now))?.first?.resetsAt, "not begun")
        XCTAssertEqual(PlanLimits.parse(openCode: go(1, resets: now))?.map { "\($0.kind.agent.label) \($0.kind.span)" }, ["OpenCode 5-hour", "OpenCode weekly", "OpenCode monthly"])
        for none in [#"{"location":{"directory":"/w"},"data":null}"#, #"{"data":{"workspace":{"id":"w","usageURL":"u"},"budgets":[]}}"#, "Error", ""] {
            XCTAssertNil(PlanLimits.parse(openCode: Data(none.utf8)), "no paid plan")
        }
    }

    // Asked while OpenCode runs; closed, a limit starts over by the clock.
    func testAResetWithOpenCodeClosedIsToldOnce() {
        let usage = ClaudeUsage()
        var asked = 0, told: [[PlanLimit.Kind]] = [], resets = now + 1000
        usage.parse = { PlanLimits.parse(openCode: $0) }
        usage.ask = { [unowned self] in asked += 1; $0(go(90, resets: resets)) }
        usage.wasReset = { told.append($0) }
        usage.tick(now: now, watched: false, canAsk: false)
        XCTAssertEqual([asked, usage.limits.count], [0, 0])
        usage.tick(now: now, watched: false)
        XCTAssertEqual(usage.limits.map(\.percent), [90, 100, 7.5])
        for s in [999.0, 1000, 1001] { usage.tick(now: now + s, watched: false, canAsk: false) }
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(told, [[.openCodeSession]])
        XCTAssertEqual(usage.limits.map(\.percent), [0, 100, 7.5])
        resets = now + 30000
        usage.tick(now: now + 2000, watched: false)
        XCTAssertEqual(usage.limits.map(\.percent), [90, 100, 7.5])
        XCTAssertEqual(told.count, 1, "open again, and no second news")
    }

    // SQLite ends an answer at a value that is no JSON.
    func testOneBadRowHidesNothing() throws {
        let used = #""model":{"id":"m"},"tokens":{"input":7}"#
        session("ses_bad")
        message("assistant", "{\(used)", in: "ses_bad")
        message("assistant", "{\(used),\"content\":[\"text\",{\"type\":\"tool\",\"name\":\"read\",\"state\":{\"status\":\"completed\"}}]}", in: "ses_bad")
        sql("INSERT INTO session_part VALUES ('msg_2', 'ses_bad', 0, 'tool', 1, 'no json')")
        session()
        message("assistant", "{\(used)}")
        tool("grep")
        try tabs(["ses_a", "ses_bad"])
        let shown = openCode([cli, app]).sessions(now: now)
        XCTAssertEqual(shown.map(\.label).sorted(), ["", "Searching"])
        let store = DashboardStore(cachePath: root + "/cache.json", sessionRoot: root + "/pi", openCodePath: root + "/opencode.db")
        store.setAgents([.openCode])
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 14)
        XCTAssertEqual(store.lastPassSnapshot.tools.map(\.label), ["read"])
    }

    // MARK: the Dashboard

    func testTheDashboardCountsOpenCode() throws {
        let used = #""tokens":{"input":100,"output":10,"reasoning":5,"cache":{"read":3,"write":2}},"cost":0.25"#
        session(ended: 5)
        message("user", #"{"text":"SECRET"}"#)
        message("assistant", "{\"model\":{\"id\":\"glm-5.3\"},\(used)}")
        tool("edit", "completed", more: #","input":{"path":"/w/shop/a.swift"},"metadata":{"files":[{"file":"a.swift","additions":4}]}"#)
        // An older version keeps its tools in the message.
        message("assistant", """
        {"model":{"id":"glm-5.3"},\(used),"content":[{"type":"text","text":"SECRET"},
          {"type":"tool","name":"write","state":{"status":"completed","input":{"path":"/w/shop/b.md","content":"one\\ntwo"}}},
          {"type":"tool","name":"shell","state":{"status":"error","input":{}}}]}
        """)
        session("ses_b", ended: 5, parent: "ses_a")
        message("assistant", "{\"model\":{\"id\":\"glm-5.3\"},\(used)}", in: "ses_b")
        // OpenCode 1.
        sql("INSERT INTO session VALUES ('ses_1', NULL, '/w/site', \(ms(now - 500)))")
        sql("INSERT INTO message VALUES ('m1', 'ses_1', \(ms(now - 500)), '{\"role\":\"assistant\",\"modelID\":\"big-pickle\",\(used)}')")
        sql("INSERT INTO message VALUES ('m0', 'ses_1', \(ms(now - 500)), '{\"role\":\"user\"}')")
        sql(#"INSERT INTO part VALUES ('p1', 'ses_1', 1798589100000, '{"type":"tool","tool":"bash","state":{"status":"completed","input":{"command":"SECRET"}}}')"#)
        sql(#"INSERT INTO part VALUES ('p2', 'ses_1', 1798589100000, '{"type":"tool","tool":"edit","state":{"status":"completed","input":{"filePath":"/w/site/c.css"},"metadata":{"filediff":{"additions":7}}}}')"#)

        let store = DashboardStore(cachePath: root + "/cache.json", sessionRoot: root + "/pi", openCodePath: root + "/opencode.db")
        store.setAgents([.openCode])
        store.runPassNow()
        store.runPassNow() // nothing is counted twice
        var shot = store.lastPassSnapshot
        XCTAssertEqual([shot.tokens.total, shot.parts[.openCode], shot.sessions], [480, 480, 2])
        XCTAssertEqual(shot.cost.total, 1)
        XCTAssertEqual(shot.models.map { "\($0.label) \($0.tokens)" }, ["glm-5.3 360", "big-pickle 120"])
        XCTAssertEqual(shot.projects.map { "\($0.key) \($0.count)" }, ["/w/shop 1", "/w/site 1"])
        XCTAssertEqual(shot.tools.map { "\($0.label) \($0.count)" }, ["edit 2", "bash 1", "write 1"])
        XCTAssertEqual(shot.languages.map { "\($0.name) \($0.lines)" }, ["CSS 7", "Swift 4", "Markdown 2"])
        // Its turn goes on: the session says so only at the end, its messages at once.
        message("assistant", "{\"model\":{\"id\":\"glm-5.3\"},\(used)}", ago: 1)
        store.runPassNow()
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 600)
        store.saveNow()
        XCTAssertFalse(try String(contentsOfFile: root + "/cache.json", encoding: .utf8).contains("SECRET"))
        // A session that is deleted there stays counted.
        sql("DELETE FROM session_v2 WHERE id = 'ses_a'")
        store.runPassNow()
        shot = store.lastPassSnapshot
        XCTAssertEqual([shot.tokens.total, shot.sessions], [600, 2])
    }

    func testACostNamesWhoseItIs() {
        var shot = DashboardSnapshot()
        shot.cost.total = 1
        func said(_ agents: Set<Agent>, _ shown: Agent? = nil) -> String {
            (shot.agents, shot.shown) = (agents, shown)
            return "\(shot.costOwner) \(shot.metric)"
        }
        XCTAssertEqual(said([.claude, .pi]), "Pi tokens")
        XCTAssertEqual(said([.claude, .openCode]), "OpenCode tokens")
        XCTAssertEqual(said([.pi, .openCode]), "API tokens")
        XCTAssertEqual(said([.pi, .openCode], .openCode), "API cost")
        XCTAssertEqual(said([.claude, .pi], .claude), "Pi tokens")
        XCTAssertEqual(said([.openCode]), "OpenCode cost")
    }
}
