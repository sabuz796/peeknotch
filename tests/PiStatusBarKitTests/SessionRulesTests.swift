import XCTest
@testable import PiStatusBarKit

// Exact-value checks for the session mechanics: what is alive, what gets
// reaped, what the state files parse as. The meaning of a session (state,
// glyphs, cues, lead selection) is tested in SessionReadingTests.
//
// Every case names a specific expected value, so this test cannot pass if a
// rule collapses to "always alive" or "always reaped".
final class SessionRulesTests: XCTestCase {
    private let now: Double = 1_700_000_000

    // MARK: liveness

    func testLiveIdleSessionSurvivesAge() {
        // The extension only heartbeats while a turn works, so a live session
        // that idles for 20 minutes has a file whose timestamp stopped
        // advancing. The file must survive: its Pi process is still running.
        let liveIdle = SessionRules.shouldReap(state: "idle", ts: now - 1200, pid: 4242, processAlive: true,
                                               processStart: nil, now: now)
        XCTAssertFalse(liveIdle, "age alone must not retire a live session (its meaning: SessionReadingTests)")
    }

    func testDeadProcessIsReaped() {
        let dead = SessionRules.shouldReap(state: "thinking", ts: now - 10, pid: 4242, processAlive: false,
                                           processStart: nil, now: now)
        XCTAssertTrue(dead, "the file of a dead Pi process goes away")
    }

    // macOS reuses pids. A running process that started after the file was
    // written cannot be the Pi that wrote it, so the file must not pin the
    // app forever just because its number is live again.
    func testReusedPidIsReapedEvenThoughItIsAlive() {
        let reused = SessionRules.shouldReap(state: "thinking", ts: now - 900, pid: 4242, processAlive: true,
                                             processStart: now - 60, now: now)
        XCTAssertTrue(reused, "a pid that started after the write is a different process")
    }

    // A reaped file must not sound: removing it is the event, not a finished
    // turn. This is the gate evaluate calls before it deletes the file.
    func testReapedSessionAnnouncesNothing() {
        let reading = Reading(effective: "idle", glyph: "○", name: "s", sub: "Idle", elapsed: "", cue: .done)
        XCTAssertNil(SessionRules.cueToPlay(reading, reaped: true), "a reaped file must not sound")
        XCTAssertEqual(SessionRules.cueToPlay(reading, reaped: false), .done, "a live file keeps its cue")
    }

    func testLiveProcessStartedBeforeTheFileIsKept() {
        let live = SessionRules.shouldReap(state: "idle", ts: now - 1200, pid: 4242, processAlive: true,
                                           processStart: now - 4000, now: now)
        XCTAssertFalse(live, "the Pi that wrote the file started before it, so it is the owner")
    }

    // The start time is a whole second from the kernel and the timestamp is a
    // whole second from the extension, so a small gap is not evidence of reuse.
    func testStartJustAfterTheWriteStaysWithinTolerance() {
        let close = SessionRules.shouldReap(state: "tool", ts: now - 100, pid: 4242, processAlive: true,
                                            processStart: now - 97, now: now)
        XCTAssertFalse(close, "3s is inside the clock tolerance, so the file stays")
    }

    // If the wall clock steps backwards, the kernel start time is later than
    // the file timestamps. A process cannot start in the future, so that is a
    // clock skew, not evidence of a reused pid.
    func testFutureProcessStartDoesNotReapALiveSession() {
        let skewed = SessionRules.shouldReap(state: "thinking", ts: now - 10, pid: 4242, processAlive: true,
                                             processStart: now + 60, now: now)
        XCTAssertFalse(skewed, "a start time ahead of the clock is not reuse evidence")
    }

    func testUnknownStartTimeKeepsALivePid() {
        let unknown = SessionRules.shouldReap(state: "idle", ts: now - 1200, pid: 4242, processAlive: true,
                                              processStart: nil, now: now)
        XCTAssertFalse(unknown, "no start time means no evidence, so the file stays")
    }

    // A file written without a timestamp is corrupt, not proof that its pid was
    // reused, so it keeps the old behaviour and stays.
    func testMissingTimestampKeepsALivePid() {
        let noTs = SessionRules.shouldReap(state: "idle", ts: 0, pid: 4242, processAlive: true,
                                           processStart: now, now: now)
        XCTAssertFalse(noTs, "a missing timestamp is not evidence of reuse")
    }

