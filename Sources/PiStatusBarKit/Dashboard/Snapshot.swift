import Foundation

private struct Accumulator {
    var tokens = 0
    var cost = 0.0
    var count = 0
    var parts: [Agent: Int] = [:]
}

// The earliest day a range includes, or nil for the whole history.
func cutoffDay(for range: StatsRange, now: Date = Date()) -> String? {
    guard let window = range.window else { return nil }
    guard let start = Calendar.current.date(byAdding: .day, value: -(window - 1), to: now) else { return nil }
    return DayKey.key(start)
}

// A snapshot is always re-derived by summing whole day buckets. Changing the
// range therefore needs no rescan and nothing can drift, because no total is
// ever adjusted, only rebuilt.
func buildSnapshot(_ contributions: [FileContribution], range: StatsRange,
                   agents: Set<Agent> = [.pi], shown: Agent? = nil,
                   now: Date = Date()) -> DashboardSnapshot {
    var snapshot = DashboardSnapshot()
    snapshot.range = range
    snapshot.agents = agents
    snapshot.shown = shown.flatMap { agents.contains($0) ? $0 : nil }

    let cutoff = cutoffDay(for: range, now: now), today = DayKey.key(now)
    // An empty key holds rows with no usable timestamp, so a bounded range drops
    // them by construction rather than guessing a day for them.
    func included(_ day: String) -> Bool {
        guard let cutoff = cutoff else { return true }
        return isDay(day) && day >= cutoff && day <= today
    }

    var models: [String: Accumulator] = [:]
    var projects: [String: Accumulator] = [:]
    var tools: [String: Accumulator] = [:]
    var toolNames: [String: String] = [:]
    var languages: [String: Accumulator] = [:]
    var days: [String: Accumulator] = [:]
    var hours: [Int: Accumulator] = [:]
    var sessions = 0

    for contribution in contributions where agents.contains(contribution.agent) {
        if let bucket = contribution.byDay[today] {
            snapshot.today = snapshot.today + bucket.tokens
            snapshot.todayCost = snapshot.todayCost + bucket.cost
            snapshot.todayBy[contribution.agent, default: DayUsage(day: today, tokens: 0, cost: 0)].tokens += bucket.tokens.total
            snapshot.todayBy[contribution.agent]?.cost += bucket.cost.total
        }
        guard snapshot.shown == nil || snapshot.shown == contribution.agent else { continue }
        let agent = contribution.agent
        let kept = contribution.byDay.filter { included($0.key) }
        guard !kept.isEmpty else { continue }
        let isSession = !contribution.cwd.isEmpty && !contribution.child
        if isSession { sessions += 1 }

        var projectTokens = 0
        var projectCost = 0.0
        for (day, bucket) in kept {
            snapshot.tokens = snapshot.tokens + bucket.tokens
            snapshot.cost = snapshot.cost + bucket.cost
            snapshot.parts[agent, default: 0] += bucket.tokens.total

            for (model, totals) in bucket.byModel {
                var entry = models[model] ?? Accumulator()
                entry.tokens += totals.total
                entry.count += totals.records
                entry.cost += bucket.costByModel[model] ?? 0
                entry.parts[agent, default: 0] += totals.total
                models[model] = entry
            }
            for (name, count) in bucket.toolCalls {
                // Pi's "bash" and Claude's "Bash" are one row, under Claude's name.
                let key = name.lowercased()
                var entry = tools[key] ?? Accumulator()
                entry.count += count
                entry.parts[agent, default: 0] += count
                tools[key] = entry
                if toolNames[key] == nil || name != key { toolNames[key] = name }
            }
            for (ext, lines) in bucket.linesByLanguage {
                guard let name = languageName(forExtension: ext) else { continue }
                languages[name, default: Accumulator()].count += lines
                languages[name]?.parts[agent, default: 0] += lines
            }

            var dayEntry = days[day] ?? Accumulator()
            dayEntry.tokens += bucket.tokens.total
            dayEntry.cost += bucket.cost.total
            dayEntry.parts[agent, default: 0] += bucket.tokens.total
            days[day] = dayEntry
            if day == today {
                for (hour, tokens) in bucket.byHour ?? [:] {
                    hours[hour, default: Accumulator()].tokens += tokens
                    hours[hour]?.parts[agent, default: 0] += tokens
                }
            }

            projectTokens += bucket.tokens.total
            projectCost += bucket.cost.total
        }
        // Keyed by path, so two folders that share a basename stay separate.
        if !contribution.cwd.isEmpty {
            var project = projects[contribution.cwd] ?? Accumulator()
            project.tokens += projectTokens
            project.cost += projectCost
            project.parts[agent, default: 0] += projectTokens
            if isSession { project.count += 1 }
            projects[contribution.cwd] = project
        }
    }

    snapshot.sessions = sessions
    snapshot.activeDays = days.values.filter { $0.tokens > 0 || $0.cost > 0 }.count

    let byCost = snapshot.metric == .cost
    func ranked(_ source: [String: Accumulator], label: (String) -> String) -> [RankedEntry] {
        source.map { key, value in
            RankedEntry(key: key, label: label(key), tokens: value.tokens, cost: value.cost, count: value.count,
                        parts: value.parts)
        }.sorted { a, b in
            let left = byCost ? a.cost : Double(a.tokens)
            let right = byCost ? b.cost : Double(b.tokens)
            return left == right ? a.key < b.key : left > right
        }
    }

    snapshot.models = ranked(models) { $0 }
    var projectEntries = ranked(projects) { ($0 as NSString).lastPathComponent.isEmpty ? $0 : ($0 as NSString).lastPathComponent }
    // Two folders can share a basename, for example
    // ~/Work/Notes and ~/School/Notes. Prefix
    // the parent folder on the colliding rows so the list stays readable.
    var labelCounts: [String: Int] = [:]
    for entry in projectEntries { labelCounts[entry.label, default: 0] += 1 }
    for i in projectEntries.indices where (labelCounts[projectEntries[i].label] ?? 0) > 1 {
        let parent = ((projectEntries[i].key as NSString).deletingLastPathComponent as NSString).lastPathComponent
        if !parent.isEmpty { projectEntries[i].label = "\(parent)/\(projectEntries[i].label)" }
    }
    snapshot.projects = projectEntries
    // A tool has no tokens of its own: its uses rank it.
    snapshot.tools = ranked(tools) { toolNames[$0] ?? $0 }.sorted { $0.count == $1.count ? $0.key < $1.key : $0.count > $1.count }
    snapshot.languages = languages
        .map { LanguageEntry(name: $0.key, lines: $0.value.count, parts: $0.value.parts) }
        .sorted { $0.lines == $1.lines ? $0.name < $1.name : $0.lines > $1.lines }

    snapshot.days = series(days, cutoff: cutoff, now: now)
    if snapshot.days.map(\.day) == [today] {
        snapshot.hours = (0..<24).map {
            DayUsage(day: String(format: "%02d:00", $0), tokens: hours[$0]?.tokens ?? 0, cost: 0, parts: hours[$0]?.parts ?? [:])
        }
    }
    return snapshot
}

