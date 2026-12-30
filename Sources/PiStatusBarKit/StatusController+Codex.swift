import Cocoa

// Codex beside Pi and Claude: which of its sessions are followed, and the way to one.
extension StatusController {
    var followsCodex: Bool { !followed.isDisjoint(with: [.codexCLI, .codexApp]) }
    // Codex makes its folder on its first run; before that there is nothing to read.
    var codexHasRun: Bool { followsCodex && FileManager.default.fileExists(atPath: codex.root + "/sessions") }

    func reloadCodex() {
        guard FileManager.default.fileExists(atPath: codex.root + "/sessions") else { return }
        let off = unfollowed
        let open = codex.sessions(now: Date().timeIntervalSince1970).filter { !off.contains($0.source) }
        let ids = Set(open.map(\.id))
        for s in Array(sessions.values) where s.source.agent == .codex && !ids.contains(s.id) { forget(s.id) }
        for s in open { sessions[s.id] = s }
    }

    func openCodex() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: codexAppID) {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
    }
}
