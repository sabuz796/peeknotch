import Cocoa

// One of a plan's limits: how much is used, and when it starts over.
struct PlanLimit: Equatable {
    enum Kind: String, CaseIterable {
        case session, weekly = "weekly_all" // Claude's names for its own
        case codexSession, codexWeekly, codexMonthly
        case openCodeSession, openCodeWeekly, openCodeMonthly
        case antigravityWeekly

        var agent: Agent {
            switch self {
            case .session, .weekly: .claude
            case .codexSession, .codexWeekly, .codexMonthly: .codex
            case .openCodeSession, .openCodeWeekly, .openCodeMonthly: .openCode
            case .antigravityWeekly: .antigravity
            }
        }
        var span: String {
            switch self {
            case .session, .codexSession, .openCodeSession: "5-hour"
            case .weekly, .codexWeekly, .openCodeWeekly, .antigravityWeekly: "weekly"
            case .codexMonthly, .openCodeMonthly: "monthly"
            }
        }
    }
    let kind: Kind
    let percent: Double
    let resetsAt: Double? // nil: not started
}

enum PlanLimits {
    // Which limits started over between two answers: their time has passed and
    // the agent has moved on to the next one, or to none. `now` is when the second
    // was asked for, so the time may pass while it is on its way.
    static func resets(from old: [PlanLimit], to new: [PlanLimit], now: Double) -> [PlanLimit.Kind] {
        old.compactMap { limit in
            guard let due = limit.resetsAt, due <= now + 60 else { return nil }
            let next = new.first { $0.kind == limit.kind }?.resetsAt
            return next.map { $0 > due + 60 } ?? true ? limit.kind : nil
        }
    }

    // Whose limits show: those chosen in the menu, and until someone chooses,
    // those that have any.
    static func shown(chosen: [Agent: Bool], limits: [PlanLimit]) -> Set<Agent> {
        let known = Set(limits.map(\.kind.agent))
        return Set(Agent.allCases.filter { chosen[$0] ?? known.contains($0) })
    }

    // In the menu, below the agent's name: what there is to see.
    static func offer(_ agent: Agent) -> String {
        switch agent {
        case .pi: "Today's tokens and cost"
        case .claude: "5-hour and weekly"
        case .codex: "5-hour and weekly, or monthly if free"
        case .openCode: "5-hour, weekly and monthly with Go, or today's use"
        case .antigravity: "Weekly, for the Gemini models"
        }
    }
    // For an agent that was chosen and has no limit: what it used today.
    static func use(_ usage: DayUsage?, today: String) -> String {
        guard let usage, usage.day == today, usage.tokens > 0 || usage.cost > 0 else { return "Nothing yet" }
        return SessionReading.joined([Format.tokens(usage.tokens) + " tokens", usage.cost > 0 ? Format.cost(usage.cost) : ""], separator: " · ")
    }

    // Nobody to ask: one whose time has passed is empty until the next prompt
    // starts it. Returns those that did.
    static func expire(_ limits: inout [PlanLimit], now: Double) -> [PlanLimit.Kind] {
        let next = limits.map { ($0.resetsAt ?? .infinity) <= now ? PlanLimit(kind: $0.kind, percent: 0, resetsAt: nil) : $0 }
        defer { limits = next }
        return zip(limits, next).filter { $0 != $1 }.map(\.0.kind)
    }

    // When the agent works again, while a limit is used up.
    static func backAt(_ limits: [PlanLimit], now: Double) -> Double? {
        limits.filter { $0.percent >= 100 }.compactMap(\.resetsAt).filter { $0 > now }.max()
    }

    static func countdown(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded(.up)), h = m / 60
        return h >= 24 ? "\(h / 24)d \(h % 24)h" : h > 0 ? "\(h)h \(m % 60)m" : "\(m)m"
    }

    // "Resets 2:40 AM", with the day when that is not today, or the date.
    static func resetText(_ at: Double?, now: Double, timeZone: TimeZone = .current,
                          locale: Locale = .current) -> String {
        guard let at else { return "" }
        guard at > now else { return "Resetting…" }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = timeZone
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: at)
        let isToday = calendar.isDate(date, inSameDayAs: Date(timeIntervalSince1970: now))
        // A weekday says which one only within a week.
        f.setLocalizedDateFormatFromTemplate(isToday ? "jmm" : at - now < 6.5 * 86400 ? "EEEjmm" : "MMMd")
        return "Resets " + f.string(from: date)
    }

    // What the notch bar says after a reset.
    static func news(_ kinds: [PlanLimit.Kind]) -> (title: String, text: String) {
        guard let first = kinds.first else { return ("", "") }
        let agents = Agent.allCases.filter(Set(kinds.map(\.agent)).contains).map(\.label), name = first.agent.label
        if agents.count > 1 { return ("Your limits just reset", agents.dropLast().joined(separator: ", ") + " and \(agents[agents.count - 1]) start fresh again.") }
        if kinds.count > 1 { return ("Your \(name) limits just reset", "You have the full \(first.span) and \(kinds[1].span) limits again.") }
        let title = "Your " + (first.agent == .claude ? "" : name + " ") + first.span + " limit just reset"
        switch first.span {
        case "weekly": return (title, "A fresh week of \(name) starts now.")
        case "monthly": return (title, "A fresh month of \(name) starts now.")
        default: return (title, "You have the full 5-hour limit again.")
        }
    }
}

