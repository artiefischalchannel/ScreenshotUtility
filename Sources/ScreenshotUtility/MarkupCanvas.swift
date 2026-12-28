import AppKit

@MainActor
final class MarkupCanvas: NSView, NSTextViewDelegate {
    enum Tool { case pin, freehand, connectDots }
    private enum Drag: Equatable {
        case label, text, point, width, leader, draw, stroke
        case vertex(Int), draftVertex(Int, CGPoint), resume(Int)
        var cursor: NSCursor {
            switch self {
            case .stroke, .draw, .resume: .arrow
            case .label, .point, .leader, .vertex, .draftVertex: .openHand
            case .text: .iBeam
            case .width: .resizeLeftRight
            }
        }
    }

    private struct Target {
        let item: Markup.Selection
        let part: Drag
        let path: CGPath
        let bounds: CGRect

        init(_ item: Markup.Selection, _ part: Drag, _ path: CGPath) {
            self.item = item
            self.part = part
            self.path = path
            bounds = path.boundingBox
        }
    }
    private var targets: [Target]?
    private var targetScale: CGFloat = 0
    private(set) var hovered: Markup.Selection? {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }
    private let preview: NSImage
    var imageRect: CGRect { CGRect(origin: .zero, size: preview.size) }
    private(set) var correction: ShapeCorrection = .strong
    var joinFreehand = false
    // Measure the gap on the screen, independent of the screenshot's zoom.
    private var joinGap: CGFloat { 18 / (enclosingScrollView?.magnification ?? 1) }
    private var lastDrawn: Int?
    private var strokeHit: CGPoint?
    private(set) var dots: [CGPoint] = []
    private var dotHistory: [[CGPoint]] = []
    private var undoneDots: [[CGPoint]] = []
    var selectedShape: Int? {
        if case .stroke(let i) = selection, artwork.isConnectedStroke(i) { return i }
        return nil
    }
    private var adjustedStroke: Int? {
        if case .stroke(let i) = selection { return artwork.isConnectedStroke(i) ? nil : i }
        return tool == .freehand ? lastDrawn : nil
    }
    var showsCorrection: Bool { (tool == .freehand && selection == nil) || adjustedStroke != nil }
    var visibleCorrection: ShapeCorrection { previewCorrection ?? adjustedStroke.flatMap(artwork.correction(for:)) ?? correction }
    // Show every detent, but only the final one belongs in undo history and on disk.
    private var previewCorrection: ShapeCorrection?
    private(set) var artwork = Markup()
    private(set) var selection: Markup.Selection?
    private(set) var tool: Tool = .pin
    private var past: [Markup] = []
    private var future: [Markup] = []
    private var gesture: (mode: Drag, start: CGPoint, before: Markup)?
    private var edit: (index: Int, field: NSTextView, before: Markup, mic: CommentMicButton?)?
    lazy var makeDictation: CommentMicButton.Factory? = {
        guard #available(macOS 26, *), CommentDictation.isAvailable else { return nil }
        return { [weak self] in CommentDictation { [weak self] in self?.window?.isKeyWindow == true } }
    }()
    var microphone: CommentMicButton? { edit?.mic }
    private var displayedArtwork: Markup {
        guard let edit, let text = edit.mic?.preview else { return artwork }
        var draft = artwork
        draft.pins[edit.index].text = text
        draft.pins[edit.index] = fittingDictation(draft.pins[edit.index])
        return draft
    }
    var onChange: (() -> Void)?
    var canUndo: Bool { !dots.isEmpty || !past.isEmpty || edit.map { $0.before != artwork } == true }
    var canRedo: Bool { !undoneDots.isEmpty || (dots.isEmpty && !future.isEmpty && edit == nil) }
    var isEditing: Bool { edit != nil }

