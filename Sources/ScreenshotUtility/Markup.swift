import AppKit
import ImageIO

/// The editing coordinates are independent of window zoom and output resolution.
struct Markup: Equatable, Codable, Sendable {
    struct Pin: Equatable, Codable, Sendable {
        let number: Int
        var point: CGPoint
        var origin: CGPoint
        var width: CGFloat = 220
        var text = ""
        var attachedStroke: Int?
    }

    var pins: [Pin] = []
    var strokes: [[CGPoint]] = []
    // Older screenshots have no correction data. Keep their original curves.
    private var corrections: [ShapeCorrection?]?
    // Only explicitly connected strokes have editable vertices. A freehand
    // line can have the very same samples without being a polygon.
    private(set) var connectedStrokes: Set<Int>?
    private(set) var nextNumber = 1
    var isEmpty: Bool { pins.isEmpty && strokes.isEmpty }

    func correction(for index: Int) -> ShapeCorrection? {
        guard let corrections, corrections.indices.contains(index) else { return nil }
        return corrections[index]
    }

    mutating func setCorrection(_ level: ShapeCorrection, for index: Int) {
        guard !isConnectedStroke(index) else { return }
        if corrections?.count != strokes.count {
            let old = corrections ?? []
            corrections = strokes.indices.map { old.indices.contains($0) ? old[$0] : nil }
        }
        corrections?[index] = level
        for i in pins.indices where pins[i].attachedStroke == index {
            pins[i].point = closestPoint(on: index, to: pins[i].point)
        }
    }