extension NSColor {
    static let claude = NSColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)
    // The blue of Pi's logo, a little stronger: as a bar the original reads grey.
    static let pi = NSColor(srgbRed: 0x3A / 255, green: 0x8F / 255, blue: 0xC7 / 255, alpha: 1)
    // The violet of Codex's logo.
    static let codex = NSColor(srgbRed: 0x87 / 255, green: 0x5A / 255, blue: 0xE2 / 255, alpha: 1)
    // The light grey of OpenCode's logo, a little darker: a whole bar of it glares.
    static let openCode = NSColor(srgbRed: 0xC4 / 255, green: 0xBF / 255, blue: 0xBF / 255, alpha: 1)
    // The green in Antigravity's logo: its blue is too close to Pi's.
    static let antigravity = NSColor(srgbRed: 0x34 / 255, green: 0xA8 / 255, blue: 0x53 / 255, alpha: 1)
}

// The limits of the plans, below the sessions in the notch bar and the Now view.
final class LimitsView: NSStackView {
    let rows = PlanLimit.Kind.allCases.map { LimitRow($0.agent, $0) }
    let use = Agent.allCases.map { LimitRow($0, nil) } // today's, for one without limits

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 8
        edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)
        let line = SeparatorView()
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        let all = Agent.allCases.flatMap { agent in (rows + use).filter { $0.agent == agent } }
        for v in [line] + all as [NSView] {
            addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: widthAnchor, constant: -32).isActive = true
        }
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ limits: [PlanLimit], use today: [Agent: String] = [:], now: Double = Date().timeIntervalSince1970) {
        for row in rows { row.show(limits.first { $0.kind == row.kind }, now: now) }
        for row in use {
            let text = today[row.agent] ?? ""
            row.isHidden = text.isEmpty
            guard row.reset.stringValue != text else { continue }
            row.reset.stringValue = text
            row.setAccessibilityValue(row.reset.stringValue)
        }
    }
}

final class LimitRow: NSView {
    let agent: Agent
    let kind: PlanLimit.Kind? // nil: no limit, so no bar
    let reset = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular), color: .secondaryLabelColor)
    let percent = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
    private var part: CGFloat = 0
    private var shown: (limit: PlanLimit, at: Int)?

    init(_ agent: Agent, _ kind: PlanLimit.Kind?) {
        (self.agent, self.kind) = (agent, kind)
        let title = SessionReading.joined([agent.label, kind?.span ?? "today"], separator: " ")
        super.init(frame: .zero)
        let name = panelLabel(title, font: .systemFont(ofSize: 12, weight: .medium))
        percent.alignment = .right
        let logo = NSImageView()
        logo.image = LanguageMarks.mark(of: agent)?.sized(12)
        logo.translatesAutoresizingMaskIntoConstraints = false
        [logo, name, reset, percent].forEach(addSubview)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: kind == nil ? 15 : 23),
            logo.leadingAnchor.constraint(equalTo: leadingAnchor),
            logo.centerYAnchor.constraint(equalTo: name.centerYAnchor),
            logo.widthAnchor.constraint(equalToConstant: 12),
            name.leadingAnchor.constraint(equalTo: logo.trailingAnchor, constant: 5),
            name.topAnchor.constraint(equalTo: topAnchor),
            percent.trailingAnchor.constraint(equalTo: trailingAnchor),
            percent.topAnchor.constraint(equalTo: topAnchor),
            percent.widthAnchor.constraint(equalToConstant: kind == nil ? 0 : 40),
            reset.trailingAnchor.constraint(equalTo: percent.leadingAnchor),
            reset.topAnchor.constraint(equalTo: topAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(kind == nil ? title : title + " limit")
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ limit: PlanLimit?, now: Double) {
        isHidden = limit == nil
        guard let limit else { return }
        // Asked on every tick, also while closed, and writing the date is most of a tick's work.
        let at = Int(now / 10)
        guard shown?.limit != limit || shown?.at != at else { return }
        shown = (limit, at)
        reset.stringValue = PlanLimits.resetText(limit.resetsAt, now: now)
        percent.stringValue = "\(Int(limit.percent.rounded()))%"
        setAccessibilityValue(SessionReading.joined([percent.stringValue + " used", reset.stringValue], separator: ", "))
        if part != limit.percent / 100 {
            part = limit.percent / 100
            needsDisplay = true
        }
    }

    // The bar under the words. Drawn, so it follows light and dark.
    override func draw(_ dirtyRect: NSRect) {
        guard kind != nil else { return }
        for (width, color) in [(bounds.width, NSColor.labelColor.withAlphaComponent(0.15)), (bounds.width * part, Palette.fill(agent))] where width > 0 {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(4, width), height: 4), xRadius: 2, yRadius: 2).fill()
        }
    }
}
