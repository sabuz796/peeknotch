import Cocoa

// A Thinking Orb: a small ball of dots whose motion says what a session is
// doing. OrbCore moves the dots; this puts them on screen in the label colour.
final class OrbView: AnimatedView {
    private(set) var state: OrbState
    private var engine: OrbEngine
    private var time = 0.0 // ms on the clock every orb of this state shares

    init(state: OrbState) {
        self.state = state
        engine = Self.engine(state)
        super.init(frame: NSRect(x: 0, y: 0, width: BotShape.canvas, height: BotShape.canvas))
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    private static func engine(_ state: OrbState) -> OrbEngine {
        OrbEngine(OrbConfig(look: Look(state, .default), size: BotShape.canvas, density: 1, dotSize: 1, tilt: 20, direction: nil))
    }

    func show(_ newState: OrbState) {
        guard newState != state else { return }
        state = newState
        engine = Self.engine(newState)
        time = 0
        needsDisplay = true
    }

    // The red ! or green tick on the top-right corner.
    var badge: BotBadge? {
        didSet { if badge != oldValue, let layer { BadgeLayer.apply(badge, to: layer) } }
    }

    // With Reduce Motion the orb holds its first frame, as the original does.
    override func step(at now: Double) {
        let next = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : tick(state.rawValue, now * 1000, 1)
        guard next != time else { return }
        time = next
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(NSColor.labelColor.cgColor)
        engine.draw(time) { x, y, r, a in
            guard a > 0.005 else { return }
            let r = max(0.45, r) // smaller dots blur into a grey haze
            context.setAlpha(min(1, a))
            // The engine counts y down from the top, this view up from the bottom.
            context.fillEllipse(in: CGRect(x: x - r, y: bounds.height - y - r, width: 2 * r, height: 2 * r))
        }
    }
}
