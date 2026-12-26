import Foundation

// One of the Claude plan's limits: how much is used, and when it starts over.
struct ClaudeLimit: Equatable {
    enum Kind: String { case session, weekly = "weekly_all" }
    let kind: Kind
    let percent: Double
    let resetsAt: Double? // nil: not started
}

enum ClaudeLimits {
    // What `claude -p /usage` prints: JSON lines, one with the report. nil when
    // it has no limits, as without a paid plan.
    static func parse(_ output: Data) -> [ClaudeLimit]? {
        for line in output.split(separator: UInt8(ascii: "\n")) {
            guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let report = message["usage_report"] as? [String: Any] else { continue }
            let rows = (report["rate_limits"] as? [String: Any])?["limits"] as? [[String: Any]]
            let limits = (rows ?? []).compactMap { row -> ClaudeLimit? in
                guard let kind = (row["kind"] as? String).flatMap(ClaudeLimit.Kind.init),
                      let percent = row["percent"] as? Double, percent.isFinite else { return nil }
                return ClaudeLimit(kind: kind, percent: min(100, max(0, percent)),
                                   resetsAt: (row["resets_at"] as? String).flatMap(date)?.timeIntervalSince1970)
            }
            return limits.isEmpty ? nil : limits
        }
        return nil
    }

    private static func date(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: text) { return d }
        f.formatOptions.insert(.withFractionalSeconds)
        return f.date(from: text)
    }

    // Which limits started over between two answers: their time has passed and
    // Claude has moved on to the next one, or to none. `now` is when the second
    // was asked for, so the time may pass while it is on its way.
    static func resets(from old: [ClaudeLimit], to new: [ClaudeLimit], now: Double) -> [ClaudeLimit.Kind] {
        old.compactMap { limit in
            guard let due = limit.resetsAt, due <= now + 60 else { return nil }
            let next = new.first { $0.kind == limit.kind }?.resetsAt
            return next.map { $0 > due + 60 } ?? true ? limit.kind : nil
        }
    }

    // When Claude works again, while a limit is used up.
    static func backAt(_ limits: [ClaudeLimit], now: Double) -> Double? {
        limits.filter { $0.percent >= 100 }.compactMap(\.resetsAt).filter { $0 > now }.max()
    }

    static func countdown(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded(.up)), h = m / 60
        return h >= 24 ? "\(h / 24)d \(h % 24)h" : h > 0 ? "\(h)h \(m % 60)m" : "\(m)m"
    }

    // "Resets 2:40 AM", with the day when that is not today.
    static func resetText(_ at: Double?, now: Double, timeZone: TimeZone = .current,
                          locale: Locale = .current) -> String {
        guard let at else { return "" }
        guard at > now else { return "Resetting…" }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = timeZone
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: at)
        let isToday = calendar.isDate(date, inSameDayAs: Date(timeIntervalSince1970: now))
        f.setLocalizedDateFormatFromTemplate(isToday ? "jmm" : "EEEjmm")
        return "Resets " + f.string(from: date)
    }

    // What the notch bar says after a reset.
    static func news(_ kinds: [ClaudeLimit.Kind]) -> (title: String, text: String) {
        if kinds.count > 1 { return ("Your Claude limits just reset", "You have the full 5-hour and weekly limits again.") }
        return kinds == [.weekly] ? ("Your weekly limit just reset", "A fresh week of Claude starts now.")
            : ("Your 5-hour limit just reset", "You have the full 5-hour limit again.")
    }
}

// Asks the `claude` command for the limits now and then. It signs itself in, so
// no login ever passes through this app, and a question costs none of the limit.
final class ClaudeUsage {
    private(set) var limits: [ClaudeLimit] = []
    private var askedAt = 0.0, answeredAt = 0.0
    private var isAsking = false
    private var tries = 0 // in a row, for a reset that is due
    private var generation = 0 // raised by forget(), so a late answer is not taken

    var wasReset: ([ClaudeLimit.Kind]) -> Void = { _ in }
    var ask: (@escaping (Data?) -> Void) -> Void = ClaudeUsage.runClaude

    // Every 5 minutes; every minute while someone looks; and soon after a reset
    // is due, until Claude confirms it. Not for long, though: signed out or
    // offline, it never does.
    func tick(now: Double, watched: Bool) {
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
            guard let new = output.flatMap(ClaudeLimits.parse) else {
                // Signed out, or offline: a short gap keeps the last answer.
                if now - self.answeredAt > 86400 { self.limits = [] }
                return
            }
            let old = self.limits
            self.limits = new
            self.answeredAt = now
            let kinds = ClaudeLimits.resets(from: old, to: new, now: now)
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
