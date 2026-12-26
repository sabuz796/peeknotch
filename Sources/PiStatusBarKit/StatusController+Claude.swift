import Cocoa
import ServiceManagement

// Claude Code beside Pi: which sessions are followed, the plan's limits, and the
// moment one starts over.
extension StatusController {
    // Only where Claude Code has run, so nothing changes for those without it.
    var followsClaude: Bool {
        (showClaudeCLI || showClaudeApp) && FileManager.default.fileExists(atPath: claudeDir)
    }

    var followsPi: Bool {
        SessionRules.followsPi(setting: showPi, claudeFolder: FileManager.default.fileExists(atPath: claudeDir))
    }

    var claudeSettings: MenuPanelViewController.ClaudeSettings? {
        guard FileManager.default.fileExists(atPath: claudeDir) else { return nil }
        return .init(pi: showPi, cli: showClaudeCLI, app: showClaudeApp, limits: showLimits, confetti: showConfetti)
    }

    func reloadClaude() {
        guard followsClaude else { return }
        let (loaded, removed) = SessionRules.loadSessions(stateDir: claudeDir, mtimes: &claudeMTimes) { [showClaudeCLI, showClaudeApp] file, id in
            Session(claude: file, id: id).flatMap { ($0.source == .claudeCLI ? showClaudeCLI : showClaudeApp) ? $0 : nil }
        }
        for id in removed { forget("claude-" + id) }
        for (id, s) in loaded { sessions[id] = s }
        let now = Date().timeIntervalSince1970
        for id in sessions.keys { sessions[id]?.refreshClaude(now: now) }
    }

    // A source was turned on or off: start over, and read every file again.
    func reloadSources() {
        for s in Array(sessions.values) { forget(s.id) }
        fileMTimes = [:]
        claudeMTimes = [:]
        reloadSessions()
        followAgents()
        if !(followsClaude && showLimits) { usage.forget() }
    }

    // The Dashboard counts what the session list follows.
    func followAgents() {
        dashboard.setAgents(Set((followsPi ? [.pi] : []) + (followsClaude ? [.claude] : [])))
    }

    // MARK: limits

    func refreshLimits() {
        let now = Date().timeIntervalSince1970
        if followsClaude, showLimits { usage.tick(now: now, watched: notch.isOpen || panelIsOpen) }
        notch.limits = usage.limits
        // The news waits for someone to see it: a reset is often at night.
        guard !resets.isEmpty, notch.ask == nil, !panelIsOpen, userIsHere() else { return }
        let (title, text) = ClaudeLimits.news(resets)
        resets = []
        notch.tell(title: title, text: text)
        iconView.show(.done)
        notch.showLead(.done, badge: iconView.badge)
        // With the bot in the menu bar, only the sign says why.
        if showConfetti || !notch.isOn { Confetti.fall(title: notch.isOn ? nil : title, paper: showConfetti) }
    }

    // Unlocked, and the mouse or keyboard used in the last two minutes.
    static func isUserHere() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?["CGSSessionScreenIsLocked"] as? Bool != true, let any = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) < 120
    }

    func openClaude() {
        if let url = URL(string: "claude://code/main-window") { NSWorkspace.shared.open(url) }
    }

    // The Claude app opens the session itself. For a terminal, the app its
    // process runs in comes to the front.
    // shortcut: not the exact tab, add it when Claude's file names the terminal's pane.
    func focusClaude(_ s: Session) {
        if let link = s.claudeLink, s.source == .claudeApp {
            NSWorkspace.shared.open(link)
        } else if let app = Self.hostApp(of: s.pid) {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else {
            focusTmuxPane(id: s.id, pid: s.pid)
        }
    }

    // MARK: login

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func toggleOpenAtLogin() {
        do {
            if opensAtLogin { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            logEvent(level: "error", source: "app", event: "open-at-login-failed", ["detail": String(describing: error)])
        }
        // Turned off in System Settings: only there can it be allowed again.
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
