import Cocoa

// Antigravity beside the others: which of its sessions are followed, and its limit.
extension StatusController {
    var followsAntigravity: Bool { !followed.isDisjoint(with: [.antigravityCLI, .antigravityApp]) }
    // Each makes its list of sessions on its first run; before that there is nothing to read.
    var antigravityHasRun: Bool {
        followsAntigravity && AntigravitySessions.homes.contains { FileManager.default.fileExists(atPath: "\(antigravity.root)/\($0)/conversation_summaries.db") }
    }

    func reloadAntigravity() {
        guard antigravityHasRun || sessions.values.contains(where: { $0.source.agent == .antigravity }) else { return }
        replaceSessions(of: .antigravity, with: antigravity.sessions(now: Date().timeIntervalSince1970))
    }

    func setUpAntigravityLimits() {
        antigravityUsage.parse = { PlanLimits.parse(antigravity: $0) }
        antigravityUsage.ask = AntigravitySessions.askLimits
    }
}
