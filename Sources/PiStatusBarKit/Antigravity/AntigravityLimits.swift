import Foundation

// The weekly limit of Antigravity's Gemini models.
extension PlanLimits {
    // What `agy usage --json` prints. nil without that limit, as when signed out.
    // shortcut: only the limit seen on a free account; add the others' names when someone has them.
    static func parse(antigravity output: Data) -> [PlanLimit]? {
        guard let answer = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let data = (answer["command"] as? [String: Any])?["data"] as? [String: Any] else { return nil }
        let buckets = (data["groups"] as? [[String: Any]] ?? []).flatMap { $0["buckets"] as? [[String: Any]] ?? [] }
        guard let week = buckets.first(where: { $0["id"] as? String == "gemini-weekly" }),
              let left = (week["remaining_fraction"] as? NSNumber)?.doubleValue, left.isFinite else { return nil }
        let reset = (week["reset_time"] as? String).flatMap(date)?.timeIntervalSince1970
        return [PlanLimit(kind: .antigravityWeekly, percent: min(100, max(0, (1 - left) * 100)), resetsAt: reset)]
    }
}

extension AntigravitySessions {
    // Its own command signs itself in, so no login passes through this app, and a
    // question uses none of the limit. Without the CLI there is nobody to ask.
    static func askLimits(_ done: @escaping (Data?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            var output: Data?
            defer { DispatchQueue.main.async { [output] in done(output) } }
            let home = NSHomeDirectory()
            guard let agy = ClaudeUsage.folders(home: home).map({ $0 + "/agy" }).first(where: FileManager.default.isExecutableFile) else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: agy)
            p.arguments = ["--log-file", "/dev/null", "usage", "--json"] // it leaves a log for every question otherwise
            p.environment = ["HOME": home, "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            p.currentDirectoryURL = URL(fileURLWithPath: stateRootDir)
            p.standardInput = FileHandle.nullDevice
            if let result = runProcess(p, timeout: 30), result.status == 0 { output = result.out }
        }
    }
}
