import AppKit

/// The workspace stays behind the floating palette and never enters a copy.
final class MarkupBackdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        NSColor.labelColor.withAlphaComponent(0.105).setFill()
        let dots = NSBezierPath()
        for x in stride(from: floor(dirtyRect.minX / 17) * 17, through: dirtyRect.maxX, by: 17) {
            for y in stride(from: floor(dirtyRect.minY / 17) * 17, through: dirtyRect.maxY, by: 17) {
                dots.appendOval(in: NSRect(x: x, y: y, width: 1.4, height: 1.4))
            }
        }
        dots.fill()
    }
}

final class PaletteButton: NSButton {
    private let glyph: String?
    private let prominent: Bool
    var chosen = false {
        didSet {
            needsDisplay = true
            setAccessibilityValue(chosen)
        }
    }
    var iconOnly = false {
        didSet {
            guard iconOnly != oldValue else { return }
            toolTip = iconOnly ? title : nil
            needsDisplay = true
        }
    }
    var onHover: ((Bool) -> Void)?
    private var hovering = false

    init(_ name: String, symbol: String? = nil, prominent: Bool = false) {
        self.glyph = symbol
        self.prominent = prominent
        super.init(frame: .zero)
        isBordered = false
        title = name
        setAccessibilityLabel(name)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseEntered(with event: NSEvent) {
        NSCursor.arrow.set()
        hovering = true
        needsDisplay = true
        onHover?(true)
    }
    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
        onHover?(false)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 17, yRadius: 17)
        let accent = NSColor(srgbRed: 0.08, green: 0.51, blue: 0.27, alpha: 1)
        if prominent {
            (isHighlighted ? accent : hovering ? .appGreen : NSColor(srgbRed: 0.09, green: 0.56, blue: 0.30, alpha: 1)).setFill()
            shape.fill()
        } else if chosen {
            NSColor.appGreen.withAlphaComponent(dark ? 0.25 : 0.17).setFill()
            shape.fill()
            NSColor.appGreen.withAlphaComponent(0.34).setStroke()
            shape.lineWidth = 0.8
            shape.stroke()
        } else if isEnabled && (hovering || isHighlighted) {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.18 : 0.09).setFill()
            shape.fill()
        }
        let selectedColor = dark ? NSColor(srgbRed: 0.52, green: 0.97, blue: 0.68, alpha: 1) : accent
        let tint = !isEnabled ? NSColor.labelColor.withAlphaComponent(0.34) : prominent ? .white : chosen ? selectedColor : .labelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: tint]
        let text = (iconOnly ? "" : title) as NSString
        let size = text.size(withAttributes: attributes)
        let icon = glyph.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
                .applying(.init(paletteColors: [tint])))
        let spacing: CGFloat = icon == nil || iconOnly ? 0 : 5
        let iconSize = icon?.size ?? .zero
        let disclosureWidth: CGFloat = onHover == nil ? 0 : 14
        var x = (bounds.width - iconSize.width - size.width - spacing - disclosureWidth) / 2
        if let icon {
            icon.draw(in: NSRect(x: x, y: (bounds.height - iconSize.height) / 2,
                                 width: iconSize.width, height: iconSize.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += iconSize.width + spacing
        }
        text.draw(at: NSPoint(x: x, y: (bounds.height - size.height) / 2), withAttributes: attributes)
        if disclosureWidth > 0 {
            let chevron = NSBezierPath()
            let y = bounds.midY, dy: CGFloat = isFlipped ? 1.5 : -1.5
            x += size.width + 6
            chevron.move(to: CGPoint(x: x, y: y - dy))
            chevron.line(to: CGPoint(x: x + 3, y: y + dy))
            chevron.line(to: CGPoint(x: x + 6, y: y - dy))
            chevron.lineWidth = 1.5
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            tint.setStroke()
            chevron.stroke()
        }
    }
}

