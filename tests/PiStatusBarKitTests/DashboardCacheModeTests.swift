import XCTest
@testable import PiStatusBarKit

// The statusbar root holds private session data. If it disappears while the
// app runs (user cleanup, not a bug), the dashboard cache save must recreate
// it with the same 0700 isolation AppPaths.makePrivateDirectory enforces
// everywhere else, instead of letting the umask decide.
final class DashboardCacheModeTests: XCTestCase {
    private var base = ""
    private var cachePath = ""
    private var root = ""

    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "pistatusbar-cachemode-\(UUID().uuidString)"
        cachePath = base + "/pi/statusbar/cache.json"
        root = base + "/sessions"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: base)
    }

    func testSaveRecreatesTheStateRootOwnerOnly() throws {
        let store = DashboardStore(cachePath: cachePath, sessionRoot: root)
        store.saveNow() // warms the store and writes a first cache

        let statusRoot = (cachePath as NSString).deletingLastPathComponent
        try FileManager.default.removeItem(atPath: statusRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: statusRoot), "fixture: the root is gone")

        store.saveNow()
        let attrs = try FileManager.default.attributesOfItem(atPath: statusRoot)
        let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o700, "a runtime-recreated status root is created owner-only, not at the umask default")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cachePath), "the cache write still lands after the recreation")
    }

    private func events(_ log: String) -> [String] {
        ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["event"] as? String
        }
    }

    // The numbers of transcripts that are gone are only in this file.
    func testACacheThatCannotBeReadIsKept() throws {
        let dir = (cachePath as NSString).deletingLastPathComponent, log = base + "/log.jsonl"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let newer = #"{"version":4,"timeZoneIdentifier":"Europe/Berlin","range":"all","savedAt":0,"cursors":{},"contributions":{},"archive":{"/x.jsonl":{"agent":"tomorrow","cwd":"","child":false,"byDay":{}}}}"#
        // Two of these are more than a number can hold: adding them up ended the app at every start.
        let used = #""agent":"pi","cwd":"","child":false,"byDay":{"2026-01-02":{"tokens":{"total":9223372036854775807,"records":1},"cost":{"total":0},"byModel":{},"costByModel":{},"toolCalls":{},"linesByLanguage":{}}}"#
        let huge = newer.replacingOccurrences(of: #""agent":"tomorrow","cwd":"","child":false,"byDay":{}}"#, with: used + "},\"/y.jsonl\":{" + used + "}")
        XCTAssertNoThrow(try JSONDecoder().decode(DashboardCache.self, from: Data(huge.utf8)))
        for (i, text) in [huge, newer, newer.replacingOccurrences(of: #""version":4"#, with: #""version":9"#).replacingOccurrences(of: "tomorrow", with: "claude"), "{\"half"].enumerated() {
            try text.write(toFile: cachePath, atomically: true, encoding: .utf8)
            let store = DashboardStore(cachePath: cachePath, sessionRoot: root, logPath: log)
            store.runPassNow()
            store.saveNow()
            let aside = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.contains(".unreadable-") }
            XCTAssertEqual(aside.count, 1)
            XCTAssertEqual(try String(contentsOfFile: dir + "/" + aside[0], encoding: .utf8), text)
            XCTAssertNotNil(DashboardStore.loadCache(at: cachePath), "a new one is saved beside it")
            XCTAssertEqual(events(log), Array(repeating: "dashboard-cache-unreadable", count: i + 1))
            try FileManager.default.removeItem(atPath: dir + "/" + aside[0])
        }
    }

    func testTheFirstStartSetsNothingAside() {
        let log = base + "/log.jsonl", store = DashboardStore(cachePath: cachePath, sessionRoot: root, logPath: log)
        store.runPassNow()
        XCTAssertEqual(events(log), [])
    }

    func testASaveThatFailsIsSaidOnce() throws {
        let log = base + "/log.jsonl", store = DashboardStore(cachePath: cachePath, sessionRoot: root, logPath: log)
        try FileManager.default.createDirectory(atPath: cachePath, withIntermediateDirectories: true) // a folder in its place
        try "x".write(toFile: cachePath + "/x", atomically: true, encoding: .utf8)
        // It cannot be read either, so it is moved away first; then the folder is put back.
        store.saveNow()
        let dir = (cachePath as NSString).deletingLastPathComponent
        for _ in 1...3 {
            try? FileManager.default.removeItem(atPath: cachePath)
            try FileManager.default.createDirectory(atPath: cachePath + "/full", withIntermediateDirectories: true)
            store.saveNow()
        }
        XCTAssertEqual(events(log).filter { $0 == "dashboard-cache-not-saved" }.count, 1)
        try FileManager.default.removeItem(atPath: cachePath)
        store.saveNow()
        XCTAssertNotNil(DashboardStore.loadCache(at: cachePath), "\(dir) can be written again")
        try FileManager.default.removeItem(atPath: cachePath)
        try FileManager.default.createDirectory(atPath: cachePath + "/full", withIntermediateDirectories: true)
        store.saveNow()
        XCTAssertEqual(events(log).filter { $0 == "dashboard-cache-not-saved" }.count, 2, "a new failure is news")
    }

    // Under the old name an older app, which cannot read it, would write over it.
    func testTheFileNameHoldsTheFormat() {
        XCTAssertEqual((dashboardCachePath as NSString).lastPathComponent, "dashboard-cache-4.json")
        XCTAssertEqual((oldDashboardCachePath as NSString).lastPathComponent, "dashboard-cache.json")
        XCTAssertEqual(DashboardCache(timeZoneIdentifier: "", savedAt: Date(), cursors: [:], contributions: [:]).version, 4)
    }
}
