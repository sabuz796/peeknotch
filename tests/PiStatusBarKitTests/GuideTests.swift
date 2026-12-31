import XCTest
@testable import PiStatusBarKit

// What someone without Pi, without Claude Code or without either is told.
final class GuideTests: XCTestCase {
    func testWhatIsInstalled() throws {
        let home = NSTemporaryDirectory() + "pistatusbar-guide-\(UUID().uuidString)", files = FileManager.default
        defer { try? files.removeItem(atPath: home) }
        func found(app: Bool = false, codexApp: Bool = false, openCodeApp: Bool = false, antigravityApp: Bool = false) -> Set<SessionSource> {
            StatusController.findInstalled(home: home, folders: [home + "/bin"], claudeApp: app, codexApp: codexApp, openCodeApp: openCodeApp,
                                            antigravityApp: antigravityApp)
        }
        func folder(_ path: String) throws { try files.createDirectory(atPath: home + path, withIntermediateDirectories: true) }
        try folder("/bin")
        try folder("/.pi/agent/extensions") // this app's own
        XCTAssertEqual(found(), [])
        XCTAssertEqual(found(app: true), [.claudeApp])
        XCTAssertTrue(files.createFile(atPath: home + "/bin/pi", contents: nil, attributes: [.posixPermissions: 0o644]))
        XCTAssertEqual(found(), [], "not a program")
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/bin/pi")
        XCTAssertEqual(found(), [.pi])
        try files.removeItem(atPath: home + "/bin/pi")
        try folder("/.pi/agent/sessions")
        XCTAssertEqual(found(), [.pi], "somewhere else, but it has run")
        try folder("/.claude/sessions")
        XCTAssertEqual(found(), [.pi, .claudeCLI])
        XCTAssertEqual(found(app: true), [.pi, .claudeApp], "the app makes that folder too")
        XCTAssertTrue(files.createFile(atPath: home + "/bin/claude", contents: nil, attributes: [.posixPermissions: 0o755]))
        XCTAssertEqual(found(app: true), [.pi, .claudeCLI, .claudeApp])
        try folder("/.codex/sessions")
        XCTAssertEqual(found(), [.pi, .claudeCLI, .codexCLI])
        XCTAssertEqual(found(codexApp: true), [.pi, .claudeCLI, .codexApp], "the app makes that folder too")
        XCTAssertTrue(files.createFile(atPath: home + "/bin/codex", contents: nil, attributes: [.posixPermissions: 0o755]))
        XCTAssertEqual(found(codexApp: true), [.pi, .claudeCLI, .codexCLI, .codexApp])
        try folder("/.local/share/opencode")
        XCTAssertTrue(files.createFile(atPath: home + "/.local/share/opencode/opencode.db", contents: nil))
        XCTAssertEqual(found(), [.pi, .claudeCLI, .codexCLI, .openCodeCLI])
        XCTAssertEqual(found(openCodeApp: true), [.pi, .claudeCLI, .codexCLI, .openCodeApp], "the app makes that file too")
        try folder("/.opencode/bin") // where its own installer puts it
        XCTAssertTrue(files.createFile(atPath: home + "/.opencode/bin/opencode", contents: nil, attributes: [.posixPermissions: 0o755]))
        XCTAssertEqual(found(openCodeApp: true), [.pi, .claudeCLI, .codexCLI, .openCodeCLI, .openCodeApp])
        try folder("/.gemini/antigravity") // the app's own
        XCTAssertEqual(found(antigravityApp: true), [.pi, .claudeCLI, .codexCLI, .openCodeCLI, .antigravityApp])
        try folder("/.gemini/antigravity-cli")
        XCTAssertEqual(found(), [.pi, .claudeCLI, .codexCLI, .openCodeCLI, .antigravityCLI])
        try files.removeItem(atPath: home + "/.gemini/antigravity-cli")
        XCTAssertTrue(files.createFile(atPath: home + "/bin/agy", contents: nil, attributes: [.posixPermissions: 0o755]))
        XCTAssertEqual(found(), [.pi, .claudeCLI, .codexCLI, .openCodeCLI, .antigravityCLI])
    }

