import Cocoa
import ServiceManagement

// Claude Code beside Pi: which sessions are followed, the plans' limits, and the
// moment one starts over. Codex, OpenCode and Antigravity have their own files.
extension StatusController {
    var followed: Set<SessionSource> { SessionRules.followed(installed: installed, hidden: hidden) }
    var unfollowed: Set<SessionSource> { hidden.subtracting(followed) }
    var followsClaude: Bool { !followed.isDisjoint(with: [.claudeCLI, .claudeApp]) }
    // Claude Code makes its folder on its first run; before that there is nothing to read.
    private var claudeHasRun: Bool { followsClaude && FileManager.default.fileExists(atPath: claudeDir) }

    // The choice is about what the menu showed as on.
    func toggle(_ source: SessionSource) {
        let on = followed.symmetricDifference([source])
        guard installed.contains(source), !on.isEmpty else { return }
        for s in installed {
            if on.contains(s) { hidden.remove(s) } else { hidden.insert(s) }
            UserDefaults.standard.set(on.contains(s), forKey: s.rawValue)
        }
        wantedAt = Date()
        reloadSources()
        evaluate()
        refreshNotch()
    }

    func reloadClaude() {
        guard FileManager.default.fileExists(atPath: claudeDir) else { return }
        let (loaded, removed) = SessionRules.loadSessions(stateDir: claudeDir, mtimes: &claudeMTimes) { [unfollowed] file, id in
            Session(claude: file, id: id).flatMap { unfollowed.contains($0.source) ? nil : $0 }
        }
        for id in removed { forget("claude-" + id) }
        for (id, s) in loaded { sessions[id] = s }
        let now = Date().timeIntervalSince1970
        for (id, var s) in sessions where s.source.agent == .claude {
            if s.claudeRestsSince != nil, let transcript = s.claudeID, let start = SessionRules.processStartTime(s.pid) {
                s.show(claudeInBackground: claudeActivity.inBackground(transcript, processStart: start, now: now), now: now)
            }
            s.refreshClaude(now: now)
            if s.isWorking, let transcript = s.claudeID { s.show(claudeTool: claudeActivity.label(for: transcript)) }
            sessions[id] = s
        }
    }

    // A source was turned on or off: start over, and read every file again.
    func reloadSources() {
        for s in Array(sessions.values) { forget(s.id) }
        fileMTimes = [:]
        claudeMTimes = [:]
        codex.forget()
        openCode.forget()
        antigravity.forget()
        reloadSessions()
        followAgents()
        forgetLimits()
    }

    // The Dashboard counts what the session list follows.
    func followAgents() {
        let others: Set<Agent> = Set((claudeHasRun ? [.claude] : []) + (codexHasRun ? [.codex] : [])
                                     + (openCodeHasRun ? [.openCode] : []) + (antigravityHasRun ? [.antigravity] : []))
        dashboard.setAgents(followed.contains(.pi) || others.isEmpty ? others.union([.pi]) : others)
    }

    // MARK: limits

    var limits: [PlanLimit] { usage.limits + codex.limits + openCodeUsage.limits + antigravityUsage.limits }
    // For one that was chosen and has no limit.
    var todayUse: [Agent: String] {
        let known = Set(limits.map(\.kind.agent)), today = DayKey.key(Date())
        let agents = Agent.allCases.filter { chosenLimits[$0] == true && hasRun($0) && !known.contains($0) }
        return Dictionary(uniqueKeysWithValues: agents.map { ($0, PlanLimits.use(dashboard.snapshot.todayBy[$0], today: today)) })
    }
    private func hasRun(_ agent: Agent) -> Bool {
        switch agent {
        case .pi: followed.contains(.pi)
        case .claude: claudeHasRun
        case .codex: codexHasRun
        case .openCode: openCodeHasRun
        case .antigravity: antigravityHasRun
        }
    }
    private func readsLimits(of agent: Agent) -> Bool { chosenLimits[agent] != false && hasRun(agent) }

    private func forgetLimits() {
        if !readsLimits(of: .claude) { usage.forget() }
        if !readsLimits(of: .codex) { codex.forgetLimits() }
        if !readsLimits(of: .openCode) { openCodeUsage.forget() }
        if !readsLimits(of: .antigravity) { antigravityUsage.forget() }
    }

    // The choice is about what the menu showed as on.
    func toggleLimits(of agent: Agent) {
        let on = !PlanLimits.shown(chosen: chosenLimits, limits: limits).contains(agent)
        chosenLimits[agent] = on
        UserDefaults.standard.set(on, forKey: agent.rawValue + "Limits")
        wantedAt = Date()
        forgetLimits()
        refreshLimits()
        refreshNotch()
    }

    func refreshLimits() {
        let now = Date().timeIntervalSince1970
        if readsLimits(of: .claude) { usage.tick(now: now, watched: notch.isOpen || panelIsOpen) }
        if readsLimits(of: .codex) { codex.tickLimits(now: now) }
        if readsLimits(of: .openCode) { openCodeUsage.tick(now: now, watched: notch.isOpen || panelIsOpen, canAsk: openCode.server != nil) }
        if readsLimits(of: .antigravity) { antigravityUsage.tick(now: now, watched: notch.isOpen || panelIsOpen, canAsk: antigravity.isOpen) }
        let use = todayUse
        if !use.isEmpty, notch.isOpen || panelIsOpen, abs(now - countedAt) >= 10 {
            countedAt = now
            dashboard.refresh()
        }
        (notch.limits, notch.todayUse) = (limits, use)
        notch.update = updates.state
        // The news waits for someone to see it: a reset is often at night.
        guard !resets.isEmpty, notch.ask == nil, notch.guide == nil, !panelIsOpen, userIsHere() else { return }
        let (title, text) = PlanLimits.news(resets)
        notch.tell(title: title, text: text, agent: resets[0].agent)
        resets = []
        iconView.show(.done)
        notch.showLead(.done, badge: iconView.badge)
        if showConfetti { cues.play(.confetti) }
        // With the bot in the menu bar, only the sign says why.
        if showConfetti || !notch.isOn { Confetti.fall(title: notch.isOn ? nil : title, paper: showConfetti) }
    }

    // Unlocked, and the mouse or keyboard used in the last two minutes.
    static func isUserHere() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?["CGSSessionScreenIsLocked"] as? Bool != true, let any = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) < 120
    }

    // The agent's app, from the news of a reset.
    func open(_ agent: Agent) {
        if agent == .claude, let url = URL(string: "claude://code/main-window") {
            NSWorkspace.shared.open(url)
        } else if let id = agent.appID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
    }

    // An agent's own app opens the session itself. For a terminal, the app
    // its process runs in comes to the front.
    // shortcut: the exact tab only in Rex and tmux, which say what runs in each; add
    // another terminal when it does too.
    func focusOther(_ s: Session) {
        if let link = s.appLink, s.source.isApp {
            NSWorkspace.shared.open(link)
        } else if let app = Self.hostApp(of: s.pid) {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else {
            focusPane(id: s.id, pid: s.pid)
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
