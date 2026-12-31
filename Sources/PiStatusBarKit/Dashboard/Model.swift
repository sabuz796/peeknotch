import Foundation

struct TokenTotals: Codable, Equatable {
    var total = 0
    var records = 0

    static func + (a: TokenTotals, b: TokenTotals) -> TokenTotals {
        TokenTotals(total: a.total + b.total, records: a.records + b.records)
    }
}

struct CostTotals: Codable, Equatable {
    var total = 0.0

    static func + (a: CostTotals, b: CostTotals) -> CostTotals {
        CostTotals(total: a.total + b.total)
    }
}

// One day of one transcript. Every dimension is scoped to the day so a range
// filter can rebuild any view without touching the files again.
struct DayBucket: Codable, Equatable {
    var tokens = TokenTotals()
    var cost = CostTotals()
    var byModel: [String: TokenTotals] = [:]
    var costByModel: [String: Double] = [:]
    var toolCalls: [String: Int] = [:]
    var linesByLanguage: [String: Int] = [:]
    // Tokens per hour, 0 to 23. nil in a cache from before there were hours.
    var byHour: [Int: Int]?

    // In place: a copy of the whole day for every line of a file takes minutes when
    // a day has thousands of names.
    static func += (a: inout DayBucket, b: DayBucket) {
        a.tokens = a.tokens + b.tokens
        a.cost = a.cost + b.cost
        a.byModel.merge(b.byModel, uniquingKeysWith: +)
        a.costByModel.merge(b.costByModel, uniquingKeysWith: +)
        a.toolCalls.merge(b.toolCalls, uniquingKeysWith: +)
        a.linesByLanguage.merge(b.linesByLanguage, uniquingKeysWith: +)
        if let hours = b.byHour { a.byHour = (a.byHour ?? [:]).merging(hours, uniquingKeysWith: +) }
    }
}

// What the header control selects. The window is inclusive of today.
enum StatsRange: String, Codable, CaseIterable {
    case day, week, month, all

    var label: String {
        switch self {
        case .day: return "Today"
        case .week: return "7d"
        case .month: return "30d"
        case .all: return "All"
        }
    }

    // nil means no lower bound.
    var window: Int? {
        switch self {
        case .day: return 1
        case .week: return 7
        case .month: return 30
        case .all: return nil
        }
    }
}

// Whose transcripts a number comes from.
enum Agent: String, Codable, CaseIterable {
    case claude, pi, codex, openCode = "opencode", antigravity
    var label: String {
        switch self {
        case .claude: "Claude"
        case .pi: "Pi"
        case .codex: "Codex"
        case .openCode: "OpenCode"
        case .antigravity: "Antigravity"
        }
    }
}

struct FileContribution: Codable, Equatable {
    var agent = Agent.pi
    // Claude writes one reply as several lines, each with the reply's full
    // usage. The id of the last one counted, so the rest of its lines are not.
    var lastReply: String?
    // Codex names the model once per turn, and its tokens as a running total:
    // the model, and what is counted of the total.
    var model: String?, counted: Int?
    var cwd = ""
    // A subagent run: its header names a parentSession. It adds tokens and
    // cost but is not a session of its own.
    var child = false
    // Keyed "yyyy-MM-dd" in the local calendar. Rows with no usable timestamp
    // land under "", which every bounded range excludes by construction.
    var byDay: [String: DayBucket] = [:]
}

struct FileCursor: Codable, Equatable {
    var inode: UInt64
    var offset: Int64
    var size: Int64
    // When this transcript last changed (nothing written for this long marks
    // the contribution cold enough to prune).
    var lastChanged: Date
    // The file's modification date at scan time. Same size but a newer date
    // means the file was rewritten in place, and the content must be re-read.
    var mtime: Date
}

struct RankedEntry: Equatable {
    var key: String
    var label: String
    var tokens: Int
    var cost: Double
    var count: Int
    var parts: [Agent: Int] = [:] // of the tokens, or of a tool's count
}

struct DayUsage: Equatable {
    var day: String // or an hour, "13:00"
    var tokens: Int
    var cost: Double
    var parts: [Agent: Int] = [:] // of the tokens
}

struct LanguageEntry: Equatable {
    var name: String
    var lines: Int
    var parts: [Agent: Int] = [:]
}

