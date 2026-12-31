import XCTest
@testable import PiStatusBarKit

// The dashboard invariants that used to ship as the app's --selfcheck. The
// fixture sessions are tiny, so a plain scan covers the parser, the cache and
// the range filter without a second binary in the app every user runs.
final class DashboardSelfCheckTests: XCTestCase {
    private var cachePath = ""

    // The fixture folder is excluded from the target, so it is found relative
    // to this source file, not to whatever working directory the runner uses.
    private let fixtureRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("../fixtures/sessions")
        .standardized.path

    override func setUpWithError() throws {
        cachePath = NSTemporaryDirectory() + "pistatusbar-selfcheck-\(UUID().uuidString)/cache.json"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: (cachePath as NSString).deletingLastPathComponent)
    }

    private func coldStore() -> DashboardStore {
        let store = DashboardStore(cachePath: cachePath, sessionRoot: fixtureRoot)
        store.runPassNow()
        return store
    }

    private func toolCalls(_ snapshot: DashboardSnapshot) -> Int {
        snapshot.tools.reduce(0) { $0 + $1.count }
    }

    // Two top-level fixtures (165 and 260 tokens) plus one subagent run under
    // fixture-1 (40 tokens).
    func testColdScanProducesTotals() {
        let cold = coldStore().lastPassSnapshot
        XCTAssertEqual(cold.tokens.total, 465)
        XCTAssertEqual(cold.tokens.records, 3)
        XCTAssertEqual(cold.cost.total, 0.009, accuracy: 1e-9)
        XCTAssertEqual(cold.tools.map(\.key), ["edit", "write"])
    }

    // A subagent run's header names its parentSession. Its usage counts, but
    // it is not a session, in the total or on its project row.
    func testSubagentRunAddsUsageButNoSession() {
        let cold = coldStore().lastPassSnapshot
        XCTAssertEqual(cold.sessions, 2, "the child run is not a third session")
        XCTAssertEqual(cold.models.map(\.key), ["test-model"])
        XCTAssertEqual(cold.models.first?.tokens, 465)
        XCTAssertEqual(cold.models.first?.count, 3, "one usage record per assistant message")
        let fixture = cold.projects.first { $0.key == "/tmp/fixture" }
        XCTAssertEqual(fixture?.tokens, 205, "parent 165 + child 40")
        XCTAssertEqual(fixture?.cost ?? 0, 0.004, accuracy: 1e-9)
        XCTAssertEqual(fixture?.count, 1, "the project row counts the parent only")
        XCTAssertEqual(cold.days.first { $0.day == "2026-01-02" }?.tokens, 205)
    }

    func testSecondPassReadsNoBytes() {
        let store = coldStore()
        let coldCursors = store.allCursors
        store.runPassNow()
        XCTAssertEqual(store.bytesReadLastPass, 0, "an unchanged transcript must not be read again")
        XCTAssertEqual(store.allCursors, coldCursors, "cursors survive an unchanged pass")
    }

    func testColdAndIncrementalTotalsMatch() {
        let store = coldStore()
        let cold = store.lastPassSnapshot
        store.runPassNow()
        let warm = store.lastPassSnapshot
        XCTAssertEqual(cold.tokens, warm.tokens)
        XCTAssertEqual(cold.cost, warm.cost)
        XCTAssertEqual(cold.tokens.total, 465)
        XCTAssertEqual(toolCalls(cold), toolCalls(warm))
    }

    func testResummingContributionsEqualsSnapshot() {
        let store = coldStore()
        store.runPassNow()
        let warm = store.lastPassSnapshot
        let resummed = buildSnapshot(store.allContributions, range: .all)
        XCTAssertEqual(resummed.tokens, warm.tokens)
        XCTAssertEqual(resummed.cost, warm.cost)
        XCTAssertEqual(resummed.sessions, warm.sessions)
        XCTAssertEqual(toolCalls(resummed), toolCalls(warm))
    }

    // The scanner's byte gate skips non-assistant lines for speed. A naive
    // parse of the same files is the guard that the gate still counts every
    // assistant tool call once and never counts tool results.
    func testToolCallsEqualNaiveAssistantOnlyCount() {
        let store = coldStore()
        store.runPassNow()
        let warm = store.lastPassSnapshot
        var naiveAssistant = 0
        for path in Scanner(rootDir: fixtureRoot).enumerateSessionFiles() ?? [] {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                guard let data = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      json["type"] as? String == "message",
                      let message = json["message"] as? [String: Any],
                      message["role"] as? String == "assistant" else { continue }
                naiveAssistant += (message["content"] as? [[String: Any]] ?? [])
                    .filter { $0["type"] as? String == "toolCall" }.count
            }
        }
        XCTAssertEqual(toolCalls(warm), naiveAssistant,
                       "scanned tool calls must equal the naive assistant-only count")
    }

    // A bounded range is rebuilt from the same day buckets, so a wider range
    // must always contain the narrower one.
    func testRangeFilteringIsMonotonic() {
        let store = coldStore()
        store.runPassNow()
        let warm = store.lastPassSnapshot
        let day = buildSnapshot(store.allContributions, range: .day)
        let week = buildSnapshot(store.allContributions, range: .week)
        let month = buildSnapshot(store.allContributions, range: .month)
        let every = buildSnapshot(store.allContributions, range: .all)

        XCTAssertLessThanOrEqual(day.tokens.total, week.tokens.total)
        XCTAssertLessThanOrEqual(week.tokens.total, month.tokens.total)
        XCTAssertLessThanOrEqual(month.tokens.total, every.tokens.total)
        XCTAssertLessThanOrEqual(day.cost.total, week.cost.total)
        XCTAssertLessThanOrEqual(week.cost.total, every.cost.total)
        XCTAssertLessThanOrEqual(day.sessions, week.sessions)
        XCTAssertLessThanOrEqual(week.sessions, every.sessions)
        XCTAssertEqual(every.tokens.total, warm.tokens.total, "all range equals the cold totals")
        XCTAssertEqual(every.cost, warm.cost)
    }

    // One bad future timestamp must not stretch the day series: one 2400
    // stamp used to make 136,299 rows. The series still ends today and fills
    // the gap from the first day to today.
    func testFutureDayDoesNotStretchTheSeries() {
        let now = Date()
        let today = DayKey.key(now)
        let yesterday = DayKey.key(Calendar.current.date(byAdding: .day, value: -1, to: now)!)
        var contribution = FileContribution()
        contribution.byDay[yesterday] = DayBucket()
        contribution.byDay[today] = DayBucket()
        contribution.byDay["9999-12-31"] = DayBucket()

        let all = buildSnapshot([contribution], range: .all, now: now)
        XCTAssertEqual(all.days.map(\.day), [yesterday, today], "the future day is not drawn")
        XCTAssertEqual(all.days.count, 2, "one row per day from the first key to today")

        let day = buildSnapshot([contribution], range: .day, now: now)
        XCTAssertEqual(day.days.map(\.day), [today], "a bounded range also ends today")
        contribution.byDay["9999-12-31"]?.tokens = TokenTotals(total: 7, records: 1)
        contribution.byDay["20161-01-01"] = DayBucket() // text puts it before 2026
        XCTAssertEqual(buildSnapshot([contribution], range: .all, now: now).days.map(\.day), [yesterday, today])
        XCTAssertEqual(buildSnapshot([contribution], range: .day, now: now).tokens.total, 0, "and counts only what it draws")
    }

    // The mirror of the future clamp: one impossibly old stamp must not draw
    // hundreds of thousands of empty days before the real history.
    // Egypt's clocks went from 23:59 on 23 April 2026 to 1:00 on the 24th.
    func testADayWithoutAMidnight() throws {
        let zone = DayKey.formatter.timeZone
        defer { for f in [DayKey.formatter, DayKey.noon] { f.timeZone = zone } }
        for f in [DayKey.formatter, DayKey.noon] { f.timeZone = TimeZone(identifier: "Africa/Cairo") }
        func days(_ range: StatsRange, _ now: String, first: String) throws -> [String] {
            var used = DayBucket()
            used.tokens = TokenTotals(total: 5, records: 1)
            let at = try XCTUnwrap(ISO8601DateFormatter().date(from: now + "T12:00:00Z"))
            return buildSnapshot([FileContribution(byDay: [first: used].merging([now: used]) { a, _ in a })], range: range, now: at).days.map(\.day)
        }
        XCTAssertEqual(try days(.week, "2026-04-30", first: "2026-04-30"),
                       ["2026-04-24", "2026-04-25", "2026-04-26", "2026-04-27", "2026-04-28", "2026-04-29", "2026-04-30"])
        XCTAssertEqual(try days(.all, "2026-04-25", first: "2026-04-22"), ["2026-04-22", "2026-04-23", "2026-04-24", "2026-04-25"], "today is there")
        XCTAssertEqual(try days(.day, "2026-04-24", first: "2026-04-24"), ["2026-04-24"])
        XCTAssertEqual(try days(.month, "2026-12-31", first: "2026-12-31").last, "2026-12-31")
        XCTAssertEqual(Format.shortDay("2026-04-24"), "24 Apr")
        XCTAssertEqual(Format.shortDay("13:00"), "13:00", "an hour is no day")
    }

    func testImpossiblyOldDayDoesNotStretchTheSeries() {
        let now = Date()
        let today = DayKey.key(now)
        var contribution = FileContribution()
        contribution.byDay[today] = DayBucket()
        contribution.byDay["0001-01-01"] = DayBucket()

        let all = buildSnapshot([contribution], range: .all, now: now)
        XCTAssertEqual(all.days.map(\.day), [today], "a year-one stamp is not drawn")
    }

    // Removing the dead fields must not orphan a cache the old build wrote:
    // JSONDecoder ignores the extra keys, and the new encoding leaves them out.
    func testCacheStillDecodesTheOlderFieldSet() throws {
        let store = coldStore()
        store.saveNow()
        guard let data = FileManager.default.contents(atPath: cachePath),
              var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return XCTFail("cache did not decode as JSON")
        }
        object["snapshot"] = ["scanMillis": 12, "usageRecordsWithoutSplit": 3, "claudeTokens": 5]
        try JSONSerialization.data(withJSONObject: object).write(to: URL(fileURLWithPath: cachePath))

        guard let reloaded = DashboardStore.loadCache(at: cachePath) else {
            return XCTFail("an old cache with extra fields must still load")
        }
        XCTAssertEqual(reloaded.contributions, store.contributionsByPath)
        let encoded = try JSONEncoder().encode(reloaded)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(text.contains("scanMillis"), "the smaller cache drops the dead fields")
        XCTAssertFalse(text.contains("usageRecordsWithoutSplit"))
    }

    func testCacheRoundTrips() {
        let store = coldStore()
        store.runPassNow()
        let warm = store.lastPassSnapshot
        store.saveNow()
        guard let reloaded = DashboardStore.loadCache(at: cachePath) else {
            return XCTFail("cache did not load from \(cachePath)")
        }
        XCTAssertEqual(reloaded.cursors, store.allCursors)
        XCTAssertEqual(reloaded.contributions, store.contributionsByPath)
        XCTAssertEqual(reloaded.archive, store.archivedByPath)
        // The numbers are there again before any transcript is read.
        let again = DashboardStore(cachePath: cachePath, sessionRoot: fixtureRoot)
        again.saveNow() // waits for the load
        XCTAssertEqual(again.lastPassSnapshot, warm)
    }
}
