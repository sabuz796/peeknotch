import Cocoa

// Single source for the state directory layout
let stateRootDir = (NSHomeDirectory() as NSString).appendingPathComponent(".pi/statusbar")
let stateDir = (stateRootDir as NSString).appendingPathComponent("state.d")
let appPidPath = (stateRootDir as NSString).appendingPathComponent("app.pid")
// The app's answers to permission requests, one file per request id.
let answerDir = (stateRootDir as NSString).appendingPathComponent("answers.d")
let quitIntentPath = (stateRootDir as NSString).appendingPathComponent("quit-intent")
let sessionRootDir = (NSHomeDirectory() as NSString).appendingPathComponent(".pi/agent/sessions")
// One file per running Claude Code process. Claude's own folder: read only.
let claudeSessionDir = (NSHomeDirectory() as NSString).appendingPathComponent(".claude/sessions")
// Claude Code's transcripts. Read only, and only for the numbers and tool names in them.
let claudeProjectDir = (NSHomeDirectory() as NSString).appendingPathComponent(".claude/projects")
// Codex's folder: its session logs, read for numbers, names and times only.
let codexDir = (NSHomeDirectory() as NSString).appendingPathComponent(".codex")
// OpenCode's folder: its database, read for numbers, names and times only, and the
// list of the sessions its CLI has open.
let openCodeDir = (NSHomeDirectory() as NSString).appendingPathComponent(".local/share/opencode")
let openCodeTabsPath = (NSHomeDirectory() as NSString).appendingPathComponent(".local/state/opencode/latest/tui/tabs.json")
// Antigravity's folder: the lists and logs of its sessions, read for numbers, names and times only.
let antigravityDir = (NSHomeDirectory() as NSString).appendingPathComponent(".gemini")
// The format's number is in the name: an older app cannot read a newer file, and would
// write over it. Before there was a number, it had the old name.
let dashboardCachePath = (stateRootDir as NSString).appendingPathComponent("dashboard-cache-\(DashboardCache.format).json")
let oldDashboardCachePath = (stateRootDir as NSString).appendingPathComponent("dashboard-cache.json")
// Drop point when a click-to-focus command fails: the extension re-detects
// its pane ids immediately, because a failed focus usually means a stale id.
let refreshPanePath = (stateRootDir as NSString).appendingPathComponent("refresh-pane")
// One log file for the app and the extension: JSON lines, one record per event.
let logFilePath = (stateRootDir as NSString).appendingPathComponent("log.jsonl")
// Where the panel's bug button sends a report.
let issuesURL = "https://github.com/sabuz796/peeknotch/issues/new"

// The state files name projects and working directories, so another account on
// the machine must not read them. createDirectory applies the mode only to a
// directory it creates, so an existing one is set again here.
func makePrivateDirectory(_ path: String) {
    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true,
                                             attributes: [.posixPermissions: 0o700])
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
}

// The app's explicit Quit marker: the extension must not relaunch it. Best
// effort, but the private root has to exist first or the marker write fails
// silently. Returns false when the marker could not be written.
@discardableResult
func writeQuitIntent(at path: String = quitIntentPath) -> Bool {
    makePrivateDirectory((path as NSString).deletingLastPathComponent)
    return FileManager.default.createFile(atPath: path, contents: nil)
}
