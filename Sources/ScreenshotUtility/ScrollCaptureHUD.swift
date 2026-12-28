import AppKit

/// The capture filter reads just the target window. These two nonactivating panels
/// stay above it, without intercepting the wheel or changing the captured image.
@MainActor
final class ScrollCaptureHUD {
    private let outline = makePanel()
    private let status = makePanel()
    private let label = NSTextField(labelWithString: "")
    private let ring = CAShapeLayer()
    private let track = CAShapeLayer()
    private let check = NSImageView()
    private var area = CGRect.zero
    private var visibleFrame = CGRect.zero

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }

    init() {
        let border = NSView()
        border.wantsLayer = true
        border.layer?.borderColor = NSColor.appGreen.cgColor
        border.layer?.borderWidth = 2
        border.layer?.cornerRadius = 3
        outline.contentView = border

        let material = NSVisualEffectView()
        material.material = .hudWindow
        material.appearance = NSAppearance(named: .darkAqua)
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 18
        material.layer?.masksToBounds = true
        status.contentView = material
        status.hasShadow = true

        // Keep the white type legible even over a bright document.
        let background = NSView(frame: material.bounds)
        background.autoresizingMask = [.width, .height]
        background.wantsLayer = true
        background.layer?.cornerRadius = 18
        background.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.76).cgColor
        background.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        background.layer?.borderWidth = 0.5
        material.addSubview(background)

        for layer in [track, ring] {
            layer.frame = CGRect(x: 13, y: 10, width: 16, height: 16)
            let path = CGMutablePath()
            path.addArc(center: CGPoint(x: 8, y: 8), radius: 6.5, startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
            layer.path = path
            layer.fillColor = nil
            layer.lineWidth = 2.25
            layer.lineCap = .round
            background.layer?.addSublayer(layer)
        }
        track.strokeColor = NSColor.white.withAlphaComponent(0.2).cgColor
        ring.strokeColor = NSColor.appGreen.cgColor
        check.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        check.contentTintColor = .appGreen
        check.imageScaling = .scaleProportionallyUpOrDown
        check.frame = NSRect(x: 11, y: 8, width: 20, height: 20)
        check.isHidden = true
        background.addSubview(check)
        background.addSubview(label)
    }

    func show(around region: CGRect) {
        align(to: region)
        outline.orderFrontRegardless()
        display("Preparing…")
        status.orderFrontRegardless()
    }

    func align(to region: CGRect) {
        // Reflect the global top-left coordinates into AppKit's bottom-left space.
        let rect = CaptureOverlay.global(region)
        guard rect != area else { return }
        area = rect
        outline.setFrame(rect, display: true)
        let screen = NSScreen.screens.max { $0.frame.intersection(rect).area < $1.frame.intersection(rect).area }
        visibleFrame = screen?.visibleFrame ?? rect
        if status.isVisible { position(status.frame.size) }
    }

    /// Prefer the space above or below the selection. A tall, narrow selection
    /// can use the margin to either side. Only overlap the page as a last resort.
    nonisolated static func statusFrame(size: CGSize, area: CGRect, visibleFrame: CGRect) -> CGRect {
        let gap: CGFloat = 10
        let safe = visibleFrame.insetBy(dx: gap, dy: gap)
        let x = max(safe.minX, min((area.midX - size.width / 2).rounded(), safe.maxX - size.width))
        let y = max(safe.minY, min(area.maxY - gap - size.height, safe.maxY - size.height))
        let candidates = [
            CGPoint(x: x, y: area.maxY + gap),
            CGPoint(x: x, y: area.minY - gap - size.height),
            CGPoint(x: area.maxX + gap, y: y),
            CGPoint(x: area.minX - gap - size.width, y: y)
        ]
        for origin in candidates {
            let frame = CGRect(origin: origin, size: size)
            if safe.contains(frame) { return frame }
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    private func position(_ size: CGSize) {
        let frame = Self.statusFrame(size: size, area: area, visibleFrame: visibleFrame)
        if status.frame != frame { status.setFrame(frame, display: true) }
    }

    func update(_ progress: ScrollCaptureProgress) {
        // A final progress callback may arrive after the save or a cancellation.
        guard outline.isVisible else { return }
        switch progress.phase {
        case .preparing: display("Capturing…")
        case .capturing: display("Capturing", pixels: progress.pixelHeight, fraction: progress.fraction)
        case .restoring: display("Restoring position…")
        }
    }

    func saving() {
        outline.orderOut(nil)
        display("Saving…", cancellable: false)
    }

    private func display(_ title: String, pixels: Int? = nil, fraction: Double? = nil, cancellable: Bool = true) {
        let text = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
        ])
        if let pixels {
            text.append(NSAttributedString(string: "  \(pixels.formatted()) px", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.82)
            ]))
        }
        if cancellable {
            text.append(NSAttributedString(string: "  ·  Esc to cancel", attributes: [
                .font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.white.withAlphaComponent(0.70)
            ]))
        }
        label.attributedStringValue = text
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: 36, y: ceil((36 - label.frame.height) / 2)))
        position(CGSize(width: ceil(label.frame.maxX) + 14, height: 36))
        guard check.isHidden else { return }
        if let fraction {
            ring.removeAnimation(forKey: "spin")
            ring.strokeEnd = min(1, max(0, fraction))
        } else if ring.animation(forKey: "spin") == nil {
            ring.strokeEnd = 0.3
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.byValue = -2 * Double.pi
            spin.duration = 1
            spin.repeatCount = .infinity
            ring.add(spin, forKey: "spin")
        }
    }

    func finish(text: String, after delay: TimeInterval = 1.6) {
        outline.orderOut(nil)
        ring.removeAllAnimations()
        ring.isHidden = true
        track.isHidden = true
        check.isHidden = false
        display(text, cancellable: false)
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.close() }
    }

    func close() {
        ring.removeAllAnimations()
        outline.orderOut(nil)
        status.orderOut(nil)
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
