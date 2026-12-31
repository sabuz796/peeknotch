import Foundation
import os

final class DashboardStore {
    // shortcut: a pass stops after this many full reads so a burst of cold
    // files cannot stall the queue; the rest arrive on the next pass.
    var maxFilesPerPass = 8
    var saveInterval: TimeInterval = 5

    private let scanners: [Scanner]
    private let cachePath: String, logPath: String
    private let queue = DispatchQueue(label: "io.github.sabuz796.pistatusbar.dashboard", qos: .utility)
    private var cursors: [String: FileCursor] = [:]
    private var contributions: [String: FileContribution] = [:]
    // Transcripts pruned out of the hot set. Their totals still belong in the
    // snapshot; retiring them whole keeps sessions and project rows intact.
    private var archive: [String: FileContribution] = [:]
    // Queue-confined. The UI reads it back from the published snapshot instead.
    private var range: StatsRange = .all
    private var shown: Agent?
    private var agents: Set<Agent> = [.pi]
    private var partial = false // stop() cut a pass short: the next one reads the rest at once
    private let stopping = OSAllocatedUnfairLock(initialState: false)
    private var lastSave = Date.distantPast
    private var refreshPending = false // main thread only
    // Main thread only. Completions that arrive during a pass are queued
    // rather than dropped: a caller ends work from its completion, so losing
    // one leaves the UI stuck (the dashboard's refresh spinner never stops).
    private var pendingCompletions: [(DashboardSnapshot) -> Void] = []
    // Queue-confined: something changed since the last write. The cache holds
    // one entry per transcript, so rewriting it on every idle pass costs disk
    // time that grows with history and buys nothing.
    private var dirty = false
    private var saveFailed = false // said once, until it works again
    private var hasRead = false // one whole pass
    // Warning fires once, not on every save past the limit.
    private var warnedAboutCacheSize = false

    // Readable from the main thread without a lock: a value type replaced
    // wholesale on publication.
    private(set) var snapshot = DashboardSnapshot(isCounting: true)
    // Queue-confined result of the last pass, used for publication and checks.
    private(set) var lastPassSnapshot = DashboardSnapshot()

    init(cachePath: String, sessionRoot: String, claudeRoot: String? = nil, codexRoot: String? = nil,
         openCodePath: String? = nil, antigravityRoot: String? = nil, logPath: String = logFilePath) {
        self.cachePath = cachePath
        self.logPath = logPath
        self.scanners = [Scanner(rootDir: sessionRoot)] + (claudeRoot.map { [Scanner(rootDir: $0, agent: .claude)] } ?? [])
            + (codexRoot.map { [Scanner(rootDir: $0, agent: .codex)] } ?? [])
            + (openCodePath.map { [OpenCodeScanner(path: $0)] } ?? [])
            + (antigravityRoot.map { [AntigravityScanner(rootDir: $0)] } ?? [])
        // Queue-confined load, enqueued before any refresh so the first pass
        // still starts from the saved cursors instead of a cold rescan. The
        // file grows with history, so it is never decoded on the main thread.
        queue.async { [weak self] in self?.loadCacheFromDisk() }
    }

    private func loadCacheFromDisk() {
        guard let cache = DashboardStore.loadCache(at: cachePath),
              cache.version == DashboardCache.format else { return setCacheAside() }
        range = cache.range
        shown = cache.shown
        guard cache.timeZoneIdentifier == DayKey.formatter.timeZone.identifier else {
            // Days are local, so the files are read again. Those that are gone
            // cannot be: their old days are the best there is.
            archive = cache.archive.filter { cache.cursors[$0.key] == nil }
            return
        }
        cursors = cache.cursors
        contributions = cache.contributions.mapValues(\.withShortNames)
        archive = cache.archive.mapValues(\.withShortNames)
        partial = cache.partial ?? false
        // Saved before there were hours: today's files are read once more.
        let today = DayKey.key(Date())
        for path in cursors.keys {
            guard let day = (contributions[path] ?? archive[path])?.byDay[today],
                  (day.byHour ?? [:]).values.reduce(0, +) != day.tokens.total else { continue }
            contributions[path] = nil
            archive[path] = nil
            cursors[path] = nil
            partial = true // all of them in the first pass
        }
        // Saved before these lines counted, or with moved files among them: Claude's files
        // are read once more. The numbers stay until then, and for good where the file is gone.
        if cache.terminalLines == nil {
            for path in cursors.keys where (contributions[path] ?? archive[path])?.agent == .claude {
                cursors[path] = nil
                partial = true
            }
        }
        rebuild()
        let loaded = lastPassSnapshot
        DispatchQueue.main.async { [weak self] in self?.snapshot = loaded }
    }

