import Cocoa

// The bot on screen: one shape layer, redrawn from the engine on a timer. The
// fill is the label colour of wherever the view sits (the menu bar or the
// panel), so it is black on a light bar and white on a dark one, and the eye
// holes show the real background.
final class BotView: AnimatedView {
    private let shape = CAShapeLayer()
    private let engine: BotEngine
    private var lastPose: BotPose?
    private let ink: NSColor

    // Other layers that show the same frame (the Touch Bar). The path is
    // computed once and shared, so a mirror costs no animation work.
    var mirrors: () -> [CAShapeLayer] = { [] }

    init(state: BotState = .idle, seed: UInt64 = 7, ink: NSColor = .labelColor) {
        self.ink = ink
        engine = BotEngine(state: state, seed: seed, at: CACurrentMediaTime())
        super.init(frame: NSRect(x: 0, y: 0, width: BotShape.canvas, height: BotShape.canvas))
        shape.fillRule = .evenOdd
        shape.frame = bounds
        layer?.addSublayer(shape)
        draw(at: CACurrentMediaTime())
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ newState: BotState) {
        if engine.request(newState, at: CACurrentMediaTime()) { refresh() }
    }

    // The red ! or green tick on the top-right corner, here and on every mirror.
    var badge: BotBadge? {
        didSet { if badge != oldValue { applyBadge() } }
    }

    private func applyBadge() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for host in [shape] + mirrors() { BadgeLayer.apply(badge, to: host) }
        }
    }

    // MARK: drawing

    private func draw(at now: Double) {
        let pose = engine.frame(at: now, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        // Holds in a clip, and Reduce Motion between blinks, repeat the last
        // frame: skip building and sending a path nobody would see change.
        guard pose != lastPose else { return }
        lastPose = pose
        let path = BotShape.path(pose)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path
        for mirror in mirrors() { mirror.path = path }
        CATransaction.commit()
    }

    // The Touch Bar shows the bot even when the menu bar is hidden.
    override var isSeen: Bool { super.isSeen || !mirrors().isEmpty }

    override func step(at now: Double) { draw(at: now) }

    // The Touch Bar was turned on or off: draw the current frame into the
    // new set of layers now, not at the next pose change.
    func mirrorsChanged() {
        lastPose = nil
        refresh()
        draw(at: CACurrentMediaTime())
        applyBadge()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyInk()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        shape.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyInk()
    }

    // A CGColor freezes the appearance it was made in, so the ink is resolved
    // in this view's appearance (the menu bar's, inside the status button).
    private func applyInk() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            shape.fillColor = ink.cgColor
        }
    }
}

// The badge as layers: a coloured disc and a white glyph. It fades in and out;
// the colour and glyph swap without animating.
final class BadgeLayer: CALayer {
    let disc = CAShapeLayer()
    let glyph = CAShapeLayer()

    override init() {
        super.init()
        disc.path = BotShape.badgeDisc()
        glyph.fillColor = nil
        glyph.strokeColor = NSColor.white.cgColor
        glyph.lineWidth = 1.35
        glyph.lineCap = .round
        glyph.lineJoin = .round
        addSublayer(disc)
        addSublayer(glyph)
        opacity = 0
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not supported") }

    static func apply(_ badge: BotBadge?, to host: CALayer) {
        let layer = host.sublayers?.lazy.compactMap { $0 as? BadgeLayer }.first ?? {
            let l = BadgeLayer()
            l.frame = host.bounds
            l.contentsScale = host.contentsScale
            host.addSublayer(l)
            return l
        }()
        if let badge {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.disc.fillColor = (badge == .attention ? NSColor.systemRed : NSColor.systemGreen).cgColor
            layer.glyph.path = BotShape.badgeGlyph(badge)
            CATransaction.commit()
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(badge == nil ? 0.35 : 0.15)
        layer.opacity = badge == nil ? 0 : 1
        CATransaction.commit()
    }
}
