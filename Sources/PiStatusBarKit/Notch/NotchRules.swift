import Foundation

// What the notch bar shows and where it sits. No AppKit and no state, so each
// rule can be tested on its own; NotchController puts it on screen.
enum NotchRules {
    // A risky command one session is waiting on.
    struct Ask: Equatable {
        let id: String
        let name: String
        let command: String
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
            return Ask(id: r.id, name: SessionReading.shortName(s), command: r.command)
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
    static let capsuleHeight: CGFloat = 25

    // Top centre of the screen: a capsule just big enough for the bot, and the
    // count when there is one. Around a real notch the two sit on either side.
    static func frame(screen: CGRect, barHeight: CGFloat, notchWidth: CGFloat, hasCount: Bool,
                      openHeight: CGFloat?) -> CGRect {
        let closed = notchWidth > 0 ? notchWidth + 80 : hasCount ? 64 : 40
        let width = openHeight == nil ? closed : max(openWidth, closed)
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
