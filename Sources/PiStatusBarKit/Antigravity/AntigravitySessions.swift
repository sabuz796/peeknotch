import Cocoa

// Antigravity's sessions, next to the others'. A running Antigravity holds a lock
// named after each session it has open, so the app looks which ones the CLI and the
// app hold, and reads in Antigravity's own files what those sessions do.
// shortcut: the files are undocumented and as of CLI 1.6 and app 2.43; one of another
// make shows a CLI without its session, or an app without any, until this follows.
let antigravityAppID = "com.google.antigravity"

struct AntigravityProcess {
    let pid: Int32, start: Double, isApp: Bool
    var cwd = "", open: [String] = [] // the ids of its sessions
}

final class AntigravitySessions {
    static let homes = ["antigravity", "antigravity-cli"] // the app's, and the CLI's
    var root = antigravityDir
    var processes: (String) -> [AntigravityProcess] = AntigravityProcess.running
    private var found: [AntigravityProcess] = [], lookedAt = 0.0
    // As last read, with the files' dates then: each home's list, and each session's steps.
    private var lists: [String: (dates: [Int], ids: [String], turns: [String: AntigravityTurn])] = [:]
    private var steps: [String: (dates: [Int], now: AntigravitySteps)] = [:]

    var isOpen: Bool { !found.isEmpty }

    // Every session that is open now. Which programs run is looked up every two
    // seconds, their files only after Antigravity wrote to them.
    func sessions(now: Double) -> [Session] {
        if now - lookedAt >= 2 || now < lookedAt {
            lookedAt = now
            found = processes(root)
            let open = Set(found.flatMap(\.open))
            steps = steps.filter { open.contains(($0.key as NSString).lastPathComponent) }
        }
        for isApp in [true, false] { readList(of: home(isApp), found.filter { $0.isApp == isApp }.flatMap(\.open)) }
        return found.flatMap { p -> [Session] in
            let all = p.open.compactMap { id -> AntigravityTurn? in
                var turn = lists[home(p.isApp)]?.turns[id]
                turn?.steps = readSteps(home(p.isApp) + "/conversations/" + id)
                return turn
            }
            // An agent it started can ask too, or one that agent started.
            let byID = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
            let waiting = Set(all.filter { $0.isWorking && $0.steps.isWaiting }.flatMap { sequence(first: $0) { byID[$0.parent] }.prefix(16).map(\.id) })
            let own = all.filter { turn in
                // An agent opened by itself is a session. The app stays open for days;
                // what it did before is no open session.
                (turn.parent.isEmpty || turn.parent == turn.id || !p.open.contains(turn.parent))
                    && (!p.isApp || turn.isWorking || turn.inBackground || turn.asked >= max(p.start, now - 86400))
            }
            if own.isEmpty, !p.isApp { return abs(now - p.start) >= 3 ? [Session(antigravity: nil, in: p, isWaiting: false, now: now)] : [] }
            return own.map { Session(antigravity: $0, in: p, isWaiting: waiting.contains($0.id), now: now) }
        }
    }

    func forget() { (found, lookedAt, lists, steps) = ([], 0, [:], [:]) }

    private func home(_ isApp: Bool) -> String { root + "/" + Self.homes[isApp ? 0 : 1] }

