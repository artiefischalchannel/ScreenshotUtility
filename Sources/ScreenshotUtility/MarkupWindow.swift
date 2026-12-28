import AppKit
import ImageIO

private final class MarkupClipView: NSClipView {
    override var isFlipped: Bool { true }
    override func rightMouseDown(with event: NSEvent) {
        documentView?.rightMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        // The centered document can leave blank margins in the clip view.
        if let canvas = documentView as? MarkupCanvas, canvas.selection != nil {
            canvas.deselect()
        } else { super.mouseDown(with: event) }
    }

    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var result = super.constrainBoundsRect(proposed)
        guard let document = documentView else { return result }
        if result.width > document.frame.width { result.origin.x = (document.frame.width - result.width) / 2 }
        if result.height > document.frame.height { result.origin.y = (document.frame.height - result.height) / 2 }
        return result
    }
}

private final class MarkupEditorWindow: NSWindow {
    // This is a menu bar app with no main Edit menu to dispatch standard shortcuts.
    var shortcut: ((String, Bool) -> Bool)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.contains(.command), !flags.contains(.control),
              let key = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        if key == "w" { performClose(nil); return true }
        if let field = firstResponder as? NSTextView, !flags.contains(.option) {
            switch key {
            case "a": field.selectAll(nil)
            case "x": field.cut(nil)
            case "c": field.copy(nil)
            case "v": field.pasteAsPlainText(nil)
            case "z":
                if flags.contains(.shift) { field.undoManager?.redo() } else { field.undoManager?.undo() }
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        if shortcut?(key, flags.contains(.shift) || flags.contains(.option)) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class MarkupWindowController: NSWindowController, NSWindowDelegate {
    let canvas: MarkupCanvas
    let capture: RecentCapture
    private let originalData: Data
    var onSave: (() -> Void)?
    var onClose: (() -> Void)?
    private let scroll = NSScrollView()
    private let toolbar = MarkupToolbar()
    private static let correctionKey = "SnipGoat.shapeCorrection"
    private static let joinKey = "SnipGoat.joinFreehand"
    private let hint = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private var saved: Markup
    private var saveTimer: Timer?
    private var saveIssue: String?
    private var copyTimer: Timer?

    init(capture: RecentCapture) throws {
        self.capture = capture
        let artwork = try MarkupStore.load(from: capture.url)
        saved = artwork
        originalData = try Data(contentsOf: capture.url)
        guard let source = CGImageSourceCreateWithData(originalData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        canvas = MarkupCanvas(image: image, artwork: artwork)
        canvas.joinFreehand = UserDefaults.standard.bool(forKey: Self.joinKey)
        if let raw = UserDefaults.standard.object(forKey: Self.correctionKey) as? Int,
           let preference = ShapeCorrection(rawValue: raw) {
            canvas.setCorrection(preference)
        }
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1100, height: 800)
        let size = NSSize(width: min(screen.width - 50, max(860, canvas.frame.width + 24)),
                          height: min(screen.height - 75, max(460, canvas.frame.height + 116)))
        let window = MarkupEditorWindow(contentRect: NSRect(origin: .zero, size: size),
                                        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.title = "\(AppIdentity.name) Markup"
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true
        window.contentMinSize = NSSize(width: 650, height: 300)
        super.init(window: window)
        window.delegate = self
        window.shortcut = { [weak self] key, alternate in
            guard let self else { return false }
            switch key {
            case "c": self.copyImage(original: alternate)
            case "z": if alternate { self.canvas.redoChange() } else { self.canvas.undoChange() }
            default: return false
            }
            return true
        }
        configureContent(window.contentView!)
        canvas.onChange = { [weak self] in self?.contentChanged() }
        refresh()
        window.center()
        window.makeFirstResponder(canvas)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configureContent(_ root: NSView) {
        let backdrop = MarkupBackdrop()
        func bind(_ control: NSControl, _ action: Selector, _ help: String? = nil) {
            control.target = self
            control.action = action
            if let help { control.toolTip = help }
        }
        bind(toolbar.pin, #selector(choosePin))
        bind(toolbar.freehand, #selector(chooseFreehand))
        bind(toolbar.connectDots, #selector(chooseConnectDots))
        bind(toolbar.addComment, #selector(addComment))
        bind(toolbar.slider, #selector(changeCorrection))
        bind(toolbar.join, #selector(changeJoin), "Join nearby lines")
        bind(toolbar.stepBack, #selector(undoEdit))
        bind(toolbar.stepForward, #selector(redoEdit))
        bind(toolbar.remove, #selector(removeEdit))
        bind(toolbar.clear, #selector(clearEdits))
        bind(toolbar.original, #selector(copyOriginal), "⌥⌘C")
        bind(toolbar.copy, #selector(copyResult), "⌘C")
        scroll.contentView = MarkupClipView()
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = canvas
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.1
        scroll.maxMagnification = 5
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.font = .systemFont(ofSize: 12, weight: .medium)
        status.alignment = .right
        for view in [backdrop, scroll, toolbar, hint, status] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 4),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: MarkupToolbar.height),
            scroll.topAnchor.constraint(equalTo: toolbar.topAnchor, constant: MarkupToolbar.barHeight),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -34),
            hint.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            hint.centerYAnchor.constraint(equalTo: root.bottomAnchor, constant: -17),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: status.leadingAnchor, constant: -10),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            status.centerYAnchor.constraint(equalTo: hint.centerYAnchor)
        ])
        root.layoutSubtreeIfNeeded()
        var scale = min(1, (scroll.contentSize.width - 12) / canvas.frame.width)
        if canvas.imageRect.height < canvas.imageRect.width * 1.5 {
            scale = min(scale, (scroll.contentSize.height - 12) / canvas.frame.height)
        }
        scroll.magnification = max(scroll.minMagnification, scale)
        let clip = scroll.contentView
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: .zero, size: clip.bounds.size)).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func refresh() {
        toolbar.pin.chosen = canvas.tool == .pin
        toolbar.freehand.chosen = canvas.tool == .freehand
        toolbar.connectDots.chosen = canvas.tool == .connectDots
        if case .stroke = canvas.selection {
            toolbar.addComment.isEnabled = true
        } else {
            toolbar.addComment.isEnabled = false
        }
        let count = canvas.dots.count
        toolbar.canShowOptions = canvas.showsCorrection || (canvas.selection == nil && count == 0)
        toolbar.slider.level = canvas.visibleCorrection
        toolbar.join.state = canvas.joinFreehand ? .on : .off
        toolbar.stepBack.isEnabled = canvas.canUndo
        toolbar.stepForward.isEnabled = canvas.canRedo
        toolbar.remove.isEnabled = canvas.selection != nil || count > 0
        toolbar.remove.toolTip = count > 0 ? "Remove last point" : "Remove"
        toolbar.clear.isEnabled = !canvas.artwork.isEmpty || count > 0
        if let message = canvas.microphone?.hint {
            hint.stringValue = message
        } else if canvas.isEditing {
            hint.stringValue = "Return to finish  ·  Shift-Return for a new line"
        } else if case .stroke = canvas.selection {
            hint.stringValue = "Double-click to comment"
        } else if case .pin = canvas.selection {
            hint.stringValue = "Drag the dot or note to move it"
        } else if count > 0 {
            hint.stringValue = count == 1 ? "Esc to cancel" : "Return or right-click to finish"
        } else if canvas.tool == .freehand {
            hint.stringValue = "Hover over Freehand for settings"
        } else {
            hint.stringValue = "Right-click to switch tools"
        }
        if copyTimer == nil || saveIssue != nil {
            status.textColor = saveIssue == nil ? .secondaryLabelColor : .systemRed
            if saveIssue != nil { status.stringValue = "Couldn’t save" }
            else if count > 0 { status.stringValue = "Drawing…" }
            else { status.stringValue = saved == canvas.artwork ? "Saved" : "Saving…" }
            status.toolTip = saveIssue
        }
    }

    private func contentChanged() {
        saveTimer?.invalidate()
        if saved != canvas.artwork {
            // Coalesce keystrokes. A drag or stroke is a single edit on mouse-up.
            if canvas.isEditing {
                saveTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { _ = self?.saveNow() }
                }
            } else {
                saveNow()
            }
        } else { saveIssue = nil }
        refresh()
    }

    @discardableResult
    func saveNow() -> Bool {
        saveTimer?.invalidate()
        saveTimer = nil
        if saved != canvas.artwork {
            do {
                try MarkupStore.save(canvas.artwork, for: capture)
                saved = canvas.artwork
                saveIssue = nil
                onSave?()
            } catch {
                saveIssue = error.localizedDescription
            }
        }
        refresh()
        return saveIssue == nil
    }

    @objc private func choosePin() {
        toolbar.hideOptions()
        canvas.choose(.pin)
    }
    @objc private func chooseFreehand() {
        // Opening settings again should keep the last stroke adjustable.
        if canvas.tool != .freehand || !canvas.showsCorrection { canvas.choose(.freehand) }
        toolbar.showOptions()
    }
    @objc private func chooseConnectDots() {
        toolbar.hideOptions()
        canvas.choose(.connectDots)
    }
    @objc private func addComment() { canvas.addComment() }
    @objc private func changeJoin() {
        canvas.joinFreehand = toolbar.join.state == .on
        UserDefaults.standard.set(canvas.joinFreehand, forKey: Self.joinKey)
        window?.makeFirstResponder(canvas)
    }
    @objc private func changeCorrection() {
        let level = toolbar.slider.level
        canvas.setCorrection(level, previewOnly: toolbar.slider.isSliding)
        if toolbar.slider.isSliding {
            refresh()
            return
        }
        if canvas.selection == nil {
            UserDefaults.standard.set(level.rawValue, forKey: Self.correctionKey)
        }
    }
    @objc private func undoEdit() { canvas.undoChange() }
    @objc private func redoEdit() { canvas.redoChange() }
    @objc private func removeEdit() { canvas.removeSelection() }
    @objc private func clearEdits() { canvas.clear() }
    @objc private func copyOriginal() { copyImage(original: true) }
    @objc private func copyResult() { copyImage(original: false) }

    private func copyImage(original: Bool) {
        if canvas.microphone?.stop(then: { [weak self] in self?.copyImage(original: original) }) == true { return }
        canvas.finishEditing()
        if !original { canvas.finishDots() }
        do {
            try ImageClipboard.copyPNG(originalData, artwork: original ? Markup() : canvas.artwork)
            copyTimer?.invalidate()
            if saveIssue == nil {
                status.stringValue = original ? "Original copied" : "Copied"
                status.textColor = .systemGreen
                copyTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.copyTimer = nil; self?.refresh() }
                }
            }
        } catch {
            if let window { NSAlert(error: error).beginSheetModal(for: window) }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        canvas.joinFreehand = UserDefaults.standard.bool(forKey: Self.joinKey)
        toolbar.join.state = canvas.joinFreehand ? .on : .off
    }

    func windowDidResignKey(_ notification: Notification) {
        canvas.microphone?.stopOnFocusLoss()
        toolbar.hideOptions()
        saveNow()
    }
    @discardableResult
    func saveBeforeClosing() -> Bool {
        canvas.finishEditing()
        canvas.finishDots()
        return saveNow()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if canvas.microphone?.stop(then: { [weak sender] in sender?.performClose(nil) }) == true { return false }
        if saveBeforeClosing() { return true }
        let alert = NSAlert()
        alert.messageText = "Close without saving your markup?"
        alert.informativeText = saveIssue ?? "You can still copy the marked-up image."
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
    func windowWillClose(_ notification: Notification) {
        canvas.microphone?.cancel()
        saveTimer?.invalidate()
        copyTimer?.invalidate()
        onClose?()
    }
}
