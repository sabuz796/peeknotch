import Foundation

// What Claude is doing, from the end of its transcript: Claude writes a tool
// down as it starts, and its result when it ends; the same for what it leaves
// running in the background. Only the tool's name is used, to pick one of the
// labels below, and the background work's ids and times; nothing else is kept.
// shortcut: the transcript is undocumented. When it changes, the row says only
// that Claude is thinking, or idle with work in the background, as it did before.
final class ClaudeActivity {
    var root = claudeProjectDir
    private struct Transcript {
        let path: String
        var size = 0, label = ""
        var background = Background(), read = 0 // up to here
    }
    private var seen: [String: Transcript] = [:]

    // The label for a session, empty while it only thinks.
    func label(for session: String) -> String { read(session)?.label ?? "" }

    // Whether a command or an agent this process started still runs, though the turn is over.
    func inBackground(_ session: String, processStart: Double, now: Double) -> Bool {
        read(session)?.background.isRunning(processStart: processStart, now: now) ?? false
    }

    func forget(_ session: String) { seen[session] = nil }

    // The file is read again only when it has grown.
    private func read(_ session: String) -> Transcript? {
        guard let path = seen[session]?.path ?? find(session),
              let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int else {
            seen[session] = nil
            return nil
        }
        var t = seen[session] ?? Transcript(path: path)
        if t.size == size { return t }
        if size < t.size { t = Transcript(path: path) }
        t.label = Self.runningTool(inEnd: Self.lines(of: path, from: size - Self.endLength)).map(Self.label) ?? ""
        // Only what is new, up to the last whole line.
        let new = Self.lines(of: path, from: t.read > 0 ? t.read : size - Self.backgroundLength, whole: t.read > 0)
        if let end = new.lastIndex(of: 10) {
            t.background.read(new[...end])
            t.read = size - (new.endIndex - 1 - end)
        }
        t.size = size
        seen[session] = t
        return t
    }

    // In one of the project folders. The id is a UUID, so never a path.
    private func find(_ session: String) -> String? {
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return folders.lazy.map { "\(self.root)/\($0)/\(session).jsonl" }.first { FileManager.default.fileExists(atPath: $0) }
    }

    // shortcut: a tool whose own input is longer than this reads as thinking,
    // read further back when that shows.
    private static let endLength = 256 * 1024
    // shortcut: background work started further back than this, before the app
    // first saw the session, is missed.
    private static let backgroundLength = 4 * 1024 * 1024

    // The file from here on, without the line the start cuts in two.
    private static func lines(of path: String, from start: Int, whole: Bool = false) -> Data {
        guard let file = FileHandle(forReadingAtPath: path) else { return Data() }
        defer { try? file.close() }
        try? file.seek(toOffset: UInt64(max(0, start)))
        let data = (try? file.readToEnd()) ?? Data()
        return whole || start <= 0 ? data : data.firstIndex(of: 10).map { data[$0...] } ?? Data()
    }

    // Commands, agents and monitors that run on after the turn that started them.
    struct Background {
        private var started: [String: Double] = [:], ended: [String: Double] = [:]
        private static let marks = ["\"backgroundTaskId\"", "\"isAsync\"", "\"timeoutMs\"", "\"task_id\"", "<task-notification>"].map { Data($0.utf8) }
        private static let time = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

        mutating func read(_ lines: Data) {
            for line in lines.split(separator: 10) where Self.marks.contains(where: { line.range(of: $0) != nil }) {
                guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let at = (record["timestamp"] as? String).flatMap({ try? Self.time.parse($0) })?.timeIntervalSince1970 else { continue }
                switch record["type"] as? String {
                case "user":
                    guard let result = record["toolUseResult"] as? [String: Any] else { continue }
                    let agent = result["isAsync"] as? Bool == true ? result["agentId"] : nil
                    let monitor = result["timeoutMs"] != nil ? result["taskId"] : nil
                    if let id = (result["backgroundTaskId"] ?? agent ?? monitor) as? String { started[id] = at }
                    if let id = result["task_id"] as? String { ended[id] = at } // stopped
                case "queue-operation":
                    // Claude's note to itself that one ended. One without a status is only news from it.
                    guard record["operation"] as? String == "enqueue", let note = record["content"] as? String, note.contains("<status>"),
                          let id = note.range(of: "(?<=<task-id>)[^<]+", options: .regularExpression) else { continue }
                    ended[String(note[id])] = at
                default: continue
                }
            }
        }

        // Claude goes on by itself when one ends: a moment for that, or the
        // turn would look finished in between. Older ones died with their process.
        func isRunning(processStart: Double, now: Double) -> Bool {
            started.contains { id, start in start >= processStart && now < (ended[id] ?? .infinity) + 3 }
        }
    }

    // The newest tool of Claude's last message that has no result yet. Tools
    // started together share one message.
    static func runningTool(inEnd end: Data) -> String? {
        var finished: Set<String> = [], message: String?
        for line in end.split(separator: 10).reversed() {
            // Most lines are neither, and some are long: skip them unparsed.
            guard line.range(of: Data(#""type":"assistant""#.utf8)) != nil || line.range(of: Data(#""type":"user""#.utf8)) != nil,
                  let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  record["isSidechain"] as? Bool != true, let said = record["message"] as? [String: Any] else { continue }
            let parts = said["content"] as? [[String: Any]] ?? []
            switch record["type"] as? String {
            case "user":
                let results = parts.compactMap { $0["tool_use_id"] as? String }
                finished.formUnion(results)
                if results.isEmpty, record["isMeta"] as? Bool != true { return nil } // a new prompt
            case "assistant":
                let id = said["id"] as? String ?? ""
                guard message == nil || message == id else { return nil }
                message = id
                for part in parts.reversed() where part["type"] as? String == "tool_use" {
                    if let id = part["id"] as? String, !finished.contains(id) { return part["name"] as? String }
                }
            default: continue
            }
        }
        return nil
    }

    // The words the Pi extension uses (TOOL_LABELS), where both have the tool.
    static func label(_ tool: String) -> String {
        switch tool {
        case "Bash", "PowerShell": return "Running command"
        case "Read": return "Reading"
        case "Grep", "Glob": return "Searching"
        case "WebSearch", "WebFetch": return "Searching the web"
        case "Edit", "MultiEdit", "NotebookEdit": return "Editing"
        case "Write": return "Writing"
        case "Agent", "Task": return "Running an agent"
        default:
            let name = tool.hasPrefix("mcp__") ? tool.lowercased() : ""
            if name.contains("browser") || name.contains("chrome") { return "Using the browser" }
            return name.contains("computer") ? "Using the computer" : name.contains("simulator") ? "Using the simulator" : "Using a tool"
        }
    }
}
