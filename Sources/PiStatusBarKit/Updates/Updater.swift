import Foundation
import Sparkle

// Sparkle checks once a day, downloads, checks the signature and installs. This
// shows it in the app's own cards instead of Sparkle's windows, and holds each
// question until the user answers it. The app only calls it on the main thread,
// which Sparkle asks for.
final class Updater: NSObject {
    private(set) var state = UpdateState() { didSet { if state != oldValue { changed() } } }
    var changed: () -> Void = {}
    var logPath = logFilePath

    private var updater: SPUUpdater?
    private var answer: ((SPUUserUpdateChoice) -> Void)?
    private var cancel: (() -> Void)?
    private(set) var installsWhenFound = false // the user already said yes to it
    private var size: UInt64 = 0, received: UInt64 = 0
    private static let comingKey = "updatingTo"
    private let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    // A copy without the public key cannot tell a real update from a false one,
    // so it never looks for any.
    func start() {
        let defaults = UserDefaults.standard
        if let coming = defaults.string(forKey: Self.comingKey) {
            defaults.removeObject(forKey: Self.comingKey)
            if coming == current { state = UpdateState(stage: .updated, version: current, isCardOpen: true) }
        }
        guard Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        do {
            updater = try MainActor.assumeIsolated {
                let new = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: nil)
                try new.start()
                return new
            }
        } catch {
            logEvent(level: "error", source: "app", event: "updater-failed", ["detail": String(describing: error)])
        }
    }

    var canCheck: Bool { updater != nil }
    var checksDaily: Bool {
        get { MainActor.assumeIsolated { updater?.automaticallyChecksForUpdates ?? false } }
        set { MainActor.assumeIsolated { updater?.automaticallyChecksForUpdates = newValue } }
    }

    // While an update waits for an answer, Sparkle brings that one up instead.
    // While its own daily check runs, it ignores this: ask again once that is done.
    @objc func check() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(check), object: nil)
        let isShown = answer != nil || cancel != nil || (!installsWhenFound && state.stage != .checking && state.isBusy)
        MainActor.assumeIsolated {
            guard let updater, updater.sessionInProgress, !isShown else { return updater?.checkForUpdates() ?? () }
            if !installsWhenFound { state = UpdateState(stage: .checking, isCardOpen: true) }
            perform(#selector(check), with: nil, afterDelay: 0.3)
        }
    }

    func click(_ button: Guide.Button) {
        switch button {
        case .update, .retry: install()
        case .install, .relaunch: relaunch()
        case .later: state.isCardOpen = false
        case .cancel:
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(check), object: nil)
            installsWhenFound = false // a later check must not download it
            state = state.stage == .checking ? UpdateState() : with(.found, open: false)
            cancel?()
            cancel = nil
        case .ok: closeCard()
        default: break
        }
    }

    // An answer that has been read, or went away by itself.
    func closeCard() { if state.card?.stays == false { state = UpdateState() } }

    private func with(_ stage: UpdateState.Stage, open: Bool = true) -> UpdateState {
        UpdateState(stage: stage, version: state.version, news: state.news, isCardOpen: open)
    }

    private func install() {
        state = with(.loading(percent: 0))
        if let answer {
            self.answer = nil
            answer(.install)
        } else { // cancelled or stopped before: Sparkle has to find it again
            installsWhenFound = true
            check()
        }
    }

    private func relaunch() {
        guard let answer else { return }
        self.answer = nil
        state = with(.installing)
        answer(.install)
    }

}

extension Updater: SPUUserDriver {
    // Not asked: the daily check is on, and off in the Help menu.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        cancel = cancellation
        if !installsWhenFound { state = UpdateState(stage: .checking, isCardOpen: true) }
    }

    func showUpdateFound(with item: SUAppcastItem, state found: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancel = nil
        guard !item.isInformationOnlyUpdate else {
            installsWhenFound = false
            state = UpdateState()
            return reply(.dismiss)
        }
        answer = reply
        state = UpdateState(stage: found.stage == .installing ? .ready : .found, version: item.displayVersionString,
                            news: UpdateState.news(from: item.itemDescription), isCardOpen: found.userInitiated)
        if installsWhenFound {
            installsWhenFound = false
            if state.stage == .found { install() }
        }
    }

    // The notes are inside the feed, so there is nothing more to download.
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        installsWhenFound = false
        state = UpdateState(stage: .current, version: current, isCardOpen: true)
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        logEvent(level: "warn", source: "app", event: "update-failed", ["detail": String(describing: error)], to: logPath)
        installsWhenFound = false
        state = state.stage == .checking ? UpdateState(stage: .unreachable, isCardOpen: true) : with(.stopped)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancel = cancellation
        (size, received) = (0, 0)
        state = with(.loading(percent: 0))
    }
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) { size = expectedContentLength }
    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        guard size > 0 else { return } // the server may not say, or say it wrong
        state = with(.loading(percent: Int(min(100, received * 100 / size))))
    }
    func showDownloadDidStartExtractingUpdate() {
        cancel = nil
        state = with(.loading(percent: 100))
    }
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        answer = reply
        // Quitting installs it as well, so the next start can say so either way.
        UserDefaults.standard.set(state.version, forKey: Self.comingKey)
        state = with(.ready)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInFocus() { if state.stage != .none { state.isCardOpen = true } }

    // The end of every round, also of one that was cancelled or went wrong.
    func dismissUpdateInstallation() {
        (answer, cancel) = (nil, nil)
        switch state.stage {
        case .checking: state = UpdateState()
        case .loading, .ready, .installing: if !installsWhenFound { state = with(.found, open: false) }
        default: break
        }
    }
}
