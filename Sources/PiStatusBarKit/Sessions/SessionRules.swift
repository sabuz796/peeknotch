import Foundation
import Darwin

// The state files the Pi extension writes, and the rules for what they mean
// mechanically: which file wins, when a file went stale, whether the Pi process
// behind it is still alive, and who may delete what. The meaning of a session
// (state, glyphs, cues, lead selection) lives in SessionReading.swift; both are
// AppKit-free on purpose and checkable on their own (swift test).

// State files are untrusted: they live in a user-writable directory and the
// app turns their numbers into Ints and pids. Reject a value that would trap
// (an absurd clock) or wrap onto a live pid (a truncated 32-bit pid) rather
// than trusting the writer.
private let maxSaneClock: Double = 4_102_444_800 // 2100-01-01

func saneSeconds(_ value: Any?) -> Double {
    // JSON booleans bridge to NSNumber too; a boolean is not a timestamp.
    guard let n = value as? NSNumber, String(cString: n.objCType) != "c" else { return 0 }
    let d = n.doubleValue
    guard d.isFinite, d >= 0, d < maxSaneClock else { return 0 }
    return d
}

// One line, and no longer than a row could ever show. Counted in scalars: a
// single character can carry any number of marks.
func oneLine(_ value: Any?) -> String {
    String(String.UnicodeScalarView((value as? String ?? "").unicodeScalars.prefix(500))).split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

// What a file is, also behind a link. nil for a folder, and for a pipe or a
// device: reading one of those can wait or go on for ever.
func fileAttributes(_ path: String) -> [FileAttributeKey: Any]? {
    var found = try? FileManager.default.attributesOfItem(atPath: path)
    if found?[.type] as? FileAttributeType == .typeSymbolicLink {
        found = try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath)
    }
    return found?[.type] as? FileAttributeType == .typeRegular ? found : nil
}

// For the files that are read whole on a tick. No real one is near this size.
func smallFile(_ path: String) -> Data? {
    guard let size = fileAttributes(path)?[.size] as? Int, size <= 64 * 1024 * 1024 else { return nil }
    return FileManager.default.contents(atPath: path)
}

private func sanePid(_ value: Any?) -> Int32? {
    guard let n = value as? NSNumber, String(cString: n.objCType) != "c" else { return nil }
    let d = n.doubleValue
    guard d.isFinite, d.rounded() == d, d >= 1, d <= Double(Int32.max) else { return nil }
    return Int32(d)
}

// A risky command waiting for a yes. The id names the answer file, so only the
// shape the extension makes (a UUID) is let through: never a path.
struct PermissionRequest: Equatable {
    let id: String
    let command: String

    init?(json value: Any?) {
        guard let r = value as? [String: Any],
              let id = (r["id"] as? String).flatMap(UUID.init(uuidString:)),
              let command = r["command"] as? String, !command.isEmpty else { return nil }
        self.id = id.uuidString.lowercased()
        self.command = command
    }
}

// One session's state file, as the extension wrote it.
struct Session {
    var id: String
    var state: String
    var label: String
    var project: String
    var cwd: String
    var sessionName: String
    var firstMessage: String
    var lastMessage: String
    var termProgram: String
    var terminalApp: String
    var terminalWindowId: String
    var terminalWorkspaceId: String
    var pid: Int32
    var startedAt: Double
    var request: PermissionRequest?
    var ts: Double
    var eff: String = "" // the derived state, set by the app
    var source = SessionSource.pi
    var appLink: URL? // opens it in its app
    var claudeID: String? // names its transcript
    var claudeRestsSince: Double? // when its last turn ended
    var isWorking: Bool { state == "thinking" || state == "tool" }

    init(json o: [String: Any], id: String) {
        self.id = id
        self.state = o["state"] as? String ?? "idle"
        self.label = oneLine(o["label"])
        self.project = oneLine(o["project"])
        self.cwd = o["cwd"] as? String ?? ""
        self.sessionName = oneLine(o["sessionName"])
        self.firstMessage = oneLine(o["firstMessage"])
        self.lastMessage = oneLine(o["lastMessage"])
        self.termProgram = o["term_program"] as? String ?? ""
        self.terminalApp = o["terminalApp"] as? String ?? ""
        self.terminalWindowId = o["terminalWindowId"] as? String ?? ""
        self.terminalWorkspaceId = o["terminalWorkspaceId"] as? String ?? ""
        self.pid = sanePid(o["pid"]) ?? 0
        self.startedAt = saneSeconds(o["startedAt"])
        self.request = PermissionRequest(json: o["request"])
        self.ts = saneSeconds(o["ts"])
    }
}

