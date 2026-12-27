import Foundation

// What the notch bar shows and where it sits. No AppKit and no state, so each
// rule can be tested on its own; NotchController puts it on screen.
enum NotchRules {
    // A risky command one session is waiting on.
    struct Ask: Equatable {
        let id: String
        let session: String
        let command: String
    }

    // One session up close: what Pi said last, what it is doing, and where to
    // go to answer it.
    struct Card: Equatable {
        let id: String
        let name: String
        let project: String // empty when it is already the name
        let orb: OrbState
        let badge: BotBadge?
        let state: BotState // .done only while the green tick shows
        let status: String
        var message: String // empty: none to show
        let live: String
        let detail: String // what `live` is about: a file or a command
        var terminal: String? // nil: nowhere to go, so no button
    }

    static func card(_ s: Session, finishedAt: Double?, now: Double) -> Card {
        let r = SessionReading.read(s, previous: nil, now: now)
        let bot = SessionReading.botState(of: r.effective)
        let badge = SessionReading.badge(bot, finishedAt: finishedAt, now: now)
        let status: String, live: String
        switch bot {
        case .waiting: (status, live) = ("Needs you", "Answer it in the terminal")
        case .working: (status, live) = (SessionReading.joined(["Working", r.elapsed], separator: " "), r.sub)
        default: (status, live) = (badge == .done ? "Finished" : "Idle", s.state == "done" ? "Finished " + ago(now - s.ts) : "")
        }
        return Card(id: s.id, name: r.name, project: r.name == s.project ? "" : s.project,
                    orb: SessionReading.orbState(of: r.effective, label: s.label), badge: badge,
                    state: badge == .done ? .done : bot, status: status,
                    message: s.lastMessage.isEmpty ? "No reply yet" : s.lastMessage,
                    live: live, detail: r.effective == "tool" ? s.detail : "", terminal: terminalName(s))
    }

    // The card that opens by itself when a turn finishes. Its button says which
    // agent it goes back to, and nothing Claude said is shown.
    static func finished(_ s: Session, now: Double) -> Card {
        var c = card(s, finishedAt: now, now: now)
        c.terminal = s.source == .pi ? c.terminal.map { _ in "Terminal" } : "Claude"
        if s.source != .pi { c.message = "" }
        return c
    }

    static func ago(_ seconds: Double) -> String {
        let minutes = Int(max(0, seconds) / 60)
        return minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago" : "\(minutes / 60) hr ago"
    }

    // Whose card is up: the session asking, else the one picked from the list,
    // else the only one there is. nil shows the list.
    static func shownSession(asking: String?, picked: String?, sessions: [String]) -> String? {
        asking ?? sessions.first { $0 == picked } ?? (sessions.count == 1 ? sessions[0] : nil)
    }

    // How long an answered request stays hidden. The extension collects an
    // answer within a fraction of a second; one still there after this was
    // not collected, so it is shown again.
    static let answerGrace: TimeInterval = 3

    // Clicks on a question that has only just appeared were meant for whatever
    // was under the mouse before.
    static let clickGuard: TimeInterval = 0.5

    static func acceptsClick(shownAt: TimeInterval, now: TimeInterval) -> Bool { now - shownAt >= clickGuard }

    // Every open request, oldest first.
    static func pending(_ sessions: [Session], answered: Set<String>, now: Double) -> [Ask] {
        sessions.sorted { ($0.ts, $0.id) < ($1.ts, $1.id) }.compactMap { s in
            let reading = SessionReading.read(s, previous: nil, now: now)
            guard reading.effective == "permission", let r = s.request, !answered.contains(r.id) else { return nil }
            return Ask(id: r.id, session: s.id, command: r.command)
        }
    }

    // The one to show: the question already on screen stays until it is
    // answered, so it never changes under the mouse.
    static func current(shown: String?, asks: [Ask]) -> Ask? { asks.first { $0.id == shown } ?? asks.first }

    // The command as text you can trust: characters that hide or reorder what
    // is on screen are spelled out.
    static func visible(_ command: String) -> String {
        command.unicodeScalars.reduce(into: "") { out, c in
            let hidden = c.properties.generalCategory == .control || c.properties.generalCategory == .format
            if hidden, c != "\n", c != "\t" {
                out += "\\u{" + String(c.value, radix: 16, uppercase: true) + "}"
            } else {
                out.unicodeScalars.append(c)
            }
        }
    }

    static let openWidth: CGFloat = 400
    // As tall as the menu bar it sits in, with room around the bot. A menu bar
    // that hides itself has no height to follow.
    static func capsuleHeight(menuBar: CGFloat) -> CGFloat { menuBar > 0 ? max(menuBar, 25) : 30 }

    // Top centre of the screen: a capsule for the bot, and the count when there
    // is one, or the wider countdown to Claude's next limit. Around a real notch the two sit on either side;
    // open, there is room for the Dashboard button beside it.
    static func frame(screen: CGRect, barHeight: CGFloat, notchWidth: CGFloat, hasCount: Bool, isWide: Bool = false,
                      hasArrow: Bool = false, openHeight: CGFloat?) -> CGRect {
        var closed = notchWidth > 0 ? notchWidth + (isWide ? 150 : 80) : isWide ? 124 : hasCount ? 90 : 64
        // The arrow of an update. Alone it fits where the count would be beside a real notch.
        if hasArrow { closed += notchWidth == 0 ? 24 : hasCount ? 44 : 0 }
        let width = openHeight == nil ? closed : max(openWidth, notchWidth + 214)
        let height = barHeight + (openHeight ?? 0)
        return CGRect(x: (screen.midX - width / 2).rounded(), y: screen.maxY - height, width: width, height: height)
    }
}

// The app's answer, collected by the extension. Returns false when it could
// not be written, and then the question stays open.
func writePermissionAnswer(id: String, allow: Bool, dir: String = answerDir) -> Bool {
    makePrivateDirectory((dir as NSString).deletingLastPathComponent)
    makePrivateDirectory(dir)
    let body = Data(#"{"decision":"\#(allow ? "allow" : "deny")"}"#.utf8)
    let path = (dir as NSString).appendingPathComponent(id + ".json")
    return (try? body.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
}