// Days are compared as text, where "20161-01-01" comes before 2026.
private func isDay(_ key: String) -> Bool { key.utf8.count == 10 }

// Ascending, gaps filled with zero. A bounded range shows the whole window, so
// the chart keeps one row per day even when a day was idle. A stamp past today
// is not drawn: one bad future timestamp must not stretch the series.
private func series(_ days: [String: Accumulator], cutoff: String?, now: Date) -> [DayUsage] {
    let today = DayKey.key(now)
    // Mirror the future clamp with a floor: one corrupt stamp from 1970 or year
    // one must not stretch the chart to tens of thousands of empty rows.
    let floorDate = Calendar.current.date(byAdding: .year, value: -10, to: now) ?? now
    let floor = DayKey.key(floorDate)
    let keys = days.keys.filter { isDay($0) && $0 >= floor && $0 <= today }.sorted()
    let firstKey: String
    let lastKey: String
    if let cutoff = cutoff {
        firstKey = max(cutoff, floor)
        lastKey = max(keys.last ?? cutoff, today)
    } else {
        guard let first = keys.first, let last = keys.last else { return [] }
        firstKey = first
        lastKey = last
    }
    guard var cursor = DayKey.date(firstKey) else { return [] }
    var result: [DayUsage] = []
    while case let key = DayKey.key(cursor), key <= lastKey {
        let entry = days[key] ?? Accumulator()
        result.append(DayUsage(day: key, tokens: entry.tokens, cost: entry.cost, parts: entry.parts))
        guard let next = Calendar.current.date(byAdding: .day, value: 1, to: cursor) else { break }
        cursor = next
    }
    return result
}

// nil for a file that is not written in a language, such as a picture or settings.
// shortcut: a language not named here does not show. Its lines are saved, so it does
// with all of them once it is added.
func languageName(forExtension ext: String) -> String? {
    switch ext {
    case "swift": return "Swift"
    case "ts", "tsx", "mts", "cts": return "TypeScript"
    case "js", "jsx", "mjs", "cjs": return "JavaScript"
    case "py", "pyi": return "Python"
    case "md", "mdx": return "Markdown"
    case "json", "jsonc": return "JSON"
    case "sh", "bash", "zsh", "fish": return "Shell"
    case "html", "htm": return "HTML"
    case "css": return "CSS"
    case "yml", "yaml": return "YAML"
    case "sql": return "SQL"
    case "rs": return "Rust"
    case "go": return "Go"
    case "java": return "Java"
    case "c", "h": return "C"
    case "cpp", "hpp", "cc", "cxx": return "C++"
    case "rb": return "Ruby"
    case "toml": return "TOML"
    case "xml": return "XML"
    case "kt", "kts": return "Kotlin"
    case "php": return "PHP"
    case "cs": return "C#"
    case "fs": return "F#"
    case "vb": return "Visual Basic"
    case "dart": return "Dart"
    case "m", "mm": return "Objective-C"
    case "metal": return "Metal"
    case "astro": return "Astro"
    case "vue": return "Vue"
    case "svelte": return "Svelte"
    case "scss", "sass": return "Sass"
    case "less": return "Less"
    case "lua": return "Lua"
    case "r": return "R"
    case "jl": return "Julia"
    case "scala": return "Scala"
    case "groovy", "gradle": return "Groovy"
    case "clj": return "Clojure"
    case "ex", "exs": return "Elixir"
    case "erl": return "Erlang"
    case "hs": return "Haskell"
    case "ml": return "OCaml"
    case "zig": return "Zig"
    case "nim": return "Nim"
    case "pl": return "Perl"
    case "ps1": return "PowerShell"
    case "bat", "cmd": return "Batch"
    case "applescript": return "AppleScript"
    case "asm", "s": return "Assembly"
    case "sol": return "Solidity"
    case "graphql", "gql": return "GraphQL"
    case "tf": return "Terraform"
    case "tex": return "LaTeX"
    default: return nil
    }
}