// TERM_PROGRAM values do not match the .app names `open -a` resolves, so they
// are translated here, shared by the panel tooltip and the click fallback.
// The value comes from a state file anyone running as the user can write, and
// `open -a` launches whatever it names, full paths included. Only known
// terminals map to an app; anything else is nil, so the row has no target.
func terminalAppName(_ termProgram: String) -> String? {
    switch termProgram {
    case "Apple_Terminal": return "Terminal"
    case "iTerm.app": return "iTerm"
    case "WarpTerminal": return "Warp"
    case "vscode": return "Visual Studio Code"
    case "ghostty": return "Ghostty"
    case "alacritty": return "Alacritty"
    case "WezTerm": return "WezTerm"
    case "Hyper": return "Hyper"
    case "rex": return "Rex"
    default: return nil
    }
}

// What a click on this session opens, by name, or nil when there is nothing to
// open. A pane's app is one the focus code can drive.
func terminalName(_ s: Session) -> String? {
    if s.terminalWindowId.isEmpty || s.terminalApp.isEmpty { return terminalAppName(s.termProgram) }
    return ["cmux", "tmux", "Rex", "kitty"].contains(s.terminalApp) ? s.terminalApp : nil
}

// What shows the tab a process runs in, or nil when its terminal, told by its bundle id,
// cannot be asked. Terminal and Ghostty know the tty of each tab. cmux and kitty name the
// tab in the environment, and kitty only answers with Remote Control on.
func showTabCommand(in app: String, at path: String, tty: String?, variable: (String) -> String?) -> [String]? {
    func script(_ show: String, _ tab: String) -> [String] {
        ["osascript", "-e", "on run argv", "-e", "tell application id \"\(app)\"", "-e", show, "-e", "activate", "-e", "end tell", "-e", "end run", tab]
    }
    switch app {
    case "com.apple.Terminal":
        return tty.map { script("""
            set wanted to first window whose tty of tabs contains item 1 of argv
            set selected of (first tab of wanted whose tty is item 1 of argv) to true
            set miniaturized of wanted to false
            set index of wanted to 1
            """, $0) }
    case "com.mitchellh.ghostty":
        return tty.map { script("focus (first terminal whose tty is item 1 of argv)", $0) }
    case "com.cmuxterm.app":
        guard let id = variable("CMUX_SURFACE_ID"), UUID(uuidString: id) != nil else { return nil }
        return script("focus terminal id (item 1 of argv)", id)
    case "net.kovidgoyal.kitty":
        guard let id = variable("KITTY_WINDOW_ID").flatMap({ Int($0) }), let socket = variable("KITTY_LISTEN_ON"), socket.hasPrefix("unix:") else { return nil }
        return [path + "/Contents/MacOS/kitten", "@", "--to=" + socket, "focus-window", "--match=id:\(id)"]
    default: return nil
    }
}

// The tmux client used last, from `tmux list-clients` lines of "activity pid".
func tmuxClient(_ listing: String) -> Int32? {
    listing.split(separator: "\n").compactMap { line -> (Int, Int32)? in
        let parts = line.split(separator: " ")
        guard parts.count == 2, let activity = Int(parts[0]), let pid = Int32(parts[1]) else { return nil }
        return (activity, pid)
    }.max { $0.0 < $1.0 }?.1
}

// The tmux pane a process runs in, from `tmux list-panes` lines of "id pid" and
// the process with everything above it.
func tmuxPane(_ listing: String, holding ancestors: [Int32]) -> String? {
    for line in listing.split(separator: "\n") {
        let parts = line.split(separator: " ")
        if parts.count == 2, let pid = Int32(parts[1]), ancestors.contains(pid) { return String(parts[0]) }
    }
    return nil
}

// Rex's command line tool. It ships inside the app's support folder and is on
// no PATH.
let rexCLI = NSHomeDirectory() + "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"

// Asks Rex for the session that holds a pane, or nil for anything but a full
// block id: the value comes from a state file and must never read as an option.
func rexInspectCommand(_ pane: String) -> [String]? {
    guard pane.range(of: "^block:[0-9a-f-]+\\z", options: .regularExpression) != nil else { return nil }
    return [rexCLI, "session", "inspect", pane, "--autostart=false", "--json"]
}

// Rex runs its terminals itself, so a process in one has no app above it, only this.
func isRexServer(_ path: String) -> Bool { path.hasSuffix("/Rex Server.app/Contents/MacOS/rex") }

