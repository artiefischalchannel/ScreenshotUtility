import AppKit
import ImageIO

@MainActor
private final class GalleryScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        // Avoid AppKit's animated scrolling, which can defer its updates until
        // NSMenu's tracking loop exits. Precise trackpad/momentum deltas remain pixel-based.
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 20
        let maxY = max(0, (documentView?.bounds.height ?? 0) - contentView.bounds.height)
        let y = min(maxY, max(0, contentView.bounds.minY - event.scrollingDeltaY * factor))
        contentView.scroll(to: NSPoint(x: 0, y: y))
        reflectScrolledClipView(contentView)
    }
}

@MainActor
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class GalleryActionButton: NSButton {
    private let isPencil: Bool
    static let editIcon = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            .applying(.init(paletteColors: [.white])))

    init(isPencil: Bool) {
        self.isPencil = isPencil
        super.init(frame: .zero)
        isBordered = false
        title = ""
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { needsDisplay = true }
    override func mouseExited(with event: NSEvent) { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let hover = window.map { visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
        let accent: NSColor = isPencil ? .appGreen : .systemRed
        let background = isEnabled && (hover || isHighlighted) ? accent : .black
        background.withAlphaComponent(isEnabled ? (hover ? 0.95 : 0.68) : 0.32).setFill()
        circle.fill()
        NSColor.white.withAlphaComponent(0.65).setStroke()
        circle.lineWidth = 0.75
        circle.stroke()
        if isPencil {
            Self.editIcon?.draw(in: bounds.insetBy(dx: 5.5, dy: 5.5))
            return
        }
        let mark = NSBezierPath()
        mark.lineWidth = 1.7
        mark.lineCapStyle = .round
        for offset: CGFloat in [-3.4, 3.4] {
            mark.move(to: NSPoint(x: bounds.midX - 3.4, y: bounds.midY + offset))
            mark.line(to: NSPoint(x: bounds.midX + 3.4, y: bounds.midY - offset))
        }
        NSColor.white.setStroke()
        mark.stroke()
    }
}

@MainActor
final class CaptureTile: NSView {
    let capture: RecentCapture
    let copyButton = NSButton()
    let trashButton: NSButton = GalleryActionButton(isPencil: false)
    let markupButton: NSButton = GalleryActionButton(isPencil: true)
    private var preview: NSImage?
    private var previewFailed = false
    var isTrashing = false {
        didSet {
            copyButton.isEnabled = !isTrashing && !previewFailed
            markupButton.isEnabled = copyButton.isEnabled
            trashButton.isEnabled = !isTrashing
        }
    }
    /// The preview shows only the top of a very tall (scrolling) capture.
    private var isLong = false
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    init(capture: RecentCapture, frame: NSRect) {
        self.capture = capture
        super.init(frame: frame)
        let date = DateFormatter.localizedString(from: capture.capturedAt, dateStyle: .short, timeStyle: .short)
        // Sibling buttons give the X its own hit target and accessibility action.
        copyButton.frame = bounds
        copyButton.isTransparent = true
        copyButton.toolTip = "\(capture.url.lastPathComponent)\n\(date) — Click to copy, Option-click for the original"
        copyButton.setAccessibilityLabel("Screenshot, \(date)")
        copyButton.setAccessibilityHelp("Copy the full image to the clipboard")
        addSubview(copyButton)
        markupButton.frame = NSRect(x: 4, y: 4, width: 24, height: 24)
        markupButton.toolTip = "Mark Up Screenshot"
        markupButton.setAccessibilityLabel("Mark up \(capture.url.lastPathComponent)")
        addSubview(markupButton)
        trashButton.frame = NSRect(x: bounds.width - 28, y: 4, width: 24, height: 24)
        trashButton.toolTip = "Move to Trash"
        trashButton.setAccessibilityLabel("Move \(capture.url.lastPathComponent) to Trash")
        addSubview(trashButton)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func showPreview(_ image: CGImage?) {
        if let image {
            preview = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            isLong = GalleryView.isLongPreview(image)
        } else {
            previewFailed = true
            copyButton.isEnabled = false
            markupButton.isEnabled = false
            copyButton.setAccessibilityLabel("Screenshot preview unavailable")
        }
        needsDisplay = true
    }
    override var isFlipped: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func scrollWheel(with event: NSEvent) {
        enclosingScrollView?.scrollWheel(with: event)
    }
    override func mouseEntered(with event: NSEvent) { needsDisplay = true }
    override func mouseExited(with event: NSEvent) { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let well = NSRect(x: 0, y: 0, width: bounds.width, height: 116)
        let path = NSBezierPath(roundedRect: well.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.13).setFill()
        path.fill()
        let hover = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) && visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        (hover ? NSColor.appGreen : NSColor.separatorColor).setStroke()
        path.lineWidth = hover ? 2 : 0.5
        path.stroke()
        if let preview {
            let inset = well.insetBy(dx: 4, dy: 4)
            let scale = min(inset.width / preview.size.width, inset.height / preview.size.height)
            let size = NSSize(width: preview.size.width * scale, height: preview.size.height * scale)
            let rect = NSRect(x: inset.midX - size.width / 2, y: inset.midY - size.height / 2, width: size.width, height: size.height)
            preview.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            if isLong {
                // Mark it as the top of a longer image.
                let badge = NSRect(x: well.maxX - 30, y: well.maxY - 24, width: 22, height: 16)
                NSColor.black.withAlphaComponent(0.6).setFill()
                NSBezierPath(roundedRect: badge, xRadius: 8, yRadius: 8).fill()
                drawLabel("↕", in: badge.offsetBy(dx: 0, dy: 1), color: .white)
            }
        } else {
            let message = previewFailed ? "Can’t preview" : "Loading…"
            drawLabel(message, in: well, color: .secondaryLabelColor, centeredVertically: true)
        }
        drawLabel(Self.dateFormatter.string(from: capture.capturedAt), in: NSRect(x: 0, y: 120, width: bounds.width, height: 16), color: .secondaryLabelColor)
    }
    private func drawLabel(_ text: String, in rect: NSRect, color: NSColor, centeredVertically: Bool = false) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        var target = rect
        if centeredVertically { target.origin.y = rect.midY - 7; target.size.height = 16 }
        (text as NSString).draw(in: target, withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: color, .paragraphStyle: paragraph])
    }
}