    func testPidlessFileFallsBackToAge() {
        let noPid = SessionRules.shouldReap(state: "idle", ts: now - 1200, pid: 0, processAlive: false,
                                            processStart: nil, now: now)
        XCTAssertTrue(noPid, "a file with no pid falls back to age")
        let noPidFresh = SessionRules.shouldReap(state: "idle", ts: now - 60, pid: 0, processAlive: false,
                                                 processStart: nil, now: now)
        XCTAssertFalse(noPidFresh, "a fresh file without a pid is kept")
        // Written before the clock was set back: age alone would never end it.
        XCTAssertTrue(SessionRules.shouldReap(state: "thinking", ts: now + 1200, pid: 0, processAlive: false, processStart: nil, now: now))
        XCTAssertFalse(SessionRules.shouldReap(state: "idle", ts: now + 600, pid: 0, processAlive: false, processStart: nil, now: now))
    }

    // MARK: untrusted numbers

    // State files are user-writable, so a number in them must never trap a
    // later conversion or wrap onto a live process.
    func testOutOfRangePidIsNotTruncatedOntoARealProcess() {
        XCTAssertEqual(Session(json: ["pid": 4_294_967_297], id: "x").pid, 0,
                       "a pid past Int32 is unusable, not wrapped onto pid 1")
        XCTAssertEqual(Session(json: ["pid": -7], id: "x").pid, 0)
        XCTAssertEqual(Session(json: ["pid": true], id: "x").pid, 0, "a boolean is not a pid")
        XCTAssertEqual(Session(json: ["pid": 4242], id: "x").pid, 4242)
    }

    func testAbsurdClocksAreTreatedAsUnknown() {
        let bad = Session(json: ["startedAt": 1e30, "ts": -5], id: "x")
        XCTAssertEqual(bad.startedAt, 0, "an out-of-range clock is unknown, not a trap")
        XCTAssertEqual(bad.ts, 0)
        XCTAssertEqual(Session(json: ["ts": 1_700_000_000], id: "x").ts, 1_700_000_000)
    }

    // MARK: loading

    func testLoadSessionsParsesOnlyChangedFilesAndReportsRemovedOnes() {
        let dir = NSTemporaryDirectory() + "pi-statusbar-load-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        func write(_ name: String, label: String) {
            let json = "{\"state\":\"idle\",\"label\":\"\(label)\",\"pid\":0}"
            try? json.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
        }
        write("a.json", label: "first")
        write("b.json", label: "second")

        var mtimes = [String: Date]()
        let first = SessionRules.loadSessions(stateDir: dir, mtimes: &mtimes)
        XCTAssertEqual(first.sessions.keys.sorted(), ["a", "b"], "both files load on the first pass")
        XCTAssertEqual(first.removed, [], "nothing has vanished yet")
        XCTAssertEqual(first.sessions["a"]?.label, "first")