// For a session that does not say which pane it is in: every pane, one id per line,
// and then what runs in one. Rex answers with names and process ids, never arguments.
let rexPanesCommand = [rexCLI, "block", "ls", "-A", "-q", "--short=false", "--autostart=false"]
func rexProcessCommand(_ pane: String) -> [String]? {
    rexInspectCommand(pane) == nil ? nil : [rexCLI, "block", "call", "-b", pane, "process", "--autostart=false"]
}
// Whether the program Rex started there is one of these.
func rexPane(_ running: String, holds inside: ArraySlice<Int32>) -> Bool {
    struct Reply: Decodable {
        struct Program: Decodable { let pid: Int32 }
        let child: Program?
    }
    guard let child = (try? JSONDecoder().decode(Reply.self, from: Data(running.utf8)))?.child else { return false }
    return inside.contains(child.pid)
}
// A process and those above it as far as Rex's server, or nil when it is not in Rex.
func insideRex(_ ancestors: [Int32], path: (Int32) -> String? = Processes.path) -> ArraySlice<Int32>? {
    ancestors.firstIndex { path($0).map(isRexServer) == true }.map { ancestors[..<$0] }
}
// The pane they run in; `run` asks Rex. A Rex that hangs is not asked about every tab.
func rexPane(holding inside: ArraySlice<Int32>, run: ([String]) -> String) -> String? {
    let end = Date() + 2
    for pane in run(rexPanesCommand).split(separator: "\n").map(String.init) where Date() < end {
        if let command = rexProcessCommand(pane), rexPane(run(command), holds: inside) { return pane }
    }
    return nil
}

// Shows a pane's tab in the Rex window, from what `rexInspectCommand` printed.
// `rex focus` is not enough: it moves the server's idea of the active tab, which
// the window does not follow. Rex allows this one only with Remote Control on.
func rexShowCommand(_ pane: String, inspected: String) -> [String]? {
    struct Reply: Decodable {
        struct Client: Decodable {
            struct Info: Decodable { let kind: String? }
            struct Principal: Decodable { let transport: String? }
            let client_id: String
            let info: Info?
            let principal: Principal?
        }
        struct Window: Decodable {
            struct Layer: Decodable { let blocks: [Block]? }
            struct Block: Decodable { let block_id: String }
            let window_id: String
            let layers: [Layer]?
        }
        let session_id: String
        let windows: [Window]
        let clients: [Client]?
    }
    guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(inspected.utf8)),
          let window = reply.windows.first(where: { w in
              (w.layers ?? []).contains { ($0.blocks ?? []).contains { $0.block_id == pane } }
          }) else { return nil }
    // The app on this Mac, not a paired phone. Without one Rex picks the only app.
    let app = reply.clients?.first { $0.info?.kind == "app" && $0.principal?.transport == "unix" }
    return [rexCLI, "--autostart=false"] + (app.map { ["-C", $0.client_id] } ?? [])
        + ["do", "session.select", "session_id=" + reply.session_id, "window_id=" + window.window_id]
}

enum SessionRules {
    // How long a pidless file must sit idle before it is retired. The caps
    // that turn a state idle live with the reading, which owns that meaning.
    static let idleReapAfter: TimeInterval = 900 // 15 minutes for files without a pid

    // How long every session must sit idle before the bot gets out of the way.
    static let idleQuitAfter: TimeInterval = 300 // 5 minutes

    // Has Pi been open but doing nothing for idleQuitAfter? Nothing working or
    // waiting, and no file written since then. No files at all is not this
    // rule's call: the no-Pi rule in checkLifecycle handles it. `since` is
    // when the user last asked for the bot: opening the app by hand must give a
    // full wait, not hide at once over idle time that passed before.
    static func idleLongEnough(_ sessions: [Session], now: Double, since: Double = 0) -> Bool {
        guard let newest = sessions.map(\.ts).max() else { return false }
        for s in sessions where SessionReading.priority(of: SessionReading.effectiveState(state: s.state, ts: s.ts, now: now)) > 0 {
            return false
        }
        return now - max(newest, since) >= idleQuitAfter
    }

    // In the notch bar an idle bot only hides, so the mouse can still find it.
    // The menu bar has nothing to find: there the app quits, and the extension
    // relaunches it on the next run or prompt. Nothing relaunches it for Claude
    // Code, Codex, OpenCode or Antigravity, so while it follows one of them it stays and only hides.
    enum Presence { case show, hide, quit }
    static func presence(open: Bool, idle: Bool, inNotch: Bool, followsOthers: Bool) -> Presence {
        if !open && !followsOthers { return .quit }
        return !idle ? .show : inNotch || followsOthers ? .hide : .quit
    }

