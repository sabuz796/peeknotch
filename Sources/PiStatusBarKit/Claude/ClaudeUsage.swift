import Foundation

extension PlanLimits {
    // What `claude -p /usage` prints: JSON lines, one with the report. nil when
    // it has no limits, as without a paid plan.
    static func parse(_ output: Data) -> [PlanLimit]? {
        for line in output.split(separator: UInt8(ascii: "\n")) {
            guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let report = message["usage_report"] as? [String: Any] else { continue }
            let rows = (report["rate_limits"] as? [String: Any])?["limits"] as? [[String: Any]]
            let limits = (rows ?? []).compactMap { row -> PlanLimit? in
                guard let kind = (row["kind"] as? String).flatMap(PlanLimit.Kind.init),
                      let percent = row["percent"] as? Double, percent.isFinite else { return nil }
                return PlanLimit(kind: kind, percent: min(100, max(0, percent)),
                                   resetsAt: (row["resets_at"] as? String).flatMap(date)?.timeIntervalSince1970)
            }
            return limits.isEmpty ? nil : limits
        }
        return nil
    }

    static func date(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: text) { return d }
        f.formatOptions.insert(.withFractionalSeconds)
        return f.date(from: text)
    }
}

// Asks the `claude` command for the limits now and then. It signs itself in, so
// no login ever passes through this app, and a question costs none of the limit.
// OpenCode and Antigravity are asked in the same rhythm (OpenCodeLimits, AntigravityLimits).
final class ClaudeUsage {
    private(set) var limits: [PlanLimit] = []
    private var askedAt = 0.0, answeredAt = 0.0
    private var isAsking = false
    private var tries = 0 // in a row, for a reset that is due
    private var generation = 0 // raised by forget(), so a late answer is not taken

    var wasReset: ([PlanLimit.Kind]) -> Void = { _ in }
    var ask: (@escaping (Data?) -> Void) -> Void = ClaudeUsage.runClaude
    var parse: (Data) -> [PlanLimit]? = { PlanLimits.parse($0) }

    // Every 5 minutes; every minute while someone looks; and soon after a reset
    // is due, until Claude confirms it. Not for long, though: signed out or
    // offline, it never does.
    func tick(now: Double, watched: Bool, canAsk: Bool = true) {
        guard canAsk else {
            let kinds = PlanLimits.expire(&limits, now: now)
            if !kinds.isEmpty { wasReset(kinds) }
            return
        }
        let due = limits.contains { ($0.resetsAt ?? .infinity) + 5 <= now }
        let gap: Double = due && tries < 5 ? 30 : watched ? 60 : 300
        guard !isAsking, now - askedAt >= gap || now < askedAt else { return }
        tries = due ? tries + 1 : 0
        askedAt = now
        isAsking = true
        let asked = generation
        ask { [weak self] output in
            guard let self else { return }
            self.isAsking = false
            guard asked == self.generation else { return }
            guard let new = output.flatMap(self.parse) else {
                // Signed out, or offline: a short gap keeps the last answer.
                if now - self.answeredAt > 86400 { self.limits = [] }
                return
            }
            let old = self.limits
            self.limits = new
            self.answeredAt = now
            let kinds = PlanLimits.resets(from: old, to: new, now: now)
            if !kinds.isEmpty { self.wasReset(kinds) }
        }
    }

    func forget() {
        limits = []
        askedAt = 0
        generation += 1
    }

    private static let queue = DispatchQueue(label: "io.github.sabuz796.pistatusbar.claude", qos: .utility)

    // Where `claude` may be, first choice first: an app does not get the PATH of
    // your shell. nvm keeps one folder per version of Node, newest first here.
    static func folders(home: String) -> [String] {
        let nvm = home + "/.nvm/versions/node"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        return [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", home + "/.claude/local",
                home + "/.volta/bin", home + "/.bun/bin", home + "/.npm-global/bin"] + versions.map { "\(nvm)/\($0)/bin" }
    }
    private static var saidMissing = false // on the queue only

    // No settings, tools or saved session: only the built-in report. A clean
    // environment, so an API key from a terminal does not hide the plan.
    private static func runClaude(_ done: @escaping (Data?) -> Void) {
        queue.async {
            var output: Data?
            defer { DispatchQueue.main.async { [output] in done(output) } }
            let home = NSHomeDirectory()
            let folders = folders(home: home)
            guard let claude = folders.map({ $0 + "/claude" }).first(where: FileManager.default.isExecutableFile) else {
                if !saidMissing { logEvent(level: "warn", source: "app", event: "claude-not-found", ["searched": folders.joined(separator: ":")]) }
                saidMissing = true
                return
            }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: claude)
            p.arguments = ["-p", "/usage", "--output-format", "stream-json", "--verbose", "--no-session-persistence",
                           "--strict-mcp-config", "--setting-sources", ""]
            p.environment = ["HOME": home, "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "DISABLE_AUTOUPDATER": "1",
                             "PATH": folders.joined(separator: ":") + ":/usr/bin:/bin:/usr/sbin:/sbin"]
            p.currentDirectoryURL = URL(fileURLWithPath: stateRootDir)
            p.standardInput = FileHandle.nullDevice
            if let result = runProcess(p, timeout: 30), result.status == 0 { output = result.out }
        }
    }
}