/// Horizontal counterpart of the six-position visibility control in Workspace CAD.
final class CorrectionSlider: NSSlider {
    private let inset: CGFloat = 13
    private(set) var isSliding = false
    var level: ShapeCorrection {
        get { ShapeCorrection(rawValue: Int(doubleValue.rounded())) ?? .strong }
        set {
            doubleValue = Double(newValue.rawValue)
            toolTip = newValue.label
            setAccessibilityValueDescription(newValue.label)
            needsDisplay = true
        }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 128, height: 28))
        minValue = 0
        maxValue = Double(ShapeCorrection.allCases.count - 1)
        numberOfTickMarks = ShapeCorrection.allCases.count
        allowsTickMarkValuesOnly = true
        isContinuous = true
        setAccessibilityLabel("Shape correction")
        level = .strong
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func detent(at x: CGFloat) -> ShapeCorrection {
        let fraction = min(1, max(0, (x - inset) / (bounds.width - inset * 2)))
        return ShapeCorrection(rawValue: Int((fraction * maxValue).rounded())) ?? .strong
    }
    private func slide(_ event: NSEvent) {
        let next = detent(at: convert(event.locationInWindow, from: nil).x)
        let finished = event.type == .leftMouseUp
        guard next != level || (finished && isSliding) else { return }
        isSliding = !finished
        level = next
        sendAction(action, to: target)
    }
    override func mouseDown(with event: NSEvent) { slide(event) }
    override func mouseDragged(with event: NSEvent) { slide(event) }
    override func mouseUp(with event: NSEvent) { slide(event) }

    override func draw(_ dirtyRect: NSRect) {
        let track = bounds.insetBy(dx: 5, dy: (bounds.height - 13) / 2)
        let rail = NSBezierPath(roundedRect: track, xRadius: 6.5, yRadius: 6.5)
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        rail.fill()
        let step = (bounds.width - inset * 2) / maxValue
        let x = inset + CGFloat(level.rawValue) * step
        NSGraphicsContext.saveGraphicsState()
        rail.addClip()
        NSColor.secondaryLabelColor.withAlphaComponent(0.66).setFill()
        NSRect(x: 0, y: 0, width: x, height: bounds.height).fill()
        for i in 0..<numberOfTickMarks {
            (i < level.rawValue ? NSColor.windowBackgroundColor : .secondaryLabelColor).setFill()
            let dot = NSRect(x: inset + CGFloat(i) * step - 1.5, y: bounds.midY - 1.5, width: 3, height: 3)
            NSBezierPath(ovalIn: dot).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let knob = NSBezierPath(ovalIn: NSRect(x: x - 9.5, y: bounds.midY - 9.5, width: 19, height: 19))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1.5)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.23)
        shadow.shadowBlurRadius = 3
        shadow.set()
        NSColor(white: 0.98, alpha: 1).setFill()
        knob.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.27).setStroke()
        knob.lineWidth = 0.75
        knob.stroke()
    }
}

@MainActor
final class MarkupToolbar: NSView {
    static let barHeight: CGFloat = 66
    static let height: CGFloat = barHeight + 46
    let pin = PaletteButton("Pin", symbol: "mappin.and.ellipse")
    let freehand = PaletteButton("Freehand", symbol: "scribble")
    let connectDots = PaletteButton("Dots", symbol: "point.3.filled.connected.trianglepath.dotted")
    let addComment = PaletteButton("Add Comment", symbol: "text.bubble")
    let stepBack = PaletteButton("Undo", symbol: "arrow.uturn.backward")
    let stepForward = PaletteButton("Redo", symbol: "arrow.uturn.forward")
    let remove = PaletteButton("Remove annotation", symbol: "trash")
    let clear = PaletteButton("Clear")
    let original = PaletteButton("Copy Original")
    let copy = PaletteButton("Copy", symbol: "doc.on.doc", prominent: true)
    let slider = CorrectionSlider()
    let join = NSButton(checkboxWithTitle: "Join", target: nil, action: nil)
    private let low = NSTextField(labelWithString: "Off")
    private let high = NSTextField(labelWithString: "Max")
    private let dividers = [NSBox(), NSBox()]
    private let options = NSView()
    private let separator = NSBox()
    private let surface: NSView
    private let row = NSView()
    private var hoverChange: DispatchWorkItem?
    var canShowOptions = false {
        didSet { if !canShowOptions && oldValue { hideOptions() } }
    }

    init() {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 24
            glass.style = .regular
            glass.contentView = row
            surface = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.blendingMode = .withinWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 24
            blur.layer?.masksToBounds = true
            blur.addSubview(row)
            surface = blur
        }
        super.init(frame: .zero)
        addSubview(surface)
        row.wantsLayer = true
        row.layer?.cornerRadius = 24
        row.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        row.layer?.borderWidth = 0.8
        for button in [addComment, stepBack, stepForward, remove] { button.iconOnly = true }
        for button in [pin, freehand, connectDots, addComment, stepBack, stepForward, remove, clear, original, copy] {
            row.addSubview(button)
        }
        for bar in dividers { bar.boxType = .separator; row.addSubview(bar) }

