import XCTest
@testable import PiStatusBarKit

// Pi's and Claude's transcripts in one Dashboard: what is counted, how it is
// split, and what stays when a file goes.
final class DashboardAgentsTests: XCTestCase {
    private var base = "", pi = "", claude = ""
    private let today = DayKey.key(Date())

    override func setUp() {
        base = NSTemporaryDirectory() + "pistatusbar-agents-\(UUID().uuidString)"
        (pi, claude) = (base + "/pi", base + "/claude")
        for dir in [pi, claude + "/shop"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: base) }

    // One line of a reply: 1 + 2 + 30 + 400 tokens, on every line of it.
    private func line(_ id: String, _ block: [String: Any]? = nil, entrypoint: String = "cli", side: Bool = false,
                      model: String = "claude-opus-5-6", tokens: Int = 400, at date: Date = Date()) -> String {
        let message: [String: Any] = ["id": id, "model": model, "content": block.map { [$0] } ?? [],
                                      "usage": ["input_tokens": tokens > 0 ? 1 : 0, "output_tokens": tokens > 0 ? 2 : 0,
                                                "cache_read_input_tokens": tokens, "cache_creation_input_tokens": tokens > 0 ? 30 : 0]]
        let json: [String: Any] = ["type": "assistant", "entrypoint": entrypoint, "cwd": "/w/shop", "isSidechain": side,
                                   "timestamp": ISO8601DateFormatter().string(from: date), "message": message]
        return String(data: try! JSONSerialization.data(withJSONObject: json), encoding: .utf8)! + "\n"
    }
    private func tool(_ name: String, _ input: [String: Any] = [:]) -> [String: Any] {
        ["type": "tool_use", "name": name, "input": input]
    }
    private func write(_ text: String, _ name: String = "a.jsonl") {
        try! text.write(toFile: claude + "/shop/" + name, atomically: true, encoding: .utf8)
    }
    private func append(_ text: String) {
        let h = FileHandle(forWritingAtPath: claude + "/shop/a.jsonl")!
        h.seekToEndOfFile()
        h.write(Data(text.utf8))
        try? h.close()
    }
    private func writePi(at date: Date = Date()) {
        let stamp = ISO8601DateFormatter().string(from: date)
        try! ("{\"type\":\"session\",\"cwd\":\"/w/shop\"}\n{\"type\":\"message\",\"timestamp\":\"\(stamp)\",\"message\":{\"role\":\"assistant\",\"model\":\"claude-opus-5-6\",\"usage\":{\"totalTokens\":67,\"cost\":{\"total\":0.5}},\"content\":[{\"type\":\"toolCall\",\"name\":\"bash\",\"arguments\":{}}]}}\n")
            .write(toFile: pi + "/p.jsonl", atomically: true, encoding: .utf8)
    }
    private func store(_ agents: Set<Agent> = [.pi, .claude]) -> DashboardStore {
        let s = DashboardStore(cachePath: base + "/cache.json", sessionRoot: pi, claudeRoot: claude)
        s.setAgents(agents)
        return s
    }

