import Foundation

// One Codex session, from the log Codex keeps of it (a "rollout"): whether a turn
// runs, with which tool, and what is left of the plan's limits. The log holds the
// conversation too; only the names, times and numbers below are taken from it.
// shortcut: the log is undocumented. When it changes, a session shows as idle
// or is missing until this follows.
struct CodexLog {
    let path: String
    private(set) var id = "", cwd = ""
    private(set) var isSession = false // someone's own, not a script or a helper of Codex
    private(set) var isCLI = false
    private(set) var startedAt = 0.0, endedAt = 0.0
    private(set) var isWorking = false
    private(set) var wasStopped = false // with Esc
    private(set) var limits: (at: Double, all: [PlanLimit])?
    private var asksUser = false // commands outside the sandbox: you, not Codex's own reviewer
    private var tools: [(call: String, label: String, asked: Double?)] = [] // running
    private var size = 0, read = 0

    init(path: String) { self.path = path }

    // Its id begins with the time it was made, in ms.
    var madeAt: Double { Double(UInt64(id.filter { $0 != "-" }.prefix(12), radix: 16) ?? 0) / 1000 }

    // When its last turn began, or when it ended, if the start is too far back to be read.
    var usedAt: Double { startedAt > 0 ? startedAt : endedAt }

    // The label of the tool that runs, empty while it only thinks.
    var label: String { tools.last?.label ?? "" }
    // When a command that needs a yes was asked for. The log does not say whether
    // the yes came: a command that starts does (CodexSessions).
    var asked: Double? { tools.last?.asked }
    mutating func wasAnswered() { for i in tools.indices { tools[i].asked = nil } }

    // Reads what is new, only when the file has grown.
    mutating func update() {
        guard let now = fileAttributes(path)?[.size] as? Int, now != size else { return }
        if now < size { self = CodexLog(path: path) }
        size = now
        if read > 0 { return take(ClaudeActivity.lines(of: path, from: read, whole: true)) }
        // The first line says whose it is; the last turn can start far from the end.
        guard let head = Self.firstLine(of: path) else { return }
        consume(head)
        var length = 256 * 1024
        while true {
            take(ClaudeActivity.lines(of: path, from: now - length))
            // shortcut: a turn that began further back than 64 MB shows as idle, read in parts when that happens.
            if startedAt > 0 || endedAt > 0 || length >= min(now, 64 * 1024 * 1024) { return }
            length *= 16
        }
    }

    // Up to the last whole line.
    private mutating func take(_ new: Data) {
        guard let end = new.lastIndex(of: 10) else { return }
        for line in new[...end].split(separator: 10) { consume(line) }
        read = size - (new.endIndex - 1 - end)
    }

    private static let marks = ["session_meta", "turn_context", "task_started", "task_complete", "turn_aborted", "token_count",
                                "custom_tool_call", "function_call"].map { Data("\"\($0)".utf8) }
    private static let time = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    // What a line is stands at its start; the rest can be long.
    static func isOne(of marks: [Data], _ line: Data) -> Bool {
        let head = line.prefix(300)
        return marks.contains { head.range(of: $0) != nil }
    }