@MainActor
final class GalleryView: NSView {
    static let width: CGFloat = 392
    let heading = NSView(frame: NSRect(x: 0, y: 0, width: GalleryView.width, height: 24))
    private let title = NSTextField(labelWithString: "Screenshots (0)")
    private let hint = NSTextField(labelWithString: "Click to copy  ·  ⌥ for original")
    private static let emptyMessage = "No screenshots in this folder"
    private let rowHeight: CGFloat = 144
    private let scroll = GalleryScrollView()
    private let document = FlippedView()
    private let empty = NSTextField(labelWithString: GalleryView.emptyMessage)
    private var tiles: [Int: CaptureTile] = [:]
    private let thumbnailQueue = DispatchQueue(label: "SnipGoat.thumbnails", qos: .userInitiated)
    private let cache = NSCache<NSString, CGImage>()
    private var captures: [RecentCapture] = []
    private var pendingTrash: Set<URL> = []
    private var gridHeight: CGFloat { CGFloat((captures.count + 1) / 2) * rowHeight + 12 }
    private var message: String?
    var onCopy: ((URL) -> Void)?
    var onMarkup: ((RecentCapture) -> Void)?
    var onTrash: ((RecentCapture) -> Void)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 330))
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.frame = NSRect(x: 14, y: 4, width: 194, height: 16)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .right
        hint.frame = NSRect(x: Self.width - 184, y: 4, width: 170, height: 16)
        hint.isHidden = true
        heading.addSubview(title)
        heading.addSubview(hint)
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)
        empty.alignment = .center
        empty.font = .systemFont(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        addSubview(empty)
        cache.totalCostLimit = 32 * 1024 * 1024
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func prepareHeight(screenHeight: CGFloat) {
        // Only call before menu tracking starts. Contents may change while tracking,
        // but the outer view must retain the same dimensions until the next open.
        let content = captures.isEmpty ? 110 : gridHeight
        // Reserve room for all three capture commands above the gallery on short displays.
        frame.size.height = max(48, min(content, 330, screenHeight - 224))
        layoutGallery(at: scroll.contentView.bounds.minY)
    }

    func update(_ captures: [RecentCapture], error: String?, preservePosition: Bool = true) {
        guard self.captures != captures || message != error else { return }
        // Stay at the newest captures at the top. Further down, keep the same row in
        // view when a refresh inserts or removes screenshots above it.
        var y = preservePosition ? scroll.contentView.bounds.minY : 0
        let anchorIndex = Int(y / rowHeight) * 2
        if y > 0, self.captures.indices.contains(anchorIndex) {
            let anchor = self.captures[anchorIndex].url
            if let index = captures.firstIndex(where: { $0.url == anchor }) {
                y = CGFloat(index / 2) * rowHeight + y.truncatingRemainder(dividingBy: rowHeight)
            }
        }
        self.captures = captures
        message = error
        title.stringValue = error == nil ? "Screenshots (\(captures.count.formatted()))" : "Screenshots"
        hint.isHidden = captures.isEmpty
        empty.stringValue = error ?? Self.emptyMessage
        layoutGallery(at: y)
    }

    private func layoutGallery(at y: CGFloat) {
        document.frame = NSRect(x: 0, y: 0, width: Self.width, height: max(bounds.height, gridHeight))
        let maxY = max(0, document.bounds.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(maxY, max(0, y))))
        scroll.reflectScrolledClipView(scroll.contentView)
        layoutEmpty()
        updateVisibleTiles()
    }

    override func layout() {
        super.layout()
        layoutEmpty()
    }
    private func layoutEmpty() {
        empty.frame = NSRect(x: 10, y: bounds.midY - 9, width: bounds.width - 20, height: 18)
        empty.isHidden = !captures.isEmpty
        scroll.isHidden = captures.isEmpty
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { updateVisibleTiles() }
    }
    @objc private func scrolled() {
        updateVisibleTiles()
        for tile in tiles.values {
            tile.needsDisplay = true
            tile.trashButton.needsDisplay = true
            tile.markupButton.needsDisplay = true
        }
    }
    @objc private func copyTile(_ sender: NSButton) {
        guard let tile = sender.superview as? CaptureTile, tile.superview === document, !tile.isTrashing else { return }
        onCopy?(tile.capture.url)
    }

    @objc private func markUpTile(_ sender: NSButton) {
        guard let tile = sender.superview as? CaptureTile, tile.superview === document, !tile.isTrashing else { return }
        onMarkup?(tile.capture)
    }

    @objc private func trashTile(_ sender: NSButton) {
        guard let onTrash, let tile = sender.superview as? CaptureTile, tile.superview === document,
              pendingTrash.insert(tile.capture.url).inserted else { return }
        tile.isTrashing = true
        onTrash(tile.capture)
    }

    func finishTrash(_ capture: RecentCapture, moved: Bool) {
        pendingTrash.remove(capture.url)
        // Scrolling or another removal may already have put a different image in this slot.
        if moved, let index = captures.firstIndex(of: capture) {
            var remaining = captures
            remaining.remove(at: index)
            update(remaining, error: message)
        } else {
            for tile in tiles.values where tile.capture.url == capture.url { tile.isTrashing = false }
        }
    }

    /// Proportions of the preview well, which a long capture's preview is cropped to.
    private nonisolated static let wellAspect: CGFloat = 168.0 / 108.0

    nonisolated static func isLongPreview(_ image: CGImage) -> Bool {
        image.height > 0 && abs(CGFloat(image.width) / CGFloat(image.height) - wellAspect) < 0.02
    }

    /// A normal capture is scaled to fit. A very tall one (a scrolling capture) would shrink to an
    /// unrecognisable sliver, so its preview is the top of the image at a readable size instead.
    nonisolated static func thumbnail(from source: CGImageSource, artwork: Markup = Markup()) -> CGImage? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let long = width > 0 && height > width * 3
        let maxSize = long ? min(8192, 352 * height / width) : 352
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { return nil }
        let visible = min(image.height, Int((CGFloat(image.width) / wellAspect).rounded()))
        let preview = long ? image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: visible)) ?? image : image
        guard !artwork.isEmpty, width > 0, height > 0 else { return preview }
        let size = Markup.canvasSize(pixels: CGSize(width: width, height: height))
        return try? artwork.render(over: preview, size: size, topCrop: long)
    }

    // The scroll bar spans the whole folder, but only visible rows and one more
    // on each side need buttons, tracking areas or thumbnail requests.
    private func updateVisibleTiles() {
        let visible = scroll.contentView.bounds.insetBy(dx: 0, dy: -rowHeight)
        let first = max(0, Int(visible.minY / rowHeight)) * 2
        let end = max(0, Int(ceil(visible.maxY / rowHeight))) * 2
        let range = (first..<end).clamped(to: captures.indices)
        for (index, tile) in tiles where !range.contains(index) || tile.capture != captures[index] {
            tile.removeFromSuperview()
            tiles.removeValue(forKey: index)
        }
        for index in range where tiles[index] == nil {
            let frame = NSRect(x: 14 + CGFloat(index % 2) * 188, y: 6 + CGFloat(index / 2) * rowHeight, width: 176, height: 136)
            let tile = CaptureTile(capture: captures[index], frame: frame)
            tile.isTrashing = pendingTrash.contains(tile.capture.url)
            tile.copyButton.target = self
            tile.copyButton.action = #selector(copyTile(_:))
            tile.markupButton.target = self
            tile.markupButton.action = #selector(markUpTile(_:))
            tile.trashButton.target = self
            tile.trashButton.action = #selector(trashTile(_:))
            tiles[index] = tile
            // Keep accessibility traversal in reading order even when scrolling upward.
            let previous = tiles[index - 1]
            document.addSubview(tile, positioned: previous == nil ? .below : .above, relativeTo: previous)
            loadThumbnail(for: tile)
        }
    }

    private func loadThumbnail(for tile: CaptureTile) {
        let capture = tile.capture
        let revision = capture.attributesModifiedAt ?? capture.modifiedAt
        let key = "\(capture.url.path)|\(revision.timeIntervalSince1970)|\(capture.size)|\(capture.fileIdentifier?.base64EncodedString() ?? "")"
        if let image = cache.object(forKey: key as NSString) {
            tile.showPreview(image)
            return
        }
        thumbnailQueue.async { [weak self, weak tile] in
            // Rapid scrolling can discard a row before its turn to decode.
            guard tile != nil else { return }
            let source = CGImageSourceCreateWithURL(capture.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            let artwork = (try? MarkupStore.load(from: capture.url)) ?? Markup()
            let image = source.flatMap { GalleryView.thumbnail(from: $0, artwork: artwork) }
            RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self, weak tile] in
                MainActor.assumeIsolated {
                    guard let self, let tile, tile.superview === self.document else { return }
                    if let image {
                        self.cache.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
                    }
                    tile.showPreview(image)
                }
            }
        }
    }
}
