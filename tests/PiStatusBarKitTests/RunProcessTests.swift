import XCTest
@testable import PiStatusBarKit

final class RunProcessTests: XCTestCase {
    private func sh(_ script: String) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        return p
    }

    // A pipe holds 64 KB: more than that used to block the program until its time was up.
    func testMoreOutputThanAPipeHoldsIsReadWhole() {
        let r = runProcess(sh("head -c 300000 /dev/zero; head -c 200000 /dev/zero >&2; exit 3"), timeout: 10)
        XCTAssertEqual(r?.status, 3)
        XCTAssertEqual(r?.out.count, 300_000)
        XCTAssertEqual(r?.err.count, 200_000)
    }

    func testOutputWithoutAnEndDoesNotFillTheMemory() {
        XCTAssertEqual(runProcess(sh("head -c 70000000 /dev/zero"), timeout: 30)?.out.count, 67_108_864)
    }

    func testAProgramThatIgnoresTheStopIsKilled() {
        let p = sh("trap '' TERM; while :; do sleep 0.1; done"), start = Date()
        XCTAssertNil(runProcess(p, timeout: 0.3))
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, SIGKILL)
    }

    func testAHelperThatKeepsThePipeOpenDoesNotHoldItUp() {
        let start = Date()
        let r = runProcess(sh("sleep 8 & echo hi"), timeout: 1)
        XCTAssertEqual(r?.status, 0)
        XCTAssertEqual(r?.out, Data("hi\n".utf8))
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testAMissingProgramGivesNothing() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/nowhere/claude")
        XCTAssertNil(runProcess(p, timeout: 1))
    }
}
