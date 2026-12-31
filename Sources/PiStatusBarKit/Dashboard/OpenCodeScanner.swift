import Foundation

// The Dashboard's numbers from OpenCode. A session is no file of its own here but
// rows in one database, so its "path" is the database's with its id behind it, and
// one that changed is read again as a whole. OpenCode 1 left its sessions in tables
// of their own; both are counted.
final class OpenCodeScanner: Scanner {
    private var database: Database?
    private var changed: [String: Date] = [:]

    init(path: String) { super.init(rootDir: path, agent: .openCode) }

    override func enumerateSessionFiles() -> [String]? {
        database = Database(path: rootDir) // each pass anew, in case the file was replaced
        guard let db = database,
              // A long turn writes messages, and the session only at its end.
              let new = db.rows("""
                SELECT id, max(time_updated, coalesce((SELECT max(time_created, time_updated) FROM session_message
                  WHERE session_id = s.id ORDER BY seq DESC LIMIT 1), 0)) FROM session_v2 s
                """, [], { ($0.text(0), $0.seconds(1)) }),
              let old = db.rows("SELECT id, time_updated FROM session", [], { ($0.text(0), $0.seconds(1)) }) else { return nil }
        changed = Dictionary((new + old).map { (rootDir + "/" + $0.0, Date(timeIntervalSince1970: $0.1)) }, uniquingKeysWith: max)
        return changed.keys.sorted()
    }

    override func stat(at path: String) -> (inode: UInt64, size: Int64, mtime: Date)? { changed[path].map { (0, 0, $0) } }

    override func scan(path: String, decision: ScanDecision, base: FileContribution,
                       inode: UInt64, size: Int64, mtime: Date, lastChanged: Date? = nil) -> ScanResult? {
        guard decision != .skipUnchanged, let db = database else { return nil }
        let id = (path as NSString).lastPathComponent
        var contribution = FileContribution()
        contribution.agent = agent
        for table in ["session", "session_v2"] {
            guard let rows = db.rows("SELECT directory, parent_id FROM \(table) WHERE id = ?", [id], { ($0.text(0), $0.has(1)) }) else { return nil }
            if let row = rows.first { (contribution.cwd, contribution.child) = row }
        }

        // What was said stays in the file: only times, counts and names are asked for.
        let data = Database.json("data")
        let used = ["input", "output", "reasoning", "cache.read", "cache.write"].map { "coalesce(json_extract(\(data), '$.tokens.\($0)'), 0)" }.joined(separator: " + ")
        for (model, source) in [("$.model.id", "session_message WHERE type IN ('assistant', 'compaction')"),
                                ("$.modelID", "message WHERE json_extract(\(data), '$.role') = 'assistant'")] {
            guard let replies = db.rows("SELECT time_created, json_extract(\(data), '\(model)'), \(used), json_extract(\(data), '$.cost') FROM \(source) AND session_id = ?",
                                        [id], { ($0.seconds(0), $0.text(1), $0.number(2), $0.number(3)) }) else { return nil }
            for (time, model, tokens, cost) in replies where tokens > 0 {
                var bucket = DayBucket()
                fold(tokens: number(tokens), cost: decimal(cost), model: model.isEmpty ? nil : model, into: &bucket)
                add(bucket, at: time > 0 ? Date(timeIntervalSince1970: time) : nil, to: &contribution)
            }
        }

        // A tool that was stopped or refused did nothing, so it is not counted.
        let part = Database.json("c.value")
        for (time, name, tool, source) in [
            ("time_created", "$.name", data, "session_part WHERE type = 'tool'"),
            ("m.time_created", "$.name", part, "session_message m, json_each(\(Database.json("m.data")), '$.content') c WHERE m.type = 'assistant' AND json_extract(\(part), '$.type') = 'tool'"),
            ("time_created", "$.tool", data, "part WHERE json_extract(\(data), '$.type') = 'tool'"),
        ] {
            let state = ["input", "metadata.files", "metadata.filediff.additions"].map { "json_extract(\(tool), '$.state.\($0)')" }.joined(separator: ", ")
            guard let calls = db.rows("SELECT \(time), json_extract(\(tool), '\(name)'), \(state) FROM \(source) AND session_id = ? AND json_extract(\(tool), '$.state.status') = 'completed'",
                                      [id], { ($0.seconds(0), $0.text(1), $0.text(2), $0.text(3), $0.number(4)) }) else { return nil }
            for (time, name, input, files, additions) in calls where !name.isEmpty {
                var bucket = DayBucket()
                // Under Claude's names, where only the word differs.
                bucket.toolCalls[["shell": "bash", "subagent": "agent", "task": "agent"][name] ?? name] = 1
                let args = json(input) as? [String: Any], path = args?["path"] as? String ?? args?["filePath"] as? String ?? ""
                if name == "write" {
                    addLines(args?["content"] as? String, path: path, into: &bucket)
                } else if let files = json(files) as? [[String: Any]] {
                    for file in files { add(lines: number(file["additions"]), path: file["file"] as? String ?? file["filePath"] as? String ?? path, to: &bucket) }
                } else {
                    add(lines: number(additions), path: path, to: &bucket)
                }
                add(bucket, at: time > 0 ? Date(timeIntervalSince1970: time) : nil, to: &contribution)
            }
        }
        return ScanResult(contribution: contribution,
                          cursor: FileCursor(inode: inode, offset: 0, size: size, lastChanged: max(mtime, lastChanged ?? mtime), mtime: mtime))
    }

    private func json(_ text: String) -> Any? { text.isEmpty ? nil : try? JSONSerialization.jsonObject(with: Data(text.utf8)) }

    private func add(lines: Int, path: String, to bucket: inout DayBucket) {
        let kind = (path as NSString).pathExtension.lowercased()
        if lines > 0, !kind.isEmpty { bucket.linesByLanguage[kind, default: 0] += lines }
    }
}
