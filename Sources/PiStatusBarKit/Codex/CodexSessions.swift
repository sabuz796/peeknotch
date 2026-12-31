import Foundation

// Codex's sessions, next to Pi's and Claude's. Codex keeps no file that says who
// runs, but a running Codex holds the log of each of its sessions open. So the app
// looks for programs named codex, and reads the logs they hold.
let codexAppID = "com.openai.codex"

struct CodexProcess {
    let pid: Int32, start: Double
    let hasTerminal: Bool // the CLI; the app runs Codex without one
    let cwd: String
    let logs: [String]
    let isSession: Bool // also before its first prompt, when there is no log
    var isHelper = false // keeps the sessions of every terminal, in newer versions
}

final class CodexSessions {
    var root = codexDir
    var processes: (String) -> [CodexProcess] = CodexProcess.running
    var hasStarted: (Int32, Double) -> Bool = CodexProcess.hasStartedCommand
    private var found: [CodexProcess] = [], lookedAt = 0.0
    private var logs: [String: CodexLog] = [:]
    private var names: [String: String] = [:], namesDate: Date?

    var wasReset: ([PlanLimit.Kind]) -> Void = { _ in }
    private(set) var limits: [PlanLimit] = []
    private var limitsAt = 0.0, soughtAt = 0.0

    // Every session that is open now. Which programs run is looked up every two
    // seconds, their logs each time. Those hold the limits too, for when they show.
    func sessions(now: Double, withLimits: Bool = true) -> [Session] {
        if now - lookedAt >= 2 || now < lookedAt {
            lookedAt = now
            found = processes(root)
            let open = Set(found.flatMap(\.logs))
            logs = logs.filter { open.contains($0.key) }
        }
        readNames()
        var all = found.map { p in p.logs.map { read($0, p, now: now, withLimits: withLimits) }.filter(\.isSession) }
        giveToTabs(&all)
        return zip(found, all).flatMap { p, own -> [Session] in
            if p.hasTerminal {
                // A CLI shows one session at a time: the last one used.
                guard let log = own.max(by: { $0.usedAt < $1.usedAt }) else {
                    // A script has no session before its log; it is gone or has one soon.
                    return p.logs.isEmpty && p.isSession && now - p.start >= 3 ? [Session(codex: nil, in: p, name: "", now: now)] : []
                }
                return [Session(codex: log, in: p, name: names[log.id] ?? "", now: now)]
            }
            return own.map { Session(codex: $0, in: p, name: names[$0.id] ?? "", now: now) }
        }
    }

    // The helper's sessions, each to the tab it shows in. Codex does not say which that
    // is: one in the same folder, best one that has none yet, and the last one opened
    // before the session began. Those of a closed tab stay with the helper for a while,
    // so what was not used since a tab opened is not its, and without a tab there is no row.
    // shortcut: two tabs in one folder can be mixed up, read it when Codex says it.
    private func giveToTabs(_ all: inout [[CodexLog]]) {
        let tabs = found.indices.filter { found[$0].hasTerminal && found[$0].isSession && found[$0].logs.isEmpty }
        for helper in found.indices where found[helper].isHelper {
            let lent = all[helper].filter(\.isCLI)
            all[helper].removeAll(where: \.isCLI)
            // Older than every tab: opened again. Those take what is left.
            let first = tabs.map { found[$0].start }.min() ?? 0
            for log in lent.sorted(by: { ($0.madeAt < first ? 1 : 0, $0.madeAt) < ($1.madeAt < first ? 1 : 0, $1.madeAt) }) {
                func fit(_ tab: Int) -> (Int, Int, Int, Double) {
                    (found[tab].cwd == log.cwd ? 1 : 0, all[tab].isEmpty ? 1 : 0, found[tab].start <= log.madeAt ? 1 : 0, found[tab].start)
                }
                let could = tabs.filter { found[$0].start <= (found[$0].cwd == log.cwd ? max(log.madeAt, log.usedAt) : log.madeAt) }
                if let tab = could.max(by: { fit($0) < fit($1) }) { all[tab].append(log) }
            }
        }
    }

    func forget() { (logs, found, lookedAt) = ([:], [], 0) }

    private func read(_ path: String, _ p: CodexProcess, now: Double, withLimits: Bool) -> CodexLog {
        var log = logs[path] ?? CodexLog(path: path)
        log.update()
        if let asked = log.asked, hasStarted(p.pid, asked) { log.wasAnswered() }
        logs[path] = log
        if withLimits { note(log, now: now) }
        return log
    }