    func testWhatIsSaid() {
        func said(_ s: Set<SessionSource>) -> String { Guide(followed: s).text }
        XCTAssertEqual(said([]), "I show your Pi, Claude Code, Codex, OpenCode and Antigravity sessions up here. Get one of them to begin:")
        XCTAssertEqual(said([.pi]), "Start Pi in your terminal and I’ll appear.")
        XCTAssertEqual(said([.claudeCLI]), "Start Claude Code in your terminal and I’ll appear.")
        XCTAssertEqual(said([.claudeApp]), "Start a Code session in the Claude app and I’ll appear.")
        XCTAssertEqual(said([.codexCLI]), "Start Codex in your terminal and I’ll appear.")
        XCTAssertEqual(said([.codexApp]), "Start a task in the Codex app and I’ll appear.")
        XCTAssertEqual(said([.openCodeCLI]), "Start OpenCode in your terminal and I’ll appear.")
        XCTAssertEqual(said([.openCodeApp]), "Start a session in the OpenCode app and I’ll appear.")
        XCTAssertEqual(said([.antigravityCLI]), "Start Antigravity in your terminal and I’ll appear.")
        XCTAssertEqual(said([.antigravityApp]), "Start a conversation in the Antigravity app and I’ll appear.")
        XCTAssertEqual(said([.claudeApp, .codexApp]), "Open Claude or Codex and I’ll appear.")
        XCTAssertEqual(said([.claudeApp, .pi]), "Open Pi or Claude and I’ll appear.")
        XCTAssertEqual(said([.claudeApp, .claudeCLI, .pi]), "Open Pi or Claude and I’ll appear.")
        XCTAssertEqual(said([.claudeApp, .claudeCLI]), "Open Claude and I’ll appear.", "one agent, both ways")
        XCTAssertEqual(said(Set(SessionSource.allCases)), "Open Pi, Claude, Codex, OpenCode or Antigravity and I’ll appear.")
        XCTAssertEqual(Guide(followed: []).buttons, [.getPi, .getClaude, .getCodex, .getOpenCode, .getAntigravity, .quit])
        let buttons = GuideButtons()
        for _ in 1...2 { buttons.show(Guide(followed: []).buttons) }
        XCTAssertEqual(buttons.buttons.map(\.label), ["Pi", "Claude", "Codex", "OpenCode", "Antigravity", "Quit"])
        XCTAssertLessThanOrEqual(buttons.fittingSize.width, NotchRules.openWidth - 32, "they fit in the card")
        XCTAssertEqual(buttons.fittingSize.height, 72, "two rows, as the panel leaves room for")
        XCTAssertEqual(Guide(followed: [.pi]).buttons, [.ok], "Pi starts the app by itself")
        XCTAssertEqual(Guide(followed: [.pi, .claudeCLI]).buttons, [.login, .ok])
    }

    private func bar() -> NotchController {
        let bar = NotchController()
        bar.mouse = { NSPoint(x: -9999, y: -9999) }
        bar.setOn(true)
        addTeardownBlock { bar.setOn(false) }
        return bar
    }
    private func click(_ bar: NotchController, _ title: String) {
        bar.view.guideButtons.buttons.first { $0.label == title }?.performClick(nil)
    }

    func testTheWelcomeStaysUntilSomethingIsInstalled() {
        let bar = bar()
        var clicks: [Guide.Button] = []
        bar.guideClicked = { clicks.append($0) }
        for _ in 1...2 { // a tick says the same again
            bar.show(guide: Guide(followed: []))
            bar.update(rows: [], asks: [])
            XCTAssertTrue(bar.isOpen)
            XCTAssertFalse(bar.view.news.isHidden)
        }
        bar.setHovered(true)
        bar.setHovered(false)
        click(bar, "Pi")
        XCTAssertTrue(bar.isOpen)
        bar.tell(title: "x", text: "x")
        XCTAssertFalse(bar.hasNews)
        bar.setCovered(true)
        XCTAssertFalse(bar.isOpen, "the panel hangs from the closed bar")
        bar.setCovered(false)
        XCTAssertTrue(bar.isOpen)
        click(bar, "Quit")
        XCTAssertEqual(clicks, [.getPi, .quit])
        bar.show(guide: nil)
        XCTAssertFalse(bar.isOpen)
        XCTAssertTrue(bar.view.news.isHidden)
    }

    func testReadyGoesByItself() {
        let bar = bar(), ready = Guide(followed: [.claudeCLI]), time = Selector(("guideIsOver"))
        var clicks: [Guide.Button] = []
        bar.guideClicked = { clicks.append($0) }
        bar.show(guide: ready)
        XCTAssertTrue(bar.isOpen)
        bar.perform(time)
        XCTAssertFalse(bar.isOpen)

        bar.show(guide: ready)
        bar.setHovered(true)
        bar.perform(time)
        XCTAssertEqual(bar.guide, ready, "not from under the mouse")
        bar.setHovered(false)
        XCTAssertNil(bar.guide)

        for title in ["Open at Login", "OK"] {
            bar.show(guide: ready)
            click(bar, title)
            XCTAssertNil(bar.guide)
        }
        XCTAssertEqual(clicks, [.login, .ok])
    }
}
