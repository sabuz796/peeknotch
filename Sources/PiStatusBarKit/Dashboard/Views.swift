import Cocoa

// The label colours are meant for text: painting one as a block yields a light
// slab with no room for text on top of it.
enum Palette {
    static let emptyTick = NSColor(white: 1, alpha: 0.22)

    // A colour always means the same agent, alone or together.
    static func fill(_ agent: Agent) -> NSColor {
        switch agent {
        case .claude: .claude
        case .pi: .pi
        case .codex: .codex
        case .openCode: .openCode
        case .antigravity: .antigravity
        }
    }
    // Behind a row's text, so faint enough to read it.
    static func rowFill(_ agent: Agent) -> NSColor { fill(agent).withAlphaComponent(0.42) }
}

// All number formatting and typography lives here, so no view has to know which
// metric is in play and every value that can change keeps monospaced digits.
enum Format {
    // MARK: numbers

    static func tokens(_ n: Int) -> String {
        // From where the smaller unit would round up to 1000.0.
        if n >= 999_950_000 { return String(format: "%.1fB", Double(n) / 1_000_000_000) }
        if n >= 999_950 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000) }
        return String(n)
    }

    // Each agent's part of a length, in their order, with a gap between them. A
    // part that exists is never too thin to see.
    static func parts(of length: CGFloat, _ parts: [Agent: Int], gap: CGFloat = 2) -> [(x: CGFloat, width: CGFloat)] {
        let shares = Agent.allCases.map { CGFloat(max(0, parts[$0] ?? 0)) }, count = CGFloat(shares.filter { $0 > 0 }.count)
        // Pi's cost alone has no tokens to split it by.
        let most = shares.max() ?? 0, first = (most > 0 ? shares.firstIndex(of: most) : Agent.allCases.firstIndex(of: .pi)) ?? 0
        guard count > 1, length > gap * (count - 1) + 2 * count else { return shares.indices.map { (0, $0 == first ? length : 0) } }
        let room = length - gap * (count - 1), total = shares.reduce(0, +)
        var widths = shares.map { $0 > 0 ? max(2, $0 / total * room) : 0 }
        widths[first] -= widths.reduce(0, +) - room // what the thin ones took
        var x: CGFloat = 0
        return widths.map { width in
            guard width > 0 else { return (0, 0) }
            defer { x += width + gap }
            return (x, width)
        }
    }

    // "Claude 3.9K\nPi 577", for a tooltip.
    static func split(_ parts: [Agent: Int], _ words: (Int) -> String) -> String {
        let lines = Agent.allCases.compactMap { agent in parts[agent].flatMap { $0 > 0 ? "\(agent.label) \(words($0))" : nil } }
        return lines.isEmpty ? words(0) : lines.joined(separator: "\n")
    }

    static func count(_ n: Int) -> String { countFormatter.string(from: NSNumber(value: n)) ?? String(n) }

    static func cost(_ d: Double) -> String { String(format: "$%.2f", d) }

    static func value(_ tokenTotal: Int, _ costTotal: Double, _ metric: Metric) -> String {
        metric == .cost ? cost(costTotal) : tokens(tokenTotal)
    }

    static func magnitude(_ tokenTotal: Int, _ costTotal: Double, _ metric: Metric) -> Double {
        metric == .cost ? costTotal : Double(tokenTotal)
    }

    static func listValue(_ entry: RankedEntry, _ metric: Metric) -> String {
        value(entry.tokens, entry.cost, metric)
    }

    static func listMagnitude(_ entry: RankedEntry, _ metric: Metric) -> Double {
        magnitude(entry.tokens, entry.cost, metric)
    }

    // Day keys are "2026-10-17"; an axis reads better as "17 Oct". Month
    // names stay English on purpose, like the keys themselves.
    static func shortDay(_ key: String) -> String {
        DayKey.date(key).map { shortDayFormatter.string(from: $0) } ?? key
    }

    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f
    }()

    private static let countFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    // MARK: type

    // Sizes come from text styles. The mono-digit variants keep a right-aligned
    // column still while its value changes.
    static func text(_ style: NSFont.TextStyle, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    }

    static func mono(_ style: NSFont.TextStyle, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    }

    static let rowText = text(.body)
    static let rowTextStrong = text(.body, weight: .medium)
    static let rowValue = mono(.callout)
    static let caption = text(.caption1)

    // The hero is the largest type in the panel, so its tracking is the tightest.
    static func hero(_ number: String) -> NSAttributedString {
        let size = NSFont.preferredFont(forTextStyle: .largeTitle).pointSize
        return NSAttributedString(string: number, attributes: [
            .font: mono(.largeTitle, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .kern: -0.02 * size,
        ])
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// One row of a ranked list. The bar behind it is proportional to the value, and
// split between the agents.
// Only languages and models carry a mark: one that repeats on every row says
// nothing.
struct RankedRow {
    var label: String
    var text: String
    var magnitude: Double
    var parts: [Agent: Int]
    var split: String // both parts in words, or ""
    var mark: LanguageMarks.Mark?
    var symbol: String?

    init(_ label: String, _ text: String, _ magnitude: Double, parts: [Agent: Int] = [:], split: String = "",
         mark: LanguageMarks.Mark? = nil, symbol: String? = nil) {
        self.label = label
        self.text = text
        self.magnitude = magnitude
        self.parts = parts
        self.split = split
        self.mark = mark
        self.symbol = symbol
    }
}

final class RankedRowView: NSView {
    private let bars = Agent.allCases.map { (agent: $0, view: NSView()) }
    private let icon = NSImageView()
    private let row: RankedRow
    private let fraction: CGFloat

    init(row: RankedRow, fraction: CGFloat, leader: Bool) {
        self.row = row
        self.fraction = fraction
        super.init(frame: .zero)
        for bar in bars {
            bar.view.wantsLayer = true
            addSubview(bar.view)
        }
        if !row.split.isEmpty { toolTip = row.split }

        let label = NSTextField(labelWithString: row.label)
        label.font = leader ? Format.rowTextStrong : Format.rowText
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let value = NSTextField(labelWithString: row.text)
        value.font = Format.rowValue
        value.textColor = .secondaryLabelColor
        value.alignment = .right
        value.setContentHuggingPriority(.required, for: .horizontal)
        value.setContentCompressionResistancePriority(.required, for: .horizontal)

        for v in [label, value] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        var constraints = [
            heightAnchor.constraint(equalToConstant: 28),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: value.leadingAnchor, constant: -8),
            value.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            value.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
        ]
        if row.mark != nil || row.symbol != nil {
            icon.imageScaling = .scaleProportionallyDown
            icon.translatesAutoresizingMaskIntoConstraints = false
            addSubview(icon)
            constraints += [
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 14),
                icon.heightAnchor.constraint(equalToConstant: 14),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            ]
        } else {
            constraints.append(label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8))
        }
        NSLayoutConstraint.activate(constraints)
        applyColors()
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    private func applyColors() {
        for bar in bars { bar.view.layer?.backgroundColor = Palette.rowFill(bar.agent).cgColor }
        if let mark = row.mark {
            icon.image = LanguageMarks.tinted(mark, size: 14)
            icon.contentTintColor = nil
        } else if let symbol = row.symbol {
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.contentTintColor = .secondaryLabelColor
        }
    }

    // Frame set directly on every layout: nothing grows or animates, so Reduce
    // Motion needs no branch here.
    override func layout() {
        super.layout()
        let width = fraction <= 0 ? 0 : max(4, fraction * bounds.width)
        for (bar, part) in zip(bars, Format.parts(of: width, row.parts)) {
            bar.view.frame = NSRect(x: part.x, y: 0, width: part.width, height: bounds.height)
            bar.view.layer?.cornerRadius = min(6, part.width / 2)
        }
    }
}

