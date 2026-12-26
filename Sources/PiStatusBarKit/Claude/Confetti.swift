import Cocoa

// Confetti from the top centre of the screen, for a Claude limit that started
// over. A window of its own that lets every click through and goes by itself.
// With the bot in the menu bar there is no notch bar to say why, so it does.
enum Confetti {
    private(set) static var window: NSWindow?

    static func fall(title: String? = nil, paper: Bool = true) {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        let still = !paper || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if still && title == nil { return }
        window?.orderOut(nil)
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.backgroundColor = .clear
        w.isOpaque = false
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1) // behind the notch bar
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        w.contentView = view
        if !still { view.layer?.addSublayer(emitter(in: view.bounds)) }
        if let title { view.addSubview(sign(title, in: view.bounds, below: screen.frame.maxY - screen.visibleFrame.maxY)) }
        w.orderFrontRegardless()
        window = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (title == nil ? 5 : 7)) {
            w.orderOut(nil)
            if window === w { window = nil }
        }
    }

    private static func emitter(in bounds: NSRect) -> CAEmitterLayer {
        let e = CAEmitterLayer()
        e.frame = bounds
        e.emitterPosition = CGPoint(x: bounds.midX, y: bounds.maxY - 60)
        e.emitterSize = CGSize(width: 340, height: 1)
        e.emitterShape = .line
        e.beginTime = CACurrentMediaTime() // else it starts as if it had always run
        e.emitterCells = [NSColor.claude, .systemBlue, .systemGreen, .systemYellow, .systemPink, .white].map { color in
            let c = CAEmitterCell()
            c.contents = paper
            c.color = color.cgColor
            c.birthRate = 60
            c.lifetime = 4
            c.velocity = 260
            c.velocityRange = 200
            c.emissionLongitude = -.pi / 2
            c.emissionRange = .pi * 0.9
            c.yAcceleration = -320
            c.spin = 4
            c.spinRange = 8
            c.scaleRange = 0.4
            c.alphaSpeed = -0.25
            return c
        }
        // One burst: stop making paper, and let what is in the air fall.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { e.birthRate = 0 }
        return e
    }

    private static let paper: CGImage? = {
        let image = NSImage(size: NSSize(width: 9, height: 5), flipped: false) { NSColor.white.setFill(); $0.fill(); return true }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }()

    private static func sign(_ title: String, in bounds: NSRect, below bar: CGFloat) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .white
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 36, height: 38)
        let sign = NSView(frame: NSRect(x: (bounds.midX - size.width / 2).rounded(), y: bounds.maxY - bar - 8 - size.height,
                                        width: size.width, height: size.height))
        sign.wantsLayer = true
        sign.layer?.backgroundColor = .black
        sign.layer?.cornerRadius = 19
        label.setFrameOrigin(NSPoint(x: 18, y: ((size.height - label.frame.height) / 2).rounded()))
        sign.addSubview(label)
        return sign
    }
}
