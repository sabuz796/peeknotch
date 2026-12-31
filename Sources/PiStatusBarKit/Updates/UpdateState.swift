import Foundation

// Where an update stands, and what the notch bar and the panel say about it.
// Sparkle does the work; see Updater.
struct UpdateState: Equatable {
    enum Stage: Equatable {
        case none, checking, found, loading(percent: Int), ready, installing, updated
        case stopped // the download, or the install
        case current, unreachable // the answers to Check for Updates…
    }
    struct Line: Equatable { let title: String, text: String, button: Guide.Button }

    var stage = Stage.none
    var version = "" // the new one
    var news: [String] = []
    // The daily check only shows the arrow and the line. A card needs a click.
    var isCardOpen = false

    // The small arrow next to the closed bar's bot.
    var hasArrow: Bool { [.found, .ready, .stopped].contains(stage) }
    // The app must not leave in the middle of it.
    var isBusy: Bool {
        switch stage {
        case .checking, .loading, .installing: true
        default: false
        }
    }

    private var name: String { "PeekNotch " + version }

    var card: Guide? {
        guard isCardOpen else { return nil }
        let news = news.joined(separator: "\n")
        return switch stage {
        case .none: nil
        case .checking: Guide(title: "Checking for updates…", text: "", buttons: [.cancel])
        case .found: Guide(title: name + " is out", text: news, buttons: [.update, .later])
        case .loading(let percent): Guide(title: "Getting \(name) · \(percent)%", text: news, buttons: [.cancel], progress: percent)
        case .ready: Guide(title: name + " is ready", text: news, buttons: [.install, .later])
        case .installing: Guide(title: "Installing " + name, text: "It opens again by itself.", buttons: [])
        case .updated: Guide(title: "Updated to " + version, text: "Your settings and history are as you left them.", buttons: [.ok], stays: false)
        case .stopped: Guide(title: "The update stopped", text: "Check your internet. Your current version still works.", buttons: [.retry, .later])
        case .current: Guide(title: "PeekNotch is up to date", text: "Version \(version) is the newest.", buttons: [.ok], stays: false)
        case .unreachable: Guide(title: "Could not check for updates", text: "Check your internet and try again later.", buttons: [.ok], stays: false)
        }
    }

    // Below the sessions.
    var line: Line? {
        switch stage {
        case .none: nil
        case .checking: Line(title: "Checking for updates…", text: "", button: .cancel)
        case .found: Line(title: name, text: "New version", button: .update)
        case .loading(let percent): Line(title: name, text: "Downloading \(percent)%", button: .cancel)
        case .ready: Line(title: name, text: "Downloaded", button: .relaunch)
        case .installing: nil
        case .updated: Line(title: "Updated to " + version, text: "", button: .ok)
        case .stopped: Line(title: "The update stopped", text: name, button: .retry)
        case .current: Line(title: "PeekNotch is up to date", text: "Version " + version, button: .ok)
        case .unreachable: Line(title: "Could not check for updates", text: "", button: .ok)
        }
    }

    // The first sentence of the first three changes, a line each. They come from the update
    // feed, so they are only ever shown as text.
    static func news(from notes: String?) -> [String] {
        (notes ?? "").components(separatedBy: .newlines).filter { $0.hasPrefix("- ") }.prefix(3).map { line in
            let plain = NotchView.styled(oneLine(String(line.dropFirst(2)))).string
            let first = plain.components(separatedBy: ". ")[0]
            guard first.count > 52 else { return "• " + (first.hasSuffix(".") ? String(first.dropLast()) : first) }
            let words = first.prefix(51).split(separator: " ")
            return "• " + words.dropLast(words.count > 1 ? 1 : 0).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters) + "…"
        }
    }
}