    private func time(_ hour: Int, daysAgo: Int = 0) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!
        return Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: day)!
    }
    // "13:00 433 433": the hours with tokens, all of them and Claude's.
    private func hours(_ s: DashboardStore) -> [String]? {
        s.lastPassSnapshot.hours?.filter { $0.tokens > 0 }.map { "\($0.day) \($0.tokens) \($0.parts[.claude] ?? 0)" }
    }

    func testTodayIsShownByTheHour() {
        write(line("m0", at: time(13, daysAgo: 1)) + line("m1", at: time(9)) + line("m2", at: time(13)))
        writePi(at: time(13))
        let s = store()
        s.setRange(.day)
        for _ in 1...2 { // a second pass adds nothing
            s.runPassNow()
            XCTAssertEqual(hours(s), ["09:00 433 433", "13:00 500 433"])
        }
        XCTAssertEqual(s.lastPassSnapshot.hours?.count, 24)
        XCTAssertEqual(s.lastPassSnapshot.hours?.first?.day, "00:00")
        XCTAssertEqual(s.lastPassSnapshot.hours?.last?.day, "23:00")
        append(line("m3", at: time(13)))
        s.runPassNow()
        XCTAssertEqual(hours(s), ["09:00 433 433", "13:00 933 866"])
        s.setShown(.pi)
        s.runPassNow()
        XCTAssertEqual(hours(s), ["13:00 67 0"])
        s.setRange(.week)
        s.runPassNow()
        XCTAssertNil(hours(s), "several days are shown by the day")
    }

    // Older versions kept no hours. Today's files are read again, once, and
    // nothing else is: a file that is gone keeps its numbers.
    func testACacheWithoutHoursGetsTodays() throws {
        write(line("m1", at: time(9)))
        write(line("m2", at: time(9, daysAgo: 2)), "old.jsonl")
        write(line("m3", at: time(9)), "gone.jsonl")
        let old = store()
        old.runPassNow()
        try FileManager.default.removeItem(atPath: claude + "/shop/gone.jsonl")
        old.runPassNow()
        old.saveNow()
        let saved = try String(contentsOfFile: base + "/cache.json", encoding: .utf8)
        let bare = saved.replacingOccurrences(of: #","byHour":\{[^}]*\}|"byHour":\{[^}]*\},?"#, with: "", options: .regularExpression)
        XCTAssertNotEqual(saved, bare)
        XCTAssertFalse(bare.contains("byHour"))
        try bare.write(toFile: base + "/cache.json", atomically: true, encoding: .utf8)

        let size = Int64(line("m1", at: time(9)).utf8.count)
        for bytes in [size, 0] { // the second launch has them
            let s = store()
            s.setRange(.day)
            s.runPassNow()
            XCTAssertEqual(s.bytesReadLastPass, bytes)
            XCTAssertEqual(s.lastPassSnapshot.tokens.total, 866)
            XCTAssertEqual(hours(s), ["09:00 433 433"], "the file that is gone has no hours")
            s.setRange(.all)
            s.runPassNow()
            XCTAssertEqual(s.lastPassSnapshot.tokens.total, 1299)
            s.saveNow()
        }
    }

    func testAReplyOnSeveralLinesCountsOnceAlsoAcrossPasses() {
        write(line("m1") + line("m1", tool("Bash")))
        let s = store()
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 433)
        append(line("m1", tool("mcp__plan__ask")) + line("m2", tool("Bash")))
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 866, "the rest of m1 adds no tokens")
        XCTAssertEqual(s.lastPassSnapshot.tools.map(\.label), ["Bash", "ask"], "most used first, not by name")
        XCTAssertEqual(s.lastPassSnapshot.tools.map(\.count), [2, 1])
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 866)
    }

    func testOnlyClaudesOwnWorkIsCounted() {
        write(line("m1", entrypoint: "sdk-cli"), "script.jsonl")
        write(line("n", model: "<synthetic>", tokens: 0) + line("m1", tool("Write", ["file_path": "/w/a.swift", "content": "1\n2\n3"]))
              + line("m2", tool("Edit", ["file_path": "/w/b.md", "new_string": "x\ny"])))
        write(line("m3", side: true), "agent.jsonl")
        let s = store()
        s.runPassNow()
        let shot = s.lastPassSnapshot
        XCTAssertEqual(shot.tokens.total, 1299)
        XCTAssertEqual(shot.sessions, 1, "neither the script nor the sub-agent")
        XCTAssertEqual(shot.models.map(\.label), ["claude-opus-5-6"])
        XCTAssertEqual(shot.projects.map(\.label), ["shop"])
        XCTAssertEqual(shot.languages, [LanguageEntry(name: "Swift", lines: 3, parts: [.claude: 3]), LanguageEntry(name: "Markdown", lines: 2, parts: [.claude: 2])])
    }

    func testNothingThatWasSaidIsKept() throws {
        write(line("m1", ["type": "text", "text": "a private sentence"]) + line("m1", tool("Bash", ["command": "secret-command"])))
        let s = store()
        s.runPassNow()
        s.saveNow()
        let saved = try String(contentsOfFile: base + "/cache.json", encoding: .utf8)
        XCTAssertTrue(saved.contains("claude-opus-5-6"))
        XCTAssertFalse(saved.contains("private sentence"))
        XCTAssertFalse(saved.contains("secret-command"))
    }

    func testTogetherAndApart() {
        write(line("m1", tool("Bash")))
        writePi()
        let s = store()
        s.runPassNow()
        var shot = s.lastPassSnapshot
        XCTAssertTrue(shot.showsAll)
        XCTAssertEqual([shot.tokens.total, shot.parts[.claude], shot.sessions, shot.activeDays], [500, 433, 2, 1])
        XCTAssertEqual(shot.metric, .tokens, "Claude has no cost to rank by")
        XCTAssertEqual(shot.models, [RankedEntry(key: "claude-opus-5-6", label: "claude-opus-5-6", tokens: 500, cost: 0.5, count: 2, parts: [.claude: 433, .pi: 67])])
        XCTAssertEqual(shot.tools, [RankedEntry(key: "bash", label: "Bash", tokens: 0, cost: 0, count: 2, parts: [.claude: 1, .pi: 1])])
        XCTAssertEqual(shot.projects.map(\.parts), [[.claude: 433, .pi: 67]])
        XCTAssertEqual(shot.days.last, DayUsage(day: today, tokens: 500, cost: 0.5, parts: [.claude: 433, .pi: 67]))

        s.setShown(.pi)
        s.runPassNow()
        shot = s.lastPassSnapshot
        XCTAssertEqual([shot.tokens.total, shot.parts[.claude], shot.sessions], [67, nil, 1])
        XCTAssertEqual(shot.metric, .cost)
        XCTAssertEqual(shot.today.total, 500, "Now counts both, whatever the Dashboard shows")
        XCTAssertEqual(shot.todayBy, [.claude: DayUsage(day: today, tokens: 433, cost: 0), .pi: DayUsage(day: today, tokens: 67, cost: 0.5)])
        XCTAssertEqual([Agent.claude, .pi, .codex].map { PlanLimits.use(shot.todayBy[$0], today: today) }, ["433 tokens", "67 tokens · $0.50", "Nothing yet"])
        XCTAssertEqual(PlanLimits.use(shot.todayBy[.pi], today: "2999-01-01"), "Nothing yet", "after midnight")
        s.setShown(.claude)
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 433)
        XCTAssertEqual(s.lastPassSnapshot.cost.total, 0)

        s.setAgents([.pi])
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 67, "Claude is off, so its pick no longer holds")
        XCTAssertNil(s.lastPassSnapshot.shown)
    }

    func testAnAgentThatIsOffIsNotRead() {
        write(line("m1"))
        let s = store([.pi])
        s.runPassNow()
        XCTAssertEqual(s.bytesReadLastPass, 0)
        XCTAssertEqual(s.allCursors, [:])
    }

    // Claude clears old transcripts away by itself.
    func testClaudesNumbersOutliveItsFilesAndPisDoNot() throws {
        write(line("m1"))
        writePi()
        let s = store()
        s.runPassNow()
        try FileManager.default.removeItem(atPath: claude + "/shop/a.jsonl")
        try FileManager.default.removeItem(atPath: pi + "/p.jsonl")
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 433)
        s.runPassNow()
        s.saveNow()
        let again = store()
        again.runPassNow()
        XCTAssertEqual(again.lastPassSnapshot.tokens.total, 433, "also after a restart")

        // Another time zone reads every file again; this one is gone.
        var cache = try XCTUnwrap(DashboardStore.loadCache(at: base + "/cache.json"))
        cache.timeZoneIdentifier = "Elsewhere/Else"
        try JSONEncoder().encode(cache).write(to: URL(fileURLWithPath: base + "/cache.json"))
        let moved = store()
        moved.runPassNow()
        XCTAssertEqual(moved.lastPassSnapshot.tokens.total, 433)
    }

    func testAnEmptyLanguageListSaysWhy() {
        func texts(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts) }
        let nothing = "Nothing in this range yet"
        let why = "No lines counted. Only the tools for editing files count here, not files changed with terminal commands."
        let view = StatsView(store: store())
        func shown(_ list: Int, _ s: DashboardSnapshot) -> [String] {
            view.listControl.selectedSegment = list
            view.apply(s)
            return texts(view).filter { [nothing, why].contains($0) }
        }
        var worked = DashboardSnapshot()
        worked.tokens.total = 5
        XCTAssertEqual(shown(2, worked), [why])
        XCTAssertEqual(shown(2, DashboardSnapshot()), [nothing], "no work at all")
        XCTAssertEqual(shown(3, worked), [nothing])
        worked.languages = [LanguageEntry(name: "Swift", lines: 3, parts: [.claude: 3])]
        XCTAssertEqual(shown(2, worked), [])
    }

    func testAMovedTranscriptIsCountedOnce() throws {
        write(line("m1"))
        write(line("m2"), "gone.jsonl")
        let s = store(), fm = FileManager.default
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 866)
        try fm.removeItem(atPath: claude + "/shop/gone.jsonl")
        try fm.moveItem(atPath: claude + "/shop", toPath: claude + "/store")
        for _ in 1...2 {
            s.runPassNow()
            XCTAssertEqual(s.lastPassSnapshot.tokens.total, 866, "one moved, one cleared away")
            XCTAssertEqual(s.lastPassSnapshot.sessions, 2)
        }
        // Away for a while, then back under another name.
        try fm.moveItem(atPath: claude + "/store", toPath: base + "/aside")
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 866)
        try fm.moveItem(atPath: base + "/aside", toPath: claude + "/again")
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 866)
    }

    func testASubAgentsLineDoesNotHideTheWholeSession() {
        write(line("m1") + line("m2", side: true))
        write(line("m3", side: true), "b.jsonl")
        let s = store()
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.sessions, 1)
        append(line("m4", side: true))
        s.runPassNow()
        XCTAssertEqual(s.lastPassSnapshot.sessions, 1)
        XCTAssertEqual(s.lastPassSnapshot.tokens.total, 1732)
    }

    func testQuittingDoesNotWaitForTheWholeFirstRead() throws {
        for i in 0..<400 { write(line("m\(i)"), "\(i).jsonl") }
        let s = store()
        s.refresh()
        s.stop()
        let read = s.allCursors.count
        XCTAssertLessThan(read, 400)
        XCTAssertEqual(try XCTUnwrap(DashboardStore.loadCache(at: base + "/cache.json")).partial, true)
        let again = store()
        again.runPassNow()
        XCTAssertEqual(again.lastPassSnapshot.tokens.total, 173_200, "the rest in one pass, not 8 files at a time")
        again.saveNow()
        XCTAssertEqual(DashboardStore.loadCache(at: base + "/cache.json")?.partial, false)
    }

    func testAPickDuringAPassComesBackPicked() {
        write(line("m1"))
        writePi()
        let s = store(), picked = expectation(description: "picked"), ranged = expectation(description: "ranged")
        s.refresh()
        s.setShown(.claude) { XCTAssertEqual($0.shown, .claude); XCTAssertEqual($0.tokens.total, 433); picked.fulfill() }
        s.setRange(.day) { XCTAssertEqual($0.range, .day); XCTAssertEqual($0.shown, .claude); ranged.fulfill() }
        wait(for: [picked, ranged], timeout: 5)
        let same = expectation(description: "the same pick still answers")
        s.setShown(.claude) { XCTAssertEqual($0.shown, .claude); same.fulfill() }
        wait(for: [same], timeout: 5)
    }

    func testThePartsOfABar() {
        func parts(_ claude: Int, _ length: CGFloat = 100) -> [[CGFloat]] {
            Format.parts(of: length, [.claude: claude, .pi: 10000 - claude]).dropLast(2).map { [$0.x, $0.width] }
        }
        XCTAssertEqual(parts(5000), [[0, 49], [51, 49]])
        XCTAssertEqual(parts(0), [[0, 0], [0, 100]])
        XCTAssertEqual(parts(10000), [[0, 100], [0, 0]])
        XCTAssertEqual(parts(9999), [[0, 96], [98, 2]], "a small part stays visible")
        XCTAssertEqual(parts(5000, 4), [[0, 4], [0, 0]], "too short to split")
        let four = Format.parts(of: 106, [.claude: 50, .pi: 30, .codex: 10, .openCode: 10])
        XCTAssertEqual(four.map(\.x), [0, 52, 84, 96])
        XCTAssertEqual(four.map(\.width), [50, 30, 10, 10])
        XCTAssertEqual(Format.parts(of: 100, [:]).map(\.width), [0, 100, 0, 0], "a cost without tokens is Pi's")
        XCTAssertEqual(Format.split([.claude: 3858, .pi: 577, .codex: 0], Format.tokens), "Claude 3.9K\nPi 577")
        XCTAssertEqual(Format.split([:], Format.tokens), "0")
        XCTAssertEqual(Format.tokens(1_181_434_081), "1.2B")
    }
}
