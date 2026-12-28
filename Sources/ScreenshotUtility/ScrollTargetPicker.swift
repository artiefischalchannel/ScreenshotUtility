import AppKit

/// Full-screen overlay for choosing what to capture: hover highlights the scrolling area under the
/// pointer (or the whole window when the app does not describe its scrolling areas), a click picks
/// it, and a drag picks an exact rectangle inside a window.
@MainActor
final class ScrollTargetPicker: PickerInput {
    struct Candidate {
        let id: CGWindowID
        let pid: pid_t
        let app: String
        let frame: CGRect
    }

    private let overlay = CaptureOverlay()
    private var candidates: [Candidate] = []
    private var completion: ((ScrollTarget?) -> Void)?
    private let lookupQueue = DispatchQueue(label: "SnipGoat.accessibility", qos: .userInteractive)
    private var lookupBusy = false
    private var lookupPending: CGPoint?
    private var hovered: Candidate?
    private var hoveredArea: CGRect?
    private var dragOrigin: CGPoint?
    private var dragBox: OutlinedBox?
    /// Shown in place of the usual hint after a drag that could not be used.
    private var note: String?
    private let legacyScrollBars = NSScroller.preferredScrollerStyle == .legacy

    var isActive: Bool { completion != nil }

    func begin(completion: @escaping (ScrollTarget?) -> Void) {
        self.completion = completion
        candidates = Self.windows()
        overlay.show(for: self)
        hover(at: CaptureOverlay.pointer())
    }

    func cancel() {
        finish(nil)
    }

    func rightMouseDown(at point: CGPoint) { cancel() }

    // MARK: Geometry

    private static func windows() -> [Candidate] {
        let own = getpid()
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width >= 160, frame.height >= 120 else { return nil }
            return Candidate(id: id, pid: pid, app: info[kCGWindowOwnerName as String] as? String ?? "This app", frame: frame)
        }
    }

    // MARK: Interaction (called by the overlay views)

    func hover(at point: CGPoint) {
        guard dragOrigin == nil else { return }
        let window = candidates.first { $0.frame.contains(point) }
        if window?.id != hovered?.id || !(hoveredArea?.contains(point) ?? true) { hoveredArea = nil }
        hovered = window
        redraw()
        guard window != nil else { return }
        lookupPending = point
        runLookup()
    }

    private func runLookup() {
        guard !lookupBusy, let point = lookupPending, let window = candidates.first(where: { $0.frame.contains(point) }) else { return }
        lookupPending = nil
        lookupBusy = true
        let pid = window.pid, frame = window.frame, id = window.id, legacy = legacyScrollBars
        lookupQueue.async {
            let area = AXLookup.scrollArea(pid: pid, point: point, windowFrame: frame, legacyScrollBars: legacy)?.frame
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.lookupBusy = false
                    if self.isActive, self.dragOrigin == nil, self.hovered?.id == id, self.lookupPending == nil || area?.contains(self.lookupPending!) == true {
                        self.hoveredArea = area
                        self.redraw()
                    }
                    self.runLookup()
                }
            }
        }
    }

    /// The window an outlined box belongs to: the frontmost one under the middle of the box, or
    /// failing that the one the box overlaps most. `frames` are in front-to-back order.
    nonisolated static func windowIndex(forBox box: CGRect, frames: [CGRect]) -> Int? {
        let middle = CGPoint(x: box.midX, y: box.midY)
        if let index = frames.firstIndex(where: { $0.contains(middle) }) { return index }
        var best: (index: Int, area: CGFloat)?
        for (index, frame) in frames.enumerated() {
            let overlap = frame.intersection(box)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }

    /// A box finished with a secondary click uses the same clipping and scrolling point as a drag
    /// in the scrolling picker. Only look up other windows once scrolling has been requested.
    struct OutlinedBox {
        let window: Candidate?
        let rect: CGRect

        init(_ box: CGRect, candidates: [Candidate]) {
            let index = ScrollTargetPicker.windowIndex(forBox: box, frames: candidates.map(\.frame))
            window = index.map { candidates[$0] }
            rect = window.map { box.intersection($0.frame) } ?? box
        }

        var target: ScrollTarget? {
            guard let window, rect.width >= 80, rect.height >= 80 else { return nil }
            // Aim low, where each section is later overwritten by the next one.
            return ScrollTarget(windowID: window.id, pid: window.pid, appName: window.app, windowFrame: window.frame,
                                region: rect.integral, scrollPoint: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.8))
        }

        var retryHint: String {
            window == nil ? "Place the box over a window" : "Choose a larger scrolling area"
        }
    }

    static func outlinedBox(_ rect: CGRect) -> OutlinedBox {
        OutlinedBox(rect, candidates: windows())
    }

    func mouseDown(at point: CGPoint) {
        dragOrigin = point
        dragBox = nil
        note = nil
    }

    /// A drag can start anywhere, including outside the window, as when drawing around something.
    func mouseDragged(to point: CGPoint) {
        guard let origin = dragOrigin else { return }
        let box = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y), width: abs(point.x - origin.x), height: abs(point.y - origin.y))
        dragBox = box.width > 6 || box.height > 6 ? OutlinedBox(box, candidates: candidates) : nil
        redraw()
    }

    func mouseUp(at point: CGPoint) {
        guard dragOrigin != nil else { return }
        let box = dragBox
        dragOrigin = nil
        dragBox = nil
        if let box {
            guard let target = box.target else {
                note = box.retryHint
                return hover(at: point)
            }
            return finish(target)
        }
        // A plain click: take what is highlighted. A click on the menu bar or the desktop backs out.
        guard let window = candidates.first(where: { $0.frame.contains(point) }) else { return finish(nil) }
        let area = hovered?.id == window.id ? hoveredArea : nil
        let region = area ?? window.frame
        let aim = area == nil
            ? point
            : CGPoint(x: min(max(point.x, region.minX + 12), region.maxX - 12), y: region.minY + region.height * 0.8)
        finish(ScrollTarget(windowID: window.id, pid: window.pid, appName: window.app, windowFrame: window.frame, region: region, scrollPoint: aim))
    }

    private func finish(_ target: ScrollTarget?) {
        guard let completion else { return }
        self.completion = nil
        overlay.hide()
        hovered = nil
        hoveredArea = nil
        lookupPending = nil
        dragOrigin = nil
        dragBox = nil
        note = nil
        completion(target)
    }

    private func redraw() {
        if let dragBox {
            let caption = dragBox.window.map { "Release to capture this part of \($0.app)" } ?? "Outline part of a window"
            overlay.draw(highlight: dragBox.rect, selecting: true, caption: caption,
                         hint: "Release to start scrolling capture  ·  Esc to cancel")
        } else {
            let caption = hovered.map { hoveredArea != nil ? "\($0.app) — click to capture this area" : "\($0.app) — click to capture this window" }
            overlay.draw(highlight: hoveredArea ?? hovered?.frame, selecting: false, caption: caption,
                         hint: note ?? "Click to capture  ·  or drag around what you want  ·  Esc to cancel")
        }
    }
}
