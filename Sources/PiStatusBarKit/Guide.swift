import Cocoa

// What to tell someone with no session: to install Pi or Claude Code, or to
// start the one they have. Without it the app would only leave again.
struct Guide: Equatable {
    enum Button: String {
        case getPi = "Get Pi", getClaude = "Get Claude Code", quit = "Quit", login = "Open at Login", ok = "OK"
    }
    let title: String, text: String, buttons: [Button]
    var isWelcome: Bool { buttons.contains(.quit) } // stays until something is installed

    init(followed: Set<SessionSource>) {
        guard !followed.isEmpty else {
            (title, buttons) = ("Welcome to PeekNotch", [.getPi, .getClaude, .quit])
            text = "I show your Pi and Claude Code sessions up here. Install one of them to begin."
            return
        }
        title = "Ready"
        // Pi starts this app by itself, Claude does not.
        buttons = followed == [.pi] ? [.ok] : [.login, .ok]
        let what: String
        switch followed {
        case [.pi]: what = "Start Pi in your terminal"
        case [.claudeCLI]: what = "Start Claude Code in your terminal"
        case [.claudeApp]: what = "Start a Code session in the Claude app"
        default:
            let names = SessionSource.allCases.filter(followed.contains).map { $0 == .claudeApp ? "the Claude app" : $0.title }
            what = "Start " + names.dropLast().joined(separator: ", ") + " or " + names[names.count - 1]
        }
        text = what + " and I’ll appear."
    }
}

final class GuideButtons: NSStackView {
    var clicked: (Guide.Button) -> Void = { _ in }

    func show(_ choices: [Guide.Button]) {
        spacing = 8
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for choice in choices {
            let grey = choice == .quit || (choice == .ok && choices.count > 1)
            let b = NotchButton(choice.rawValue, fill: grey ? NSColor(white: 0.2, alpha: 1) : .white, text: grey ? .white : .black)
            b.target = self
            b.action = #selector(click(_:))
            addArrangedSubview(b)
        }
    }
    @objc private func click(_ sender: NotchButton) { Guide.Button(rawValue: sender.label).map(clicked) }
}

extension StatusController {
    // What is on this Mac: the program itself, or what it leaves once it has run.
    // Not ~/.pi, which this app makes too.
    static func findInstalled(home: String = NSHomeDirectory(), folders: [String]? = nil,
                              claudeApp: Bool = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeAppID) != nil) -> Set<SessionSource> {
        let files = FileManager.default, folders = folders ?? ClaudeUsage.folders(home: home)
        func has(_ program: String) -> Bool { folders.contains { files.isExecutableFile(atPath: $0 + "/" + program) } }
        var found: Set<SessionSource> = claudeApp ? [.claudeApp] : []
        if has("pi") || files.fileExists(atPath: home + "/.pi/agent/sessions") { found.insert(.pi) }
        if has("claude") || (!claudeApp && files.fileExists(atPath: home + "/.claude/sessions")) { found.insert(.claudeCLI) }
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
        guard sessions.isEmpty else {
            needsReady = false // closing it later is no reason to explain
            notch.show(guide: nil)
            return
        }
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
        } else if notch.guide != nil {
            notch.show(guide: guide)
        }
    }

    func act(on button: Guide.Button) {
        switch button {
        case .getPi: open("https://pi.dev")
        case .getClaude: open("https://claude.com/product/claude-code")
        case .quit: quit()
        case .login: if !opensAtLogin { toggleOpenAtLogin() }
        case .ok: break
        }
    }
    private func open(_ address: String) { if let url = URL(string: address) { NSWorkspace.shared.open(url) } }
}
