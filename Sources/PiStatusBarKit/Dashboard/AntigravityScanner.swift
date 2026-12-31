import Foundation

// The Dashboard's numbers from Antigravity: one log per session, in the folders of
// the CLI and of the app. The log does not say which folder it worked in; the list
// of sessions does.
final class AntigravityScanner: Scanner {
    private var places: [String: (cwd: String, child: Bool)] = [:] // by the session's folder
    private let log = "/.system_generated/logs/transcript_full.jsonl"

    init(rootDir: String) { super.init(rootDir: rootDir, agent: .antigravity) }

    // Antigravity keeps each log four times; this one is whole.
    override func enumerateSessionFiles() -> [String]? {
        let homes = AntigravitySessions.homes.map { rootDir + "/" + $0 + "/brain/" }.filter(FileManager.default.fileExists)
        guard !homes.isEmpty else { return nil }
        return homes.flatMap { home -> [String] in
            for row in Database(settled: (home as NSString).deletingLastPathComponent + "/conversation_summaries.db")?.rows(
                "SELECT conversation_id, workspace_uris, parent_conversation_id FROM conversation_summaries", [], { ($0.text(0), $0.text(1), $0.text(2)) }) ?? [] {
                places[home + row.0] = (AntigravityTurn.folder(row.1), !row.2.isEmpty)
            }
            return ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []).map { home + $0 + log }.filter(FileManager.default.fileExists)
        }.sorted()
    }

    // Every log has the same name; the session's is that of its folder.
    override func name(of path: String) -> String { (String(path.dropLast(log.count)) as NSString).lastPathComponent }
    override func place(of path: String) -> (cwd: String, child: Bool)? { places[String(path.dropLast(log.count))] }

    override func scan(path: String, decision: ScanDecision, base: FileContribution,
                       inode: UInt64, size: Int64, mtime: Date, lastChanged: Date? = nil) -> ScanResult? {
        var result = super.scan(path: path, decision: decision, base: base, inode: inode, size: size, mtime: mtime, lastChanged: lastChanged)
        let (cwd, child) = place(of: path) ?? (base.cwd, base.child)
        result?.contribution.cwd = cwd
        result?.contribution.child = child
        return result
    }
}
