import Cocoa

// Codex beside Pi and Claude: which of its sessions are followed.
extension StatusController {
    var followsCodex: Bool { !followed.isDisjoint(with: [.codexCLI, .codexApp]) }
    // Codex makes its folder on its first run; before that there is nothing to read.
    var codexHasRun: Bool { followsCodex && FileManager.default.fileExists(atPath: codex.root + "/sessions") }

    func reloadCodex() {
        guard codexHasRun || sessions.values.contains(where: { $0.source.agent == .codex }) else { return }
        replaceSessions(of: .codex, with: codex.sessions(now: Date().timeIntervalSince1970, withLimits: readsLimits(of: .codex)))
    }
}
