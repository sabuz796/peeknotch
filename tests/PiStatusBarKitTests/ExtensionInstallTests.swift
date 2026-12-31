import XCTest
@testable import PiStatusBarKit

// StatusController.installExtension copies the bundled extension over the
// installed one, keeping an edited copy as .bak. All paths live in a temp
// dir; the log goes there too.
final class ExtensionInstallTests: XCTestCase {
    private var base = ""
    private var src = ""
    private var dest = ""
    private var log = ""
    private var last: String?

    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "pistatusbar-install-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        src = base + "/bundle.ts"
        dest = base + "/extensions/pi-statusbar.ts"
        log = base + "/log.jsonl"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: base)
    }

    private func read(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    private func install(_ version: String = "bundled") {
        try? version.write(toFile: src, atomically: true, encoding: .utf8)
        StatusController.installExtension(src: src, dest: dest, last: &last, logPath: log)
    }

    func testMissingDirectoryIsCreatedAndFileInstalled() {
        install()
        XCTAssertEqual(read(dest), "bundled")
        XCTAssertNil(read(dest + ".bak"), "nothing to back up")
    }

    func testIdenticalCopyIsLeftAlone() throws {
        try FileManager.default.createDirectory(atPath: base + "/extensions", withIntermediateDirectories: true)
        try "bundled".write(toFile: dest, atomically: true, encoding: .utf8)
        let before = try FileManager.default.attributesOfItem(atPath: dest)[.modificationDate] as? Date
        install()
        XCTAssertEqual(read(dest), "bundled")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: dest)[.modificationDate] as? Date, before)
        XCTAssertNil(read(dest + ".bak"), "an identical copy needs no backup")
        XCTAssertNil(read(log), "an identical copy logs nothing")
    }

    func testEditedCopyIsBackedUpAndReplaced() throws {
        try FileManager.default.createDirectory(atPath: base + "/extensions", withIntermediateDirectories: true)
        try "edited".write(toFile: dest, atomically: true, encoding: .utf8)
        install()
        XCTAssertEqual(read(dest + ".bak"), "edited")
        XCTAssertEqual(read(dest), "bundled")
    }

    func testAnEditOutlivesLaterUpdates() throws {
        install("v1")
        install("v2")
        XCTAssertNil(read(dest + ".bak"), "the app's own copy is no edit")
        try "edited".write(toFile: dest, atomically: true, encoding: .utf8)
        for v in ["v3", "v3", "v4", "v5"] {
            install(v)
            XCTAssertEqual(read(dest), v)
            XCTAssertEqual(read(dest + ".bak"), "edited", v)
        }
        try "edited again".write(toFile: dest, atomically: true, encoding: .utf8)
        install("v5")
        XCTAssertEqual(read(dest + ".bak"), "edited again")
        XCTAssertEqual(read(dest), "v5")
        XCTAssertNil(read(log))
    }

    func testAnEditThatCannotBeKeptStays() throws {
        install("v1")
        try "edited".write(toFile: dest, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(atPath: dest + ".bak/full", withIntermediateDirectories: true)
        install("v2")
        XCTAssertEqual(read(dest), "edited")
        XCTAssertEqual(read(log)?.contains("extension-install-failed"), true)
    }
}
