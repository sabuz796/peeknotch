import Cocoa

// OpenCode's sessions, next to the others'. One server in the background does the
// work for the CLI and for the app, and writes it all to one database. So the app
// looks which of the two is open, and reads there what their sessions do.
// shortcut: the database is undocumented and as of OpenCode 2; one of another make
// shows a CLI without its session, move to the server's own API if that happens often.
let openCodeAppID = "ai.opencode.desktop"

struct OpenCodeProcess {
    enum Kind { case cli, app, server }
    let pid: Int32, start: Double, kind: Kind
    var cwd = ""
}

final class OpenCodeSessions {
    var root = openCodeDir, tabsPath = openCodeTabsPath
    var processes: () -> [OpenCodeProcess] = OpenCodeProcess.running
    var runsCommand: ([Int32], Double) -> Bool = OpenCodeProcess.runsCommand
    private var found: [OpenCodeProcess] = [], lookedAt = 0.0
    private var database: Database?, version: Double?
    private var turns: [OpenCodeTurn] = []
    private var tabs: [String: Set<String>] = [:], tabsDate: Date?
    private var isInApp: [String: Bool] = [:] // where a session was last at work
    private var ranAt: [String: Double] = [:] // when a tool's command was last seen running

    // The one to ask for the limits; none while OpenCode is closed.
    var server: Int32? { found.first { $0.kind == .server }?.pid }

    // Every session that is open now. Which programs run is looked up every two
    // seconds, the database only after OpenCode wrote to it.
    func sessions(now: Double) -> [Session] {
        var isNew = false
        if now - lookedAt >= 2 || now < lookedAt {
            (lookedAt, isNew) = (now, true)
            found = processes()
        }
        guard found.contains(where: { $0.kind != .server }) else {
            let last = lookedAt
            forget()
            lookedAt = last // not now: this is asked more often than every two seconds
            return []
        }
        isNew = readTabs() || isNew
        database = database ?? Database(path: root + "/opencode.db")
        if let database, let current = database.version, isNew || current != version, let new = read(database, now: now) {
            (turns, version) = (new, current)
            let calls = Set(new.flatMap(\.tools).map(\.id))
            ranAt = ranAt.filter { calls.contains($0.key) }
        }
        let roots = found.filter { $0.kind != .app }.map(\.pid), app = found.first { $0.kind == .app }
        var open: [Session] = [], used: Set<Int32> = []
        for turn in turns {
            let cli = found.last { $0.kind == .cli && tabs[$0.cwd]?.contains(turn.id) == true && (turn.isWorking || turn.busy >= $0.start) }
            if cli != nil {
                isInApp[turn.id] = false
            } else if turn.isWorking {
                isInApp[turn.id] = true
            } else if isInApp[turn.id] == nil {
                isInApp[turn.id] = !tabs.values.contains { $0.contains(turn.id) }
            }
            guard let p = cli ?? (isInApp[turn.id] == true ? app : nil), turn.isWorking || turn.busy >= p.start else { continue }
            used.insert(p.pid)
            open.append(Session(openCode: turn, in: p, isWaiting: isWaiting(turn, roots, now: now), now: now))
        }
        // Open, and nothing asked yet.
        let quiet = found.filter { $0.kind == .cli && !used.contains($0.pid) && now - $0.start >= 3 }
        return open + quiet.map { Session(openCode: nil, in: $0, isWaiting: false, now: now) }
    }

    func forget() {
        (found, lookedAt, database, version, turns, tabs, tabsDate, isInApp, ranAt) = ([], 0, nil, nil, [], [:], nil, [:], [:])
    }

    // OpenCode writes down that a tool runs, but not that it asks first. What works
    // on a file takes no time, so one that does is a question. So is a command
    // that is not there.
    // shortcut: a command in one session can hide that another waits, until it
    // ends, and a question before a web page or an MCP tool is not seen.
    private func isWaiting(_ turn: OpenCodeTurn, _ roots: [Int32], now: Double) -> Bool {
        turn.tools.contains { tool in
            guard tool.isRunning else { return false }
            switch tool.name {
            case "question": return true
            case "edit", "write", "read", "patch", "apply_patch": return now - tool.since >= 1.5
            case "shell", "bash":
                if runsCommand(roots, tool.since) { ranAt[tool.id] = now }
                return now - max(tool.since, ranAt[tool.id] ?? 0) >= 1.5
            default: return false
            }
        }
    }

