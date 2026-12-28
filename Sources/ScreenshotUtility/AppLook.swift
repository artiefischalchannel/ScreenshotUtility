import AppKit

extension NSColor {
    /// The app's one colour: the gallery outline, the capture picker, the progress readout and the
    /// pulse on the menu bar icon. Fixed, rather than the Mac's accent colour, so the app looks the
    /// same on every Mac.
    static var appGreen: NSColor { NSColor(srgbRed: 47 / 255, green: 180 / 255, blue: 87 / 255, alpha: 1) }
}

/// A green ring that spreads out from the menu bar icon and fades when the icon is clicked.
@MainActor
final class IconPulse {
    static let duration: TimeInterval = 0.5
    private let size: CGFloat = 76
    private let ring = CAShapeLayer()
    private var hide: Timer?
    private(set) lazy var panel: NSPanel = {
        let frame = NSRect(x: 0, y: 0, width: size, height: size)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = NSView(frame: frame)
        view.wantsLayer = true
        ring.frame = frame
        ring.path = CGPath(ellipseIn: frame.insetBy(dx: 3, dy: 3), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = NSColor.appGreen.cgColor
        ring.lineWidth = 3.5
        ring.opacity = 0
        view.layer?.addSublayer(ring)
        panel.contentView = view
        return panel
    }()

    func dismiss() {
        hide?.invalidate()
        hide = nil
        ring.removeAllAnimations()
        if panel.isVisible { panel.orderOut(nil) }
    }

    /// Plays once, centred on `button`. Does nothing when the Mac is set to reduce motion.
    func play(around button: NSView) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        // Centred on the icon, so the top of the ring runs off the top of the screen.
        panel.setFrame(NSRect(x: anchor.midX - size / 2, y: anchor.midY - size / 2, width: size, height: size), display: false)
        panel.orderFrontRegardless()
        // The ring grows from just outside the icon to its full size at a constant thickness, and
        // stays solid for the first third before fading.
        let bounds = NSRect(x: 0, y: 0, width: size, height: size)
        let grow = CABasicAnimation(keyPath: "path")
        grow.fromValue = CGPath(ellipseIn: bounds.insetBy(dx: size / 2 - 10, dy: size / 2 - 10), transform: nil)
        grow.toValue = ring.path
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.35, 1]
        let pulse = CAAnimationGroup()
        pulse.animations = [grow, fade]
        pulse.duration = Self.duration
        ring.add(pulse, forKey: "pulse")
        // Start the animation before setting up the picker.
        CATransaction.flush()
        hide?.invalidate()
        let hide = Timer(timeInterval: Self.duration + 0.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel.orderOut(nil) }
        }
        RunLoop.main.add(hide, forMode: .common)
        self.hide = hide
    }
}
