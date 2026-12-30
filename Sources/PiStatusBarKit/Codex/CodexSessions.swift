import Foundation
import Darwin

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
    // seconds, their logs each time.
    func sessions(now: Double) -> [Session] {
        if now - lookedAt >= 2 || now < lookedAt {
            lookedAt = now
            found = processes(root)
            let open = Set(found.flatMap(\.logs))
            logs = logs.filter { open.contains($0.key) }
        }
        readNames()
        return found.flatMap { p -> [Session] in
            let own = p.logs.map { read($0, p, now: now) }.filter(\.isSession)
            if p.hasTerminal {
                // A CLI shows one session at a time: the last one used.
                guard let log = own.max(by: { $0.startedAt < $1.startedAt }) else {
                    // A script has no session before its log; it is gone or has one soon.
                    return p.logs.isEmpty && p.isSession && now - p.start >= 3 ? [Session(codex: nil, in: p, name: "", now: now)] : []
                }
                return [Session(codex: log, in: p, name: names[log.id] ?? "", now: now)]
            }
            return own.map { Session(codex: $0, in: p, name: names[$0.id] ?? "", now: now) }
        }
    }

    func forget() { (logs, found, lookedAt) = ([:], [], 0) }

    private func read(_ path: String, _ p: CodexProcess, now: Double) -> CodexLog {
        var log = logs[path] ?? CodexLog(path: path)
        log.update()
        if let asked = log.asked, hasStarted(p.pid, asked) { log.wasAnswered() }
        logs[path] = log
        note(log, now: now)
        return log
    }

    // Codex names its threads by itself, in one list that only grows: the last name counts.
    private func readNames() {
        let path = root + "/session_index.jsonl"
        guard let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date, date != namesDate,
              let text = FileManager.default.contents(atPath: path) else { return }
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
        (limits, limitsAt) = (Self.current(new.all, now: now), new.at)
    }

    // One whose time has passed is empty again until the next prompt starts it.
    private static func current(_ limits: [PlanLimit], now: Double) -> [PlanLimit] {
        limits.map { ($0.resetsAt ?? .infinity) <= now ? PlanLimit(kind: $0.kind, percent: 0, resetsAt: nil) : $0 }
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
        let next = Self.current(limits, now: now)
        guard next != limits else { return }
        let kinds = zip(limits, next).filter { $0 != $1 }.map(\.0.kind)
        limits = next
        wasReset(kinds)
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
        pids(PROC_UID_ONLY, getuid()).filter { name($0) == "codex" }.compactMap { pid in
            guard let info = info(pid) else { return nil }
            let files = openFiles(pid)
            return CodexProcess(pid: pid, start: start(info), hasTerminal: info.e_tdev != UInt32.max, cwd: folder(pid),
                                logs: Set(files.filter { $0.hasPrefix(root + "/sessions/") && $0.hasSuffix(".jsonl") }).sorted(), // it can hold one twice
                                isSession: files.contains { $0.hasPrefix(root + "/thread-writer-locks/") })
        }
    }

    // Whether Codex has started a command since then. It runs them itself, next to
    // helpers of its own.
    // shortcut: the app runs all its sessions in one program, so a command in one
    // can hide that another waits for you, until that command ends.
    static func hasStartedCommand(_ pid: Int32, since: Double) -> Bool {
        pids(PROC_PPID_ONLY, UInt32(pid)).contains { child in
            guard let info = info(child), start(info) >= since - 0.5 else { return false }
            let name = name(child)
            return !name.hasPrefix("codex") && name != "node_repl"
        }
    }

    private static func pids(_ kind: Int32, _ value: UInt32) -> [Int32] {
        var list = [Int32](repeating: 0, count: 4096)
        let bytes = proc_listpids(UInt32(kind), value, &list, Int32(list.count * MemoryLayout<Int32>.size))
        return list.prefix(max(0, Int(bytes)) / MemoryLayout<Int32>.size).filter { $0 > 0 }
    }

    private static func name(_ pid: Int32) -> String {
        var name = [CChar](repeating: 0, count: 64)
        return proc_name(pid, &name, 64) > 0 ? String(cString: name) : ""
    }

    private static func info(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }
    private static func start(_ info: proc_bsdinfo) -> Double { Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6 }

    private static func folder(_ pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        return text(&info.pvi_cdir.vip_path)
    }

    private static func openFiles(_ pid: Int32) -> [String] {
        let each = MemoryLayout<proc_fdinfo>.stride
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: max(0, Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0))) / each)
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * each))
        return list.prefix(max(0, Int(bytes)) / each).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) }.compactMap { file in
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            return text(&info.pvip.vip_path)
        }
    }

    // The kernel's fixed field of characters.
    private static func text<T>(_ field: inout T) -> String {
        withUnsafeBytes(of: &field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