struct DashboardSnapshot: Equatable {
    var range: StatsRange = .all
    var isCounting = false // the first read is not done, and there are no numbers yet
    var sessions = 0, activeDays = 0
    var tokens = TokenTotals(), cost = CostTotals()
    var days: [DayUsage] = []
    // Today's 24 hours, when it is the only day: one column says nothing.
    var hours: [DayUsage]?
    var models: [RankedEntry] = []
    var projects: [RankedEntry] = []
    var languages: [LanguageEntry] = []
    var tools: [RankedEntry] = []
    // Which agents are followed, and the one picked; nil is all of them.
    var agents: Set<Agent> = [.pi]
    var shown: Agent?
    var parts: [Agent: Int] = [:] // of the tokens
    // Every followed agent's, whichever is picked.
    var today = TokenTotals(), todayCost = CostTotals()
    var todayBy: [Agent: DayUsage] = [:]

    var showsAll: Bool { shown == nil && agents.count > 1 }
    // A plan has no price per token, so with Claude, Codex or Antigravity in it a list ranks by tokens.
    var metric: Metric { !showsAll && (shown ?? agents.first).map(Self.paid.contains) == true ? Metric(costTotal: cost.total) : .tokens }
    // The agents that say what a reply cost, and whose cost a sum of all is.
    private static let paid: Set<Agent> = [.pi, .openCode]
    var costOwner: String {
        let owners = agents.intersection(Self.paid)
        return owners.count == 1 ? owners.first!.label : "API"
    }
}

enum Metric {
    case tokens, cost
    init(costTotal: Double) { self = costTotal > 0 ? .cost : .tokens }
}

struct DashboardCache: Codable {
    static let format = 4
    var version = format
    var timeZoneIdentifier: String
    var range: StatsRange = .all
    var shown: Agent?
    var partial: Bool? // the first read was cut short
    var terminalLines: Bool? // counts what Claude writes with terminal commands, not what it moves
    var savedAt: Date
    var cursors: [String: FileCursor]
    var contributions: [String: FileContribution]
    // Pruned transcripts, keyed by path. Retired wholesale (not merged into
    // one blob), so sessions and project rows keep their identity even after
    // the hot set is capped.
    var archive: [String: FileContribution] = [:]

    // A sum that no longer fits in a number would end the app, and again at every start.
    var canBeSummed: Bool {
        var sum = 0.0
        for c in Array(contributions.values) + Array(archive.values) {
            var counts = [c.counted ?? 0]
            for day in c.byDay.values {
                counts += [day.tokens.total, day.tokens.records]
                counts += day.byModel.values.flatMap { [$0.total, $0.records] }
                counts += Array(day.toolCalls.values) + Array(day.linesByLanguage.values)
                counts += Array((day.byHour ?? [:]).values)
                for cost in Array(day.costByModel.values) + [day.cost.total] { sum += cost.magnitude }
            }
            for count in counts { sum += Double(count.magnitude) }
        }
        return sum < 1e18
    }
}

extension FileContribution {
    // In a damaged file a name can be a megabyte long, and every count and every
    // drawing after it would wait for it. No real one, nor a path, has over 1024 bytes.
    var withShortNames: FileContribution {
        func short(_ name: String) -> String { name.utf8.count > 1024 ? oneLine(name) : name }
        func short<V>(_ all: [String: V], _ sum: (V, V) -> V) -> [String: V] {
            all.keys.allSatisfy { $0.utf8.count <= 1024 } ? all : Dictionary(all.map { (short($0), $1) }, uniquingKeysWith: sum)
        }
        var out = self
        out.cwd = short(cwd)
        out.model = model.map(short)
        for (key, day) in byDay {
            out.byDay[key]?.byModel = short(day.byModel, +)
            out.byDay[key]?.costByModel = short(day.costByModel, +)
            out.byDay[key]?.toolCalls = short(day.toolCalls, +)
            out.byDay[key]?.linesByLanguage = short(day.linesByLanguage, +)
        }
        return out
    }
}

// The one day key in the app. Rows are stamped with it, ranges are cut by it,
// and "today" is read from it, so all three must use this formatter or a day
// lands in a bucket the range filter does not look at.
enum DayKey {
    static let formatter = make("yyyy-MM-dd")
    static let noon = make("yyyy-MM-dd HH")
    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = format
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f
    }

    static func key(_ date: Date) -> String { formatter.string(from: date) }
    static func hour(_ date: Date) -> Int { calendar.component(.hour, from: date) }
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = formatter.timeZone
        return c
    }()
    // Noon: where clocks change at midnight, as in Egypt, one day a year has no midnight.
    static func date(_ key: String) -> Date? { noon.date(from: key + " 12") }
}