    // Codex names its threads by itself, in one list that only grows: the last name counts.
    private func readNames() {
        let path = root + "/session_index.jsonl"
        guard let date = fileAttributes(path)?[.modificationDate] as? Date, date != namesDate,
              let text = smallFile(path) else { return }
        namesDate = date
        for line in text.split(separator: 10) {
            guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let id = entry["id"] as? String, let name = entry["thread_name"] as? String else { continue }
            names[id.lowercased()] = name
        }
    }

    // MARK: limits

    // Codex writes them down with every reply, so there is nothing to ask, and
    // they are as fresh as its last one.
    private func note(_ log: CodexLog, now: Double) {
        guard let new = log.limits, new.at > limitsAt else { return }
        (limits, limitsAt) = (new.all, new.at)
        _ = PlanLimits.expire(&limits, now: now) // long past, and no news
    }

    func tickLimits(now: Double) {
        // None yet: the newest log has them, also with Codex closed.
        if limits.isEmpty, now - soughtAt >= 60 || now < soughtAt {
            soughtAt = now
            if let path = newestLog() {
                var log = CodexLog(path: path)
                log.update()
                note(log, now: now)
            }
        }
        let kinds = PlanLimits.expire(&limits, now: now)
        if !kinds.isEmpty { wasReset(kinds) }
    }

    func forgetLimits() { (limits, limitsAt, soughtAt) = ([], 0, 0) }

    // sessions/2026/12/30/rollout-<time>-<id>.jsonl, so the last name is the newest.
    private func newestLog() -> String? {
        var folder = root + "/sessions"
        for _ in 0..<3 {
            guard let last = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.filter({ Int($0) != nil }).max() else { return nil }
            folder += "/" + last
        }
        return (try? FileManager.default.contentsOfDirectory(atPath: folder))?.filter { $0.hasSuffix(".jsonl") }.max().map { folder + "/" + $0 }
    }
}

extension Session {
    init(codex log: CodexLog?, in p: CodexProcess, name: String, now: Double) {
        let state: String, label: String
        switch log {
        // A yes that is not needed after all starts the command at once.
        case let log? where log.isWorking && log.asked.map({ now - $0 >= 1.5 }) == true: (state, label) = ("permission", "Awaiting input")
        case let log? where log.isWorking: (state, label) = (log.label.isEmpty ? "thinking" : "tool", log.label)
        case let log?: (state, label) = (log.endedAt > 0 && !log.wasStopped ? "done" : "idle", "")
        case nil: (state, label) = ("idle", "")
        }
        let cwd = log?.cwd ?? p.cwd, isWorking = log?.isWorking ?? false
        // A live process that holds the log is what keeps a session fresh.
        let id = "codex-" + (p.hasTerminal ? String(p.pid) : log?.id ?? "")
        self.init(json: ["state": state, "label": label, "sessionName": name, "cwd": cwd, "project": (cwd as NSString).lastPathComponent,
                         "pid": p.pid, "startedAt": log?.startedAt ?? 0,
                         "ts": isWorking ? now : max(log?.endedAt ?? 0, p.start)], id: id)
        source = p.hasTerminal ? .codexCLI : .codexApp
        if let log, !p.hasTerminal { appLink = URL(string: "codex://threads/" + log.id) } // a UUID, never a path
    }
}

extension CodexProcess {
    // Every Codex of this user, with what it holds open in its folder.
    static func running(root: String) -> [CodexProcess] {
        let root = Processes.real(root)
        return Processes.all().filter { Processes.name($0) == "codex" }.compactMap { pid in
            guard let info = Processes.info(pid) else { return nil }
            let files = Processes.openFiles(pid)
            return CodexProcess(pid: pid, start: Processes.start(info), hasTerminal: Processes.hasTerminal(info), cwd: Processes.folder(pid),
                                logs: Set(files.filter { $0.hasPrefix(root + "/sessions/") && $0.hasSuffix(".jsonl") }).sorted(), // it can hold one twice
                                isSession: files.contains { $0.hasPrefix(root + "/thread-writer-locks/") || $0 == root + "/log/tui" },
                                isHelper: files.contains { $0.hasPrefix(root + "/app-server-daemon/") })
        }
    }

    // Whether Codex has started a command since then. It runs them itself, next to
    // helpers of its own.
    // shortcut: the app runs all its sessions in one program, so a command in one
    // can hide that another waits for you, until that command ends.
    static func hasStartedCommand(_ pid: Int32, since: Double) -> Bool {
        Processes.children(pid).contains { child in
            guard let info = Processes.info(child), Processes.start(info) >= since - 0.5 else { return false }
            let name = Processes.name(child)
            return !name.hasPrefix("codex") && name != "node_repl"
        }
    }
}