    // MARK: reading

    // Which sessions the CLI has as tabs, by folder. It stays there after the CLI
    // is closed. True when it changed.
    private func readTabs() -> Bool {
        guard let date = fileAttributes(tabsPath)?[.modificationDate] as? Date, date != tabsDate,
              let data = smallFile(tabsPath),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        tabsDate = date
        tabs = ((file["cwd"] as? [String: Any]) ?? [:]).mapValues { folder in
            Set((((folder as? [String: Any])?["tabs"] as? [[String: Any]]) ?? []).compactMap { $0["sessionID"] as? String })
        }
        return true
    }

    // The sessions in an open CLI's tabs, and with the app open those used since.
    private func read(_ db: Database, now: Double) -> [OpenCodeTurn]? {
        let ids = found.filter { $0.kind == .cli }.flatMap { tabs[$0.cwd] ?? [] }
        guard let list = try? JSONEncoder().encode(ids) else { return nil }
        // It stays open for days; what it did yesterday is no open session.
        let since = found.first { $0.kind == .app }.map { max($0.start, now - 86400) * 1000 } ?? .infinity
        let started = found.filter { $0.kind == .server }.map(\.start).min() ?? 0
        let jobs = db.rows("SELECT session_id, max(time_created) FROM job WHERE status = 'running' GROUP BY session_id") { ($0.text(0), $0.seconds(1)) }
        guard let jobs, var turns = db.rows("""
            SELECT id, directory, title, time_busy, time_idle, idle_outcome,
              (SELECT max(time_created, time_updated) FROM session_message WHERE session_id = s.id ORDER BY seq DESC LIMIT 1)
            FROM session_v2 s WHERE parent_id IS NULL AND time_archived IS NULL
              AND (id IN (SELECT value FROM json_each(?1)) OR time_updated >= ?2)
            """, [String(decoding: list, as: UTF8.self), since], { row in
            var turn = OpenCodeTurn(id: row.text(0), directory: row.text(1), title: row.text(2), busy: row.seconds(3), idle: row.seconds(4),
                                    wasStopped: row.text(5) == "interrupted")
            // What a server left behind when it ended is not at work.
            turn.isWorking = turn.busy > turn.idle && max(turn.busy, row.seconds(6)) >= started
            return turn
        }) else { return nil }
        turns.removeAll { $0.busy == 0 || $0.id.range(of: "^ses_[A-Za-z0-9]+$", options: .regularExpression) == nil }
        let running = Dictionary(jobs, uniquingKeysWith: max)
        for i in turns.indices {
            let id = turns[i].id
            turns[i].inBackground = running[id].map { $0 >= started } ?? false
            guard turns[i].isWorking else { continue }
            guard let last = db.rows("SELECT type, json_extract(\(data), '$.status') FROM session_message WHERE session_id = ? ORDER BY seq DESC LIMIT 1",
                                     [id], { ($0.text(0), $0.text(1)) }),
                  // Its own tools, and those of the agents it started: they can ask too.
                  let helpers = db.rows("SELECT id FROM session_v2 WHERE parent_id = ? AND time_busy > coalesce(time_idle, 0)", [id], { $0.text(0) }),
                  let tools = tools(db, of: id) else { return nil }
            turns[i].isCompacting = last.first.map { $0.0 == "compaction" && $0.1 != "completed" } ?? false
            turns[i].label = tools.last.map { OpenCodeTurn.label($0.name) } ?? ""
            turns[i].tools = tools
            for helper in helpers {
                guard let tools = self.tools(db, of: helper) else { return nil }
                turns[i].tools += tools
            }
        }
        return turns
    }

    private let data = Database.json("data")

    // Those of its newest reply that are not finished.
    private func tools(_ db: Database, of id: String) -> [OpenCodeTurn.Tool]? {
        db.rows("""
            SELECT message_id || ':' || ordinal, json_extract(\(data), '$.name'), json_extract(\(data), '$.state.status'),
              coalesce(json_extract(\(data), '$.time.ran'), time_created)
            FROM session_part WHERE session_id = ?1 AND type = 'tool'
              AND message_id = (SELECT id FROM session_message WHERE session_id = ?1 AND type = 'assistant' ORDER BY seq DESC LIMIT 1)
              AND json_extract(\(data), '$.state.status') IN ('streaming', 'running') ORDER BY ordinal
            """, [id]) { .init(id: $0.text(0), name: $0.text(1), isRunning: $0.text(2) == "running", since: $0.seconds(3)) }
    }
}

