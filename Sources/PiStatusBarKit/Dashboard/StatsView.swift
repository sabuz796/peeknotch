import Cocoa

// The Dashboard view of the panel: which agent, one big number, three facts, the days as
// columns, then one ranked list chosen by a segmented control. It draws a
// snapshot and owns nothing derived: every apply rebuilds from the snapshot.
final class StatsView: NSView {
    static let inner: CGFloat = 340 - 28 // the panel without its margins
    private let store: DashboardStore
    private let hero = NSTextField(labelWithString: "")
    private let unit = NSTextField(labelWithString: "tokens")
    private let facts = NSTextField(labelWithString: "")
    private let rangeControl = PanelSegments(labels: StatsRange.allCases.map(\.label), small: true)
    // Only with more than one agent to choose from.
    private let agentControl = PanelSegments(labels: ["All"] + Agent.allCases.map { " " + $0.label }, small: true)
    private let split = SplitView()
    private let chartHolder = NSView()
    private let axisStart = panelLabel("", font: Format.caption, color: .tertiaryLabelColor)
    private let axisEnd = panelLabel("", font: Format.caption, color: .tertiaryLabelColor)
    let listControl = PanelSegments(labels: ["Models", "Projects", "Languages", "Tools"], small: true)
    private let listDocument = FlippedView()
    private var snapshot: DashboardSnapshot?
    private lazy var chartHeight = chartHolder.heightAnchor.constraint(equalToConstant: 64)
    private lazy var heroTop = hero.topAnchor.constraint(equalTo: topAnchor, constant: 2)
    private lazy var splitHeight = split.heightAnchor.constraint(equalToConstant: 0)

