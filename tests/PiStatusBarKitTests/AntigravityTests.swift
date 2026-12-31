import SQLite3
import XCTest
@testable import PiStatusBarKit

// Antigravity's sessions: what its files say, which programs count, its limit, and what
// the Dashboard adds up. The files have the columns and names the app reads, as CLI 1.6
// and app 2.43 write them, with made-up content.
final class AntigravityTests: XCTestCase {
    private var root = ""
    private let now = 1_798_589_600.0 // 2026-12-30 00:13:20 UTC
    private let a = "aaaaaaaa-0000-4000-8000-000000000001", b = "bbbbbbbb-0000-4000-8000-000000000002"
    private var cli: AntigravityProcess { .init(pid: 4242, start: now - 200, isApp: false, cwd: "/w/other", open: [a]) }
    private var app: AntigravityProcess { .init(pid: 5353, start: now - 300, isApp: true, open: [a]) }

    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "pistatusbar-antigravity-\(UUID().uuidString)"
        for home in AntigravitySessions.homes {
            try FileManager.default.createDirectory(atPath: "\(root)/\(home)/conversations", withIntermediateDirectories: true)
            sql("""
            CREATE TABLE conversation_summaries (conversation_id text PRIMARY KEY, title text, workspace_uris text, parent_conversation_id text,
              status text, not_fully_idle numeric, last_user_input_time datetime, last_modified_time datetime)
            """, home + "/conversation_summaries.db")
        }
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    // Written and closed, as Antigravity does: the file is in WAL mode, without its side files.
    private var writes = 0.0
    private func sql(_ text: String, _ file: String, line: UInt = #line) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open("\(root)/\(file)", &db), SQLITE_OK, line: line)
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode = WAL;" + text, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)), line: line)
        sqlite3_close(db)
        writes += 1 // each at a time of its own
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now + writes)], ofItemAtPath: "\(root)/\(file)")
    }
    private func stamp(_ ago: Double) -> String { // as Go writes it
        let f = DateFormatter()
        (f.locale, f.timeZone, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "UTC"), "yyyy-MM-dd HH:mm:ss.SSS'000+00:00'")
        return f.string(from: Date(timeIntervalSince1970: now - ago))
    }
    // Its last prompt came so many seconds ago, and its last change.
    private func session(_ id: String? = nil, _ status: String = "RUNNING", busy: Bool = true, asked: Double = 100, changed: Double = 5,
                         parent: String = "", in home: String = "antigravity-cli") {
        sql("""
        INSERT OR REPLACE INTO conversation_summaries VALUES ('\(id ?? a)', 'Fix the cart', '["file:///w/my%20shop"]', '\(parent)',
          'CASCADE_RUN_STATUS_\(status)', \(busy ? 1 : 0), '\(stamp(asked))', '\(stamp(changed))')
        """, home + "/conversation_summaries.db")
    }
    // One status for each step: 3 is done, 2 runs, 9 waits for you, 6 was stopped.
    private func steps(_ all: [Int], of id: String? = nil, in home: String = "antigravity-cli") {
        let rows = all.enumerated().map { "INSERT INTO steps VALUES (\($0.offset), 132, \($0.element));" }.joined()
        sql("CREATE TABLE IF NOT EXISTS steps (idx integer PRIMARY KEY, step_type integer, status integer); DELETE FROM steps;" + rows, "\(home)/conversations/\(id ?? a).db")
    }
    private func log(_ lines: [String], of id: String? = nil, in home: String = "antigravity-cli", as name: String = "transcript") throws {
        let folder = "\(root)/\(home)/brain/\(id ?? a)/.system_generated/logs"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(toFile: "\(folder)/\(name).jsonl", atomically: true, encoding: .utf8)
    }
    private func reply(_ step: Int, _ tools: [String] = [], args: String = "{}") -> String {
        let calls = tools.map { "{\"name\":\"\($0)\",\"args\":\(args)}" }.joined(separator: ",")
        return """
        {"step_index":\(step),"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-30T00:12:00Z","model":"gemini-helium-high",\
        "input_tokens":100,"cache_read_tokens":30,"output_tokens":7,"content":"SECRET"\(calls.isEmpty ? "" : ",\"tool_calls\":[\(calls)]")}
        """
    }
    private func antigravity(_ programs: [AntigravityProcess]) -> AntigravitySessions {
        let s = AntigravitySessions()
        s.root = root
        s.processes = { _ in programs }
        return s
    }

    // MARK: sessions

    func testATurnFromItsStartToItsEnd() throws {
        let s = antigravity([cli])
        func look() -> String { s.sessions(now: now).map { "\($0.id)|\($0.source.title)|\($0.state)|\($0.label)" }.joined() }
        XCTAssertEqual(look(), "antigravity-4242|Antigravity CLI|idle|", "open, and nothing asked yet")
        session()
        steps([3, 8])
        XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|thinking|")
        XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|thinking|", "a second look changes nothing")
        for (n, (name, label)) in [("run_command", "Running command"), ("read_file", "Reading"), ("grep_search", "Searching"), ("search_web", "Searching the web"),
                                   ("edit_file", "Editing"), ("write_file", "Writing"), ("invoke_subagent", "Running an agent"),
                                   ("browser_subagent", "Using the browser"), ("generate_image", "Using a tool")].enumerated() {
            try log([reply(1, [name])])
            steps([3, 3, 2] + Array(repeating: 3, count: n % 2)) // written again
            XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|tool|" + label)
        }
        // Two at once: the one that still runs.
        try log([reply(1, ["read_file", "run_command"])])
        steps([3, 3, 3, 2])
        XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|tool|Running command")
        steps([3, 3, 3, 9])
        XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|permission|Awaiting input")
        session(nil, "IDLE", busy: true)
        steps([3, 3, 3, 2, 3])
        XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|tool|Running in background")
        session(nil, "IDLE", busy: true, asked: 5000, changed: 3700)
        XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|idle|", "after an hour it is a server left on")
        session(nil, "IDLE", busy: false)
        XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|done|")
        let done = try XCTUnwrap(s.sessions(now: now).first)
        XCTAssertEqual([done.sessionName, done.project, done.cwd], ["Fix the cart", "my shop", "/w/my shop"])
        XCTAssertEqual(done.startedAt, now - 100, accuracy: 0.01)
        XCTAssertEqual(done.ts, now - 5, accuracy: 0.01)
        XCTAssertEqual(done.pid, 4242)
        steps([3, 3, 6])
        XCTAssertEqual(look(), "antigravity-\(a)|Antigravity CLI|idle|", "stopping it is not finishing")
    }

    func testOneOpenedLaterIsFound() {
        let s = antigravity([])
        for tick in 0..<25 { XCTAssertEqual(s.sessions(now: now + Double(tick) * 0.4).count, 0) }
        s.processes = { [now] _ in [AntigravityProcess(pid: 4242, start: now, isApp: false, cwd: "/w/shop", open: [])] }
        XCTAssertEqual((25..<32).map { s.sessions(now: now + Double($0) * 0.4).count }.last, 1)
    }

    func testAnAgentItStartedIsNoSessionButCanAsk() {
        session()
        steps([3, 3, 2])
        session(b, parent: a)
        steps([3, 9], of: b)
        var both = cli
        both.open = [a, b]
        XCTAssertEqual(antigravity([both]).sessions(now: now).map { "\($0.id) \($0.state)" }, ["antigravity-\(a) permission"])
    }

    func testWhoeverAsksShowsOnTheSessionThatStartedIt() {
        let c = "cccccccc-0000-4000-8000-000000000003"
        func look(_ open: [String]) -> [String] {
            var p = cli
            p.open = open
            return antigravity([p]).sessions(now: now).map { "\($0.id.dropFirst(12).prefix(4)) \($0.state)" }
        }
        session(nil, "IDLE", busy: true)
        steps([3, 2, 3])
        session(b, parent: a)
        steps([3, 2], of: b)
        XCTAssertEqual(look([a, b]), ["aaaa tool"], "left in the background")
        session(c, parent: b)
        steps([9], of: c)
        XCTAssertEqual(look([a, b, c]), ["aaaa permission"], "an agent's agent")
        XCTAssertEqual(look([b]), ["bbbb thinking"], "opened by itself")
        session(parent: b)
        XCTAssertEqual(look([a, b]), ["4242 idle"], "a circle ends")
    }

    func testAServerLeftOnIsNotWhatItDoesNow() throws {
        session()
        try log([reply(0, ["run_command"]), reply(2, ["read_file"])])
        steps([3, 2, 3, 8])
        XCTAssertEqual(antigravity([cli]).sessions(now: now).map(\.state), ["thinking"])
        steps([3, 2, 3, 2])
        XCTAssertEqual(antigravity([cli]).sessions(now: now).map(\.label), ["Reading"])
        try log([reply(0), reply(2, ["write_file"], args: "{\"Content\":\"\(String(repeating: "x", count: 600_000))\"}")])
        XCTAssertEqual(antigravity([cli]).sessions(now: now).map(\.label), ["Writing"], "a long line")
    }

    func testDamagedAndDeletedFiles() throws {
        let s = antigravity([cli]), file = "antigravity-cli/conversations/\(a).db"
        func look() -> [String] { s.sessions(now: now).map { "\($0.id.dropFirst(12).prefix(4)) \($0.state)" } }
        session()
        XCTAssertEqual(look(), ["aaaa thinking"], "its steps are not there yet")
        steps([3])
        for bad in ["1e300", "-9e999", "'x'", "NULL", "x'00ff'"] {
            sql("UPDATE steps SET status = \(bad)", file)
            XCTAssertEqual(look(), ["aaaa thinking"], bad)
        }
        sql("INSERT INTO steps VALUES (9223372036854775807, 1, 2)", file)
        try log([reply(-9_223_372_036_854_775_807 - 1, ["run_command"])])
        XCTAssertEqual(look(), ["aaaa thinking"])
        steps([3, 9] + Array(repeating: 3, count: 60))
        XCTAssertEqual(look(), ["aaaa permission"])
        try Data(repeating: 65, count: 5000).write(to: URL(fileURLWithPath: "\(root)/\(file)"))
        XCTAssertEqual(look(), ["aaaa permission"], "as it was")
        session(nil, "IDLE", busy: false, changed: -500)
        XCTAssertEqual(look(), ["aaaa done"], "the list still says that it is over")
        XCTAssertEqual(s.sessions(now: now).map(\.ts), [now], "not in the future")
        session()
        sql("DELETE FROM conversation_summaries", "antigravity-cli/conversation_summaries.db")
        XCTAssertEqual(look(), ["4242 idle"], "deleted, so not at work for ever")
        session()
        XCTAssertEqual(look(), ["aaaa permission"])
        try FileManager.default.removeItem(atPath: root + "/antigravity-cli")
        XCTAssertEqual(look(), ["4242 idle"])
    }

    func testTheAppShowsWhatWasUsedSinceItOpened() {
        for home in AntigravitySessions.homes { steps([3, 3], in: home) }
        session(nil, "IDLE", busy: false, in: "antigravity")
        let open = antigravity([app]).sessions(now: now)
        XCTAssertEqual(open.map { "\($0.id) \($0.source.title) \($0.state)" }, ["antigravity-\(a) Antigravity App done"])
        XCTAssertNil(open.first?.appLink, "it has no link to one session")
        session(nil, "IDLE", busy: false, asked: 400, in: "antigravity")
        XCTAssertEqual(antigravity([app]).sessions(now: now).count, 0, "only looked at again")
        session(nil, "RUNNING", asked: 400, in: "antigravity")
        XCTAssertEqual(antigravity([app]).sessions(now: now).map(\.state), ["thinking"])
        XCTAssertEqual(antigravity([]).sessions(now: now).count, 0, "closed")
        XCTAssertFalse(antigravity([]).isOpen)
    }

    // While Antigravity has the file open, the newest is still next to it.
    func testWhatIsNotYetInTheFileItselfCounts() {
        session()
        steps([3, 8])
        let s = antigravity([cli])
        XCTAssertEqual(s.sessions(now: now).map(\.state), ["thinking"])
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root + "/antigravity-cli/conversations/\(a).db", &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "UPDATE steps SET status = 9 WHERE idx = 1", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(s.sessions(now: now).map(\.state), ["permission"])
    }

    func testAnotherVersionsFilesShowOnlyThatItIsOpen() {
        session()
        sql("DROP TABLE conversation_summaries", "antigravity-cli/conversation_summaries.db")
        XCTAssertEqual(antigravity([cli]).sessions(now: now).map(\.id), ["antigravity-4242"])
        let s = antigravity([cli])
        s.root = "/nonexistent"
        XCTAssertEqual(s.sessions(now: now).map(\.id), ["antigravity-4242"])
        XCTAssertEqual(s.sessions(now: cli.start + 1).count, 0, "it may bring a prompt with it")
        XCTAssertFalse(AntigravityProcess.running(root: root).contains { $0.pid == getpid() })
        for bad in ["", "[]", "[3]", "[\"https://x/y\"]", "{"] { XCTAssertEqual(AntigravityTurn.folder(bad), "") }
    }

    // MARK: limit

    func testTheWeeklyLimit() {
        func usage(_ id: String, _ left: String) -> Data {
            Data("""
            {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[
              {"id":"\(id)","window":"weekly","remaining_fraction":\(left),"reset_time":"2027-01-07T00:18:20Z"}]}]}}}
            """.utf8)
        }
        XCTAssertEqual(PlanLimits.parse(antigravity: usage("gemini-weekly", "0.75")), [PlanLimit(kind: .antigravityWeekly, percent: 25, resetsAt: 1_799_281_100)])
        XCTAssertEqual(PlanLimits.parse(antigravity: usage("gemini-weekly", "-1"))?.map(\.percent), [100])
        XCTAssertNil(PlanLimits.parse(antigravity: usage("gemini-weekly", "\"x\"")))
        XCTAssertNil(PlanLimits.parse(antigravity: usage("other", "0.5")))
        for none in ["", "Error", "{}", #"{"command":{"data":{"groups":[]}}}"#] { XCTAssertNil(PlanLimits.parse(antigravity: Data(none.utf8))) }
        XCTAssertEqual(PlanLimits.news([.antigravityWeekly]).title, "Your Antigravity weekly limit just reset")
    }

    // MARK: the Dashboard

    func testTheDashboardCountsAntigravity() throws {
        session(nil, "IDLE", busy: false)
        session(b, "IDLE", busy: false, parent: a)
        let write = #"{"Path":"/w/my shop/a.swift","Content":"one\ntwo\nSECRET","Overwrite":true}"#
        try log([#"{"step_index":0,"type":"USER_INPUT","created_at":"2026-12-30T00:11:00Z","content":"SECRET PLANNER_RESPONSE"}"#,
                 reply(1, ["write_file"], args: write), reply(3, ["run_command", "ask_question"]), reply(5)], as: "transcript_full")
        try log([reply(1)], as: "transcript") // the same again, shorter
        try log([reply(1)], of: b, as: "transcript_full")
        let store = DashboardStore(cachePath: root + "/cache.json", sessionRoot: root + "/pi", antigravityRoot: root)
        store.setAgents([.antigravity])
        store.runPassNow()
        store.runPassNow() // nothing is counted twice
        let shot = store.lastPassSnapshot
        XCTAssertEqual([shot.tokens.total, shot.parts[.antigravity], shot.sessions], [548, 548, 1], "four replies of 137")
        XCTAssertEqual(shot.cost.total, 0)
        XCTAssertEqual(shot.models.map { "\($0.label) \($0.tokens)" }, ["gemini-helium-high 548"])
        XCTAssertEqual(shot.projects.map(\.key), ["/w/my shop"])
        XCTAssertEqual(shot.tools.map { "\($0.label) \($0.count)" }.sorted(), ["Bash 1", "Write 1", "ask_question 1"])
        XCTAssertEqual(shot.languages.map { "\($0.name) \($0.lines)" }, ["Swift 3"])
        store.saveNow()
        XCTAssertFalse(try String(contentsOfFile: root + "/cache.json", encoding: .utf8).contains("SECRET"))

        // Listed later than its log was written, and the same id in the app.
        try log([reply(1, ["", "a__"])], of: b, in: "antigravity", as: "transcript_full")
        store.runPassNow()
        session(b, "IDLE", busy: false, in: "antigravity")
        sql("UPDATE conversation_summaries SET workspace_uris = '[\"file:///w/app\"]'", "antigravity/conversation_summaries.db")
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.projects.map(\.key).sorted(), ["/w/app", "/w/my shop"])
        XCTAssertFalse(store.lastPassSnapshot.tools.contains { $0.label.isEmpty })
        // Every log has the same name, so the others do not stand in for a deleted one.
        try FileManager.default.removeItem(atPath: "\(root)/antigravity-cli/brain/\(a)")
        store.runPassNow()
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 685, "its tokens were used")
    }
}
