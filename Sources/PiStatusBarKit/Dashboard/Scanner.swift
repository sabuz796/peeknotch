import Foundation

enum ScanDecision: Equatable {
    case rescan
    case resume(from: Int64)
    case skipUnchanged
}

struct ScanResult: Equatable {
    var contribution: FileContribution
    var cursor: FileCursor
}

// Splits a byte stream into newline terminated lines, carrying a trailing
// incomplete line into the next chunk so a torn write is never half-parsed.
struct LineSplitter {
    var carry = Data()

    @discardableResult
    mutating func process(_ data: Data, _ handler: (Data) -> Void) -> Int {
        let bytes = data.count
        var start = 0
        while start < bytes {
            // memchr is a hundred times as fast as a loop over the bytes.
            let end = data.withUnsafeBytes { all in
                memchr(all.baseAddress! + start, 10, bytes - start).map { UnsafeRawPointer($0) - all.baseAddress! }
            } ?? bytes
            if end < bytes {
                var line = carry
                line.append(data[start..<end])
                carry.removeAll(keepingCapacity: true)
                handler(line)
                start = end + 1
            } else {
                carry.append(data[start..<bytes])
                // No real line is this long, and one without an end would fill the memory.
                if carry.count > 64 * 1024 * 1024 { carry.removeAll() }
                break
            }
        }
        return bytes
    }
}

private let usageKey = Data("\"usage\"".utf8)
private let toolCallKey = Data("\"toolCall\"".utf8)
private let terminalEditsKey = Data("\"bashEditDiff\":".utf8)
private let timestampKey = Data("\"timestamp\":\"".utf8)
private let codexMarks = ["session_meta", "turn_context", "token_count", "item_completed"].map { Data("\"\($0)\"".utf8) }
private let sessionPrefix = Data("{\"type\":\"session\"".utf8)

class Scanner {
    let rootDir: String
    let agent: Agent
    private let isoFractional = ISO8601DateFormatter()
    private let isoPlain = ISO8601DateFormatter()
    private(set) var bytesReadThisPass: Int64 = 0

    init(rootDir: String, agent: Agent = .pi) {
        self.rootDir = rootDir
        self.agent = agent
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        isoPlain.formatOptions = [.withInternetDateTime]
    }

    func resetByteCounter() { bytesReadThisPass = 0 }

    // nil means the root could not be walked (missing or unreadable), which is
    // not the same as "it exists and holds no transcripts".
    func enumerateSessionFiles() -> [String]? {
        guard let walker = FileManager.default.enumerator(atPath: rootDir) else { return nil }
        var paths: [String] = []
        for case let relative as String in walker where relative.hasSuffix(".jsonl") {
            paths.append((rootDir as NSString).appendingPathComponent(relative))
        }
        return paths.sorted()
    }

    // What a transcript keeps when it is moved to another folder.
    func name(of path: String) -> String { (path as NSString).lastPathComponent }

    // The folder it worked in and whether another session started it, when that is not
    // in the transcript: it can become known, or change, without a change there.
    func place(of path: String) -> (cwd: String, child: Bool)? { nil }

