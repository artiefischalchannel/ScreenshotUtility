import AppKit

/// Selection and scrolling capture share the panels. Only scrolling capture looks up windows.
@MainActor
protocol PickerInput: AnyObject {
    func hover(at point: CGPoint)
    func mouseDown(at point: CGPoint)
    func rightMouseDown(at point: CGPoint)
    func mouseDragged(to point: CGPoint)
    func mouseUp(at point: CGPoint)
    func cancel()
}

@MainActor
final class CaptureOverlay {
    private var panels: [NSPanel] = []
    private var firstPress: PickerFirstPress?

    func show(for picker: any PickerInput, allowScrollBeforeClick: Bool = false) {
        if allowScrollBeforeClick {
            let press = PickerFirstPress(picker: picker) { [weak self] in
                self?.panels.forEach { $0.ignoresMouseEvents = false }
            }
            if press.start() { firstPress = press }
        }
        for screen in NSScreen.screens {
            let panel = PickerPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.animationBehavior = .none
            panel.acceptsMouseMovedEvents = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            // Let macOS deliver trackpad gestures directly to the view under the pointer
            // only while the tap below owns the first click.
            panel.ignoresMouseEvents = firstPress != nil
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = PickerView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.picker = picker
            view.screenOrigin = Self.global(screen.frame).origin
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        panels.first { $0.frame.contains(NSEvent.mouseLocation) }?.makeKey()
        if firstPress != nil { NSCursor.crosshair.set() }
    }

    func hide() {
        firstPress?.stop()
        firstPress = nil
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    func draw(highlight: CGRect?, selecting: Bool, anchor: CGPoint? = nil, caption: String? = nil, hint: String) {
        for panel in panels {
            guard let view = panel.contentView as? PickerView else { continue }
            view.highlight = highlight
            view.isSelecting = selecting
            view.anchor = anchor
            view.caption = caption
            view.hint = hint
            view.needsDisplay = true
        }
    }

    /// AppKit screen coordinates (origin bottom-left) to global display coordinates (origin top-left).
    static func global(_ rect: NSRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func pointer() -> CGPoint {
        global(NSRect(origin: NSEvent.mouseLocation, size: .zero)).origin
    }

    static func fullScreen(at point: CGPoint = pointer()) -> CGRect? {
        fullScreen(at: point, frames: NSScreen.screens.map { global($0.frame) })
    }

    nonisolated static func fullScreen(at point: CGPoint, frames: [CGRect]) -> CGRect? {
        frames.first { $0.contains(point) } ?? frames.first
    }
}

/// While the panels let the page receive native wheel and trackpad events, intercept
/// the first click so it cannot also click a button or follow a link underneath.
/// Changing panel hit testing in response to a click is too late for that same click.
@MainActor
final class PickerFirstPress {
    private weak var picker: (any PickerInput)?
    private let lockPanels: () -> Void
    private var tracking = false
    private var tap: Tap?

    // The tap's callback borrows this object. Invalidate the port on every exit,
    // including destruction of a picker that was still on screen.
    private final class Tap {
        let port: CFMachPort
        init(_ port: CFMachPort) { self.port = port }
        deinit { CFMachPortInvalidate(port) }
    }

    init(picker: any PickerInput, lockPanels: @escaping () -> Void) {
        self.picker = picker
        self.lockPanels = lockPanels
    }

    func start() -> Bool {
        // Never prompt for Accessibility just to take a screenshot. Fall back to
        // the normal interactive panels unless we can safely intercept clicks.
        guard AXIsProcessTrusted() else { return false }
        let events: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown,
                                     .otherMouseDown, .otherMouseUp, .mouseMoved, .scrollWheel]
        let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                         eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            let handled = MainActor.assumeIsolated {
                let press = Unmanaged<PickerFirstPress>.fromOpaque(context).takeUnretainedValue()
                return press.handle(type, at: event.location)
            }
            return handled ? nil : .passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0), CGEvent.tapIsEnabled(tap: tap) else { return false }
        self.tap = Tap(tap)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    func stop() {
        picker = nil
        tap = nil
    }

    /// Return true to consume the event. Once pressed, keep the drag and release
    /// together even if the panel starts receiving events mid-gesture.
    func handle(_ type: CGEventType, at point: CGPoint) -> Bool {
        guard let picker else { return false }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            lockPanels()
            stop()
            return false
        case .mouseMoved:
            NSCursor.crosshair.set()
            return false
        case .scrollWheel:
            return tracking
        case .otherMouseDown, .otherMouseUp:
            return true
        case .rightMouseDown:
            picker.rightMouseDown(at: point)
        case .leftMouseDown:
            tracking = true
            lockPanels()
            picker.mouseDown(at: point)
        case .leftMouseDragged where tracking:
            picker.mouseDragged(to: point)
        case .leftMouseUp where tracking:
            stop()
            picker.mouseUp(at: point)
        default:
            return false
        }
        return true
    }
}

private final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) {
        (contentView as? PickerView)?.picker?.cancel()
    }
}