    // Kernel start times and the extension's whole-second timestamp can differ
    // by a fraction of a second, so a reused pid has to start clearly after the
    // write before the file is retired on that evidence alone.
    static let pidStartTolerance: Double = 5

    // Does the file still belong to a live Pi process? A live session stops
    // refreshing its file while it idles, so age alone must never retire a
    // file with a usable pid; without a pid, age is the only signal left.
    // A live pid is not enough by itself: macOS reuses pids, and a reused one
    // would pin a dead session forever. A process that started after the file
    // was written cannot be the Pi that wrote it.
    static func shouldReap(state: String, ts: Double, pid: Int32, processAlive: Bool,
                           processStart: Double?, now: Double) -> Bool {
        if pid > 0 {
            guard processAlive else { return true }
            // A file with no timestamp is corrupt, not evidence of reuse.
            // A process cannot start in the future: after a backward clock
            // step the kernel start time is ahead of the file, and that is not
            // evidence that the pid was reused.
            if let start = processStart, ts > 0, start <= now, start > ts + pidStartTolerance { return true }
            return false
        }
        return SessionReading.effectiveState(state: state, ts: ts, now: now) == "idle" && abs(now - ts) > idleReapAfter
    }

    // A file about to be retired announces nothing: the deletion is the event,
    // not a state change. This gate keeps a staleness timeout or a reused pid
    // from sounding like a finished turn.
    static func cueToPlay(_ reading: Reading, reaped: Bool) -> Cue? {
        reaped ? nil : reading.cue
    }

    // Is that process still running?
    static func processAlive(_ pid: Int32) -> Bool {
        if pid <= 0 { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    // When the process behind a pid started, in unix seconds, or nil when the
    // pid is gone or the kernel will not answer. Paired with the file's own
    // timestamp, this is what tells a live Pi from a reused pid.
    static func processStartTime(_ pid: Int32) -> Double? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Double(info.pbi_start_tvsec)
    }

    // The process that started this one. The short form also answers for other
    // users' processes: Terminal starts each shell through root's `login`.
    static func parentPid(_ pid: Int32) -> Int32? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(info.pbsi_ppid)
    }

    // The process itself, then each one above it.
    static func ancestors(_ pid: Int32) -> [Int32] { Array(sequence(first: pid, next: parentPid).prefix(16)) }

    // Installed and not turned off. Never nothing while something is installed:
    // a bot that follows nothing would only leave.
    static func followed(installed: Set<SessionSource>, hidden: Set<SessionSource>) -> Set<SessionSource> {
        installed.isSubset(of: hidden) ? installed : installed.subtracting(hidden)
    }

    // MARK: files

    // The state files the extension wrote.
    private static var missing: Set<String> = [] // said once, until it is back: this is asked on every tick
    static func stateFileNames(stateDir: String, logPath: String = logFilePath) -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: stateDir) else {
            if missing.insert(stateDir).inserted { logEvent(level: "warn", source: "app", event: "state-dir-unreadable", to: logPath) }
            return []
        }
        missing.remove(stateDir)
        return files.filter { $0.hasSuffix(".json") }
    }

    // Reads the state directory. Only files whose mtime changed are parsed
    // again; ids whose file vanished come back in `removed`.
    static func loadSessions(stateDir: String, mtimes: inout [String: Date],
                             parse: ([String: Any], String) -> Session? = { Session(json: $0, id: $1) }) -> (sessions: [String: Session], removed: [String]) {
        let files = stateFileNames(stateDir: stateDir)
        let present = Set(files)
        var removed: [String] = []
        for key in Array(mtimes.keys) where !present.contains(key) {
            mtimes[key] = nil
            removed.append(String(key.dropLast(5)))
        }
        var loaded: [String: Session] = [:]
        for f in files {
            let full = (stateDir as NSString).appendingPathComponent(f)
            guard let m = fileAttributes(full)?[.modificationDate] as? Date else { continue }
            if mtimes[f] == m { continue }
            mtimes[f] = m
            guard let data = smallFile(full) else {
                logEvent(level: "warn", source: "app", event: "state-file-unreadable", ["file": f])
                continue
            }
            guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                logEvent(level: "warn", source: "app", event: "state-file-unparsed", ["file": f])
                continue
            }
            let id = String(f.dropLast(5)) // the name ".json" has no extension
            if let s = parse(o, id) { loaded[s.id] = s }
        }
        return (loaded, removed)
    }
}
