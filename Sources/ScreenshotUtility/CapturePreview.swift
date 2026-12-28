import AppKit
import ImageIO

/// A short-lived, nonactivating shortcut to the exact capture that just finished.
@MainActor
final class CapturePreview {
    private var pending: Task<Void, Never>?
    private var timer: Timer?
    private(set) var panel: NSPanel?
    private let duration: TimeInterval

    init(duration: TimeInterval = 5) { self.duration = duration }

    func show(_ capture: RecentCapture, onOpen: @escaping (RecentCapture) -> Void) {
        dismiss()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        pending = Task { [weak self] in
            let thumb = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(capture.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
                else { return nil }
                return GalleryView.thumbnail(from: source)
            }.value
            guard !Task.isCancelled, let self, let thumb else { return }
            let ratio = CGFloat(thumb.width) / CGFloat(thumb.height)
            let width = min(196, max(100, 136 * ratio))
            let height = min(136, max(68, width / ratio))
            let frame = NSRect(x: area.maxX - width - 20, y: area.minY + 20, width: width, height: height).integral
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.level = .popUpMenu
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
            let button = PreviewButton(image: thumb)
            button.open = { [weak self, weak panel] in
                guard let self, let panel, self.panel === panel else { return }
                self.dismiss()
                onOpen(capture)
            }
            button.dismiss = { [weak self] in self?.dismiss() }
            button.hover = { [weak self] hovering in self?.scheduleDismissal(paused: hovering) }
            panel.contentView = button
            self.panel = panel
            panel.orderFrontRegardless()
            self.scheduleDismissal(paused: false)
        }
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func scheduleDismissal(paused: Bool) {
        timer?.invalidate()
        guard !paused else { return }
        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}

@MainActor
private final class PreviewButton: NSButton {
    var open: (() -> Void)?
    var dismiss: (() -> Void)?
    var hover: ((Bool) -> Void)?
    private let thumbnail: NSImage
    private var hovering = false
    init(image: CGImage) {
        thumbnail = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        super.init(frame: .zero)
        isBordered = false
        title = ""
        toolTip = "Click to mark up. Right-click to dismiss."
        setAccessibilityLabel("Mark up the new screenshot")
        target = self
        action = #selector(openEditor)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func openEditor() { open?() }
    override func rightMouseDown(with event: NSEvent) { dismiss?() }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true; hover?(true) }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true; hover?(false) }

    override func draw(_ dirtyRect: NSRect) {
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 13, yRadius: 13)
        NSColor.windowBackgroundColor.setFill()
        frame.fill()
        (hovering ? NSColor.appGreen : NSColor.white.withAlphaComponent(0.58)).setStroke()
        frame.lineWidth = hovering ? 2 : 1
        frame.stroke()
        let inside = bounds.insetBy(dx: 5, dy: 5)
        let scale = min(inside.width / thumbnail.size.width, inside.height / thumbnail.size.height)
        let size = NSSize(width: thumbnail.size.width * scale, height: thumbnail.size.height * scale)
        NSBezierPath(roundedRect: inside, xRadius: 9, yRadius: 9).addClip()
        thumbnail.draw(in: NSRect(x: inside.midX - size.width / 2, y: inside.midY - size.height / 2,
                                  width: size.width, height: size.height), from: .zero, operation: .sourceOver,
                       fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
        let badge = NSRect(x: bounds.width - 36, y: isFlipped ? bounds.height - 36 : 10, width: 26, height: 26)
        (hovering ? NSColor.appGreen : NSColor.black.withAlphaComponent(0.73)).setFill()
        NSBezierPath(ovalIn: badge).fill()
        GalleryActionButton.editIcon?.draw(in: badge.insetBy(dx: 6, dy: 6), from: .zero, operation: .sourceOver,
                                            fraction: 1, respectFlipped: true, hints: nil)
    }
}
