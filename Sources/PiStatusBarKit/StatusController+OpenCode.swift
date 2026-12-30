import Cocoa

// OpenCode beside the others: which of its sessions are followed, and the way to one.
extension StatusController {
    var followsOpenCode: Bool { !followed.isDisjoint(with: [.openCodeCLI, .openCodeApp]) }
    // OpenCode makes its database on its first run; before that there is nothing to read.
    var openCodeHasRun: Bool { followsOpenCode && FileManager.default.fileExists(atPath: openCode.root + "/opencode.db") }

    func reloadOpenCode() {
        guard openCodeHasRun || sessions.values.contains(where: { $0.source.agent == .openCode }) else { return }
        let off = unfollowed
        let open = openCode.sessions(now: Date().timeIntervalSince1970).filter { !off.contains($0.source) }
        let ids = Set(open.map(\.id))
        for s in Array(sessions.values) where s.source.agent == .openCode && !ids.contains(s.id) { forget(s.id) }
        for s in open { sessions[s.id] = s }
    }

    func setUpOpenCodeLimits() {
        openCodeUsage.parse = { PlanLimits.parse(openCode: $0) }
        openCodeUsage.ask = { [weak self] in OpenCodeSessions.askLimits(self?.openCode.server, $0) }
    }
}