    func stat(at path: String) -> (inode: UInt64, size: Int64, mtime: Date)? {
        guard let attrs = fileAttributes(path) else { return nil }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date) ?? .distantPast
        return (inode, size, mtime)
    }

    func decide(cursor: FileCursor?, inode: UInt64, size: Int64, mtime: Date) -> ScanDecision {
        guard let cursor = cursor else { return .rescan }
        if cursor.inode != inode { return .rescan }
        if size < cursor.offset { return .rescan }
        if size == cursor.size {
            // Same length but a newer date: the file was rewritten in place.
            return mtime == cursor.mtime ? .skipUnchanged : .rescan
        }
        // A resume only makes sense past the already-counted bytes starting
        // from offset 0 would read the whole file again on top of the stored
        // contribution (a first line with no trailing newline does exactly
        // this), so it restarts instead.
        if cursor.offset <= 0 { return .rescan }
        return .resume(from: cursor.offset)
    }

    func scan(path: String, decision: ScanDecision, base: FileContribution,
              inode: UInt64, size: Int64, mtime: Date,
              lastChanged: Date? = nil) -> ScanResult? {
        guard decision != .skipUnchanged else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
        defer { try? handle.close() }

        var contribution = FileContribution()
        var splitter = LineSplitter()
        var read: Int64 = 0
        if case .resume(let offset) = decision {
            // Only a resume continues on top of the stored totals; a full read
            // from byte 0 must start from empty, or the totals it already has
            // would be counted a second time.
            contribution = base
            read = offset
            try? handle.seek(toOffset: UInt64(offset))
        }
        contribution.agent = agent

        // A pool per chunk: without one a first read of a long history keeps every
        // chunk and parsed line until its end, hundreds of megabytes.
        while read < size, autoreleasepool(invoking: {
            let want = Int(min(4 * 1024 * 1024, size - read))
            guard let chunk = try? handle.read(upToCount: want), !chunk.isEmpty else { return false }
            bytesReadThisPass += Int64(chunk.count)
            read += Int64(chunk.count)
            splitter.process(chunk) { line in
                switch agent {
                case .pi: consume(line, into: &contribution)
                case .claude: consumeClaude(line, into: &contribution)
                case .codex: consumeCodex(line, into: &contribution)
                case .openCode: break // a database, not lines: OpenCodeScanner
                case .antigravity: consumeAntigravity(line, into: &contribution)
                }
            }
            return true
        }) {}

        let consumed = read - Int64(splitter.carry.count)
        // The file's mtime is when the transcript last changed. Stamping the
        // scan time instead made every cold scan look freshly written, which
        // disabled the stale rule and scrambled the oldest-first cap.
        return ScanResult(contribution: contribution,
                          cursor: FileCursor(inode: inode, offset: consumed, size: size,
                                             lastChanged: max(mtime, lastChanged ?? mtime),
                                             mtime: mtime))
    }

    private func consume(_ raw: Data, into contribution: inout FileContribution) {
        // shortcut: the gate trusts Pi to emit these two quoted JSON keys. If a
        // future format drops them, the line's tokens and tool calls are missed.
        guard raw.range(of: usageKey) != nil || raw.range(of: toolCallKey) != nil else {
            if raw.starts(with: sessionPrefix),
               let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
               let cwd = json["cwd"] as? String {
                contribution.cwd = cwd
                contribution.child = !((json["parentSession"] as? String) ?? "").isEmpty
            }
            return
        }
        guard let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              json["type"] as? String == "message",
              let message = json["message"] as? [String: Any],
              message["role"] as? String == "assistant" else { return }

        var bucket = DayBucket()
        if let usage = message["usage"] as? [String: Any] {
            fold(tokens: number(usage["totalTokens"]), cost: decimal((usage["cost"] as? [String: Any])?["total"]),
                 model: message["model"], into: &bucket)
        }
        for item in (message["content"] as? [[String: Any]]) ?? [] {
            guard item["type"] as? String == "toolCall", let name = item["name"] as? String else { continue }
            bucket.toolCalls[name, default: 0] += 1
            if let args = item["arguments"] as? [String: Any] { countLines(tool: name, args: args, into: &bucket) }
        }
        add(bucket, at: date(in: raw), to: &contribution)
    }

    // The same numbers from a Claude Code transcript. What was said stays in the
    // file: only counts, names of models and tools, and the folder leave here.
    // shortcut: a forked session repeats its past in a second file, which counts
    // twice (0.15% measured); remember every reply's id if that grows.
    private func consumeClaude(_ raw: Data, into contribution: inout FileContribution) {
        guard raw.range(of: usageKey) != nil || raw.range(of: terminalEditsKey) != nil,
              let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              SessionSource(entrypoint: json["entrypoint"]) != nil else { return }
        if json["type"] as? String == "user" { return countTerminalEdits(json, into: &contribution) }
        guard json["type"] as? String == "assistant", let message = json["message"] as? [String: Any] else { return }
        // Where it started; a later cd is not another project.
        if contribution.cwd.isEmpty { contribution.cwd = json["cwd"] as? String ?? "" }
        // A sub-agent's file holds nothing but its own replies.
        contribution.child = (contribution.child || contribution.byDay.isEmpty) && json["isSidechain"] as? Bool ?? false

        var bucket = DayBucket()
        let id = message["id"] as? String
        if id == nil || id != contribution.lastReply, let usage = message["usage"] as? [String: Any] {
            let tokens = ["input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
                .reduce(0) { $0 + number(usage[$1]) }
            // Claude's own notices ("<synthetic>") used none.
            if tokens > 0 { fold(tokens: tokens, cost: 0, model: message["model"], into: &bucket) }
        }
        contribution.lastReply = id
        for item in (message["content"] as? [[String: Any]]) ?? [] {
            // "mcp__server__tool" is long, and its end says enough.
            guard item["type"] as? String == "tool_use",
                  let name = (item["name"] as? String)?.components(separatedBy: "__").last else { continue }
            bucket.toolCalls[name, default: 0] += 1
            if let args = item["input"] as? [String: Any] { countLines(tool: name.lowercased(), args: args, into: &bucket) }
        }
        add(bucket, at: (json["timestamp"] as? String).flatMap(date(from:)), to: &contribution)
    }

    // Claude notes which files a terminal command changed, and by how many lines.
    // shortcut: a command that changed over a hundred files copied them (a clone, another
    // branch) and is left out; a smaller copy counts as written. Name them if that shows.
    private func countTerminalEdits(_ json: [String: Any], into contribution: inout FileContribution) {
        // The result of a command that failed is only text, and the note is beside it.
        guard let edits = ((json["toolUseResult"] as? [String: Any])?["bashEditDiff"] ?? json["bashEditDiff"]) as? [String: Any],
              let paths = edits["changedFiles"] as? [String], paths.count <= 100 else { return }
        var files: [(path: String, added: Int, removed: Int)] = []
        if let counts = edits["changedLines"] as? [Any], counts.count == paths.count {
            files = zip(paths, counts).map { path, count in
                let count = count as? [String: Any]
                return (path, number(count?["added"]), number(count?["removed"]))
            }
        } else {
            files = (edits["files"] as? [[String: Any]] ?? []).map { file in
                let lines = (file["hunks"] as? [[String: Any]] ?? []).flatMap { $0["lines"] as? [String] ?? [] }
                return (file["filePath"] as? String ?? "", lines.filter { $0.hasPrefix("+") }.count, lines.filter { $0.hasPrefix("-") }.count)
            }
        }
        // A moved or renamed file is gone in one place and new in another, so a new file
        // counts without the lines that went with files of its kind.
        // shortcut: one deleted for good hides as many lines of a new one; compare the text if that shows.
        func kind(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }
        let made = Set(edits["createdFiles"] as? [String] ?? []), deleted = Set(edits["deletedFiles"] as? [String] ?? [])
        var gone: [String: Int] = [:]
        for file in files where deleted.contains(file.path) { gone[kind(file.path), default: 0] += file.removed }
        var bucket = DayBucket()
        for file in files {
            let moved = made.contains(file.path) ? min(file.added, gone[kind(file.path)] ?? 0) : 0
            gone[kind(file.path), default: 0] -= moved
            add(lines: file.added - moved, path: file.path, to: &bucket)
        }
        guard !bucket.linesByLanguage.isEmpty else { return }
        add(bucket, at: (json["timestamp"] as? String).flatMap(date(from:)), to: &contribution)
    }

    // The same numbers from a Codex log, and what was said stays in it here too.
    // shortcut: old logs are packed (.zst), which macOS cannot open, so what was
    // packed before the app first saw it is missed.
    private func consumeCodex(_ raw: Data, into contribution: inout FileContribution) {
        guard CodexLog.isOne(of: codexMarks, raw),
              let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let payload = json["payload"] as? [String: Any] else { return }
        if json["type"] as? String == "session_meta" {
            // A helper of Codex has no text as its source. A script is not counted.
            let isHelper = payload["source"] is [String: Any]
            guard contribution.cwd.isEmpty, isHelper || CodexLog.isSession(payload) else { return }
            contribution.child = isHelper
            contribution.cwd = payload["cwd"] as? String ?? ""
            return
        }
        guard !contribution.cwd.isEmpty else { return }
        if json["type"] as? String == "turn_context" {
            contribution.model = payload["model"] as? String ?? contribution.model
            return
        }
        var bucket = DayBucket()
        switch payload["type"] as? String {
        case "token_count":
            // Often said twice, so only what the total grew by counts.
            guard let count = payload["info"] as? [String: Any], let all = count["total_token_usage"] as? [String: Any] else { return }
            let total = number(all["total_tokens"]), before = contribution.counted ?? 0
            contribution.counted = total
            guard total != before else { return }
            fold(tokens: total > before ? total - before : total, cost: 0, model: contribution.model, into: &bucket)
        case "item_completed":
            guard let item = payload["item"] as? [String: Any], let name = codexTool(item) else { return }
            bucket.toolCalls[name] = 1
            guard item["status"] as? String == "completed", let changes = item["changes"] as? [String: Any] else { break }
            for (path, change) in changes {
                guard let change = change as? [String: Any] else { continue }
                if change["type"] as? String == "add" { addLines(change["content"] as? String, path: path, into: &bucket) }
                guard let diff = change["unified_diff"] as? String else { continue }
                let new = diff.split(separator: "\n", omittingEmptySubsequences: false).filter { $0.hasPrefix("+") }
                addLines(new.map { $0.dropFirst() }.joined(separator: "\n"), path: path, into: &bucket)
            }
        default: return
        }
        add(bucket, at: (json["timestamp"] as? String).flatMap(date(from:)), to: &contribution)
    }

    // Under Claude's names, so the same work is one row. nil for what was said.
    private func codexTool(_ item: [String: Any]) -> String? {
        switch item["type"] as? String {
        case "CommandExecution": return "Bash"
        case "FileChange": return "Edit"
        case "ImageView": return "Read"
        case "WebSearch": return "WebSearch"
        case "Extension": return item["kind"] as? String == "web.search" ? "WebSearch" : item["kind"] as? String
        case "McpToolCall": return item["tool"] as? String
        default: return nil
        }
    }

    // The same numbers from an Antigravity log; the folder comes from AntigravityScanner.
    private func consumeAntigravity(_ raw: Data, into contribution: inout FileContribution) {
        guard raw.range(of: Data("\"PLANNER_RESPONSE\"".utf8)) != nil,
              let reply = try? JSONSerialization.jsonObject(with: raw) as? [String: Any], reply["type"] as? String == "PLANNER_RESPONSE" else { return }
        var bucket = DayBucket()
        let tokens = ["input_tokens", "cache_read_tokens", "output_tokens"].reduce(0) { $0 + number(reply[$1]) }
        if tokens > 0 { fold(tokens: tokens, cost: 0, model: reply["model"], into: &bucket) }
        for call in reply["tool_calls"] as? [[String: Any]] ?? [] {
            guard let name = call["name"] as? String, !name.isEmpty else { continue }
            bucket.toolCalls[(AntigravityTurn.names[name] ?? name).components(separatedBy: "__").last { !$0.isEmpty } ?? name, default: 0] += 1
            let args = call["args"] as? [String: Any]
            addLines((args?["Content"] ?? args?["Replacement"]) as? String, path: args?["Path"] as? String ?? "", into: &bucket)
        }
        add(bucket, at: (reply["created_at"] as? String).flatMap(date(from:)), to: &contribution)
    }

    func add(_ bucket: DayBucket, at date: Date?, to contribution: inout FileContribution) {
        var bucket = bucket
        if let date, bucket.tokens.total > 0 { bucket.byHour = [DayKey.hour(date): bucket.tokens.total] }
        let day = date.map(DayKey.key) ?? ""
        contribution.byDay[day, default: DayBucket()] += bucket
    }

    // The time a line belongs to, read without parsing the whole object. A tool
    // result body is the bulk of the file and carries no timestamp of its own.
    private func date(in raw: Data) -> Date? {
        guard let key = raw.range(of: timestampKey) else { return nil }
        let start = key.upperBound
        guard let end = raw[start...].firstIndex(of: 0x22),
              let stamp = String(data: raw[start..<end], encoding: .utf8) else { return nil }
        return date(from: stamp)
    }

    func fold(tokens count: Int, cost: Double, model: Any?, into bucket: inout DayBucket) {
        let tokens = TokenTotals(total: count, records: 1)
        bucket.tokens = bucket.tokens + tokens
        bucket.cost.total += cost

        let model = model as? String ?? "unknown"
        bucket.byModel[model, default: TokenTotals()] = bucket.byModel[model, default: TokenTotals()] + tokens
        bucket.costByModel[model, default: 0] += cost
    }

    private func countLines(tool: String, args: [String: Any], into bucket: inout DayBucket) {
        let path = args["path"] as? String ?? args["file_path"] as? String ?? ""
        switch tool {
        case "write":
            addLines(args["content"] as? String, path: path, into: &bucket)
        case "edit":
            if let edits = args["edits"] as? [[String: Any]] {
                for edit in edits { addLines(edit["newText"] as? String, path: path, into: &bucket) }
            } else if let text = args["newText"] as? String {
                addLines(text, path: path, into: &bucket)
            } else if let text = (args["new_text"] ?? args["new_string"]) as? String {
                addLines(text, path: path, into: &bucket)
            }
        default:
            break
        }
    }

    func addLines(_ text: String?, path: String, into bucket: inout DayBucket) {
        guard let text = text, !text.isEmpty else { return }
        add(lines: text.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }, path: path, to: &bucket)
    }

    func add(lines: Int, path: String, to bucket: inout DayBucket) {
        // A package manager writes its lock file, thousands of lines at a time.
        guard lines > 0, !["-lock.json", "-lock.yaml"].contains(where: path.hasSuffix) else { return }
        let kind = (path as NSString).pathExtension.lowercased()
        if !kind.isEmpty { bucket.linesByLanguage[kind, default: 0] += lines }
    }

    func number(_ value: Any?) -> Int {
        // No reply is near a trillion tokens, and a sum of these must not overflow.
        min(max((value as? NSNumber)?.intValue ?? 0, 0), 1_000_000_000_000)
    }

    func decimal(_ value: Any?) -> Double {
        // Nor does one cost a million dollars; a sum that is no number could not be saved.
        let cost = (value as? NSNumber)?.doubleValue ?? 0
        return cost > 0 ? min(cost, 1_000_000) : 0
    }

    private func date(from timestamp: String) -> Date? {
        isoFractional.date(from: timestamp) ?? isoPlain.date(from: timestamp)
    }
}
