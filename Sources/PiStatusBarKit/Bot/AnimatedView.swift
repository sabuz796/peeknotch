import Cocoa

// A mark that moves. Its timer runs only while someone can see it.
class AnimatedView: NSView {
    private var timer: Timer?
    private var asleep = false // display asleep, or the user switched away or locked the screen
    private var observers: [NSObjectProtocol] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
        // Nobody can see the mark while the display sleeps or the session is
        // switched away or locked: stop the timer, not just the drawing.
        let center = NSWorkspace.shared.notificationCenter
        for (name, value) in [(NSWorkspace.screensDidSleepNotification, true),
                              (NSWorkspace.sessionDidResignActiveNotification, true),
                              (NSWorkspace.screensDidWakeNotification, false),
                              (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.asleep = value
                self?.refresh()
            })
        }
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    // One frame at a time in seconds, on the CACurrentMediaTime clock.
    func step(at now: Double) {}

    // On screen: not in a covered window, and not in a closed part of an open one.
    var isSeen: Bool { window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor }

    var isRunning: Bool { timer != nil }

    // Transparent to clicks: the status button or the row underneath gets them.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refresh() {
        let run = window != nil && !asleep && isSeen
        if run, timer == nil {
            // 30 fps: at 22 pt, 60 fps looked no smoother and cost twice the CPU.
            let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.step(at: CACurrentMediaTime()) }
            t.tolerance = 0.01 // lets macOS line our wake-ups up with others
            RunLoop.main.add(t, forMode: .common)
            timer = t
            step(at: CACurrentMediaTime())
        } else if !run {
            timer?.invalidate()
            timer = nil
        }
    }

    @objc private func occlusionChanged(_ note: Notification) { refresh() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged(_:)),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        refresh()
    }

    override func viewDidHide() { super.viewDidHide(); refresh() }
    override func viewDidUnhide() { super.viewDidUnhide(); refresh() }

    deinit {
        timer?.invalidate()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }
}