    // Without the file, or without a row, there is no session. One that cannot be read
    // now is as it was, and read at the next look.
    private func readList(of home: String, _ ids: [String]) {
        let file = home + "/conversation_summaries.db", dates = Self.dates([file, file + "-wal"])
        guard !ids.isEmpty, dates != lists[home]?.dates || ids != lists[home]?.ids else { return }
        func time(_ column: String) -> String { "(julianday(\(column)) - 2440587.5) * 86400000" } // in ms, as Database reads it
        guard let turns = dates[0] == 0 ? [] : Database(settled: file)?.rows("""
            SELECT title, workspace_uris, parent_conversation_id, status, not_fully_idle, \(time("last_user_input_time")), \(time("last_modified_time")), conversation_id
            FROM conversation_summaries WHERE conversation_id IN (\(ids.map { _ in "?" }.joined(separator: ",")))
            """, ids, { row in
            AntigravityTurn(id: row.text(7), title: row.text(0), cwd: AntigravityTurn.folder(row.text(1)), parent: row.text(2),
                            isWorking: !["", "CASCADE_RUN_STATUS_IDLE", "CASCADE_RUN_STATUS_UNSPECIFIED"].contains(row.text(3)),
                            inBackground: row.number(4) != 0, asked: row.seconds(5), changed: row.seconds(6))
        }) else { return }
        lists[home] = (dates, ids, Dictionary(turns.map { ($0.id, $0) }) { first, _ in first })
    }