        addSubview(options)
        options.isHidden = true
        options.appearance = NSAppearance(named: .darkAqua)
        options.wantsLayer = true
        options.layer?.backgroundColor = NSColor(white: 0.15, alpha: 0.98).cgColor
        options.layer?.cornerRadius = 21
        options.layer?.borderWidth = 0.8
        options.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        for label in [low, high] {
            label.font = .systemFont(ofSize: 11, weight: .medium)
            label.textColor = NSColor(white: 0.9, alpha: 1)
            label.alignment = .center
            options.addSubview(label)
        }
        separator.boxType = .separator
        options.addSubview(separator)
        options.addSubview(slider)
        join.controlSize = .small
        join.attributedTitle = NSAttributedString(string: "Join", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white
        ])
        join.contentTintColor = .appGreen
        join.setAccessibilityLabel("Join nearby freehand strokes")
        options.addSubview(join)
        freehand.onHover = { [weak self] inside in self?.hoverOptions(inside) }
        options.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
            .mouseEnteredAndExited, .enabledDuringMouseDrag], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func showOptions() {
        hoverChange?.cancel()
        guard canShowOptions, options.isHidden else { return }
        options.isHidden = false
        window?.invalidateCursorRects(for: self)
    }

    func hideOptions() {
        hoverChange?.cancel()
        guard !options.isHidden else { return }
        options.isHidden = true
        window?.invalidateCursorRects(for: self)
    }

    // Ignore brief passes across the tool. Allow time to move from the button
    // to the slider, including a drag that ends outside the panel.
    private func hoverOptions(_ inside: Bool) {
        hoverChange?.cancel()
        guard canShowOptions, inside == options.isHidden else { return }
        let change = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if inside { self.showOptions() }
            else if self.slider.isSliding { self.hoverOptions(false) }
            else { self.hideOptions() }
        }
        hoverChange = change
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.15 : 0.22), execute: change)
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.arrow.set()
        hoverOptions(true)
    }

    override func mouseExited(with event: NSEvent) { hoverOptions(false) }

    override func resetCursorRects() {
        addCursorRect(surface.frame, cursor: .arrow)
        if !options.isHidden { addCursorRect(options.frame, cursor: .arrow) }
    }

    // The panel floats over the top of the screenshot. All uncovered canvas
    // pixels must remain drawable, even while the panel is open.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if local.y < bounds.maxY - Self.barHeight && (options.isHidden || !options.frame.contains(local)) {
            return nil
        }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        let compact = bounds.width < 750
        copy.iconOnly = compact
        var x: CGFloat = 7
        func place(_ view: NSView, _ width: CGFloat, height: CGFloat = 36) {
            view.frame = NSRect(x: x, y: (48 - height) / 2, width: width, height: height)
            x += width + 2
        }
        func divider(_ index: Int) {
            x += 5
            place(dividers[index], 1, height: 20)
            x += 5
        }
        place(pin, compact ? 60 : 72)
        place(freehand, compact ? 112 : 126)
        place(connectDots, compact ? 70 : 82)
        divider(0)
        for button in [addComment, stepBack, stepForward, remove] { place(button, compact ? 32 : 36) }
        place(clear, compact ? 46 : 52)
        divider(1)
        place(original, compact ? 98 : 104)
        place(copy, compact ? 38 : 86)
        let width = x + 5
        surface.frame = NSRect(x: floor((bounds.width - width) / 2), y: bounds.maxY - 57, width: width, height: 48)
        row.frame = surface.bounds

        let center = surface.frame.minX + freehand.frame.midX
        options.frame = NSRect(x: max(8, center - 137), y: surface.frame.minY - 46, width: 274, height: 42)
        low.frame = NSRect(x: 10, y: 13, width: 26, height: 16)
        slider.frame = NSRect(x: 36, y: 7, width: 128, height: 28)
        high.frame = NSRect(x: 164, y: 13, width: 30, height: 16)
        separator.frame = NSRect(x: 201, y: 11, width: 1, height: 20)
        join.frame = NSRect(x: 214, y: 10, width: 54, height: 22)
    }
}
