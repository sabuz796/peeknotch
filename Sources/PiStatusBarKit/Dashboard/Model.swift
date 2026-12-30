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

    static func + (a: DayBucket, b: DayBucket) -> DayBucket {
        var out = DayBucket()
        out.tokens = a.tokens + b.tokens
        out.cost = a.cost + b.cost
        for (k, v) in a.byModel { out.byModel[k] = (out.byModel[k] ?? TokenTotals()) + v }
        for (k, v) in b.byModel { out.byModel[k] = (out.byModel[k] ?? TokenTotals()) + v }
        for (k, v) in a.costByModel { out.costByModel[k, default: 0] += v }
        for (k, v) in b.costByModel { out.costByModel[k, default: 0] += v }
        for (k, v) in a.toolCalls { out.toolCalls[k, default: 0] += v }
        for (k, v) in b.toolCalls { out.toolCalls[k, default: 0] += v }
        for (k, v) in a.linesByLanguage { out.linesByLanguage[k, default: 0] += v }
        for (k, v) in b.linesByLanguage { out.linesByLanguage[k, default: 0] += v }
        if a.byHour != nil || b.byHour != nil { out.byHour = (a.byHour ?? [:]).merging(b.byHour ?? [:], uniquingKeysWith: +) }
        return out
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
    case claude, pi, codex, openCode = "opencode"
    var label: String {
        switch self {
        case .claude: "Claude"
        case .pi: "Pi"
        case .codex: "Codex"
        case .openCode: "OpenCode"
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
    // A plan has no price per token, so with Claude or Codex in it a list ranks by tokens.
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
    var version = 4
    var timeZoneIdentifier: String
    var range: StatsRange = .all
    var shown: Agent?
    var partial: Bool? // the first read was cut short
    var savedAt: Date
    var cursors: [String: FileCursor]
    var contributions: [String: FileContribution]
    // Pruned transcripts, keyed by path. Retired wholesale (not merged into
    // one blob), so sessions and project rows keep their identity even after
    // the hot set is capped.
    var archive: [String: FileContribution] = [:]
}

// The one day key in the app. Rows are stamped with it, ranges are cut by it,
// and "today" is read from it, so all three must use this formatter or a day
// lands in a bucket the range filter does not look at.
enum DayKey {
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f
    }()

    static func key(_ date: Date) -> String { formatter.string(from: date) }
    static func hour(_ date: Date) -> Int { calendar.component(.hour, from: date) }
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = formatter.timeZone
        return c
    }()
    static func date(_ key: String) -> Date? { formatter.date(from: key) }
}