    private func readSteps(_ path: String) -> AntigravitySteps {
        let file = path + ".db", id = (path as NSString).lastPathComponent
        let log = ((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent + "/brain/\(id)/.system_generated/logs/transcript.jsonl"
        let dates = Self.dates([file, file + "-wal", log])
        if dates != steps[path]?.dates, let new = Self.steps(in: file, log: log) { steps[path] = (dates, new) }
        return steps[path]?.now ?? AntigravitySteps()
    }

    // Seconds and the part behind them for each, 0 without the file. Asked for every
    // session at every look, so without FileManager, which reads much more.
    private static func dates(_ files: [String]) -> [Int] {
        files.flatMap { file -> [Int] in
            var info = stat()
            return stat(file, &info) == 0 ? [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec] : [0, 0]
        }
    }

    private static func steps(in file: String, log: String) -> AntigravitySteps? {
        guard let last = Database(settled: file)?.rows("SELECT idx, status FROM steps ORDER BY idx DESC LIMIT 200", [], { ($0.int(0), $0.int(1)) }) else { return nil }
        var steps = AntigravitySteps(isWaiting: last.contains { $0.1 == Step.waiting }, wasStopped: last.first?.1 == Step.stopped)
        // The newest one that runs: an older one can be a server left on. While it writes
        // its next reply, it uses none.
        if last.first?.1 != Step.writing, let running = last.first(where: { [Step.running, Step.waiting].contains($0.1) })?.0 {
            steps.label = AntigravityTurn.label(tool(at: running, in: log))
        }
        return steps
    }

    private enum Step { static let running = 2, stopped = 6, writing = 8, waiting = 9 }

    // The log names a reply's tools as they start; each is a step after that reply.
    // Only the names are taken from it. One that writes a long file is a long line.
    static func tool(at step: Int, in log: String) -> String {
        var info = stat()
        guard stat(log, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return "" }
        let size = Int(info.st_size)
        for length in [256 * 1024, 8 * 1024 * 1024] {
            for line in ClaudeActivity.lines(of: log, from: size - length).split(separator: 10).reversed() where line.range(of: Data("\"tool_calls\"".utf8)) != nil {
                guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let reply = record["step_index"] as? Int, reply >= 0, reply < step,
                      let calls = record["tool_calls"] as? [[String: Any]], !calls.isEmpty else { continue }
                return calls[min(step - reply, calls.count) - 1]["name"] as? String ?? ""
            }
            if size <= length { break }
        }
        return ""
    }
}

struct AntigravitySteps { var isWaiting = false, wasStopped = false, label = "" }

// What the files say of one session.
struct AntigravityTurn {
    let id, title, cwd, parent: String
    var isWorking = false, inBackground = false
    let asked, changed: Double // its last prompt, and the last change
    var steps = AntigravitySteps()

    // ["file:///w/my%20shop"]
    static func folder(_ list: String) -> String {
        let all = (try? JSONSerialization.jsonObject(with: Data(list.utf8))) as? [String] ?? []
        return all.first.flatMap(URL.init(string:)).flatMap { $0.isFileURL ? $0.path : nil } ?? ""
    }

    // Claude's words for the same work. Some tools have another name in the app.
    static let names = [
        "run_command": "Bash", "send_command_input": "Bash", "command_status": "Bash", "read_file": "Read", "view_file": "Read",
        "write_file": "Write", "write_to_file": "Write", "edit_file": "Edit", "replace_file_content": "Edit", "multi_replace_file_content": "Edit",
        "grep_search": "Grep", "find_by_name": "Glob", "list_dir": "Glob", "search_web": "WebSearch", "read_url_content": "WebFetch",
        "invoke_subagent": "Agent", "browser_subagent": "mcp__browser"]
    static func label(_ tool: String) -> String { tool.isEmpty ? "" : ClaudeActivity.label(names[tool] ?? "mcp__" + tool) }
}

extension Session {
    init(antigravity turn: AntigravityTurn?, in p: AntigravityProcess, isWaiting: Bool, now: Double) {
        let state: String, label: String
        // A server left on is no work; the same limit as Claude's.
        let inBackground = turn.map { $0.inBackground && now - $0.changed < Self.backgroundCap } ?? false
        switch turn {
        case _? where isWaiting: (state, label) = ("permission", "Awaiting input")
        case let turn? where turn.isWorking: (state, label) = (turn.steps.label.isEmpty ? "thinking" : "tool", turn.steps.label)
        case _? where inBackground: (state, label) = ("tool", "Running in background")
        case let turn?: (state, label) = (turn.asked == 0 || turn.steps.wasStopped || turn.inBackground ? "idle" : "done", "")
        case nil: (state, label) = ("idle", "")
        }
        let cwd = turn.map(\.cwd).flatMap { $0.isEmpty ? nil : $0 } ?? p.cwd
        self.init(json: ["state": state, "label": label, "sessionName": turn?.title ?? "", "cwd": cwd, "project": (cwd as NSString).lastPathComponent,
                         "pid": p.pid, "startedAt": turn?.asked ?? 0,
                         "ts": turn?.isWorking == true || inBackground || isWaiting ? now : min(now, max(turn?.changed ?? 0, p.start))],
                  id: "antigravity-" + (turn?.id ?? String(p.pid)))
        source = p.isApp ? .antigravityApp : .antigravityCLI
    }
}

extension AntigravityProcess {
    // What `agy` does without a session on the screen.
    private static let commands: Set<String> = [
        "acp", "agent", "agents", "changelog", "conversations", "help", "install", "login", "logout", "mcp",
        "mic-serve", "models", "plugin", "plugins", "remote-control", "server", "update", "usage"]
    private static let options: Set<String> = ["p", "print", "prompt", "hub"]

    static func running(root: String) -> [AntigravityProcess] {
        Processes.all().compactMap { pid in
            let isApp = Processes.name(pid) == "language_server"
            guard isApp || Processes.name(pid) == "agy", let info = Processes.info(pid) else { return nil }
            if !isApp, !Processes.hasTerminal(info) || Processes.firstArgument(pid).map(commands.contains) == true || Processes.hasOption(pid, options) { return nil }
            let home = Processes.real("\(root)/\(AntigravitySessions.homes[isApp ? 0 : 1])"), locks = home + "/presence/", files = Processes.openFiles(pid)
            // Other editors have a program of that name too.
            guard !isApp || files.contains(where: { $0.hasPrefix(home + "/") }) else { return nil }
            let open = files.filter { $0.hasPrefix(locks) && $0.hasSuffix(".lock") }
                .compactMap { UUID(uuidString: String($0.dropFirst(locks.count).dropLast(5)))?.uuidString.lowercased() } // never a path
            return AntigravityProcess(pid: pid, start: Processes.start(info), isApp: isApp, cwd: isApp ? "" : Processes.folder(pid), open: Set(open).sorted())
        }
    }
}
