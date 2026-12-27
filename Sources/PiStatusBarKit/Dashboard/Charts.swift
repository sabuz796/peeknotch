import Cocoa

// Tokens per day, or per hour of today, as columns, oldest on the left, each split between the agents.
final class ColumnChartView: NSView, NSViewToolTipOwner {
    // shortcut: a long "All" range shows only its last 60 days, so columns stay
    // readable; bucket into weeks if people want the full history in the chart.
    static let maxDays = 60
    let days: [DayUsage]
    private let showsBoth: Bool
    private let unit: String

    init(days: [DayUsage], showsBoth: Bool = false, unit: String = "day") {
        self.showsBoth = showsBoth
        self.unit = unit
        self.days = Array(days.suffix(ColumnChartView.maxDays))
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Tokens per " + unit)
        setAccessibilityValue(summary)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 64) }

    private var summary: String {
        guard let peak = days.max(by: { $0.tokens < $1.tokens }), peak.tokens > 0 else { return "No usage yet" }
        let active = days.filter { $0.tokens > 0 }.count
        return "\(active) active \(unit)s, peak \(Format.tokens(peak.tokens)) at \(Format.shortDay(peak.day))"
    }

    private var gap: CGFloat { days.count > 31 ? 2 : 3 }
    private var columnWidth: CGFloat { (bounds.width - gap * CGFloat(days.count - 1)) / CGFloat(max(1, days.count)) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        removeAllToolTips()
        guard columnWidth > 0 else { return }
        for i in days.indices {
            addToolTip(NSRect(x: CGFloat(i) * (columnWidth + gap), y: 0, width: columnWidth + gap, height: bounds.height),
                       owner: self, userData: nil)
        }
    }
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        let day = days[min(max(0, Int(point.x / (columnWidth + gap))), days.count - 1)]
        return Format.shortDay(day.day) + "\n"
            + (showsBoth ? Format.split(day.claude, of: day.tokens, Format.tokens) : Format.tokens(day.tokens) + " tokens")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !days.isEmpty else { return }
        let width = columnWidth
        let peak = max(1, days.map(\.tokens).max() ?? 0)
        for (index, day) in days.enumerated() {
            let x = CGFloat(index) * (width + gap)
            if day.tokens <= 0 {
                // A 1 point tick: an empty day reads as empty, not as a missing column.
                Palette.emptyTick.setFill()
                NSRect(x: x, y: 0, width: width, height: 1).fill()
                continue
            }
            let height = max(2, CGFloat(day.tokens) / CGFloat(peak) * bounds.height)
            for (agent, part) in zip(Agent.allCases, Format.parts(of: height, claude: Double(day.claude),
                                                                  total: Double(day.tokens), gap: 1)) where part.width > 0 {
                Palette.fill(agent).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: part.x, width: width, height: part.width),
                             xRadius: min(2, width / 2, part.width / 2), yRadius: min(2, width / 2, part.width / 2)).fill()
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
