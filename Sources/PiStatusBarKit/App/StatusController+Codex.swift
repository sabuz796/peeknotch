import Cocoa

// Codex beside Pi and Claude: which of its sessions are followed.
extension StatusController {
    var followsCodex: Bool { !followed.isDisjoint(with: [.codexCLI, .codexApp]) }
    // Codex makes its folder on its first run; before that there is nothing to read.
    var codexHasRun: Bool { followsCodex && FileManager.default.fileExists(atPath: codex.root + "/sessions") }

    func reloadCodex() {
        guard FileManager.default.fileExists(atPath: codex.root + "/sessions") else { return }
        replaceSessions(of: .codex, with: codex.sessions(now: Date().timeIntervalSince1970))
    }
}