    init(store: DashboardStore) {
        self.store = store
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        unit.font = Format.text(.body)
        unit.textColor = .secondaryLabelColor
        facts.lineBreakMode = .byTruncatingTail

        rangeControl.target = self
        rangeControl.action = #selector(rangeChanged(_:))
        rangeControl.setAccessibilityLabel("Time range")

        agentControl.target = self
        agentControl.action = #selector(agentChanged(_:))
        agentControl.setAccessibilityLabel("Agent")
        // Grey, so a logo stays readable on the picked one.
        agentControl.fill = NSColor(white: 0.45, alpha: 1)
        for (i, mark) in Agent.allCases.map(LanguageMarks.mark(of:)).enumerated() {
            if let image = mark?.sized(12) { agentControl.buttons[i + 1].image = image }
            agentControl.buttons[i + 1].toolTip = "Show only " + Agent.allCases[i].label
            agentControl.buttons[i + 1].setAccessibilityLabel(Agent.allCases[i].label)
        }
        split.picked = { [weak self] agent in self?.pick(agent) }

        listControl.selectedSegment = 0
        listControl.target = self
        listControl.action = #selector(listChanged(_:))
        listControl.setAccessibilityLabel("Ranking")

        let line = SeparatorView()
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        listDocument.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = listDocument

        for v in [agentControl, split, hero, unit, rangeControl, facts, chartHolder, axisStart, axisEnd, line, listControl, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            // One height for every range and agent: the list takes what the rest leaves.
            heightAnchor.constraint(equalToConstant: 448),
            agentControl.topAnchor.constraint(equalTo: topAnchor),
            agentControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            heroTop,
            hero.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            unit.firstBaselineAnchor.constraint(equalTo: hero.firstBaselineAnchor),
            unit.leadingAnchor.constraint(equalTo: hero.trailingAnchor, constant: 6),
            rangeControl.centerYAnchor.constraint(equalTo: hero.centerYAnchor),
            rangeControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            unit.trailingAnchor.constraint(lessThanOrEqualTo: rangeControl.leadingAnchor, constant: -8),

            facts.topAnchor.constraint(equalTo: hero.bottomAnchor, constant: 2),
            facts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            facts.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),

            split.topAnchor.constraint(equalTo: facts.bottomAnchor, constant: 10),
            split.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            split.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            splitHeight,

            chartHolder.topAnchor.constraint(equalTo: split.bottomAnchor, constant: 4),
            chartHolder.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            chartHolder.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            chartHeight,
            axisStart.topAnchor.constraint(equalTo: chartHolder.bottomAnchor, constant: 4),
            axisStart.leadingAnchor.constraint(equalTo: chartHolder.leadingAnchor),
            axisEnd.firstBaselineAnchor.constraint(equalTo: axisStart.firstBaselineAnchor),
            axisEnd.trailingAnchor.constraint(equalTo: chartHolder.trailingAnchor),

            line.topAnchor.constraint(equalTo: axisStart.bottomAnchor, constant: 10),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            line.heightAnchor.constraint(equalToConstant: 1),

            listControl.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 10),
            listControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),

            scroll.topAnchor.constraint(equalTo: listControl.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            listDocument.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            listDocument.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            listDocument.topAnchor.constraint(equalTo: clip.topAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func apply(_ snapshot: DashboardSnapshot) {
        // Asked every five seconds: new views would close a tooltip and lose VoiceOver's place.
        guard snapshot != self.snapshot else { return }
        self.snapshot = snapshot
        hero.attributedStringValue = Format.hero(snapshot.isCounting ? "…" : Format.tokens(snapshot.tokens.total))
        unit.isHidden = snapshot.isCounting
        facts.attributedStringValue = factsLine(snapshot)
        if let index = StatsRange.allCases.firstIndex(of: snapshot.range) {
            rangeControl.selectedSegment = index
        }

        let canPick = snapshot.agents.count > 1
        agentControl.isHidden = !canPick
        for named in [true, false] { // no room for the names: then only their logos
            for (i, agent) in Agent.allCases.enumerated() {
                agentControl.buttons[i + 1].isHidden = !snapshot.agents.contains(agent)
                agentControl.buttons[i + 1].title = named ? " " + agent.label : ""
                agentControl.buttons[i + 1].imagePosition = named ? .imageLeading : .imageOnly // in the middle
            }
            agentControl.selectedSegment = snapshot.shown.flatMap(Agent.allCases.firstIndex).map { $0 + 1 } ?? 0 // draws the titles
            if agentControl.fittingSize.width <= Self.inner { break }
        }
        heroTop.constant = canPick ? 30 : 2
        split.isHidden = !snapshot.showsAll || snapshot.tokens.total == 0
        splitHeight.constant = split.isHidden ? 0 : 34
        split.show(snapshot.parts, of: snapshot.agents)

        chartHolder.subviews.forEach { $0.removeFromSuperview() }
        let columns = snapshot.hours ?? snapshot.days
        let showChart = columns.count > 1
        if showChart {
            let chart = ColumnChartView(days: columns, showsAll: snapshot.showsAll, unit: snapshot.hours == nil ? "day" : "hour")
            chart.frame = chartHolder.bounds
            chart.autoresizingMask = [.width, .height]
            chartHolder.addSubview(chart)
            axisStart.stringValue = chart.days.first.map { Format.shortDay($0.day) } ?? ""
            axisEnd.stringValue = chart.days.last.map { Format.shortDay($0.day) } ?? ""
        } else {
            axisStart.stringValue = ""
            axisEnd.stringValue = ""
        }
        chartHeight.constant = showChart ? 64 : 0
        applyList()
    }

    // Values in the label colour, words in secondary, so the numbers lead.
    private func factsLine(_ s: DashboardSnapshot) -> NSAttributedString {
        if s.isCounting {
            return NSAttributedString(string: "Reading your history", attributes: [.font: Format.text(.callout), .foregroundColor: NSColor.secondaryLabelColor])
        }
        var parts: [(String, String)] = []
        if s.cost.total > 0 { parts.append((Format.cost(s.cost.total), s.showsAll ? s.costOwner + " cost" : "cost")) }
        parts.append((Format.count(s.sessions), s.sessions == 1 ? "session" : "sessions"))
        parts.append((Format.count(s.activeDays), s.activeDays == 1 ? "active day" : "active days"))
        let out = NSMutableAttributedString()
        for (i, part) in parts.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "    ")) }
            out.append(NSAttributedString(string: part.0, attributes: [
                .font: Format.mono(.callout, weight: .medium), .foregroundColor: NSColor.labelColor,
            ]))
            out.append(NSAttributedString(string: " " + part.1, attributes: [
                .font: Format.text(.callout), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        return out
    }

    private func applyList() {
        guard let s = snapshot else { return }
        let rows: [RankedRow]
        func split(_ parts: [Agent: Int], _ words: (Int) -> String) -> String {
            s.showsAll ? Format.split(parts, words) : ""
        }
        switch listControl.selectedSegment {
        case 1:
            rows = s.projects.map {
                RankedRow($0.label, Format.listValue($0, s.metric), Format.listMagnitude($0, s.metric),
                          parts: $0.parts, split: split($0.parts, Format.tokens))
            }
        case 2:
            func lines(_ n: Int) -> String { Format.count(n) + (n == 1 ? " line" : " lines") }
            rows = s.languages.map {
                RankedRow($0.name, lines($0.lines), Double($0.lines),
                          parts: $0.parts, split: split($0.parts, lines),
                          mark: LanguageMarks.mark(for: $0.name), symbol: LanguageMarks.symbol(for: $0.name))
            }
        case 3:
            rows = s.tools.map {
                RankedRow($0.label, Format.count($0.count), Double($0.count),
                          parts: $0.parts, split: split($0.parts, Format.count))
            }
        default:
            rows = s.models.map {
                RankedRow($0.label, Format.listValue($0, s.metric), Format.listMagnitude($0, s.metric),
                          parts: $0.parts, split: split($0.parts, Format.tokens),
                          mark: LanguageMarks.mark(forModel: $0.label), symbol: LanguageMarks.modelSymbol)
            }
        }
        listDocument.subviews.forEach { $0.removeFromSuperview() }
        // Only Claude notes what a terminal command changed.
        let unseen = listControl.selectedSegment == 2 && s.tokens.total > 0
        let list = RankedListView(rows: rows, empty: s.isCounting ? "This takes a moment the first time." : unseen
            ? "No lines counted. Changes made with terminal commands count only for Claude."
            : "Nothing in this range yet")
        list.translatesAutoresizingMaskIntoConstraints = false
        listDocument.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: listDocument.topAnchor),
            list.leadingAnchor.constraint(equalTo: listDocument.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: listDocument.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: listDocument.bottomAnchor),
        ])
    }

    @objc private func rangeChanged(_ sender: PanelSegments) {
        let index = sender.selectedSegment
        guard index >= 0, index < StatsRange.allCases.count else { return }
        store.setRange(StatsRange.allCases[index]) { [weak self] snapshot in self?.apply(snapshot) }
    }

    @objc private func agentChanged(_ sender: PanelSegments) {
        pick(sender.selectedSegment > 0 ? Agent.allCases[sender.selectedSegment - 1] : nil)
    }
    private func pick(_ agent: Agent?) {
        store.setShown(agent) { [weak self] snapshot in self?.apply(snapshot) }
    }

    @objc private func listChanged(_ sender: PanelSegments) {
        applyList()
    }
}