    init(image: CGImage, artwork: Markup = Markup()) {
        self.artwork = artwork
        let size = Markup.canvasSize(pixels: CGSize(width: image.width, height: image.height))
        preview = NSImage(cgImage: image, size: size)
        let workspace = Markup.workspace(for: size)
        super.init(frame: NSRect(origin: .zero, size: workspace.size))
        setBoundsOrigin(workspace.origin)
        setAccessibilityLabel("Screenshot markup canvas")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited,
                                                              .mouseMoved, .cursorUpdate], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        var displayed = displayedArtwork
        if let previewCorrection, let i = adjustedStroke {
            displayed.setCorrection(previewCorrection, for: i)
        }
        var paper = displayed.outputBounds(for: preview.size, drawing: gesture?.mode == .draw)
        for p in dots { paper = paper.union(CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)) }
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.19)
        shadow.shadowBlurRadius = 9
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.set()
        NSColor.white.setFill()
        paper.fill()
        NSGraphicsContext.restoreGraphicsState()
        preview.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                     hints: [.interpolation: NSImageInterpolation.high])
        NSColor.gray.withAlphaComponent(0.35).setStroke()
        let border = NSBezierPath(rect: imageRect)
        border.lineWidth = 0.7
        border.stroke()
        displayed.draw(in: preview.size, selection: selection, hover: hovered,
                       editing: edit?.index, drawing: gesture?.mode == .draw,
                       microphone: microphone != nil, voicePlaceholder: microphone?.placeholder)
        Markup.drawDotPreview(dots)
        if let selectedShape {
            drawHandles(for: selectedShape, selected: true)
        } else if case .stroke(let i) = hovered, artwork.isConnectedStroke(i) {
            drawHandles(for: i, selected: false)
        }
    }

    private var handleRadius: CGFloat {
        min(10, max(2, 5.5 / (enclosingScrollView?.magnification ?? 1)))
    }

    // Draw handles in the editor only. They never become part of a copied image.
    private func drawHandles(for index: Int, selected: Bool) {
        let r = handleRadius
        for p in artwork.vertices(of: index) {
            let circle = NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            NSColor.white.setFill()
            circle.fill()
            NSColor.appGreen.withAlphaComponent(selected ? 1 : 0.65).setStroke()
            circle.lineWidth = r * 0.45
            circle.stroke()
        }
    }

    private func draftVertex(at point: CGPoint) -> Int? {
        let radius = handleRadius * 1.55
        return dots.indices.reversed().first { hypot(dots[$0].x - point.x, dots[$0].y - point.y) <= radius }
    }

    // Hit-test in reverse paint order. Cache the expanded paths so hovering
    // doesn't refit every freehand curve at every mouse position.
    private func makeTargets(scale: CGFloat) -> [Target] {
        var result: [Target] = []
        let radius = max(4, min(14, 6 / scale))
        func outline(_ path: CGPath) -> CGPath {
            path.copy(strokingWithWidth: 2 * radius, lineCap: .round, lineJoin: .round, miterLimit: 0)
        }
        func addHandles(_ i: Int) {
            let r = handleRadius * 1.55
            let vertices = artwork.vertices(of: i)
            for j in vertices.indices {
                let p = vertices[j]
                let frame = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
                result.append(Target(.stroke(i), .vertex(j), CGPath(ellipseIn: frame, transform: nil)))
            }
        }
        // A selected corner wins over a comment anchored at that same point.
        if let selectedShape { addHandles(selectedShape) }
        let labels = artwork.pins.indices.map {
            Markup.label(for: artwork.pins[$0], in: preview.size, editing: edit?.index == $0, microphone: microphone != nil)
        }
        for i in artwork.pins.indices.reversed() {
            let box = labels[i]
            if !artwork.pins[i].text.isEmpty || edit?.index == i {
                result.append(Target(.pin(i), .width, CGPath(rect: box.resizeArea, transform: nil)))
                result.append(Target(.pin(i), .text, CGPath(rect: box.text, transform: nil)))
            }
            result.append(Target(.pin(i), .label, CGPath(rect: box.frame, transform: nil)))
        }
        for i in artwork.pins.indices.reversed() {
            let p = artwork.pins[i].point
            let r = max(10, radius)
            let dot = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
            result.append(Target(.pin(i), .point, CGPath(ellipseIn: dot, transform: nil)))
            result.append(Target(.pin(i), .leader, outline(labels[i].leader(from: p))))
        }
        for i in artwork.strokes.indices.reversed() {
            if i != selectedShape { addHandles(i) }
            result.append(Target(.stroke(i), .stroke, outline(artwork.path(for: i))))
        }
        return result
    }

    private func target(at point: CGPoint) -> Target? {
        // Once a chain starts, every click adds a vertex, even on an existing mark.
        guard dots.isEmpty else { return nil }
        let scale = enclosingScrollView?.magnification ?? 1
        if targets == nil || targetScale != scale {
            targets = makeTargets(scale: scale)
            targetScale = scale
        }
        return targets?.first { $0.bounds.contains(point) && $0.path.contains(point) }
    }

    private func updatePointer(_ event: NSEvent) {
        guard gesture == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        if microphone?.isActive == true || microphone?.frame.contains(point) == true {
            NSCursor.arrow.set()
            return
        }
        if draftVertex(at: point) != nil {
            NSCursor.openHand.set()
            return
        }
        let hit = target(at: point)
        hovered = hit?.item
        (hit?.part.cursor ?? NSCursor.arrow).set()
    }

    override func mouseEntered(with event: NSEvent) { updatePointer(event) }
    override func mouseMoved(with event: NSEvent) { updatePointer(event) }
    override func cursorUpdate(with event: NSEvent) { updatePointer(event) }
    override func mouseExited(with event: NSEvent) {
        hovered = nil
        if gesture == nil { NSCursor.arrow.set() }
    }

    private func changed() {
        targets = nil
        hovered = nil
        needsDisplay = true
        onChange?()
    }

    private func remember(_ before: Markup) {
        if before != artwork {
            past.append(before)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
        }
        changed()
    }

    func choose(_ newTool: Tool) {
        guard gesture == nil, newTool != tool || dots.isEmpty else { return }
        if microphone?.stop(then: { [weak self] in self?.choose(newTool) }) == true { return }
        finishDots()
        tool = newTool
        deselect()
    }

    override func rightMouseDown(with event: NSEvent) {
        guard gesture == nil else { return }
        if !dots.isEmpty {
            if dots.count >= 2 { finishDots() } else { deselect() }
            return
        }
        switch tool {
        case .pin: choose(.freehand)
        case .freehand: choose(.connectDots)
        case .connectDots: choose(.pin)
        }
    }

    private func rememberDots(_ before: [CGPoint]) {
        if before != dots {
            dotHistory.append(before)
            if dotHistory.count > 100 { dotHistory.removeFirst() }
            undoneDots.removeAll()
        }
        changed()
    }

    private func resetDots() {
        dots.removeAll()
        dotHistory.removeAll()
        undoneDots.removeAll()
    }

    /// Keep dotted guides out of autosave and commit a single, straight-edged mark.
    func finishDots() {
        guard dots.count >= 2 else { return }
        let before = artwork
        artwork.connect(dots)
        resetDots()
        window?.makeFirstResponder(self)
        remember(before)
    }

    func addComment() {
        guard gesture == nil, case .stroke(let i) = selection, let strokeHit else { return }
        let before = artwork
        artwork.placePin(at: strokeHit, in: preview.size, attachedTo: i)
        let index = artwork.pins.count - 1
        selection = .pin(index)
        beginEditing(index, before: before)
    }

    func deselect() {
        guard gesture == nil else { return }
        if microphone?.stop(then: { [weak self] in self?.deselect() }) == true { return }
        finishEditing()
        resetDots()
        strokeHit = nil
        lastDrawn = nil
        previewCorrection = nil
        selection = nil
        window?.makeFirstResponder(self)
        changed()
    }

    func setCorrection(_ value: ShapeCorrection, previewOnly: Bool = false) {
        guard gesture == nil, selectedShape == nil else { return }
        if previewOnly {
            previewCorrection = value
            needsDisplay = true
            return
        }
        previewCorrection = nil
        if selection == nil { correction = value }
        if let i = adjustedStroke {
            let before = artwork
            artwork.setCorrection(value, for: i)
            remember(before)
        } else {
            changed()
        }
    }

    func undoChange() {
        guard gesture == nil else { return }
        if let microphone, microphone.isActive { microphone.cancel(); return }
        if !dots.isEmpty {
            undoneDots.append(dots)
            dots = dotHistory.popLast() ?? Array(dots.dropLast())
            changed()
            return
        }
        finishEditing()
        guard let previous = past.popLast() else { return }
        undoneDots.removeAll()
        future.append(artwork)
        restore(previous)
    }

    func redoChange() {
        guard gesture == nil else { return }
        if let next = undoneDots.popLast() {
            dotHistory.append(dots)
            dots = next
            changed()
            return
        }
        guard dots.isEmpty else { return }
        finishEditing()
        guard let next = future.popLast() else { return }
        past.append(artwork)
        restore(next)
    }

    private func restore(_ snapshot: Markup) {
        // Undoing a slider adjustment should keep the same stroke under control.
        if let i = adjustedStroke, snapshot.strokes == artwork.strokes,
           snapshot.correction(for: i) != artwork.correction(for: i) {
            if selection == nil, let level = snapshot.correction(for: i) { correction = level }
        } else {
            lastDrawn = nil
            selection = nil
        }
        previewCorrection = nil
        artwork = snapshot
        changed()
    }

    func removeSelection() {
        guard gesture == nil else { return }
        if !dots.isEmpty {
            undoneDots.append(dots)
            dots.removeLast()
            dotHistory.removeAll { $0.count >= dots.count }
            changed()
            return
        }
        finishEditing()
        let before = artwork
        switch selection {
        case .pin(let i): artwork.pins.remove(at: i)
        case .stroke(let i): artwork.removeStroke(at: i)
        case nil: return
        }
        selection = nil
        remember(before)
    }

    func clear() {
        finishEditing()
        resetDots()
        lastDrawn = nil
        let before = artwork
        artwork = Markup()
        selection = nil
        remember(before)
    }

    private func beginEditing(_ index: Int, before: Markup) {
        let field = NSTextView(frame: .zero)
        field.isRichText = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.drawsBackground = false
        field.font = Markup.font
        field.textColor = Markup.ink
        field.insertionPointColor = Markup.ink
        field.textContainerInset = .zero
        field.textContainer?.lineFragmentPadding = 0
        field.isHorizontallyResizable = false
        field.isVerticallyResizable = false
        field.textContainer?.widthTracksTextView = true
        field.textContainer?.heightTracksTextView = false
        field.textContainer?.containerSize = NSSize(width: 220, height: CGFloat.greatestFiniteMagnitude)
        field.allowsUndo = true
        field.string = artwork.pins[index].text
        field.setAccessibilityLabel("Comment for P\(artwork.pins[index].number)")
        field.delegate = self
        let mic = makeDictation.map { CommentMicButton(field: field, makeSession: $0) }
        edit = (index, field, before, mic)
        addSubview(field)
        if let mic {
            mic.onChange = { [weak self] in
                self?.positionEditor()
                self?.changed()
            }
            addSubview(mic)
        }
        positionEditor()
        window?.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
        changed()
    }

    private func positionEditor() {
        guard let edit else { return }
        let label = Markup.label(for: displayedArtwork.pins[edit.index], in: preview.size, editing: true,
                                 microphone: edit.mic != nil)
        edit.field.frame = label.text
        edit.mic?.frame = label.microphone
        scrollToVisible(label.frame.insetBy(dx: -6, dy: -6))
    }

    func finishEditing(cancel: Bool = false) {
        guard let current = edit else { return }
        current.mic?.onChange = nil
        current.mic?.cancel(keepPreview: !cancel)
        current.mic?.removeFromSuperview()
        edit = nil
        current.field.delegate = nil
        if window?.firstResponder === current.field { window?.makeFirstResponder(self) }
        current.field.removeFromSuperview()
        if cancel {
            artwork = current.before
            selection = nil
        } else {
            artwork.pins[current.index].text = current.field.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = Markup.label(for: artwork.pins[current.index], in: preview.size)
            artwork.pins[current.index].origin = label.frame.origin
        }
        remember(current.before)
    }

    func textDidChange(_ notification: Notification) {
        guard let edit else { return }
        edit.mic?.clearHint()
        artwork.pins[edit.index].text = edit.field.string
        positionEditor()
        changed()
    }

    // Give longer dictated comments room before the editor's height limit
    // rejects an entire utterance, especially for manually narrowed labels.
    private func fittingDictation(_ original: Markup.Pin) -> Markup.Pin {
        var pin = original
        while pin.width < preview.size.width - 8,
              Markup.label(for: pin, in: preview.size, editing: true, microphone: true).frame.height > bounds.height - 24 {
            pin.width = min(preview.size.width - 8, max(220, pin.width * 1.5))
        }
        return pin
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        guard let edit, let replacementString, !replacementString.isEmpty else { return true }
        var pin = artwork.pins[edit.index]
        pin.text = (textView.string as NSString).replacingCharacters(in: affectedCharRange, with: replacementString)
        if edit.mic?.isInserting == true { pin = fittingDictation(pin) }
        guard Markup.label(for: pin, in: preview.size, editing: true, microphone: edit.mic != nil).frame.height <= bounds.height - 24
        else { return false }
        artwork.pins[edit.index].width = pin.width
        return true
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if let edit, edit.index == edit.before.pins.count,
               textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                finishEditing(cancel: true)
            } else {
                deselect()
            }
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else { deselect() }
            return true
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        guard gesture == nil else { return }
        if let microphone, microphone.isActive {
            switch event.keyCode {
            case 53: microphone.cancel()
            case 36, 76: microphone.stop { [weak self] in self?.deselect() }
            default: super.keyDown(with: event)
            }
            return
        }
        switch event.keyCode {
        case 51, 117: removeSelection()
        case 53: deselect()
        case 36, 76:
            if !dots.isEmpty { finishDots() }
            else if case let .pin(i) = selection { beginEditing(i, before: artwork) }
        default: super.keyDown(with: event)
        }
    }

    private func location(_ event: NSEvent) -> CGPoint {
        clamped(convert(event.locationInWindow, from: nil))
    }

    private func clamped(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(bounds.maxX - 12, max(bounds.minX + 12, p.x)),
                       y: min(bounds.maxY - 12, max(bounds.minY + 12, p.y)))
    }

    private func startFreehand(at p: CGPoint, before: Markup) {
        artwork.strokes.append([p])
        artwork.setCorrection(correction, for: artwork.strokes.count - 1)
        gesture = (.draw, p, before)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if microphone?.stop(then: { [weak self] in self?.deselect() }) == true { return }
        let p = location(event)
        let hadSelection = selection != nil
        finishEditing()
        window?.makeFirstResponder(self)
        hovered = nil
        lastDrawn = nil
        let before = artwork
        if let index = draftVertex(at: p) {
            if event.clickCount == 2, dots.count >= 2, index == dots.count - 1 {
                finishDots()
                return
            }
            gesture = (.draftVertex(index, dots[index]), p, before)
            return
        }
        undoneDots.removeAll()

        // Only the initial press can pick an object. A stroke that crosses one
        // always stays a stroke, even if it ends right on another annotation.
        if let hit = target(at: convert(event.locationInWindow, from: nil)) {
            if case .stroke(let i) = hit.item {
                if event.clickCount == 2 {
                    selection = hit.item
                    strokeHit = p
                    addComment()
                    return
                }
                // A click still selects the line. Only a drag from its end
                // continues it. Select first to move it by an endpoint.
                if !hadSelection, tool == .freehand, joinFreehand,
                   artwork.freehandEnd(of: i, near: p, within: joinGap) != nil {
                    gesture = (.resume(i), p, before)
                    return
                }
            }
            selection = hit.item
            if case .stroke = hit.item { strokeHit = p } else { strokeHit = nil }
            gesture = (hit.part, p, before)
            changed()
        } else if hadSelection {
            deselect()
            updatePointer(event)
        } else if tool == .connectDots {
            let previous = dots
            dots.append(p)
            rememberDots(previous)
        } else if tool == .freehand {
            startFreehand(at: p, before: before)
        } else if imageRect.contains(p) {
            artwork.placePin(at: p, in: preview.size)
            let index = artwork.pins.count - 1
            selection = .pin(index)
            beginEditing(index, before: before)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture else { return }
        autoscroll(with: event)
        let p = location(event)
        let dx = p.x - gesture.start.x, dy = p.y - gesture.start.y
        if case .resume = gesture.mode {
            guard hypot(dx, dy) >= 2 else { return }
            startFreehand(at: gesture.start, before: gesture.before)
            artwork.appendFreehandSample(p)
        } else if gesture.mode == .draw {
            artwork.appendFreehandSample(p)
        } else if hypot(dx, dy) < 2 {
            return
        } else if case let .draftVertex(index, original) = gesture.mode {
            NSCursor.closedHand.set()
            dots[index] = clamped(CGPoint(x: original.x + dx, y: original.y + dy))
        } else if case let .vertex(vertex) = gesture.mode, case let .stroke(i) = selection {
            NSCursor.closedHand.set()
            let original = gesture.before.strokes[i][vertex]
            let destination = clamped(CGPoint(x: original.x + dx, y: original.y + dy))
            artwork = gesture.before
            artwork.moveVertex(vertex, of: i, to: destination)
            strokeHit = destination
        } else if case let .stroke(i) = selection {
            NSCursor.closedHand.set()
            let rect = gesture.before.path(for: i).boundingBoxOfPath
            let x = max(bounds.minX + 12 - rect.minX, min(dx, bounds.maxX - 12 - rect.maxX))
            let y = max(bounds.minY + 12 - rect.minY, min(dy, bounds.maxY - 12 - rect.maxY))
            artwork = gesture.before
            artwork.moveStroke(at: i, dx: x, dy: y)
            strokeHit = CGPoint(x: gesture.start.x + x, y: gesture.start.y + y)
        } else if case let .pin(i) = selection {
            var pin = gesture.before.pins[i]
            let box = Markup.label(for: pin, in: preview.size).frame
            switch gesture.mode {
            case .label, .text:
                NSCursor.closedHand.set()
                pin.origin = CGPoint(x: box.minX + dx, y: box.minY + dy)
            case .point:
                NSCursor.closedHand.set()
                if let stroke = pin.attachedStroke {
                    pin.point = artwork.closestPoint(on: stroke, to: p)
                } else {
                    pin.point = CGPoint(x: max(0, min(imageRect.maxX, pin.point.x + dx)),
                                        y: max(0, min(imageRect.maxY, pin.point.y + dy)))
                }
            case .leader:
                NSCursor.closedHand.set()
                if pin.attachedStroke != nil {
                    pin.origin = CGPoint(x: box.minX + dx, y: box.minY + dy)
                    break
                }
                let area = bounds.insetBy(dx: 12, dy: 12)
                let x = min(max(dx, -pin.point.x, area.minX - box.minX), imageRect.maxX - pin.point.x, area.maxX - box.maxX)
                let y = min(max(dy, -pin.point.y, area.minY - box.minY), imageRect.maxY - pin.point.y, area.maxY - box.maxY)
                pin.point = CGPoint(x: pin.point.x + x, y: pin.point.y + y)
                pin.origin = CGPoint(x: box.minX + x, y: box.minY + y)
            case .width:
                pin.width = max(108, min(imageRect.width - 8, box.width + dx))
            case .draw, .resume, .stroke, .vertex, .draftVertex: break
            }
            let moved = Markup.label(for: pin, in: preview.size)
            guard moved.frame.height <= bounds.height - 24 else { return }
            pin.origin = moved.frame.origin
            artwork.pins[i] = pin
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag = gesture else { return }
        gesture = nil
        let p = location(event)
        if case let .draftVertex(index, original) = drag.mode {
            var previous = dots
            previous[index] = original
            rememberDots(previous)
            updatePointer(event)
            return
        }
        if case .resume(let i) = drag.mode {
            selection = .stroke(i)
            strokeHit = drag.start
        } else if drag.mode == .draw {
            let i = artwork.strokes.count - 1
            artwork.appendFreehandSample(p)
            lastDrawn = joinFreehand ? artwork.joinLastFreehandStroke(within: joinGap) ?? i : i
        } else if drag.mode == .label || drag.mode == .text, case let .pin(i) = selection,
                  hypot(p.x - drag.start.x, p.y - drag.start.y) < 3 {
            artwork = drag.before
            beginEditing(i, before: drag.before)
            if drag.mode == .text, let field = edit?.field {
                let index = field.characterIndexForInsertion(at: field.convert(p, from: self))
                field.setSelectedRange(NSRange(location: index, length: 0))
            }
            return
        }
        remember(drag.before)
        if drag.mode != .draw { updatePointer(event) }
    }
}