        // Rewrite one file and stamp a new mtime, so the change is visible to
        // the second pass regardless of the filesystem's timestamp resolution.
        write("a.json", label: "changed")
        try? FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: dir + "/a.json")
        let second = SessionRules.loadSessions(stateDir: dir, mtimes: &mtimes)
        XCTAssertEqual(second.sessions.keys.sorted(), ["a"], "only the changed file is parsed again")
        XCTAssertEqual(second.sessions["a"]?.label, "changed", "the new label is visible")
        XCTAssertEqual(second.removed, [])

        try? FileManager.default.removeItem(atPath: dir + "/b.json")
        let third = SessionRules.loadSessions(stateDir: dir, mtimes: &mtimes)
        XCTAssertEqual(third.removed, ["b"], "the deleted file is reported as removed")
        XCTAssertNil(third.sessions["b"], "the deleted session is gone")
    }

    // A pipe would hold the app for ever; a link is followed, and seen to change.
    func testOnlyWholeFilesAreRead() throws {
        let dir = NSTemporaryDirectory() + "pi-statusbar-odd-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir + "/s", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        func write(_ label: String, at t: Double) throws {
            try "{\"label\":\"\(label)\"}".write(toFile: dir + "/real", atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: t)], ofItemAtPath: dir + "/real")
        }
        try write("one", at: 1_700_000_000)
        XCTAssertEqual(symlink(dir + "/real", dir + "/s/link.json"), 0)
        XCTAssertEqual(symlink("/dev/zero", dir + "/s/endless.json"), 0)
        XCTAssertEqual(mkfifo(dir + "/s/pipe.json", 0o600), 0)
        try FileManager.default.createDirectory(atPath: dir + "/s/folder.json", withIntermediateDirectories: true)
        try "{}".write(toFile: dir + "/s/.json", atomically: true, encoding: .utf8)
        var mtimes = [String: Date]()
        let first = SessionRules.loadSessions(stateDir: dir + "/s", mtimes: &mtimes).sessions
        XCTAssertEqual(first.keys.sorted(), ["", "link"], "each id and .json is its file's name")
        XCTAssertEqual(first["link"]?.label, "one")
        try write("two", at: 1_700_000_009)
        XCTAssertEqual(SessionRules.loadSessions(stateDir: dir + "/s", mtimes: &mtimes).sessions["link"]?.label, "two")
        XCTAssertNil(Database(path: dir + "/s/pipe.json"))
        XCTAssertNil(Database(settled: dir + "/s/pipe.json"))
    }

    // MARK: terminal app

    func testKnownTerminalsMapToTheirApp() {
        XCTAssertEqual(terminalAppName("Apple_Terminal"), "Terminal")
        XCTAssertEqual(terminalAppName("iTerm.app"), "iTerm")
        XCTAssertEqual(terminalAppName("WarpTerminal"), "Warp")
        XCTAssertEqual(terminalAppName("vscode"), "Visual Studio Code")
        XCTAssertEqual(terminalAppName("ghostty"), "Ghostty")
        XCTAssertEqual(terminalAppName("alacritty"), "Alacritty")
        XCTAssertEqual(terminalAppName("WezTerm"), "WezTerm")
        XCTAssertEqual(terminalAppName("Hyper"), "Hyper")
        XCTAssertEqual(terminalAppName("rex"), "Rex")
    }

    func testTheTerminalIsNamedByItsPaneThenItsApp() {
        func name(_ app: String, _ pane: String, _ term: String) -> String? {
            terminalName(Session(json: ["terminalApp": app, "terminalWindowId": pane, "term_program": term], id: "s"))
        }
        XCTAssertEqual(name("tmux", "%3", "tmux"), "tmux")
        XCTAssertEqual(name("cmux", "pane:1", "ghostty"), "cmux")
        XCTAssertEqual(name("Rex", "block:1", "rex"), "Rex")
        XCTAssertEqual(name("kitty", "7", ""), "kitty")
        XCTAssertEqual(name("", "", "ghostty"), "Ghostty")
        XCTAssertEqual(name("", "", "Apple_Terminal"), "Terminal")
        XCTAssertNil(name("Evil", "1", "ghostty"), "a click would do nothing")
        XCTAssertNil(name("", "", "something-else"))
    }

    func testEachTerminalIsAskedForTheTabItKnows() {
        let id = "6F1C2A90-0000-4000-8000-000000000001"
        func command(_ app: String, tty: String? = "/dev/ttys004", _ variables: [String: String] = [:]) -> [String]? {
            showTabCommand(in: app, at: "/Apps/x.app", tty: tty, variable: { variables[$0] })
        }
        for app in ["com.apple.Terminal", "com.mitchellh.ghostty"] {
            XCTAssertEqual(command(app)?.first, "osascript")
            XCTAssertEqual(command(app)?.last, "/dev/ttys004", "a value of its own, not part of the script")
            XCTAssertEqual(command(app)?.contains("tell application id \"\(app)\""), true)
            XCTAssertNil(command(app, tty: nil))
        }
        XCTAssertEqual(command("com.cmuxterm.app", ["CMUX_SURFACE_ID": id])?.last, id)
        XCTAssertNil(command("com.cmuxterm.app", ["CMUX_SURFACE_ID": "pane:3"]), "what an older extension wrote")
        XCTAssertNil(command("com.cmuxterm.app"))
        XCTAssertEqual(command("net.kovidgoyal.kitty", ["KITTY_WINDOW_ID": "7", "KITTY_LISTEN_ON": "unix:/tmp/k-1"]),
                       ["/Apps/x.app/Contents/MacOS/kitten", "@", "--to=unix:/tmp/k-1", "focus-window", "--match=id:7"])
        XCTAssertNil(command("net.kovidgoyal.kitty", ["KITTY_WINDOW_ID": "7"]), "Remote Control is off")
        XCTAssertNil(command("net.kovidgoyal.kitty", ["KITTY_WINDOW_ID": "7", "KITTY_LISTEN_ON": "tcp:example.com:1"]), "only on this Mac")
        XCTAssertNil(command("net.kovidgoyal.kitty", ["KITTY_WINDOW_ID": "all", "KITTY_LISTEN_ON": "unix:/tmp/k"]))
        XCTAssertNil(command("com.googlecode.iterm2"), "it only comes to the front")
    }

    func testAVariableOfAProcess() {
        let own = ProcessInfo.processInfo.processIdentifier
        XCTAssertEqual(Processes.variable("PATH", of: own), ProcessInfo.processInfo.environment["PATH"])
        XCTAssertNil(Processes.variable("PAT", of: own), "a part of a name is no name")
        XCTAssertNil(Processes.variable("NOT_THERE", of: own))
        XCTAssertNil(Processes.variable("PATH", of: 9_999_999), "no such process")
    }

    func testTheLatestTmuxClientIsRaised() {
        XCTAssertEqual(tmuxClient("100 41\n300 43\n200 42"), 43)
        XCTAssertNil(tmuxClient(""))
        XCTAssertNil(tmuxClient("no server running"))
    }

    func testThePaneThatHoldsAProcessIsFound() {
        XCTAssertEqual(tmuxPane("%1 100\n%4 200\n%5 300", holding: [900, 200, 50]), "%4")
        XCTAssertNil(tmuxPane("%1 100", holding: [900, 200, 1]))
        XCTAssertNil(tmuxPane("no server running", holding: [900]))
    }

    func testAncestorsStartWithTheProcessAndEndAtLaunchd() {
        let all = SessionRules.ancestors(getpid())
        XCTAssertEqual(Array(all.prefix(2)), [getpid(), getppid()])
        XCTAssertEqual(SessionRules.ancestors(1), [1])
    }

    func testWhatIsFollowed() {
        XCTAssertEqual(SessionRules.followed(installed: [], hidden: [.pi]), [])
        XCTAssertEqual(SessionRules.followed(installed: [.pi, .claudeApp], hidden: [.pi, .claudeCLI]), [.claudeApp])
        XCTAssertEqual(SessionRules.followed(installed: [.pi], hidden: [.pi]), [.pi], "Claude Code is gone, so Pi is back")
        XCTAssertEqual(SessionRules.followed(installed: [.claudeCLI, .claudeApp], hidden: [.claudeCLI, .claudeApp]),
                       [.claudeCLI, .claudeApp], "never nothing, also without Pi")
    }

    func testANameIsOneLine() {
        func name(_ text: String) -> String { Session(json: ["sessionName": text], id: "x").sessionName }
        XCTAssertEqual(name("Fix\nthe\r\n\tcart "), "Fix the cart")
        XCTAssertEqual(name(" \n "), "", "then the folder names it")
        XCTAssertEqual(name(String(repeating: "x", count: 100_000)).count, 500)
        XCTAssertEqual(name("e" + String(repeating: "\u{301}", count: 100_000)).unicodeScalars.count, 500, "one character, many marks")
        let shown = Session(json: ["label": "a\nb", "project": "c\nd", "firstMessage": "e\nf", "lastMessage": "g\nh"], id: "x")
        XCTAssertEqual([shown.label, shown.project, shown.firstMessage, shown.lastMessage], ["a b", "c d", "e f", "g h"])
    }

    func testParentPid() {
        XCTAssertEqual(SessionRules.parentPid(getpid()), getppid())
        XCTAssertNil(SessionRules.parentPid(1), "launchd is the top")
        XCTAssertNil(SessionRules.parentPid(-1))
    }

    func testRexLookupTakesOnlyAFullBlockId() {
        XCTAssertEqual(rexInspectCommand("block:01a2-ff").map { Array($0.dropFirst()) },
                       ["session", "inspect", "block:01a2-ff", "--autostart=false", "--json"])
        XCTAssertNil(rexInspectCommand("--server=ssh://example.test"), "a pane must never read as an option")
        XCTAssertNil(rexInspectCommand("left"), "a direction is not a pane")
        XCTAssertNil(rexInspectCommand("block:01a2 --wrap"))
        XCTAssertNil(rexInspectCommand("block:01a2\n"))
    }

    func testTheRexPaneASessionRunsIn() {
        XCTAssertEqual(rexProcessCommand("block:01a2-ff").map { Array($0.dropFirst()) }, ["block", "call", "-b", "block:01a2-ff", "process", "--autostart=false"])
        for bad in ["--server=ssh://example.test", "", "Error: no server"] { XCTAssertNil(rexProcessCommand(bad), "never an option") }
        let running = #"{"last_exit":null,"child":{"pid":200,"user_id":0,"name":"login"},"foreground":{"pid":900,"user_id":501,"name":"agy"}}"#
        XCTAssertTrue(rexPane(running, holds: [900, 300, 200, 50, 1]))
        XCTAssertTrue(rexPane(running, holds: [950, 300, 200, 50, 1]), "also behind another program")
        XCTAssertFalse(rexPane(running, holds: [901, 301, 201, 50, 1]), "the tab next to it")
        for none in [#"{"child":null}"#, "Error: block not found", ""] { XCTAssertFalse(rexPane(none, holds: [200])) }
        // Rex's server is above every tab, and the Mac's first program above that.
        let inside = insideRex([900, 300, 200, 50, 1]) { $0 == 50 ? "/x/Rex Server.app/Contents/MacOS/rex" : "/bin/zsh" }
        XCTAssertEqual(inside, [900, 300, 200])
        XCTAssertNil(insideRex([900, 1]) { _ in "/bin/zsh" })
        let tabs = ["block:1": 1, "block:2": 50, "block:3": 200]
        XCTAssertEqual(rexPane(holding: inside ?? []) { cmd in
            cmd == rexPanesCommand ? "--evil\n" + tabs.keys.sorted().joined(separator: "\n") : #"{"child":{"pid":\#(tabs[cmd[4]] ?? 0)}}"#
        }, "block:3")
        XCTAssertTrue(isRexServer("/Users/x/Library/Application Support/com.superlogical.rex/RexServer/Versions/2522/Rex Server.app/Contents/MacOS/rex"))
        XCTAssertFalse(isRexServer("/usr/local/bin/rex"))
    }

    func testRexShowsTheTabThatHoldsThePane() {
        func shown(_ pane: String, clients: String) -> [String]? {
            rexShowCommand(pane, inspected: """
            {"session_id":"session:s","active_window_id":"window:1","clients":\(clients),"windows":[
             {"window_id":"window:1","layers":[{"blocks":[{"block_id":"block:a"}]}]},
             {"window_id":"window:2","layers":[{"blocks":[{"block_id":"block:b"},{"block_id":"block:c"}]}]}]}
            """).map { Array($0.dropFirst()) }
        }
        let phoneAndMac = """
        [{"client_id":"client:cli","info":{"kind":"cli"},"principal":{"transport":"unix"}},{"client_id":"client:x"},
         {"client_id":"client:phone","info":{"kind":"app"},"principal":{"transport":"relay"}},
         {"client_id":"client:mac","info":{"kind":"app"},"principal":{"transport":"unix"}}]
        """
        XCTAssertEqual(shown("block:c", clients: phoneAndMac),
                       ["--autostart=false", "-C", "client:mac", "do", "session.select", "session_id=session:s", "window_id=window:2"])
        XCTAssertEqual(shown("block:a", clients: "[]"),
                       ["--autostart=false", "do", "session.select", "session_id=session:s", "window_id=window:1"])
        XCTAssertNil(shown("block:closed", clients: "[]"))
        XCTAssertNil(rexShowCommand("block:a", inspected: "no session"))
    }

    func testUnknownTermProgramNamesNoApp() {
        // term_program is read from a state file and handed to `open -a`,
        // which launches any app it names, full paths included.
        XCTAssertNil(terminalAppName(""), "no terminal, no target")
        XCTAssertNil(terminalAppName("/tmp/evil.app"), "a path must never reach open -a")
        XCTAssertNil(terminalAppName("Calculator"), "an unknown name must not launch an app")
        XCTAssertNil(terminalAppName("tmux"), "tmux is not an app open -a can raise")
    }

    // MARK: idle quit

    private func file(_ state: String, ts: Double) -> Session {
        Session(json: ["state": state, "ts": ts, "pid": 4242], id: state + String(Int(ts)))
    }

    func testIdleForFiveMinutesAcrossTicks() {
        let sessions = [file("done", ts: now - 299)]
        XCTAssertFalse(SessionRules.idleLongEnough(sessions, now: now), "4 min 59 s: still on")
        // Second tick, same file, the clock moves on.
        XCTAssertTrue(SessionRules.idleLongEnough(sessions, now: now + 1), "5 min: off")
    }

    func testWorkingOrWaitingKeepsTheAppOn() {
        XCTAssertFalse(SessionRules.idleLongEnough([file("idle", ts: now - 900), file("thinking", ts: now - 10)],
                                                   now: now), "one working session keeps it on")
        XCTAssertFalse(SessionRules.idleLongEnough([file("permission", ts: now - 900)], now: now),
                       "a session waiting for you keeps it on, however long it waits")
        XCTAssertTrue(SessionRules.idleLongEnough([file("thinking", ts: now - 900)], now: now),
                      "a working file with no heartbeat for 15 min is idle")
    }

    func testTheNewestActivityCounts() {
        XCTAssertFalse(SessionRules.idleLongEnough([file("idle", ts: now - 900), file("done", ts: now - 30)],
                                                   now: now), "a turn that just finished resets the wait")
        XCTAssertFalse(SessionRules.idleLongEnough([], now: now), "no files: the no-Pi rule decides")
        XCTAssertFalse(SessionRules.idleLongEnough([file("idle", ts: now + 600)], now: now),
                       "a clock stepped back does not quit early")
    }

    func testAFreshLaunchGetsItsOwnFiveMinutes() {
        // Pi idle for 15 minutes, then the user opens the app by hand.
        let sessions = [file("idle", ts: now - 900)]
        XCTAssertFalse(SessionRules.idleLongEnough(sessions, now: now + 10, since: now),
                       "10 s after launch: still on")
        // Second tick, 5 minutes after launch.
        XCTAssertTrue(SessionRules.idleLongEnough(sessions, now: now + 300, since: now),
                      "5 min after launch: off")
    }

    func testAnIdleBotHidesInTheNotchAndQuitsInTheMenuBar() {
        func presence(_ open: Bool, _ idle: Bool, _ inNotch: Bool, others: Bool = false) -> SessionRules.Presence {
            SessionRules.presence(open: open, idle: idle, inNotch: inNotch, followsOthers: others)
        }
        XCTAssertEqual(presence(true, false, true), .show)
        XCTAssertEqual(presence(true, false, false), .show)
        XCTAssertEqual(presence(true, true, true), .hide)
        XCTAssertEqual(presence(true, true, false), .quit)
        XCTAssertEqual(presence(false, false, true), .quit)
        // Nothing starts the app again for Claude or Codex, so it waits.
        XCTAssertEqual(presence(true, true, false, others: true), .hide)
        XCTAssertEqual(presence(false, true, true, others: true), .hide)
        XCTAssertEqual(presence(false, false, false, others: true), .show)
    }

    // Asked 2.5 times a second: a line each time would push the useful ones out of the log.
    func testAMissingStateFolderIsSaidOnce() throws {
        let base = NSTemporaryDirectory() + "pistatusbar-missing-\(UUID().uuidString)", dir = base + "/state.d", log = base + "/log.jsonl"
        defer { try? FileManager.default.removeItem(atPath: base) }
        func look() -> Int {
            for _ in 1...5 { _ = SessionRules.stateFileNames(stateDir: dir, logPath: log) }
            return ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").count
        }
        XCTAssertEqual(look(), 1)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        XCTAssertEqual(look(), 1)
        try FileManager.default.removeItem(atPath: dir)
        XCTAssertEqual(look(), 2, "gone again")
    }
}
