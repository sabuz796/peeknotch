import Cocoa

// Shared serial queue for focusing a multiplexer pane. Module-level because an
// extension cannot add stored static properties.
private let focusQueueShared = DispatchQueue(label: "io.github.sabuz796.pistatusbar.focus", qos: .userInitiated)

// The panel: everything that opens, closes, feeds, and quits through the
// popover under the bot, in the menu bar or the notch bar (Now and Dashboard). Key paths live here too,
// because the panel is not an NSMenu, so AppKit dispatches no keyboard
// equivalents for it.
extension StatusController {
    @objc func togglePanel() {
        guard let anchor = notch.isOn ? notch.view : statusItem.button else { return }
        if let shown = panelPopover, shown.isShown {
            closePanel()
            return
        }
        // The panel does not take the keyboard: activating the app here would
        // swallow the keystrokes of whatever the user was typing in. The
        // popover shows and stays shown without being key (measured), and a
        // click inside it activates the app, which is when the key monitor
        // below starts working.
        followAgents() // one of the others may have run for the first time since
        menuPanel.willShow()
        let p = NSPopover()
        p.behavior = .transient
        p.delegate = self
        p.contentViewController = menuPanel
        p.appearance = NSApp.appearance // or the menu bar's, which may be light
        notch.setCovered(true)
        p.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        menuPanel.background.pointsAt = anchor.window?.convertToScreen(anchor.convert(anchor.bounds, to: nil)).midX ?? 0
        panelPopover = p
        startOutsideClickMonitor()
    }

    var panelIsOpen: Bool { panelPopover?.isShown == true }

    func closePanel() {
        stopOutsideClickMonitor()
        panelPopover?.performClose(nil)
    }

    // The status item's frame in screen coordinates, so a click on the bot reads
    // as a toggle and not as an outside click.
    private var statusButtonFrame: NSRect {
        guard let b = statusItem.button, let w = b.window else { return .zero }
        return w.convertToScreen(b.convert(b.bounds, to: nil))
    }