    // It holds the only numbers of transcripts that are gone, so what cannot be read
    // is kept, not written over.
    private func setCacheAside() {
        let aside = cachePath + ".unreadable-\(Int(Date().timeIntervalSince1970))"
        guard rename(cachePath, aside) == 0 else { return } // there is none
        logEvent(level: "warn", source: "app", event: "dashboard-cache-unreadable", ["keptAs": (aside as NSString).lastPathComponent], to: logPath)
    }

    func refresh(completion: ((DashboardSnapshot) -> Void)? = nil) {
        if let completion = completion { pendingCompletions.append(completion) }
        guard !refreshPending else { return }
        refreshPending = true
        queue.async { [weak self] in
            guard let self = self else { return }
            self.runPass()
            let published = self.lastPassSnapshot
            DispatchQueue.main.async {
                self.refreshPending = false
                self.snapshot = published
                let completions = self.pendingCompletions
                self.pendingCompletions = []
                for completion in completions { completion(published) }
            }
        }
    }

    // Rebuilt from the day buckets already in memory, so switching range never
    // touches the transcripts. `done` gets the snapshot with the change in it; a
    // refresh could join a pass that began before.
    func setRange(_ range: StatsRange, done: @escaping (DashboardSnapshot) -> Void = { _ in }) {
        change({ $0.range = range }, done: done)
    }
    // nil shows every followed agent together.
    func setShown(_ agent: Agent?, done: @escaping (DashboardSnapshot) -> Void = { _ in }) {
        change({ $0.shown = agent }, done: done)
    }
    // An agent that is turned off is neither read nor counted. Its totals stay.
    func setAgents(_ agents: Set<Agent>) { change({ $0.agents = agents }) }

    private func change(_ apply: @escaping (DashboardStore) -> Void, done: @escaping (DashboardSnapshot) -> Void = { _ in }) {
        queue.async { [weak self] in
            guard let self else { return }
            let before = (self.range, self.shown, self.agents)
            apply(self)
            if before != (self.range, self.shown, self.agents) {
                self.rebuild()
                self.dirty = true
            }
            let published = self.lastPassSnapshot
            DispatchQueue.main.async {
                self.snapshot = published
                done(published)
            }
        }
    }

    private func rebuild() {
        lastPassSnapshot = buildSnapshot(allContributions, range: range, agents: agents, shown: shown)
        lastPassSnapshot.isCounting = !hasRead && lastPassSnapshot.tokens.total == 0
    }

    // The app is quitting: a pass under way ends at its next file, and what it
    // read is kept.
    func stop() {
        stopping.withLock { $0 = true }
        queue.sync { self.save(force: true) }
        stopping.withLock { $0 = false }
    }

    // MARK: test-only surface

    // These members are driven by the XCTest suite, never by the app. They
    // stay internal because a test-target extension cannot reach the private
    // state they expose. A synchronous pass also waits for the pending cache
    // load, so the run starts from a known state.
    func runPassNow() { queue.sync { runPass() } }

    func runPass() {
        let catchUp = partial
        partial = false
        for scanner in scanners {
            scanner.resetByteCounter()
            if agents.contains(scanner.agent) { read(scanner, catchUp: catchUp) }
        }
        hasRead = hasRead || !partial
        pruneIfNeeded()
        rebuild()
        save(force: false)
    }

    private func read(_ scanner: Scanner, catchUp: Bool) {
        // A root that cannot be walked is not "every transcript was deleted".
        // Wiping here would drop the whole cache, so keep it and retry.
        guard let files = scanner.enumerateSessionFiles() else { return }
        let present = Set(files)
        let known = cursors.keys.filter { $0.hasPrefix(scanner.rootDir + "/") }
        for path in known where !present.contains(path) {
            cursors[path] = nil
            let gone = contributions.removeValue(forKey: path) ?? archive.removeValue(forKey: path)
            // You delete a Pi session; Claude clears old ones away by itself and
            // Codex packs them, and that must not take last month's numbers with it.
            if scanner.agent != .pi { archive[path] = gone }
            dirty = true
        }
        // Moved, not cleared away: a transcript's name is its own, so one that is
        // here under another folder is counted there.
        if scanner.agent != .pi {
            let names = Set(files.map(scanner.name))
            for path in archive.keys where path.hasPrefix(scanner.rootDir + "/") && !present.contains(path)
                && names.contains(scanner.name(of: path)) {
                archive[path] = nil
                dirty = true
            }
        }

        // A cold cache must converge in one pass. The steady-state cap exists so a
        // burst of newly written files cannot hold the queue, not to ration the
        // first build, which would otherwise take six refreshes to fill in.
        // Only full reads count: a resume reads just the new bytes, and capping
        // it would starve later paths while 8+ sessions keep growing.
        let cap = known.isEmpty || catchUp ? Int.max : maxFilesPerPass
        var rescans = 0
        for path in files {
            if stopping.withLock({ $0 }) {
                partial = true
                dirty = true
                return
            }
            guard let stat = scanner.stat(at: path) else { continue }
            let decision = scanner.decide(cursor: cursors[path], inode: stat.inode, size: stat.size,
                                          mtime: stat.mtime)
            if decision == .skipUnchanged {
                if let place = scanner.place(of: path), var known = contributions[path], (known.cwd, known.child) != place {
                    (known.cwd, known.child) = place
                    contributions[path] = known
                    dirty = true
                }
                continue
            }
            if decision == .rescan, rescans >= cap { continue }
            guard let result = scanner.scan(path: path, decision: decision,
                                            base: contributions[path] ?? archive[path] ?? FileContribution(),
                                            inode: stat.inode, size: stat.size, mtime: stat.mtime,
                                            lastChanged: cursors[path]?.lastChanged) else { continue }
            // One that cannot be read uses up no turn, or a few would for ever.
            if decision == .rescan { rescans += 1 }
            cursors[path] = result.cursor
            contributions[path] = result.contribution.withShortNames
            // A fresh scan covers the whole file, so an archived copy of the
            // same transcript is subsumed from now on.
            archive[path] = nil
            dirty = true
        }
    }

