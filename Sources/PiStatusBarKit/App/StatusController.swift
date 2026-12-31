import Cocoa
import CryptoKit

final class StatusController: NSObject {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    lazy var iconView: BotView = {
        let v = BotView()
        guard let button = statusItem.button else { return v }
        // Transparent placeholder reserves the 22px image slot in the
        // button layout; the live layers draw over it. Title flows right.
        button.image = NSImage(size: NSSize(width: 22, height: 22))
        button.imagePosition = .imageLeading
        button.addSubview(v)
        return v
    }()
    // Pin the overlay onto the image slot the button actually reserves.
    // Pinning at x:0 left the icon sitting a few px left of the text, because
    // NSButton insets its content and centers image + title as a group.
    func layoutIcon() {
        guard let button = statusItem.button else { return }
        let size = BotShape.canvas
        var slot = NSRect(x: 0, y: round((button.bounds.height - size) / 2), width: size, height: size)
        if let cell = button.cell as? NSButtonCell {
            let rect = cell.imageRect(forBounds: button.bounds)
            if rect.width > 0.5 && rect.width < button.bounds.width {
                slot.origin.x = round(rect.midX - size / 2)
            }
        }
        iconView.frame = slot
    }

    var pollTimer: Timer?
    let touchBar = TouchBarController()
    // The session the Touch Bar shows, so a tap there can focus it.
    var touchBarLead: Session?
    // The Touch Bar's own text settings, apart from the menu bar's.
    var touchBarShowText = true
    var touchBarShowTimer = true

    let notch = NotchController()
    // Requests answered from the notch and when, until the extension collects them.
    var answered: [String: Double] = [:]

    let launchedAt = Date()
    // When the user last asked for the bot: opened the app or changed a setting.
    var wantedAt = Date()
    var notNeededSince: Date?
    let launchGrace: TimeInterval = 5
    let idleQuitDelay: TimeInterval = 3

    var sessions: [String: Session] = [:]
    var fileMTimes: [String: Date] = [:]
    var claudeMTimes: [String: Date] = [:]
    var claudeDir = claudeSessionDir
    let claudeActivity = ClaudeActivity()
    let usage = ClaudeUsage()
    let codex = CodexSessions()
    let openCode = OpenCodeSessions(), openCodeUsage = ClaudeUsage()
    let antigravity = AntigravitySessions(), antigravityUsage = ClaudeUsage()
    var resets: [PlanLimit.Kind] = [] // not yet told
    var userIsHere: () -> Bool = StatusController.isUserHere
    var installed = StatusController.findInstalled(), installedAt = Date()
    var seen: Set<SessionSource> = [] // had a session since launch
    var hidden: Set<SessionSource> = [] // turned off in the menu
    let updates = Updater()
    var needsReady = true // no session yet, and not yet said how to start one
    var chosenLimits: [Agent: Bool] = [:] // in the menu
    var showConfetti = true, countedAt = 0.0 // today's use
    var panelPopover: NSPopover?
    var keyMonitor: Any?
    // Global mouse monitor that dismisses the panel on an outside click.
    var outsideClickMonitor: Any?
    private(set) lazy var menuPanel: MenuPanelViewController = {
        let vc = MenuPanelViewController(store: dashboard)
        vc.limits = { [weak self] in self?.limits ?? [] }
        vc.todayUse = { [weak self] in self?.todayUse ?? [:] }
        vc.rows = { [weak self] in self?.panelSessions() ?? [] }
        vc.settings = { [weak self] in
            guard let self else { return .off }
            return .init(openAtLogin: self.opensAtLogin, showTimer: self.showTimer, showText: self.showLabel, hideWhenIdle: self.hideWhenIdle,
                         notch: self.notch.isOn,
                         permission: self.cues.permissionEnabled, finish: self.cues.doneEnabled,
                         installed: self.installed, followed: self.followed, limits: PlanLimits.shown(chosen: self.chosenLimits, limits: self.limits), confetti: self.showConfetti, confettiSound: self.cues.confettiEnabled,
                         canUpdate: self.updates.canCheck, checksDaily: self.updates.checksDaily,
                         touchBar: TouchBarHardware.present
                             ? .init(on: self.touchBar.isOn, showText: self.touchBarShowText,
                                     showTimer: self.touchBarShowTimer)
                             : nil)
        }
        vc.updateLine = { [weak self] in self?.updates.state.line }
        vc.guideClicked = { [weak self] in self?.act(on: $0) }
        vc.toggled = { [weak self] key in self?.toggleByKey(key) }
        // Read the session at click time: a failed focus makes the extension
        // write a new pane id while the panel stays open.
        vc.focusSessionRequested = { [weak self] id in
            self?.focusSession(id: id)
        }
        vc.reportRequested = {
            guard let url = URL(string: issuesURL) else { return }
            NSWorkspace.shared.open(url)
        }
        // The About panel is a window: it needs the app active to come forward.
        vc.aboutRequested = { [weak self] in
            self?.closePanel()
            if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
            NSApp.orderFrontStandardAboutPanel(nil)
        }
        vc.quitRequested = { [weak self] in self?.quit() }
        return vc
    }()