    mutating func removeStroke(at index: Int) {
        strokes.remove(at: index)
        if corrections?.indices.contains(index) == true { corrections?.remove(at: index) }
        if let connectedStrokes {
            let remaining = connectedStrokes.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 }
            self.connectedStrokes = remaining.isEmpty ? nil : Set(remaining)
        }
        pins.removeAll { $0.attachedStroke == index }
        for i in pins.indices {
            if let stroke = pins[i].attachedStroke, stroke > index { pins[i].attachedStroke = stroke - 1 }
        }
    }

    mutating func moveStroke(at index: Int, dx: CGFloat, dy: CGFloat) {
        strokes[index] = strokes[index].map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        for i in pins.indices where pins[i].attachedStroke == index {
            pins[i].point.x += dx
            pins[i].point.y += dy
        }
    }

    func path(for index: Int, allowLoop: Bool = true) -> CGPath {
        correction(for: index)?.path(strokes[index], allowLoop: allowLoop) ?? Self.inkPath(strokes[index])
    }

    /// Dots and closed loops have no ends to extend. A corrected oval can look
    /// closed even when its original pointer samples end a few points apart.
    private func isOpenFreehand(_ i: Int) -> Bool {
        let points = strokes[i]
        guard !isConnectedStroke(i), points.count > 1, points.first != points.last else { return false }
        guard let level = correction(for: i), level.rawValue >= ShapeCorrection.smooth.rawValue else { return true }
        let rendered = level.adjusted(points)
        return rendered.first != rendered.last
    }

    // At fractional zoom the same screen pixel can map to slightly different
    // image coordinates on drag, mouse-up and the next mouse-down.
    private static let sampleTolerance: CGFloat = 0.0001

    mutating func appendFreehandSample(_ point: CGPoint) {
        guard let last = strokes.last?.last,
              hypot(point.x - last.x, point.y - last.y) > Self.sampleTolerance else { return }
        strokes[strokes.count - 1].append(point)
    }

    func freehandEnd(of i: Int, near point: CGPoint, within gap: CGFloat) -> (start: Bool, distance: CGFloat)? {
        guard let first = strokes[i].first, let last = strokes[i].last else { return nil }
        let a = hypot(point.x - first.x, point.y - first.y)
        let b = hypot(point.x - last.x, point.y - last.y)
        guard min(a, b) <= gap, isOpenFreehand(i) else { return nil }
        return (a < b, min(a, b))
    }

    /// A new stroke has no comments yet. Extend the existing stroke in place
    /// so its attached comments, drawing order and undo history survive.
    @discardableResult
    mutating func joinLastFreehandStroke(within gap: CGFloat) -> Int? {
        guard let new = strokes.indices.last, new > 0, isOpenFreehand(new),
              let start = strokes[new].first, let end = strokes[new].last else { return nil }
        // Prefer the end where the user resumed drawing. Drawing back toward
        // an existing line works too, provided the stroke began in open space.
        for (point, reverse) in [(start, false), (end, true)] {
            var best: (index: Int, atStart: Bool, distance: CGFloat)?
            for i in (0..<new).reversed() {
                if let hit = freehandEnd(of: i, near: point, within: gap), hit.distance < (best?.distance ?? .infinity) {
                    best = (i, hit.start, hit.distance)
                }
            }
            guard let best else { continue }
            let i = best.index
            let level = correction(for: new) ?? correction(for: i) ?? .freehand
            var extra = strokes[new]
            if reverse != best.atStart { extra.reverse() }
            if best.atStart {
                if best.distance <= Self.sampleTolerance { extra.removeLast() }
                strokes[i].insert(contentsOf: extra, at: 0)
            } else {
                if best.distance <= Self.sampleTolerance { extra.removeFirst() }
                strokes[i].append(contentsOf: extra)
            }
            removeStroke(at: new)
            setCorrection(level, for: i)
            return i
        }
        return nil
    }

    mutating func connect(_ dots: [CGPoint]) {
        guard dots.count >= 2, let first = dots.first else { return }
        var points = dots
        if points.count > 2 { points.append(first) }
        let index = strokes.count
        strokes.append(points)
        setCorrection(.freehand, for: index)
        if connectedStrokes == nil { connectedStrokes = [] }
        connectedStrokes?.insert(index)
    }

    func isConnectedStroke(_ index: Int) -> Bool {
        connectedStrokes?.contains(index) == true
    }

    func vertices(of index: Int) -> ArraySlice<CGPoint> {
        guard isConnectedStroke(index) else { return [] }
        let points = strokes[index]
        return points.dropLast(points.count > 2 ? 1 : 0)
    }

    mutating func moveVertex(_ vertex: Int, of index: Int, to destination: CGPoint) {
        guard vertices(of: index).indices.contains(vertex) else { return }
        let original = strokes[index]
        strokes[index][vertex] = destination
        if vertex == 0 && original.count > 2 { strokes[index][original.count - 1] = destination }

        // A comment halfway along an edge should stay halfway along that same
        // edge, even if a different edge is now closer to its previous position.
        for i in pins.indices where pins[i].attachedStroke == index {
            let anchor = Self.project(pins[i].point, onto: original)
            let a = strokes[index][anchor.edge], b = strokes[index][anchor.edge + 1]
            pins[i].point = CGPoint(x: a.x + anchor.fraction * (b.x - a.x),
                                    y: a.y + anchor.fraction * (b.y - a.y))
        }
    }

    /// Project onto the rendered line, including long straight edges between samples.
    func closestPoint(on index: Int, to point: CGPoint) -> CGPoint {
        if isConnectedStroke(index) { return Self.project(point, onto: strokes[index]).point }
        var points: [CGPoint] = []
        path(for: index).flattened(threshold: 0.25).applyWithBlock { element in
            let segment = element.pointee
            if segment.type == .moveToPoint || segment.type == .addLineToPoint {
                points.append(segment.points[0])
            }
        }
        if points.isEmpty { return strokes[index].first ?? point }
        return Self.project(point, onto: points).point
    }

    private static func project(_ point: CGPoint, onto points: [CGPoint]) -> (point: CGPoint, edge: Int, fraction: CGFloat) {
        var nearest = (points.first ?? point, 0, CGFloat.zero)
        var best = CGFloat.infinity
        for i in points.indices.dropLast() {
            let a = points[i], b = points[i + 1]
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            let dot = (point.x - a.x) * dx + (point.y - a.y) * dy
            let t = lengthSquared > 0 ? min(1, max(0, dot / lengthSquared)) : 0
            let candidate = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
            let distance = hypot(candidate.x - point.x, candidate.y - point.y)
            if distance < best {
                nearest = (candidate, i, t)
                best = distance
            }
        }
        return nearest
    }

    mutating func placePin(at location: CGPoint, in size: CGSize, attachedTo stroke: Int? = nil) {
        let point = stroke.map { closestPoint(on: $0, to: location) } ?? location
        let width = min(220, size.width - 8)
        let right = point.x + 48
        let x = right + width <= size.width ? right : point.x - width - 48
        let y = point.y < 85 ? point.y + 40 : point.y - 70
        var origin = CGPoint(x: min(size.width - width - 4, max(4, x)), y: min(size.height - 36, max(4, y)))
        if let stroke {
            // Start the comment just beyond the nearest side of the drawing.
            let box = path(for: stroke).boundingBoxOfPath
            let across = min(point.x - box.minX, box.maxX - point.x)
            let down = min(point.y - box.minY, box.maxY - point.y)
            if across < down {
                origin.x = point.x < box.midX ? box.minX - width - 32 : box.maxX + 32
                origin.y = point.y - 40
            } else {
                origin.x = point.x - width / 2
                origin.y = point.y <= box.midY ? box.minY - 64 : box.maxY + 32
            }
        }
        pins.append(Pin(number: nextNumber, point: point, origin: origin, width: width, attachedStroke: stroke))
        nextNumber += 1
    }

    static func canvasSize(pixels: CGSize) -> CGSize {
        // Fit ordinary captures, but keep scrolling captures wide enough to read.
        let scale = max(76 / pixels.height, min(960 / pixels.width, max(480 / pixels.width, 600 / pixels.height)))
        return CGSize(width: pixels.width * scale, height: pixels.height * scale)
    }

    /// Pin and ink coordinates stay relative to the original top-left pixel.
    /// Keep enough space for one full label to the left or right of the image.
    static func workspace(for size: CGSize) -> CGRect {
        CGRect(origin: .zero, size: size).insetBy(dx: -240, dy: -96)
    }

    func outputBounds(for size: CGSize, visibleHeight: CGFloat? = nil, drawing: Bool = false) -> CGRect {
        let image = CGRect(x: 0, y: 0, width: size.width, height: visibleHeight ?? size.height)
        var result = image
        func include(_ mark: CGRect) {
            guard !mark.isNull, visibleHeight == nil || mark.minY < image.maxY else { return }
            let left = mark.minX < 0 ? mark.minX - 10 : 0
            let top = mark.minY < 0 ? mark.minY - 10 : 0
            let right = mark.maxX > image.maxX ? mark.maxX + 10 : image.maxX
            let bottom = visibleHeight == nil && mark.maxY > image.maxY ? mark.maxY + 10 : image.maxY
            result = result.union(CGRect(x: left, y: top, width: right - left, height: bottom - top))
        }
        for pin in pins { include(Self.label(for: pin, in: size).frame.insetBy(dx: -0.5, dy: -0.5)) }
        for index in strokes.indices {
            include(path(for: index, allowLoop: !drawing || index != strokes.count - 1).boundingBoxOfPath)
        }
        return result.intersection(Self.workspace(for: size))
    }

    static func inkPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        // Smooth joins between nearby samples without overshooting the end points.
        if points.count > 2 {
            for i in 1..<(points.count - 1) {
                let p = points[i], next = points[i + 1]
                path.addQuadCurve(to: CGPoint(x: (p.x + next.x) / 2, y: (p.y + next.y) / 2), control: p)
            }
        }
        path.addLine(to: last)
        return path
    }

    enum Selection: Equatable {
        case pin(Int)
        case stroke(Int)
    }

    struct Label {
        let frame: CGRect
        let badge: CGRect
        let text: CGRect
        var microphone: CGRect { CGRect(x: frame.maxX - 36, y: frame.minY + 3, width: 26, height: 26) }
        var grip: CGRect { CGRect(x: frame.maxX - 6, y: frame.midY - 7, width: 3, height: 14) }
        var resizeArea: CGRect { CGRect(x: frame.maxX - 9, y: frame.minY, width: 13, height: frame.height) }

        func leader(from point: CGPoint) -> CGPath {
            let end = CGPoint(x: min(max(point.x, frame.minX + 6), frame.maxX - 6),
                              y: min(max(point.y, frame.minY + 6), frame.maxY - 6))
            let path = CGMutablePath()
            path.move(to: point)
            path.addLine(to: end)
            return path
        }
    }

    static var font: NSFont { .systemFont(ofSize: 14, weight: .medium) }
    private static var badgeFont: NSFont { .monospacedDigitSystemFont(ofSize: 12, weight: .bold) }
    private static var red: NSColor { NSColor(srgbRed: 0.88, green: 0.18, blue: 0.15, alpha: 1) }
    static var ink: NSColor { NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1) }

    static func label(for pin: Pin, in size: CGSize, editing: Bool = false, microphone: Bool = false) -> Label {
        let badgeWidth = ceil(("P\(pin.number)" as NSString).size(withAttributes: [.font: badgeFont]).width) + 14
        let compact = pin.text.isEmpty && !editing
        let padding = badgeWidth + 24 + (editing && microphone ? 28 : 0)
        let width = compact ? badgeWidth + 10 : min(size.width - 8, max(padding + 40, pin.width))
        let textWidth = max(1, width - padding)
        let text = (pin.text + (pin.text.hasSuffix("\n") ? " " : "")) as NSString
        let measured = text.boundingRect(with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        let textHeight = max(18, ceil(measured.height) + 1)
        let height = max(32, textHeight + 12)
        let area = workspace(for: size).insetBy(dx: 12, dy: 12)
        let x = max(area.minX, min(pin.origin.x, area.maxX - width))
        let y = max(area.minY, min(pin.origin.y, area.maxY - height))
        let frame = CGRect(x: x, y: y, width: width, height: height)
        return Label(frame: frame,
                     badge: CGRect(x: x + 5, y: y + 5, width: badgeWidth, height: 22),
                     text: CGRect(x: x + badgeWidth + 13, y: y + (height - textHeight) / 2,
                                  width: textWidth, height: textHeight))
    }

    /// A dashed guide and temporary handles only appear in the editor.
    static func drawDotPreview(_ points: [CGPoint]) {
        guard let first = points.first, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineJoin(.round)
        context.setLineCap(.round)
        let guide = CGMutablePath()
        guide.move(to: first)
        for p in points.dropFirst() { guide.addLine(to: p) }
        if points.count >= 3 { guide.closeSubpath() }
        context.setLineWidth(4)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        context.addPath(guide)
        context.strokePath()
        context.setLineWidth(2.5)
        context.setLineDash(phase: 0, lengths: [6, 5])
        context.setStrokeColor(red.cgColor)
        context.addPath(guide)
        context.strokePath()
        for p in points {
            let dot = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
            context.setFillColor(NSColor.white.cgColor)
            context.fillEllipse(in: dot.insetBy(dx: -2, dy: -2))
            context.setFillColor(red.cgColor)
            context.fillEllipse(in: dot)
        }
    }

    func draw(in size: CGSize, selection: Selection? = nil, hover: Selection? = nil,
              editing: Int? = nil, drawing: Bool = false, microphone: Bool = false,
              voicePlaceholder: String? = nil) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        func highlight(_ item: Selection) -> NSColor? {
            if selection == item { return .appGreen }
            if hover == item { return NSColor.appGreen.withAlphaComponent(0.55) }
            return nil
        }
        func line(_ path: CGPath, width: CGFloat, item: Selection) {
            if let color = highlight(item) {
                context.addPath(path)
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(width + 6)
                context.strokePath()
            }
            context.addPath(path)
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
            context.setLineWidth(width + 2)
            context.strokePath()
            context.addPath(path)
            context.setStrokeColor(Self.red.cgColor)
            context.setLineWidth(width)
            context.strokePath()
        }
        for index in strokes.indices {
            line(path(for: index, allowLoop: !drawing || index != strokes.count - 1),
                 width: 3, item: .stroke(index))
        }

        let labels = pins.indices.map {
            Self.label(for: pins[$0], in: size, editing: editing == $0, microphone: microphone)
        }
        for (index, pin) in pins.enumerated() {
            line(labels[index].leader(from: pin.point), width: 1.8, item: .pin(index))
            let dot = CGRect(x: pin.point.x - 5, y: pin.point.y - 5, width: 10, height: 10)
            if let color = highlight(.pin(index)) {
                context.setFillColor(color.cgColor)
                context.fillEllipse(in: dot.insetBy(dx: -3.5, dy: -3.5))
            }
            context.setFillColor(NSColor.white.cgColor)
            context.fillEllipse(in: dot.insetBy(dx: -1.5, dy: -1.5))
            context.setFillColor(Self.red.cgColor)
            context.fillEllipse(in: dot)
        }
        for (index, pin) in pins.enumerated() {
            let label = labels[index]
            let box = NSBezierPath(roundedRect: label.frame, xRadius: 8, yRadius: 8)
            NSColor.white.setFill()
            box.fill()
            let accent = highlight(.pin(index))
            (accent ?? Self.ink.withAlphaComponent(0.5)).setStroke()
            box.lineWidth = accent == nil ? 1 : 2
            box.stroke()
            Self.red.setFill()
            NSBezierPath(roundedRect: label.badge, xRadius: 5, yRadius: 5).fill()
            let number = "P\(pin.number)" as NSString
            let style: [NSAttributedString.Key: Any] = [.font: Self.badgeFont, .foregroundColor: NSColor.white]
            let textSize = number.size(withAttributes: style)
            number.draw(at: CGPoint(x: label.badge.midX - textSize.width / 2,
                                    y: label.badge.midY - textSize.height / 2), withAttributes: style)
            if editing != index || (voicePlaceholder != nil && !pin.text.isEmpty) {
                (pin.text as NSString).draw(with: label.text, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                            attributes: [.foregroundColor: Self.ink, .font: Self.font])
            } else if pin.text.isEmpty {
                ((voicePlaceholder ?? "Add a comment…") as NSString).draw(in: label.text, withAttributes: [
                    .foregroundColor: Self.ink.withAlphaComponent(0.48), .font: Self.font])
            }
            if let accent, !pin.text.isEmpty || editing == index {
                accent.setFill()
                NSBezierPath(roundedRect: label.grip, xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }

    /// Preserve the source pixel grid. Allocate extra pixels only on occupied edges.
    func render(over image: CGImage, size: CGSize, topCrop: Bool = false) throws -> CGImage {
        let width = image.width, height = image.height
        let sx = CGFloat(width) / size.width
        let sy = topCrop ? sx : CGFloat(height) / size.height
        let region = outputBounds(for: size, visibleHeight: topCrop ? CGFloat(height) / sy : nil)
        let left = Int(ceil(-region.minX * sx))
        let top = Int(ceil(-region.minY * sy))
        let right = max(0, Int(ceil((region.maxX - size.width) * sx)))
        let bottom = topCrop ? 0 : max(0, Int(ceil((region.maxY - size.height) * sy)))
        let outputWidth = width + left + right, outputHeight = height + top + bottom
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: outputWidth, height: outputHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteOutOfSpace) }
        if outputWidth != width || outputHeight != height {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
        }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: left, y: bottom, width: width, height: height))
        context.setBlendMode(.normal)
        context.translateBy(x: CGFloat(left), y: CGFloat(height + bottom))
        context.scaleBy(x: sx, y: -sy)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(in: size)
        guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