    // A transient popover normally closes on an outside click, but this panel is
    // never key and the app is never active, so AppKit does not see those clicks
    // and the panel stayed up. A global monitor does see them.
    func startOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            guard let p = self.panelPopover, p.isShown else { self.stopOutsideClickMonitor(); return }
            let click = NSEvent.mouseLocation
            if p.contentViewController?.view.window?.frame.contains(click) != true,
               !self.statusButtonFrame.contains(click) {
                self.closePanel()
            }
        }
    }

    func stopOutsideClickMonitor() {
        if let m = outsideClickMonitor {
            NSEvent.removeMonitor(m)
            outsideClickMonitor = nil
        }
    }

    func panelSessions() -> [MenuPanelViewController.SessionRow] {
        Self.panelRows(Array(sessions.values), finishedAt: finishedAt, now: Date().timeIntervalSince1970)
    }

    // Sessions that need the user come first, then work, then idle; ties by
    // recency. An idle one is old after two hours, and after a day it has no row.
    static func panelRows(_ sessions: [Session], finishedAt: [String: Double] = [:],
                          now: Double) -> [MenuPanelViewController.SessionRow] {
        sessions.map { s in
            // Display only: the reading's cue is not used here.
            (s, SessionReading.read(s, previous: nil, now: now))
        }.sorted { a, b in
            let pa = SessionReading.priority(of: a.1.effective), pb = SessionReading.priority(of: b.1.effective)
            return pa == pb ? a.0.ts > b.0.ts : pa > pb
        }.compactMap { s, r in
            let bot = SessionReading.botState(of: r.effective)
            let idleFor = bot == .idle ? now - s.ts : 0
            if idleFor >= 86_400 { return nil }
            // A row named by its first prompt says which project it is in.
            // The others' names say little about where, and their rows which one it is.
            let project = s.source == .pi && r.name == SessionReading.shortName(s) ? "" : s.project
            let source = s.source == .pi ? "" : s.source.agent.label + (s.source.isApp ? " app" : " CLI")
            let rested = bot == .idle ? SessionReading.rested(since: s.ts, now: now) : ""
            return (bot, r.name, SessionReading.joined([source, project, r.sub, rested], separator: " · "), r.elapsed, s.id, focusHint(s),
                    SessionReading.badge(bot, finishedAt: finishedAt[s.id], now: now),
                    SessionReading.orbState(of: r.effective, label: s.label), s.source.agent, idleFor >= 7200)
        }
    }

    // A pane id is an exact target; without one the terminal app is raised.
    static func focusHint(_ s: Session) -> String {
        if s.source.isApp { return (s.appLink == nil ? "Open " : "Open this session in ") + s.source.agent.label }
        if s.source != .pi { return "Bring its terminal to the front" }
        guard let name = terminalName(s) else { return "" }
        return name == s.terminalApp ? "Focus this session in \(name)" : "Bring \(name) to the front"
    }

    // ⌘D: the Dashboard view of the same popover.
    func showDashboard() {
        if !panelIsOpen { togglePanel() }
        menuPanel.select(.dashboard)
    }

    func toggleByKey(_ key: String) {
        if let source = SessionSource(rawValue: key) { return toggle(source) }
        if key.hasSuffix("Limits"), let agent = Agent(rawValue: String(key.dropLast(6))) { return toggleLimits(of: agent) }
        let on: Bool
        switch key {
        case "openAtLogin":
            toggleOpenAtLogin() // macOS keeps this one
            return
        case "checkForUpdates": return updates.check()
        case "checksDaily": // Sparkle keeps this one
            updates.checksDaily.toggle()
            return
        case "confetti":
            showConfetti.toggle()
            on = showConfetti
        case "showTimer":
            showTimer.toggle()
            on = showTimer
        case "showLabel":
            showLabel.toggle()
            on = showLabel
        case "hideWhenIdle":
            hideWhenIdle.toggle()
            on = hideWhenIdle
        case "notchBar":
            closePanel() // it hangs from the bot that is about to go
            placeBot(inNotch: !notch.isOn)
            on = notch.isOn
        case "permissionSound":
            cues.permissionEnabled.toggle()
            on = cues.permissionEnabled
        case "doneSound":
            cues.doneEnabled.toggle()
            on = cues.doneEnabled
        case "confettiSound":
            cues.confettiEnabled.toggle()
            on = cues.confettiEnabled
        case "touchBar":
            touchBar.setOn(!touchBar.isOn)
            on = touchBar.isOn
            iconView.mirrorsChanged()
        case "touchBarText":
            touchBarShowText.toggle()
            on = touchBarShowText
        case "touchBarTimer":
            touchBarShowTimer.toggle()
            on = touchBarShowTimer
        default:
            return
        }
        UserDefaults.standard.set(on, forKey: key)
        wantedAt = Date()
        // Sound choices play back so they are audible without waiting for a
        // turn; turning a cue off is silent, matching the native-menu days.
        switch key {
        case "permissionSound": if on { cues.play(.permission) }
        case "doneSound": if on { cues.play(.done) }
        case "confettiSound": if on { cues.play(.confetti) }
        case "confetti": if on { Confetti.fall(); cues.play(.confetti) }
        default: break
        }
        evaluate()
        refreshNotch()
    }

    // App-level keyboard paths, usable once the app is active (after a click
    // inside the panel). A local monitor only hears events the app receives,
    // so these do not fire while another app has the keyboard.
    func startKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53, self.panelIsOpen {
                self.closePanel()
                return nil
            }
            if event.modifierFlags.contains(.command),
               let ch = event.charactersIgnoringModifiers?.lowercased() {
                switch ch {
                case "d":
                    self.showDashboard()
                    return nil
                case "q":
                    self.quit()
                    return nil
                default:
                    break
                }
            }
            return event
        }
    }

    private func stopKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    func teardown() {
        // Take the bot off the Touch Bar on the way out, not just with the process.
        touchBar.setOn(false)
        notch.setOn(false)
        stopKeyMonitor()
        stopOutsideClickMonitor()
    }

    // The notch bar: who is asking, every session, and how many are working.
    func refreshNotch() {
        guard notch.isOn else { return }
        let now = Date().timeIntervalSince1970
        answered = answered.filter { now - $0.value < NotchRules.answerGrace }
        notch.update(rows: panelSessions(), asks: NotchRules.pending(Array(sessions.values), answered: Set(answered.keys), now: now))
        // A question comes first: it opens where the panel hangs.
        if notch.ask != nil, panelIsOpen { closePanel() }
    }

    // Allow or Deny was clicked. The extension collects the answer and closes
    // the terminal's question; until then the request is hidden here.
    func answer(_ ask: NotchRules.Ask, allow: Bool) {
        guard writePermissionAnswer(id: ask.id, allow: allow) else {
            logEvent(level: "error", source: "app", event: "permission-answer-failed")
            return
        }
        answered[ask.id] = Date().timeIntervalSince1970
        refreshNotch()
    }

    func notchCard(id: String) -> NotchRules.Card? {
        // The card quotes the session; from the others' the app takes only numbers and names.
        guard sessions[id]?.source == .pi else { return nil }
        return sessions[id].map { NotchRules.card($0, finishedAt: finishedAt[id], now: Date().timeIntervalSince1970) }
    }

    func focusSession(id: String) {
        guard let s = sessions[id] else { return }
        if s.source != .pi { focusOther(s); return }
        focusSession(id: s.id, app: s.terminalApp, pane: s.terminalWindowId,
                     workspace: s.terminalWorkspaceId, termProgram: s.termProgram)
    }

    // Focus the session's terminal. A pane id (cmux, tmux, Rex) is exact: it runs
    // the multiplexer's own focus command for that pane. Without one the only
    // reachable target is the terminal app itself, raised to the front —
    // best effort, still far better than a dead row.
    func focusSession(id: String, app: String, pane: String, workspace: String, termProgram: String) {
        focusQueue.async {
            if pane.isEmpty || app.isEmpty {
                if let name = terminalAppName(termProgram) { _ = Self.runCLI(["open", "-a", name]) }
                return
            }
            var failed = false
            switch app {
            case "cmux":
                _ = Self.runCLI(["open", "-a", "cmux"])
                var args = ["cmux", "focus-pane", "--pane", pane]
                if !workspace.isEmpty { args += ["--workspace", workspace] }
                failed = Self.runCLILogged(args) != 0
            case "tmux":
                failed = Self.runCLILogged(["tmux", "select-window", "-t", pane]) != 0
                if !failed {
                    _ = Self.runCLI(["tmux", "select-pane", "-t", pane])
                    // tmux runs inside another terminal: raise the one showing it.
                    let clients = Self.runCLI(["tmux", "list-clients", "-t", pane, "-F", "#{client_activity} #{client_pid}"]).out
                    if let app = tmuxClient(clients).flatMap(Self.hostApp) { _ = Self.runCLI(["open", app.path]) }
                }
            case "Rex":
                _ = Self.runCLI(["open", "-a", "Rex"])
                guard let inspect = rexInspectCommand(pane) else { return }
                let found = Self.runCLI(inspect)
                if let show = rexShowCommand(pane, inspected: found.out) {
                    // A refusal means Remote Control is off, not a stale pane.
                    _ = Self.runCLILogged(show)
                } else {
                    failed = true
                }
            default:
                return
            }
            if failed {
                // A nonzero exit means the pane id is probably stale (pane
                // closed or moved). The marker names the session, so the Pi
                // process that owns it re-detects immediately.
                let marker: [String: Any] = ["sessionId": id,
                                             "ts": Int(Date().timeIntervalSince1970)]
                try? JSONSerialization.data(withJSONObject: marker)
                    .write(to: URL(fileURLWithPath: refreshPanePath), options: .atomic)
            }
        }
    }

    // The app a process runs in: its nearest ancestor that is a normal app.
    static func hostApp(of pid: Int32) -> URL? {
        SessionRules.ancestors(pid).lazy.compactMap(NSRunningApplication.init(processIdentifier:))
            .first { $0.activationPolicy == .regular }?.bundleURL
    }

    // Rex and tmux run their panes themselves, so a process in one has no app above
    // it. The pane is the way there.
    func focusPane(id: String, pid: Int32) {
        focusQueue.async { [weak self] in
            let above = SessionRules.ancestors(pid)
            if let inside = insideRex(above) {
                let pane = rexPane(holding: inside) { Self.runCLI($0).out }
                // Without its pane, at least Rex comes to the front.
                self?.focusSession(id: id, app: "Rex", pane: pane ?? "", workspace: "", termProgram: "rex")
                return
            }
            let panes = Self.runCLI(["tmux", "list-panes", "-a", "-F", "#{pane_id} #{pane_pid}"]).out
            guard let pane = tmuxPane(panes, holding: above) else { return }
            self?.focusSession(id: id, app: "tmux", pane: pane, workspace: "", termProgram: "")
        }
    }

    // Runs a CLI and logs command + exit, so a silent focus failure in the
    // field (a GUI PATH, a stale pane id) leaves evidence in log.jsonl.
    private static func runCLILogged(_ args: [String]) -> Int32 {
        let (status, _, stderr) = runCLI(args)
        logEvent(level: "info", source: "app", event: "focus-cli",
                 ["cmd": args.joined(separator: " "), "exit": String(status), "stderr": stderr])
        return status
    }

    // Runs the CLI and waits, with the shared 2 s timeout. Returns the exit
    // status, stdout and stderr, or -1 and nothing when the tool could not be
    // launched or ran too long.
    private static func runCLI(_ args: [String]) -> (status: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = args
        // A GUI-launched app inherits launchd's minimal PATH (/usr/bin, /bin, …),
        // so `env cmux` never finds /opt/homebrew/bin/cmux and focus fails
        // silently. Front-load the standard CLI homes; tools elsewhere on the
        // user's PATH stay out of reach (rare, self-built binaries).
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        guard let result = runProcess(p, timeout: 2) else { return (-1, "", "") }
        func text(_ data: Data) -> String {
            String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (result.status, text(result.out), text(result.err))
    }

    // Serializes focus calls so rapid clicks do not interleave.
    private var focusQueue: DispatchQueue { focusQueueShared }
}

// The popover can close on its own (transient behavior) as well as through
// closePanel, so the cleanup hangs off the close itself.
extension StatusController: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        stopOutsideClickMonitor()
        menuPanel.didClose()
        notch.setCovered(false)
    }
}
