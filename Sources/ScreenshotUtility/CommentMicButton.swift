import AppKit

/// Exists only in the active bubble. Provisional words are drawn over the
/// editor so autosave and the text view's undo history see just one insertion.
@MainActor
final class CommentMicButton: NSButton {
    typealias Factory = () -> any CommentDictating
    private enum Phase { case idle, starting, listening, finishing }
    private let makeSession: Factory
    private weak var field: NSTextView?
    private var session: (any CommentDictating)?
    private var range = NSRange()
    private var partial = ""
    private var afterStop: (() -> Void)?
    private var hovering = false
    private var phase: Phase = .idle
    private(set) var hint: String?
    private(set) var isInserting = false
    var onChange: (() -> Void)?

    var isActive: Bool { session != nil }
    var placeholder: String? {
        switch phase {
        case .idle: nil
        case .starting: "Starting…"
        case .listening: "Listening…"
        case .finishing: "Finishing…"
        }
    }
    var preview: String? {
        guard isActive, let field else { return nil }
        if partial.isEmpty { return field.string }
        return (field.string as NSString).replacingCharacters(in: range, with: insertion(partial))
    }

    init(field: NSTextView, makeSession: @escaping Factory) {
        self.field = field
        self.makeSession = makeSession
        super.init(frame: .zero)
        isBordered = false
        refusesFirstResponder = true
        target = self
        action = #selector(toggle)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        show(.idle)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func insertion(_ text: String) -> String {
        let source = (field?.string ?? "") as NSString
        let left = source.substring(to: range.location).last
        let right = source.substring(from: NSMaxRange(range)).first
        // A whole utterance often has a trailing period, even when dictated
        // into the middle of a sentence that already has punctuation.
        var text = text
        if text.count > 1, text.last == ".", let right, ".,!?".contains(right) { text.removeLast() }
        let spaceBefore = left.map { !$0.isWhitespace && !"([{".contains($0) } == true
            && text.first.map { !".,!?)]}".contains($0) } == true
        let spaceAfter = right.map { !$0.isWhitespace && !".,!?)]}".contains($0) } == true
        return (spaceBefore ? " " : "") + text + (spaceAfter ? " " : "")
    }

    private func show(_ phase: Phase, hint: String? = nil) {
        self.phase = phase
        self.hint = hint
        let label = switch phase {
        case .idle: "Dictate comment"
        case .starting, .finishing: "Cancel dictation"
        case .listening: "Stop dictation"
        }
        toolTip = label
        setAccessibilityLabel(label)
        needsDisplay = true
        onChange?()
    }

    @objc private func toggle() {
        guard let field else { return }
        switch phase {
        case .idle:
            let take = makeSession()
            session = take
            range = field.selectedRange()
            window?.makeFirstResponder(superview)
            field.isHidden = true
            show(.starting, hint: "Starting microphone…")
            take.start { [weak self, weak take] event in
                guard let self, let take, self.session === take else { return }
                switch event {
                case .preparingLanguage:
                    self.show(.starting, hint: "Preparing Apple speech files…")
                case .listening:
                    self.show(.listening, hint: "Listening…   Return to finish  ·  Esc to cancel")
                case .finishing:
                    self.show(.finishing, hint: "Finishing dictation…")
                case .preview(let text):
                    self.partial = text
                    self.onChange?()
                case .finished(let text):
                    let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.end(text: result.isEmpty ? self.partial : result,
                             hint: result.isEmpty && self.partial.isEmpty ? "No speech detected. Try again." : nil)
                case .failed(let message):
                    self.end(text: self.partial, hint: message)
                }
            }
        case .listening: _ = stop()
        case .starting, .finishing: cancel()
        }
    }

    /// Allow Return, clicking away or Copy to wait for the last spoken words.
    @discardableResult
    func stop(then action: (() -> Void)? = nil) -> Bool {
        guard let session else { return false }
        if phase == .starting {
            cancel()
            return false
        }
        if let action { afterStop = action }
        if phase == .listening { session.stop() }
        return true
    }

    func stopOnFocusLoss() {
        // The permission dialog itself may temporarily take focus.
        if phase == .listening { stop() }
    }

    func clearHint() {
        if !isActive { hint = nil }
    }

    func cancel(keepPreview: Bool = false) {
        guard let take = session else { return }
        afterStop = nil
        session = nil
        take.cancel()
        end(text: keepPreview ? partial : "")
    }

    private func end(text: String, hint: String? = nil) {
        let action = afterStop
        afterStop = nil
        session = nil
        partial = ""
        field?.isHidden = false
        if let field {
            window?.makeFirstResponder(field)
            field.setSelectedRange(range)
            if !text.isEmpty {
                let replacement = insertion(text)
                let expected = (field.string as NSString).replacingCharacters(in: range, with: replacement)
                field.breakUndoCoalescing()
                isInserting = true
                field.insertText(replacement, replacementRange: range)
                isInserting = false
                field.breakUndoCoalescing()
                if field.string != expected {
                    show(.idle, hint: "That comment is too long. Try a shorter note.")
                    return
                }
            }
        }
        show(.idle, hint: hint)
        if hint == nil { action?() }
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.arrow.set()
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let active = phase != .idle
        let tint = active ? NSColor(srgbRed: 0.85, green: 0.16, blue: 0.15, alpha: 1)
                          : NSColor(srgbRed: 0.06, green: 0.46, blue: 0.25, alpha: 1)
        tint.withAlphaComponent(isHighlighted ? 0.22 : hovering ? 0.15 : 0.08).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        let symbol = switch phase {
        case .idle: "mic.fill"
        case .starting, .finishing: "ellipsis"
        case .listening: "stop.fill"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                .applying(.init(paletteColors: [tint])))
        guard let image else { return }
        image.draw(in: NSRect(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2,
                              width: image.size.width, height: image.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