    mutating func consume(_ line: Data) {
        guard Self.isOne(of: Self.marks, line),
              let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = record["payload"] as? [String: Any] else { return }
        let at = saneSeconds((record["timestamp"] as? String).flatMap { try? Self.time.parse($0) }?.timeIntervalSince1970)
        func seconds(_ key: String) -> Double { saneSeconds(payload[key]) }
        switch (record["type"] as? String, payload["type"] as? String) {
        case ("session_meta", _):
            guard id.isEmpty else { return }
            id = (payload["id"] as? String).flatMap(UUID.init(uuidString:))?.uuidString.lowercased() ?? ""
            cwd = payload["cwd"] as? String ?? ""
            isSession = !id.isEmpty && Self.isSession(payload)
            isCLI = Self.isCLI(payload)
        case ("turn_context", _):
            cwd = payload["cwd"] as? String ?? cwd
            asksUser = payload["approval_policy"] as? String != "never" && payload["approvals_reviewer"] as? String ?? "user" == "user"
        case (_, "task_started"):
            (startedAt, isWorking, wasStopped, tools) = (seconds("started_at") > 0 ? seconds("started_at") : at, true, false, [])
        case (_, "task_complete"), (_, "turn_aborted"):
            (endedAt, isWorking, tools) = (seconds("completed_at") > 0 ? seconds("completed_at") : at, false, [])
            wasStopped = payload["type"] as? String == "turn_aborted"
        case (_, "token_count"):
            if let new = Self.limits(payload["rate_limits"]) { limits = (at, new) }
        case (_, "custom_tool_call"), (_, "function_call"):
            guard let call = payload["call_id"] as? String, let name = payload["name"] as? String else { return }
            let input = payload["input"] as? String ?? payload["arguments"] as? String ?? ""
            let needsYes = asksUser && input.range(of: #"sandbox_permissions"?\s*:\s*"require_escalated""#, options: .regularExpression) != nil
            tools.append((call, Self.label(name, input), needsYes ? at : nil))
        case (_, "custom_tool_call_output"), (_, "function_call_output"):
            tools.removeAll { $0.call == payload["call_id"] as? String }
        default: return
        }
    }

    // Started in a terminal or in the desktop app. A helper's source is no text.
    static func isSession(_ meta: [String: Any]) -> Bool {
        guard meta["source"] is String else { return false }
        return isCLI(meta) || (meta["originator"] as? String)?.lowercased().contains("desktop") == true
    }
    // The helper of newer versions names another source, also for a terminal.
    private static func isCLI(_ meta: [String: Any]) -> Bool {
        meta["source"] as? String == "cli" || meta["originator"] as? String == "codex-tui"
    }

    // Codex often calls its tools from a small script; the first name in it says enough.
    private static func label(_ tool: String, _ input: String) -> String {
        var name = tool
        if tool == "exec", let call = input.range(of: #"(?<=\btools\.)\w+(?=\s*\()"#, options: .regularExpression) { name = String(input[call]) }
        switch name {
        case "exec", "exec_command", "write_stdin", "shell", "shell_command": return "Running command"
        case "apply_patch": return "Editing"
        case "view_image": return "Reading"
        case "web_search": return "Searching the web"
        default:
            if name.hasPrefix("web__") { return "Searching the web" }
            return name.contains("agent") ? "Running an agent" : ClaudeActivity.label(name)
        }
    }

    // nil when this answer names none, as for a model outside the plan.
    static func limits(_ value: Any?) -> [PlanLimit]? {
        guard let rates = value as? [String: Any], rates["limit_id"] as? String ?? "codex" == "codex" else { return nil }
        let all = ["primary", "secondary"].compactMap { key -> PlanLimit? in
            guard let window = rates[key] as? [String: Any], let minutes = (window["window_minutes"] as? NSNumber)?.doubleValue,
                  let used = (window["used_percent"] as? NSNumber)?.doubleValue, used.isFinite else { return nil }
            let kind: PlanLimit.Kind
            switch minutes { // some versions say 299 for 300
            case 290...310: kind = .codexSession
            case 10_000...10_100: kind = .codexWeekly
            case 40_000...45_000: kind = .codexMonthly
            default: return nil
            }
            let reset = saneSeconds(window["resets_at"])
            return PlanLimit(kind: kind, percent: min(100, max(0, used)), resetsAt: reset > 0 ? reset : nil)
        }
        return all.isEmpty ? nil : all
    }

    // MARK: the file

    private static func firstLine(of path: String) -> Data? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        var head = Data()
        while head.count < 4 * 1024 * 1024, let more = try? file.read(upToCount: 64 * 1024), !more.isEmpty {
            head.append(more)
            if let end = head.firstIndex(of: 10) { return head[..<end] }
        }
        return nil
    }
}