// How the total splits: a bar, and each agent's tokens under it. A click on one
// shows that agent alone.
final class SplitView: NSView {
    var picked: (Agent) -> Void = { _ in }
    private var parts: [Agent: Int] = [:]
    private let buttons = Agent.allCases.map { _ in NSButton(title: "", target: nil, action: nil) }
    private lazy var row = NSStackView(views: buttons)

    init() {
        super.init(frame: .zero)
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        for b in buttons {
            b.isBordered = false
            b.target = self
            b.action = #selector(pick(_:))
        }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -3), // a button pads its title
            row.topAnchor.constraint(equalTo: topAnchor, constant: 11),
        ])
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ parts: [Agent: Int], of agents: Set<Agent>) {
        self.parts = parts
        fill(agents)
        // No room for the names: then each has its logo, as in the buttons above.
        if !fits { fill(agents, named: false) }
        if !fits { fill(agents, named: false, short: true) }
        needsDisplay = true
    }
    private var fits: Bool { row.fittingSize.width <= StatsView.inner + 6 } // a button pads its title

    private func fill(_ agents: Set<Agent>, named: Bool = true, short: Bool = false) {
        for (agent, button) in zip(Agent.allCases, buttons) {
            button.isHidden = !agents.contains(agent)
            let text = NSMutableAttributedString()
            if !named, let logo = LanguageMarks.mark(of: agent)?.sized(12) {
                let picture = NSTextAttachment()
                (picture.image, picture.bounds) = (logo, NSRect(x: 0, y: -2, width: 12, height: 12))
                text.append(NSAttributedString(attachment: picture))
                text.append(NSAttributedString(string: " "))
            } else {
                text.append(NSAttributedString(string: "■ ", attributes: [.foregroundColor: Palette.fill(agent), .font: Format.caption]))
                text.append(NSAttributedString(string: agent.label + " ", attributes: [
                    .foregroundColor: NSColor.secondaryLabelColor, .font: Format.text(.callout)]))
            }
            let tokens = Format.tokens(parts[agent] ?? 0)
            let number = short ? tokens.replacingOccurrences(of: #"(\d{3})\.\d"#, with: "$1", options: .regularExpression) : tokens
            text.append(NSAttributedString(string: number, attributes: [
                .foregroundColor: NSColor.labelColor, .font: Format.mono(.callout, weight: .medium)]))
            button.attributedTitle = text
            button.toolTip = "Show only " + agent.label
            button.setAccessibilityLabel("\(agent.label), \(tokens) tokens")
        }
    }
    @objc private func pick(_ sender: NSButton) {
        if let i = buttons.firstIndex(of: sender) { picked(Agent.allCases[i]) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard parts.values.contains(where: { $0 > 0 }) else { return }
        for (agent, part) in zip(Agent.allCases, Format.parts(of: bounds.width, parts)) where part.width > 0 {
            Palette.fill(agent).setFill()
            NSBezierPath(roundedRect: NSRect(x: part.x, y: bounds.height - 6, width: part.width, height: 6),
                         xRadius: min(3, part.width / 2), yRadius: 3).fill()
        }
    }
}

final class RankedListView: NSView {
    init(rows: [RankedRow], empty reason: String) {
        super.init(frame: .zero)
        let maxValue = rows.map(\.magnitude).max() ?? 0
        let leader = maxValue > 0 ? rows.firstIndex { $0.magnitude == maxValue } : nil
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        func say(_ text: String) {
            let label = NSTextField(wrappingLabelWithString: text)
            label.isSelectable = false
            label.font = Format.rowText
            label.textColor = .secondaryLabelColor
            stack.addArrangedSubview(label)
        }
        // An empty list says so, instead of leaving a blank area.
        if rows.isEmpty {
            say(reason)
            stack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        }
        // Every row is a view: a thousand folders, as with many worktrees, held up the app for a second.
        let most = 100
        for (index, row) in rows.prefix(most).enumerated() {
            let fraction = maxValue > 0 ? CGFloat(row.magnitude / maxValue) : 0
            let view = RankedRowView(row: row, fraction: fraction, leader: index == leader)
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        if rows.count > most { say("and \(Format.count(rows.count - most)) more") }
    }
    required init?(coder: NSCoder) { fatalError("not supported") }
}