private final class PickerView: NSView {
    weak var picker: (any PickerInput)?
    var screenOrigin = CGPoint.zero
    var highlight: CGRect?
    var anchor: CGPoint?
    var isSelecting = false
    var caption: String?
    var hint = ""

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    // Use the event's position, even if the pointer has already moved since a trackpad tap.
    private func point(for event: NSEvent) -> CGPoint {
        guard let window else { return CaptureOverlay.pointer() }
        let position = window.convertPoint(toScreen: event.locationInWindow)
        return CaptureOverlay.global(NSRect(origin: position, size: .zero)).origin
    }

    override func rightMouseDown(with event: NSEvent) { picker?.rightMouseDown(at: point(for: event)) }
    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        picker?.hover(at: point(for: event))
    }
    override func mouseEntered(with event: NSEvent) { picker?.hover(at: point(for: event)) }
    override func mouseDown(with event: NSEvent) { picker?.mouseDown(at: point(for: event)) }
    override func mouseDragged(with event: NSEvent) { picker?.mouseDragged(to: point(for: event)) }
    override func mouseUp(with event: NSEvent) { picker?.mouseUp(at: point(for: event)) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { picker?.cancel() } else { super.keyDown(with: event) }
    }

    private func local(_ rect: CGRect) -> NSRect {
        rect.offsetBy(dx: -screenOrigin.x, dy: -screenOrigin.y)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(isSelecting ? 0.32 : 0.16).setFill()
        bounds.fill()
        if let highlight {
            let rect = local(highlight)
            // Show the chosen area almost at full brightness. It must not be completely see-through:
            // clicks on fully transparent pixels would go to the window underneath instead of here.
            NSColor.black.withAlphaComponent(isSelecting ? 0.06 : 0.10).setFill()
            rect.fill(using: .copy)
            // Hover is only a candidate, not a selected capture. Keep it neutral and quiet;
            // reserve the app's green and heavier border for an explicitly dragged selection.
            (isSelecting ? NSColor.appGreen : NSColor.white.withAlphaComponent(0.38)).setStroke()
            let lineWidth: CGFloat = isSelecting ? (anchor == nil ? 3 : 1.5) : 1
            let border = NSBezierPath(rect: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
            border.lineWidth = lineWidth
            border.stroke()
            if let caption {
                drawPill(caption, centeredAt: NSPoint(x: rect.midX, y: max(rect.minY + 26, 30)), emphasized: isSelecting)
            }
        }
        var hintY = bounds.maxY - 64
        if let anchor {
            let point = NSPoint(x: anchor.x - screenOrigin.x, y: anchor.y - screenOrigin.y)
            let dot = NSBezierPath(ovalIn: NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
            NSColor.appGreen.setFill()
            dot.fill()
            NSColor.white.setStroke()
            dot.stroke()
            // Keep the hint out of a regular selection, especially near the bottom of the screen.
            if let highlight, local(highlight).maxY >= hintY - 24 {
                hintY = 64
                if local(highlight).minY < hintY + 24 { return }
            }
        }
        drawPill(hint, centeredAt: NSPoint(x: bounds.midX, y: hintY), emphasized: false)
    }

    private func drawPill(_ text: String, centeredAt center: NSPoint, emphasized: Bool) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: emphasized ? 13 : 14, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        var rect = NSRect(x: center.x - size.width / 2 - 14, y: center.y - size.height / 2 - 7, width: size.width + 28, height: size.height + 14)
        rect.origin.x = min(max(rect.minX, 8), max(8, bounds.maxX - rect.width - 8))
        (emphasized ? NSColor.appGreen : NSColor.black.withAlphaComponent(0.78)).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: rect.minX + 14, y: rect.minY + 7), withAttributes: attributes)
    }
}
