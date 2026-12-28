import AppKit

/// Both gestures start with the same press. A few points of trackpad movement on
/// release should leave the first corner in place, not take a tiny screenshot.
struct SelectionGesture {
    enum SecondaryClick: Equatable {
        case fullScreen(at: CGPoint)
        case scrolling(CGRect)
    }

    private static let dragThreshold: CGFloat = 5
    private(set) var anchor: CGPoint?
    private(set) var box: CGRect?
    private(set) var waitingForClick = false

    mutating func mouseDown(at point: CGPoint) -> CGRect? {
        if waitingForClick {
            // Commit the exact second press, even if the pointer moves as the user lets go.
            return rectangle(to: point)
        }
        anchor = point
        return nil
    }

    mutating func secondaryClick(at point: CGPoint) -> SecondaryClick? {
        // The first corner, even if the box has no area yet, rules out a full-screen capture.
        guard anchor != nil else { return .fullScreen(at: point) }
        guard waitingForClick else { return nil }
        move(to: point)
        return box.map(SecondaryClick.scrolling)
    }

    mutating func move(to point: CGPoint) {
        box = waitingForClick || isDrag(to: point) ? rectangle(to: point) : nil
    }

    mutating func mouseUp(at point: CGPoint) -> CGRect? {
        guard anchor != nil, !waitingForClick else { return nil }
        if isDrag(to: point), let rect = rectangle(to: point) {
            return rect
        }
        box = nil
        waitingForClick = true
        return nil
    }

    private func isDrag(to point: CGPoint) -> Bool {
        guard let anchor else { return false }
        return max(abs(point.x - anchor.x), abs(point.y - anchor.y)) > Self.dragThreshold
    }

    private func rectangle(to point: CGPoint) -> CGRect? {
        guard let anchor else { return nil }
        let rect = CGRect(x: min(anchor.x, point.x), y: min(anchor.y, point.y),
                          width: abs(point.x - anchor.x), height: abs(point.y - anchor.y))
        return rect.isEmpty ? nil : rect.integral
    }
}

@MainActor
final class SelectionPicker: PickerInput {
    enum Choice {
        case image(CGRect)
        case scrolling(ScrollTarget)
    }

    private let overlay = CaptureOverlay()
    private var gesture = SelectionGesture()
    private var completion: ((Choice?) -> Void)?

    func begin(completion: @escaping (Choice?) -> Void) {
        self.completion = completion
        overlay.show(for: self, allowScrollBeforeClick: true)
        redraw()
    }

    func cancel() { finish(nil) }

    func hover(at point: CGPoint) {
        guard gesture.waitingForClick else { return }
        gesture.move(to: point)
        redraw()
    }

    func mouseDown(at point: CGPoint) {
        if let rect = gesture.mouseDown(at: point) { return finish(.image(rect)) }
        redraw()
    }

    func rightMouseDown(at point: CGPoint) {
        switch gesture.secondaryClick(at: point) {
        case .fullScreen(let location):
            guard let screen = CaptureOverlay.fullScreen(at: location) else { return cancel() }
            finish(.image(screen))
        case .scrolling(let rect):
            let box = ScrollTargetPicker.outlinedBox(rect)
            guard let target = box.target else { return redraw(retry: box.retryHint) }
            finish(.scrolling(target))
        case nil:
            if gesture.waitingForClick { redraw(retry: "Move to the opposite corner") }
        }
    }

    func mouseDragged(to point: CGPoint) {
        gesture.move(to: point)
        redraw()
    }

    func mouseUp(at point: CGPoint) {
        if let rect = gesture.mouseUp(at: point) { return finish(.image(rect)) }
        redraw()
    }

    private func redraw(retry: String? = nil) {
        let hint: String
        if let retry {
            hint = "\(retry)  ·  Right-click to scroll  ·  Esc to cancel"
        } else if gesture.waitingForClick {
            hint = "Click to capture  ·  Right-click to scroll  ·  Esc to cancel"
        } else if gesture.box != nil {
            hint = "Release to capture  ·  Esc to cancel"
        } else {
            hint = "Click two corners or drag  ·  Right-click for full screen  ·  Esc to cancel"
        }
        overlay.draw(highlight: gesture.box, selecting: gesture.anchor != nil, anchor: gesture.anchor, hint: hint)
    }

    private func finish(_ choice: Choice?) {
        guard let completion else { return }
        self.completion = nil
        gesture = SelectionGesture()
        overlay.hide()
        completion(choice)
    }
}
