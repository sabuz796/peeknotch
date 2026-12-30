import Foundation

// The limits of OpenCode Go, its paid plan. The free models have one too, but
// OpenCode says so only once it is used up.
extension PlanLimits {
    // What `opencode api experimental.usage.limits` prints. nil without the plan.
    static func parse(openCode output: Data) -> [PlanLimit]? {
        guard let answer = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let go = (answer["data"] as? [String: Any])?["go"] as? [String: Any] else { return nil }
        let meters: [(String, PlanLimit.Kind)] = [("rolling", .openCodeSession), ("weekly", .openCodeWeekly), ("monthly", .openCodeMonthly)]
        let limits = meters.compactMap { name, kind -> PlanLimit? in
            guard let meter = go[name] as? [String: Any], let percent = (meter["percent"] as? NSNumber)?.doubleValue, percent.isFinite else { return nil }
            let reset = saneSeconds((meter["resetsAt"] as? NSNumber).map { $0.doubleValue / 1000 })
            // Its five hours begin with the first use.
            return PlanLimit(kind: kind, percent: min(100, max(0, percent)), resetsAt: reset <= 0 || kind == .openCodeSession && percent <= 0 ? nil : reset)
        }
        return limits.isEmpty ? nil : limits
    }
}

extension OpenCodeSessions {
    // Asks the server that runs, through its own program: that signs itself in, so
    // no login passes through this app. Another version could restart the server.
    static func askLimits(_ server: Int32?, _ done: @escaping (Data?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            var output: Data?
            defer { DispatchQueue.main.async { [output] in done(output) } }
            guard let server, let program = Processes.path(server) else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: program)
            p.arguments = ["api", "experimental.usage.limits"]
            p.environment = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
            p.standardInput = FileHandle.nullDevice
            if let result = runProcess(p, timeout: 30), result.status == 0 { output = result.out }
        }
    }
}