// What the database says of one session.
struct OpenCodeTurn {
    struct Tool { let id, name: String, isRunning: Bool, since: Double }
    let id, directory, title: String
    let busy, idle: Double // when its last turn began, and when it last ended
    let wasStopped: Bool
    var isWorking = false, isCompacting = false, inBackground = false
    var label = "", tools: [Tool] = []

    // Claude's words for the same work.
    static func label(_ tool: String) -> String {
        let names = ["shell": "Bash", "bash": "Bash", "read": "Read", "glob": "Glob", "grep": "Grep", "webfetch": "WebFetch",
                     "websearch": "WebSearch", "edit": "Edit", "patch": "Edit", "apply_patch": "Edit", "write": "Write",
                     "subagent": "Agent", "task": "Agent"]
        return ClaudeActivity.label(names[tool] ?? "mcp__" + tool)
    }
}

extension Session {
    init(openCode turn: OpenCodeTurn?, in p: OpenCodeProcess, isWaiting: Bool, now: Double) {
        let state: String, label: String
        // A server left on is no work; the same limit as Claude's.
        let inBackground = turn.map { $0.inBackground && now - $0.idle < Self.backgroundCap } ?? false
        switch turn {
        case let turn? where turn.isWorking && isWaiting: (state, label) = ("permission", "Awaiting input")
        case let turn? where turn.isWorking && turn.isCompacting: (state, label) = ("tool", "Shortening the chat")
        case let turn? where turn.isWorking: (state, label) = (turn.label.isEmpty ? "thinking" : "tool", turn.label)
        case _? where inBackground: (state, label) = ("tool", "Running in background")
        case let turn?: (state, label) = (turn.wasStopped || turn.inBackground ? "idle" : "done", "")
        case nil: (state, label) = ("idle", "")
        }
        let cwd = turn?.directory ?? p.cwd
        self.init(json: ["state": state, "label": label, "sessionName": turn?.title ?? "", "cwd": cwd, "project": (cwd as NSString).lastPathComponent,
                         "pid": p.pid, "startedAt": turn?.busy ?? 0,
                         "ts": turn?.isWorking == true || inBackground ? now : max(turn?.idle ?? 0, p.start)],
                  id: "opencode-" + (turn?.id ?? String(p.pid)))
        source = p.kind == .cli ? .openCodeCLI : .openCodeApp
        if let turn, p.kind == .app { appLink = URL(string: "opencode://session/" + turn.id) } // letters and digits, checked
    }
}

extension OpenCodeProcess {
    // The commands of the CLI that are no session. "mini" is one.
    private static let commands: Set<String> = [
        "upgrade", "update", "uninstall", "acp", "api", "debug", "auth", "mcp", "plugin", "models", "stats", "run", "session",
        "service", "reload", "machine", "pair", "serve", "web", "attach", "export", "import", "github", "agent"]

    static func running() -> [OpenCodeProcess] {
        let programs = Processes.all().compactMap { pid -> OpenCodeProcess? in
            guard ["opencode", "opencode-cli"].contains(Processes.name(pid)), let info = Processes.info(pid) else { return nil }
            guard Processes.hasTerminal(info) else { return OpenCodeProcess(pid: pid, start: Processes.start(info), kind: .server) }
            if let word = Processes.firstArgument(pid), commands.contains(word) { return nil }
            return OpenCodeProcess(pid: pid, start: Processes.start(info), kind: .cli, cwd: Processes.folder(pid))
        }
        return programs + NSRunningApplication.runningApplications(withBundleIdentifier: openCodeAppID).prefix(1).compactMap { app in
            Processes.info(app.processIdentifier).map { OpenCodeProcess(pid: app.processIdentifier, start: Processes.start($0), kind: .app) }
        }
    }

    // Whether a command that began since then still runs, anywhere below these.
    static func runsCommand(_ roots: [Int32], since: Double) -> Bool {
        var next = roots.flatMap(Processes.children)
        for _ in 0..<8 where !next.isEmpty {
            if next.contains(where: { pid in
                Processes.info(pid).map { Processes.start($0) >= since - 0.5 } == true && !Processes.name(pid).hasPrefix("opencode")
            }) { return true }
            next = next.flatMap(Processes.children)
        }
        return false
    }
}