    // Retire cold transcripts so the hot set (and the file this writes) stays
    // bounded without losing anyone's totals. Stale ones first, then the
    // oldest beyond the cap.
    private static let hotFiles = 64
    private static let staleDays = 60

    static func retiredPaths(_ contributions: [String: FileContribution],
                             _ cursors: [String: FileCursor],
                             staleCutoff: Date, hotCap: Int) -> Set<String> {
        func lastChanged(_ path: String) -> Date { cursors[path]?.lastChanged ?? .distantPast }
        let order = contributions.keys.sorted { lastChanged($0) < lastChanged($1) }
        var retired: Set<String> = []
        for path in order where lastChanged(path) < staleCutoff { retired.insert(path) }
        var kept = contributions.count - retired.count
        for path in order where !retired.contains(path) {
            guard kept > hotCap else { break }
            retired.insert(path)
            kept -= 1
        }
        return retired
    }

    private func pruneIfNeeded() {
        guard !contributions.isEmpty else { return }
        let cutoff = Calendar.current.date(byAdding: .day, value: -Self.staleDays, to: Date()) ?? Date()
        let retired = DashboardStore.retiredPaths(contributions, cursors,
                                                  staleCutoff: cutoff, hotCap: Self.hotFiles)
        guard !retired.isEmpty else { return }
        for path in retired {
            if let contribution = contributions.removeValue(forKey: path) { archive[path] = contribution }
            // The cursor stays, so the next pass skips this file instead of
            // reading it back out of the archive.
        }
        dirty = true
    }

    func save(force: Bool) {
        let now = Date()
        guard force || dirty else { return }
        guard force || now.timeIntervalSince(lastSave) >= saveInterval else { return }
        lastSave = now
        write()
    }

    // Test-only: a synchronous save for the suite.
    func saveNow() { queue.sync { write() } }

    private func write() {
        let cache = DashboardCache(timeZoneIdentifier: DayKey.formatter.timeZone.identifier,
                                   range: range,
                                   shown: shown,
                                   partial: partial,
                                   terminalLines: true,
                                   savedAt: Date(),
                                   cursors: cursors,
                                   contributions: contributions,
                                   archive: archive)
        let dir = (cachePath as NSString).deletingLastPathComponent
        // The state root holds private session data, so a runtime recreation
        // (it was deleted while the app runs) must not fall back to the umask
        // default; makePrivateDirectory also re-asserts an existing mode.
        makePrivateDirectory(dir)
        do {
            let data = try JSONEncoder().encode(cache)
            if data.count > 20 * 1024 * 1024 && !warnedAboutCacheSize {
                warnedAboutCacheSize = true
                logEvent(level: "warn", source: "app", event: "dashboard-cache-huge",
                         ["bytes": String(data.count)], to: logPath)
            }
            try data.write(to: URL(fileURLWithPath: cachePath), options: .atomic)
            (dirty, saveFailed) = (false, false)
        } catch {
            if !saveFailed { logEvent(level: "error", source: "app", event: "dashboard-cache-not-saved", ["detail": String(describing: error)], to: logPath) }
            saveFailed = true
        }
    }

    static func loadCache(at path: String) -> DashboardCache? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? JSONDecoder().decode(DashboardCache.self, from: data)).flatMap { $0.canBeSummed ? $0 : nil }
    }

    var allContributions: [FileContribution] {
        Array(contributions.values) + Array(archive.values)
    }
    // Test-only accessors for the suite; the app reads the published snapshot.
    var contributionsByPath: [String: FileContribution] { contributions }
    var archivedByPath: [String: FileContribution] { archive }
    var allCursors: [String: FileCursor] { cursors }
    var bytesReadLastPass: Int64 { scanners.reduce(0) { $0 + $1.bytesReadThisPass } }
}
