import Foundation

// Claude Code's sessions, next to Pi's. Claude keeps one small file per running
// process, with its status and name; the app only reads them. The transcripts
// say which tool runs (ClaudeActivity) and feed the Dashboard (Scanner).
// shortcut: the files themselves are undocumented, move to `claude agents --json`
// if they change; that is the supported way, but starts a process on every read.
let claudeAppID = "com.anthropic.claudefordesktop"

enum SessionSource: String, CaseIterable {
    case pi = "showPi", claudeCLI = "showClaudeCLI", claudeApp = "showClaudeApp" // the settings' keys
    case codexCLI = "showCodexCLI", codexApp = "showCodexApp"
    case openCodeCLI = "showOpenCodeCLI", openCodeApp = "showOpenCodeApp"
    case antigravityCLI = "showAntigravityCLI", antigravityApp = "showAntigravityApp"

    var agent: Agent {
        switch self {
        case .pi: .pi
        case .claudeCLI, .claudeApp: .claude
        case .codexCLI, .codexApp: .codex
        case .openCodeCLI, .openCodeApp: .openCode
        case .antigravityCLI, .antigravityApp: .antigravity
        }
    }
    var isApp: Bool { [.claudeApp, .codexApp, .openCodeApp, .antigravityApp].contains(self) }

    var title: String {
        switch self {
        case .pi: "Pi"
        case .claudeCLI: "Claude CLI"
        case .claudeApp: "Claude App"
        case .codexCLI: "Codex CLI"
        case .codexApp: "Codex App"
        case .openCodeCLI: "OpenCode CLI"
        case .openCodeApp: "OpenCode App"
        case .antigravityCLI: "Antigravity CLI"
        case .antigravityApp: "Antigravity App"
        }
    }

    // nil for a script, or this app's own question about the limits.
    init?(entrypoint: Any?) {
        switch entrypoint as? String {
        case "cli": self = .claudeCLI
        case "claude-desktop": self = .claudeApp
        default: return nil
        }
    }
}

extension Agent {
    var appID: String? {
        switch self {
        case .claude: claudeAppID
        case .pi: nil
        case .codex: codexAppID
        case .openCode: openCodeAppID
        case .antigravity: antigravityAppID
        }
    }
}

extension Session {
    init?(claude file: [String: Any], id: String) {
        guard let source = SessionSource(entrypoint: file["entrypoint"]) else { return nil }
        func seconds(_ key: String) -> Double { saneSeconds((file[key] as? NSNumber).map { $0.doubleValue / 1000 }) }
        let prompted = seconds("promptedAt"), state: String
        switch file["status"] as? String {
        case "busy": state = "thinking"
        case "waiting": state = "permission"
        default: state = prompted > 0 ? "done" : "idle"
        }
        self.init(json: ["state": state, "label": state == "permission" ? "Awaiting input" : "", "sessionName": file["name"] as? String ?? "",
                         "cwd": file["cwd"] as? String ?? "",
                         "project": ((file["cwd"] as? String ?? "") as NSString).lastPathComponent,
                         "pid": file["pid"] ?? 0, "startedAt": prompted, "ts": seconds("statusUpdatedAt")], id: "claude-" + id)
        self.source = source
        claudeID = (file["sessionId"] as? String).flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
        if state == "done" { claudeRestsSince = ts }
        appLink = Self.claudeLink(file["hostSessionId"] as? String)
    }

    // Opens this session in the Claude app; without a usable id, just the app.
    private static func claudeLink(_ id: String?) -> URL? {
        guard let id, id.range(of: "^local_[A-Za-z0-9-]+$", options: .regularExpression) != nil else {
            return URL(string: "claude://code/main-window")
        }
        return URL(string: "claude://code/continue?session=" + id)
    }

    // Claude writes its file when the status changes, not while it works, so a
    // live process is what keeps a session fresh. One that started after the
    // file was written is another program with the same number.
    mutating func refreshClaude(now: Double) {
        guard source.agent == .claude, isWorking || state == "permission", SessionRules.processAlive(pid),
              let start = SessionRules.processStartTime(pid), start <= ts + SessionRules.pidStartTolerance else { return }
        ts = now
    }

    // Its file says only that Claude is busy.
    mutating func show(claudeTool newLabel: String) {
        guard source.agent == .claude, isWorking, claudeRestsSince == nil else { return }
        (state, label) = (newLabel.isEmpty ? "thinking" : "tool", newLabel)
    }

    // Its file says idle as soon as the turn ends, also with a command still
    // running. After an hour it is more likely a server left on: then it rests,
    // without the news of a finished turn.
    static let backgroundCap: TimeInterval = 3600

    mutating func show(claudeInBackground running: Bool, now: Double) {
        guard let since = claudeRestsSince else { return }
        if running, now - since < Self.backgroundCap {
            if !isWorking { (state, label) = ("tool", "Running in background") }
        } else if isWorking {
            (state, label, ts) = (running ? "idle" : "done", "", since)
        }
    }
}
