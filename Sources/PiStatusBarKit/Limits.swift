import Cocoa

// One of a plan's limits: how much is used, and when it starts over.
struct PlanLimit: Equatable {
    enum Kind: String, CaseIterable {
        case session, weekly = "weekly_all" // Claude's names for its own
        case codexSession, codexWeekly, codexMonthly

        var agent: Agent { self == .session || self == .weekly ? .claude : .codex }
        var span: String {
            switch self {
            case .session, .codexSession: "5-hour"
            case .weekly, .codexWeekly: "weekly"
            case .codexMonthly: "monthly"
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
        let agents = Set(kinds.map(\.agent)), name = first.agent.label
        if agents.count > 1 { return ("Your limits just reset", "Claude and Codex both start fresh again.") }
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
}

// The limits of Claude and Codex, below the sessions in the notch bar and the Now view.
final class LimitsView: NSStackView {
    let rows = PlanLimit.Kind.allCases.map(LimitRow.init)

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 8
        edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)
        let line = SeparatorView()
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        for v in [line] + rows as [NSView] {
            addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: widthAnchor, constant: -32).isActive = true
        }
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ limits: [PlanLimit], now: Double = Date().timeIntervalSince1970) {
        for row in rows { row.show(limits.first { $0.kind == row.kind }, now: now) }
    }
}

final class LimitRow: NSView {
    let kind: PlanLimit.Kind
    let reset = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular), color: .secondaryLabelColor)
    let percent = panelLabel("", font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
    private var part: CGFloat = 0

    init(_ kind: PlanLimit.Kind) {
        self.kind = kind
        let title = kind.agent.label + " " + kind.span
        super.init(frame: .zero)
        let name = panelLabel(title, font: .systemFont(ofSize: 12, weight: .medium))
        percent.alignment = .right
        [name, reset, percent].forEach(addSubview)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 23),
            name.leadingAnchor.constraint(equalTo: leadingAnchor),
            name.topAnchor.constraint(equalTo: topAnchor),
            percent.trailingAnchor.constraint(equalTo: trailingAnchor),
            percent.topAnchor.constraint(equalTo: topAnchor),
            percent.widthAnchor.constraint(equalToConstant: 40),
            reset.trailingAnchor.constraint(equalTo: percent.leadingAnchor),
            reset.topAnchor.constraint(equalTo: topAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title + " limit")
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ limit: PlanLimit?, now: Double) {
        isHidden = limit == nil
        guard let limit else { return }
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
        for (width, color) in [(bounds.width, NSColor.labelColor.withAlphaComponent(0.15)), (bounds.width * part, Palette.fill(kind.agent))] where width > 0 {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: max(4, width), height: 4), xRadius: 2, yRadius: 2).fill()
        }
    }
}
