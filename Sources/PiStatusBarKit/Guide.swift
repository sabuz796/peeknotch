import Cocoa

// What to tell someone with no session: to install one of the agents, or to start
// the one they have. Without it the app would only leave again. An update
// uses the same card.
struct Guide: Equatable {
    enum Button: String {
        case getPi = "Pi", getClaude = "Claude", getCodex = "Codex", getOpenCode = "OpenCode", getAntigravity = "Antigravity"
        case quit = "Quit", login = "Open at Login", ok = "OK"
        case update = "Update", install = "Install and Relaunch", relaunch = "Relaunch", later = "Later", cancel = "Cancel", retry = "Try Again"
    }
    let title: String, text: String, buttons: [Button]
    var stays = true // until a click, not only for ten seconds
    var progress: Int? // percent
    var isWelcome: Bool { buttons.contains(.quit) }
}

extension Guide {
    init(followed: Set<SessionSource>) {
        guard !followed.isEmpty else {
            self.init(title: "Welcome to PeekNotch", text: "I show your Pi, Claude Code, Codex, OpenCode and Antigravity sessions up here. Get one of them to begin:",
                      buttons: [.getPi, .getClaude, .getCodex, .getOpenCode, .getAntigravity, .quit])
            return
        }
        let what: String
        switch followed {
        case [.pi]: what = "Start Pi in your terminal"
        case [.claudeCLI]: what = "Start Claude Code in your terminal"
        case [.claudeApp]: what = "Start a Code session in the Claude app"
        case [.codexCLI]: what = "Start Codex in your terminal"
        case [.codexApp]: what = "Start a task in the Codex app"
        case [.openCodeCLI]: what = "Start OpenCode in your terminal"
        case [.openCodeApp]: what = "Start a session in the OpenCode app"
        case [.antigravityCLI]: what = "Start Antigravity in your terminal"
        case [.antigravityApp]: what = "Start a conversation in the Antigravity app"
        default:
            // Each agent once, also with both its CLI and its app.
            let names = [Agent.pi, .claude, .codex, .openCode, .antigravity].filter { followed.map(\.agent).contains($0) }.map(\.label)
            what = "Open " + names.dropLast().joined(separator: ", ") + (names.count > 1 ? " or " : "") + names[names.count - 1]
        }
        // Pi starts this app by itself, the others do not.
        self.init(title: "Ready", text: what + " and I’ll appear.", buttons: followed == [.pi] ? [.ok] : [.login, .ok], stays: false)
    }
}

final class GuideButtons: NSStackView {
    var clicked: (Guide.Button) -> Void = { _ in }

    // The same buttons stay in place: new ones between mouse down and up would
    // lose the click.
    func show(_ choices: [Guide.Button]) {
        guard choices.map(\.rawValue) != buttons.map(\.label) else { return }
        (orientation, alignment, spacing) = (.vertical, .leading, 8)
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (n, choice) in choices.enumerated() {
            if n % 4 == 0 { addArrangedSubview(NSStackView()) } // more do not fit in one row
            let grey = [.quit, .later, .cancel].contains(choice) || (choice == .ok && choices.count > 1)
            let b = NotchButton(choice.rawValue, fill: grey ? NSColor(white: 0.2, alpha: 1) : .white, text: grey ? .white : .black)
            b.target = self
            b.action = #selector(click(_:))
            (arrangedSubviews.last as? NSStackView)?.addArrangedSubview(b)
        }
    }
    var buttons: [NotchButton] { arrangedSubviews.flatMap(\.subviews).compactMap { $0 as? NotchButton } }
    @objc private func click(_ sender: NotchButton) { Guide.Button(rawValue: sender.label).map(clicked) }
}

extension StatusController {
    // What is on this Mac: the program itself, or what it leaves once it has run.
    // Not ~/.pi, which this app makes too.
    static func findInstalled(home: String = NSHomeDirectory(), folders: [String]? = nil,
                              claudeApp: Bool = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeAppID) != nil,
                              codexApp: Bool = NSWorkspace.shared.urlForApplication(withBundleIdentifier: codexAppID) != nil,
                              openCodeApp: Bool = NSWorkspace.shared.urlForApplication(withBundleIdentifier: openCodeAppID) != nil,
                              antigravityApp: Bool = NSWorkspace.shared.urlForApplication(withBundleIdentifier: antigravityAppID) != nil) -> Set<SessionSource> {
        let files = FileManager.default, folders = folders ?? ClaudeUsage.folders(home: home)
        func has(_ program: String) -> Bool { folders.contains { files.isExecutableFile(atPath: $0 + "/" + program) } }
        var found: Set<SessionSource> = Set((claudeApp ? [.claudeApp] : []) + (codexApp ? [.codexApp] : [])
                                       + (openCodeApp ? [.openCodeApp] : []) + (antigravityApp ? [.antigravityApp] : []))
        if has("pi") || files.fileExists(atPath: home + "/.pi/agent/sessions") { found.insert(.pi) }
        if has("claude") || (!claudeApp && files.fileExists(atPath: home + "/.claude/sessions")) { found.insert(.claudeCLI) }
        if has("codex") || (!codexApp && files.fileExists(atPath: home + "/.codex/sessions")) { found.insert(.codexCLI) }
        if has("opencode") || files.isExecutableFile(atPath: home + "/.opencode/bin/opencode")
            || (!openCodeApp && files.fileExists(atPath: home + "/.local/share/opencode/opencode.db")) { found.insert(.openCodeCLI) }
        if has("agy") || files.fileExists(atPath: home + "/.gemini/antigravity-cli") { found.insert(.antigravityCLI) }
        return found
    }

    // Looks again every few seconds, so a new install shows up by itself. One
    // that has a session is there, wherever it is installed.
    func refreshInstalled() {
        guard Date().timeIntervalSince(installedAt) >= 5 else { return }
        installedAt = Date()
        seen.formUnion(sessions.values.map(\.source))
        let new = Self.findInstalled().union(seen), before = unfollowed
        guard new != installed else { return }
        installed = new
        if unfollowed != before { reloadSources() } else { followAgents() }
    }

    func refreshGuide() {
        if !sessions.isEmpty { needsReady = false } // closing it later is no reason to explain
        if let card = updates.state.card {
            needsReady = false
            notch.show(guide: card)
            return
        }
        guard sessions.isEmpty else { return notch.show(guide: nil) }
        let guide = Guide(followed: followed)
        if guide.isWelcome {
            needsReady = true
            notch.show(guide: guide)
        } else if needsReady {
            // Pi writes its file just before it starts the app; a moment to be sure.
            guard Date().timeIntervalSince(launchedAt) >= 1 else { return }
            needsReady = false
            // After a login nobody asked for it.
            if notch.guide != nil || !opensAtLogin { notch.show(guide: guide) }
        } else {
            notch.show(guide: notch.guide?.title == guide.title ? guide : nil)
        }
    }

    func act(on button: Guide.Button) {
        switch button {
        case .getPi: open("https://pi.dev")
        case .getClaude: open("https://claude.com/product/claude-code")
        case .getCodex: open("https://openai.com/codex/")
        case .getOpenCode: open("https://opencode.ai")
        case .getAntigravity: open("https://antigravity.google")
        case .quit: quit()
        case .login: if !opensAtLogin { toggleOpenAtLogin() }
        default: updates.click(button)
        }
    }
    private func open(_ address: String) { if let url = URL(string: address) { NSWorkspace.shared.open(url) } }
}