    // One bot at a time: in the notch bar or in the menu bar, never in neither.
    func placeBot(inNotch: Bool) {
        notch.setOn(inNotch)
        showItem(!inNotch)
    }

    private func showItem(_ on: Bool) {
        // Hiding the item makes older macOS forget the place the user gave it.
        let place = "NSStatusItem Preferred Position PiStatusBar"
        let saved = UserDefaults.standard.object(forKey: place)
        statusItem.isVisible = on
        if let saved { UserDefaults.standard.set(saved, forKey: place) }
    }

    var activeBase = ""
    var startedAt: Double = 0
    var lastTitleText: String? = nil
    let dashboard: DashboardStore

    var showTimer = true
    var showLabel = true
    // Leave the menu bar after idleQuitAfter with nothing happening. Off keeps
    // the bot up for as long as a Pi session is open.
    var hideWhenIdle = true
    let cues = CuePlayer()
    // Last reported state per session, tracked outside Session because a state
    // file rewrite replaces the Session struct and would reset its stored state.
    // The sound follows the reported state: a staleness timeout leaves it alone.
    var lastReported: [String: String] = [:]
    // When each session last finished a turn (its done cue), for the green tick.
    var finishedAt: [String: Double] = [:]

    override init() {
        // Copies nothing once there is a new one.
        try? FileManager.default.copyItem(atPath: oldDashboardCachePath, toPath: dashboardCachePath)
        dashboard = DashboardStore(cachePath: dashboardCachePath, sessionRoot: sessionRootDir, claudeRoot: claudeProjectDir,
                                   codexRoot: codexDir + "/sessions", openCodePath: openCodeDir + "/opencode.db",
                                   antigravityRoot: antigravityDir)
        super.init()
        let d = UserDefaults.standard
        if d.object(forKey: "showTimer") != nil { showTimer = d.bool(forKey: "showTimer") }
        if d.object(forKey: "showLabel") != nil { showLabel = d.bool(forKey: "showLabel") }
        if d.object(forKey: "hideWhenIdle") != nil { hideWhenIdle = d.bool(forKey: "hideWhenIdle") }
        if d.object(forKey: "permissionSound") != nil { cues.permissionEnabled = d.bool(forKey: "permissionSound") }
        if d.object(forKey: "doneSound") != nil { cues.doneEnabled = d.bool(forKey: "doneSound") }
        if d.object(forKey: "confettiSound") != nil { cues.confettiEnabled = d.bool(forKey: "confettiSound") }
        hidden = Set(SessionSource.allCases.filter { d.object(forKey: $0.rawValue) != nil && !d.bool(forKey: $0.rawValue) })
        for agent in Agent.allCases where d.object(forKey: agent.rawValue + "Limits") != nil {
            chosenLimits[agent] = d.bool(forKey: agent.rawValue + "Limits")
        }
        if d.object(forKey: "confetti") != nil { showConfetti = d.bool(forKey: "confetti") }
        if d.object(forKey: "touchBarText") != nil { touchBarShowText = d.bool(forKey: "touchBarText") }
        if d.object(forKey: "touchBarTimer") != nil { touchBarShowTimer = d.bool(forKey: "touchBarTimer") }
        // On by default where there is a Touch Bar; never touched where there is none.
        if TouchBarHardware.present, d.object(forKey: "touchBar") == nil || d.bool(forKey: "touchBar") {
            touchBar.setOn(true)
        }
        // A fixed name for the menu bar item. Without one, macOS names it after
        // its changing text, so every relaunch looks like a new item: it lands
        // at the far left (inside a bar manager's hidden section) instead of
        // the place the user gave it.
        statusItem.autosaveName = "PiStatusBar"
        // Write PID file for extension's appRunning() check
        makePrivateDirectory(stateRootDir)
        // The extension creates state.d on its first write, but the poll reads
        // it before that. Without the directory every read fails and logs a
        // warning on each 0.4s tick.
        makePrivateDirectory(stateDir)
        try? String(ProcessInfo.processInfo.processIdentifier).write(toFile: appPidPath, atomically: true, encoding: .utf8)
        statusItem.button?.action = #selector(togglePanel)
        statusItem.button?.target = self
        _ = iconView
        iconView.mirrors = { [weak self] in self?.touchBar.mirrors ?? [] }
        touchBar.tapped = { [weak self] in
            guard let self, let s = self.touchBarLead else { return }
            self.focusSession(id: s.id)
        }
        iconView.mirrorsChanged()
        notch.answered = { [weak self] ask, allow in self?.answer(ask, allow: allow) }
        notch.card = { [weak self] id in self?.notchCard(id: id) }
        notch.focusRequested = { [weak self] id in self?.focusSession(id: id) }
        let wasReset: ([PlanLimit.Kind]) -> Void = { [weak self] kinds in
            guard let self else { return }
            self.resets += kinds.filter { !self.resets.contains($0) }
        }
        usage.wasReset = wasReset
        codex.wasReset = wasReset
        openCodeUsage.wasReset = wasReset
        setUpOpenCodeLimits()
        antigravityUsage.wasReset = wasReset
        setUpAntigravityLimits()
        notch.guideEnded = { [weak self] in self?.updates.closeCard() }
        notch.guideClicked = { [weak self] in self?.act(on: $0) }
        notch.agentRequested = { [weak self] agent in self?.open(agent) }
        notch.dashboardRequested = { [weak self] in self?.showDashboard() }
        notch.settingsRequested = { [weak self] in
            guard let self else { return }
            if self.notch.isCovered { self.closePanel() } else { self.notch.show(self.menuPanel.settingsMenu()) }
        }
        placeBot(inNotch: d.object(forKey: "notchBar") == nil || d.bool(forKey: "notchBar"))
        render(label: "", bot: .idle, startedAt: 0)
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
        tick()
        startKeyMonitor()
        // Opening the app while it hides brings the bot back. A click in the
        // panel also activates the app, and does not.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            if let self, !self.panelIsOpen { self.wantedAt = Date() }
        }
        // A new launch voids a prior explicit Quit.
        try? FileManager.default.removeItem(atPath: quitIntentPath)
        ensureExtensionInstalled()
        updates.changed = { [weak self] in
            guard let self else { return }
            self.refreshGuide()
            self.refreshNotch()
            if self.panelIsOpen { self.menuPanel.refreshSessions(self.panelSessions()) }
        }
        updates.start()
        // Warm the dashboard cache in the background so the first open renders
        // real numbers instead of the empty snapshot.
        followAgents()
        dashboard.refresh()
    }

    // MARK: extension install

    // First launch (and every version change): copy the bundled extension into
    // ~/.pi/agent/extensions/ so Pi loads it. Never touches other config.
    // The content is what decides, not the version: a rebuilt bundle with the
    // same version string still ships its fixes. An edited copy on disk is
    // replaced, but kept next to it as .bak so the edit is recoverable.
    // No signature check: anything that can edit the bundle as this user can
    // write the installed extension directly, so a check would stop no one.
    func ensureExtensionInstalled() {
        guard let src = Bundle.main.path(forResource: "pi-statusbar", ofType: "ts") else { return }
        let dest = (NSHomeDirectory() as NSString).appendingPathComponent(".pi/agent/extensions/pi-statusbar.ts")
        var last = UserDefaults.standard.string(forKey: "installedExtension")
        Self.installExtension(src: src, dest: dest, last: &last)
        UserDefaults.standard.set(last, forKey: "installedExtension")
    }

    // `last` is the fingerprint of the copy the app put there itself.
    static func installExtension(src: String, dest: String, last: inout String?, logPath: String = logFilePath) {
        do {
            try FileManager.default.createDirectory(atPath: (dest as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            let new = try Data(contentsOf: URL(fileURLWithPath: src))
            let old = try FileManager.default.fileExists(atPath: dest) ? Data(contentsOf: URL(fileURLWithPath: dest)) : nil
            if old != new {
                // Not the app's own last copy: that is no edit, and would take the place of one.
                // Throwing here keeps the edited file rather than replacing it
                // without a copy (the catch logs extension-install-failed).
                if let old, fingerprint(old) != last {
                    try old.write(to: URL(fileURLWithPath: dest + ".bak"), options: .atomic)
                }
                try new.write(to: URL(fileURLWithPath: dest), options: .atomic) // in one step: Pi may start right now
            }
            last = fingerprint(new)
        } catch {
            logEvent(level: "error", source: "app", event: "extension-install-failed",
                     ["detail": String(describing: error)], to: logPath)
        }
    }
    private static func fingerprint(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    // MARK: polling

    func tick() {
        reloadSessions()
        evaluate()
        refreshInstalled()
        refreshGuide()
        checkLifecycle()
        refreshLimits()
        refreshNotch()
        if panelPopover?.isShown == true { menuPanel.refreshSessions(panelSessions()) }
    }

    func reloadSessions() {
        if !unfollowed.contains(.pi) {
            let (loaded, removed) = SessionRules.loadSessions(stateDir: stateDir, mtimes: &fileMTimes)
            for id in removed { forget(id) }
            for (id, s) in loaded { sessions[id] = s }
        }
        reloadClaude()
        reloadCodex()
        reloadOpenCode()
        reloadAntigravity()
    }

    func forget(_ id: String) {
        sessions[id]?.claudeID.map(claudeActivity.forget)
        sessions[id] = nil
        lastReported[id] = nil
        finishedAt[id] = nil
    }

    // All that an agent has open now, in place of what it had.
    func replaceSessions(of agent: Agent, with open: [Session]) {
        let open = open.filter { !unfollowed.contains($0.source) }, ids = Set(open.map(\.id))
        for s in Array(sessions.values) where s.source.agent == agent && !ids.contains(s.id) { forget(s.id) }
        for s in open { sessions[s.id] = s }
    }

    func evaluate() {
        let now = Date().timeIntervalSince1970
        // A real finished turn (the done cue), not a staleness timeout or an
        // abort: only that earns the happy hop.
        var finished = false
        for id in Array(sessions.keys) {
            guard var s = sessions[id] else { continue }
            // What a session file means lives in SessionReading; the mechanics
            // of which file to delete stay in SessionRules. A reaped session is
            // silent: SessionRules.cueToPlay drops its cue, so a staleness
            // timeout does not sound like a finished turn.
            let alive = SessionRules.processAlive(s.pid)
            let reading = SessionReading.read(s, previous: lastReported[id], now: now)
            let reaped = SessionRules.shouldReap(state: s.state, ts: s.ts, pid: s.pid,
                                                 processAlive: alive,
                                                 processStart: alive ? SessionRules.processStartTime(s.pid) : nil,
                                                 now: now)
            if let cue = SessionRules.cueToPlay(reading, reaped: reaped) {
                cues.play(cue)
                if cue == .done {
                    finished = true
                    finishedAt[id] = now
                    notch.finish(NotchRules.finished(s, now: now))
                }
            }
            if reaped {
                // The others' own files are theirs to delete.
                if s.source == .pi {
                    try? FileManager.default.removeItem(atPath: (stateDir as NSString).appendingPathComponent(id + ".json"))
                    fileMTimes[id + ".json"] = nil
                }
                forget(id)
                continue
            }
            s.eff = reading.effective
            lastReported[id] = s.state
            sessions[id] = s
        }
        let lead = SessionReading.lead(Array(sessions.values), now: now)
        // The menu bar (and the Touch Bar, which mirrors it): red while the lead
        // needs you, else a green tick for any session that just finished.
        iconView.badge = SessionReading.badge(lead.map { SessionReading.botState(of: $0.eff) } ?? .idle,
                                              finishedAt: finishedAt.values.max(), now: now)
        statusItem.button?.toolTip = lead.map { s in
            // Display only: the reading's cue is not used here.
            let r = SessionReading.read(s, previous: nil, now: now)
            return "\(r.glyph) \(r.name) — " + SessionReading.joined([r.sub, r.elapsed], separator: " · ")
        }
        if touchBar.isOn {
            // The lead is the newest session when all are idle.
            touchBarLead = lead
            let r = touchBarLead.map { SessionReading.read($0, previous: nil, now: now) }
            touchBar.update(text: TouchBarController.text(activity: r?.sub, elapsed: r?.elapsed ?? "",
                                                          showText: touchBarShowText, showTimer: touchBarShowTimer))
            touchBar.follow(Set(sessions.keys))
        }
        guard let lead = lead else { renderResting(finished: finished); return }
        switch SessionReading.botState(of: lead.eff) {
        case .waiting:
            render(label: showLabel ? lead.label : "", bot: .waiting, startedAt: 0)
        case .working:
            let working = SessionReading.workingText(lead)
            let text = showLabel ? (working.isEmpty ? "Working…" : working) : ""
            render(label: text, bot: .working, startedAt: lead.startedAt)
        case .idle, .done:
            renderResting(finished: finished)
        }
    }

    func renderResting(finished: Bool = false) { render(label: "", bot: finished ? .done : .idle, startedAt: 0) }

    func checkLifecycle() {
        let now = Date()
        if now.timeIntervalSince(launchedAt) < launchGrace { return }
        // An open panel pins the app: never quit out from under it.
        if panelPopover?.isShown == true {
            notNeededSince = nil
            return
        }
        // So does the card that says how to begin, an update under way, and a Mac with nothing to follow.
        if notch.guide != nil || updates.state.isBusy || followed.isEmpty {
            notNeededSince = nil
            setAway(false)
            return
        }
        // A live session keeps the bot up, unless Hide After 5 Minutes is on
        // and every session has done nothing for idleQuitAfter. Dead sessions
        // were already reaped by evaluate(), so `sessions` is the live set.
        // With none, what is left is to wait for the others, out of sight.
        let isOpen = !sessions.isEmpty
        let idle = isOpen
            ? hideWhenIdle && SessionRules.idleLongEnough(Array(sessions.values), now: now.timeIntervalSince1970,
                                                          since: wantedAt.timeIntervalSince1970)
            : now.timeIntervalSince(wantedAt) >= SessionRules.idleQuitAfter
        let presence = SessionRules.presence(open: isOpen, idle: idle, inNotch: notch.isOn, followsOthers: !followed.subtracting([.pi]).isEmpty)
        if presence != .quit {
            notNeededSince = nil
            setAway(presence == .hide)
            return
        }
        if let since = notNeededSince {
            if now.timeIntervalSince(since) >= idleQuitDelay {
                logEvent(level: "info", source: "app", event: isOpen ? "quit-idle" : "quit-no-pi")
                NSApp.terminate(nil)
            }
        } else {
            notNeededSince = now
        }
    }

    // Out of sight, the bot costs no animation on the Touch Bar either.
    private func setAway(_ away: Bool) {
        guard away != notch.isAway else { return }
        notch.isAway = away
        if !notch.isOn { showItem(!away) }
        touchBar.isAway = away
        iconView.mirrorsChanged()
    }

    // MARK: render

    // The bot animates itself; this only says which state to play and keeps
    // the title and the icon's slot in step with it.
    func render(label: String, bot: BotState, startedAt: Double) {
        activeBase = label
        self.startedAt = startedAt
        iconView.show(bot)
        notch.showLead(bot, badge: iconView.badge)
        applyTitle()
        layoutIcon()
    }

    func applyTitle() {
        guard let button = statusItem.button else { return }
        var text = activeBase
        if showTimer, startedAt > 0 {
            let clock = SessionReading.elapsed(max(0, Int(Date().timeIntervalSince1970 - startedAt)))
            text = SessionReading.joined([text, clock], separator: "  ")
        }
        guard text != lastTitleText else { return }
        lastTitleText = text
        if text.isEmpty {
            button.imagePosition = .imageOnly
            button.attributedTitle = NSAttributedString(string: "")
            return
        }
        button.imagePosition = .imageLeading
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.labelColor,
            .font: NSFont.monospacedDigitSystemFont(ofSize: 0, weight: .regular),
        ]
        button.attributedTitle = NSAttributedString(string: " \(text)", attributes: attrs)
    }

    @objc func quit() {
        if !writeQuitIntent() {
            logEvent(level: "error", source: "app", event: "quit-marker-failed")
        }
        NSApp.terminate(nil)
    }
}

