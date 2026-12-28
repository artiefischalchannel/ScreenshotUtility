import AppKit
import Darwin
import ImageIO
import Testing
@testable import ScreenshotUtility

@MainActor
struct MarkupTests {
    // The fitted canvas can be at fractional zoom. Converting a window event
    // back into image coordinates can introduce sub-pixel rounding.
    private func near(_ a: CGPoint, _ b: CGPoint) -> Bool {
        hypot(a.x - b.x, a.y - b.y) < 0.0001
    }

    @MainActor private struct Pointer {
        let canvas: MarkupCanvas

        func event(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: canvas.window!.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }

        func hover(_ p: CGPoint) { canvas.mouseMoved(with: event(.mouseMoved, p)) }
        func click(_ p: CGPoint) {
            canvas.mouseDown(with: event(.leftMouseDown, p))
            canvas.mouseUp(with: event(.leftMouseUp, p))
        }
        func doubleClick(_ p: CGPoint) {
            click(p)
            canvas.mouseDown(with: event(.leftMouseDown, p, clicks: 2))
            canvas.mouseUp(with: event(.leftMouseUp, p, clicks: 2))
        }
        func secondaryClick() { canvas.rightMouseDown(with: event(.rightMouseDown, CGPoint(x: 200, y: 250))) }
        func drag(_ start: CGPoint, to end: CGPoint) {
            canvas.mouseDown(with: event(.leftMouseDown, start))
            canvas.mouseDragged(with: event(.leftMouseDragged, end))
            canvas.mouseUp(with: event(.leftMouseUp, end))
        }
        func key(_ code: UInt16, _ characters: String) {
            canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: canvas.window!.windowNumber, context: nil, characters: characters,
                                                   charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
        }
        func escape() { key(53, "\u{1b}") }
        func enter() { key(36, "\r") }
        func delete() { key(51, "\u{7f}") }
    }

    @Test func secondaryClickCyclesToolsAndFinishesOnlyTheCurrentDotsDraft() throws {
        try withCapture { capture, _ in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas, pointer = Pointer(canvas: canvas)
            #expect(canvas.tool == .pin)
            pointer.secondaryClick()
            #expect(canvas.tool == .freehand && canvas.showsCorrection)
            pointer.secondaryClick()
            #expect(canvas.tool == .connectDots && !canvas.showsCorrection)
            let a = CGPoint(x: 120, y: 140), b = CGPoint(x: 355, y: 190)
            pointer.click(a)
            pointer.secondaryClick()
            #expect(canvas.tool == .connectDots && canvas.dots.isEmpty && canvas.artwork.isEmpty)
            pointer.click(a)
            pointer.click(b)
            pointer.secondaryClick()
            #expect(canvas.tool == .connectDots && canvas.dots.isEmpty)
            #expect(canvas.artwork.isConnectedStroke(0) && canvas.artwork.strokes[0].count == 2)
            pointer.click(CGPoint(x: 100, y: 310))
            pointer.click(CGPoint(x: 600, y: 310))
            pointer.click(CGPoint(x: 300, y: 500))
            pointer.secondaryClick()
            #expect(canvas.artwork.strokes[1].count == 4)
            #expect(canvas.artwork.strokes[1].first == canvas.artwork.strokes[1].last)
            pointer.secondaryClick()
            #expect(canvas.tool == .pin && canvas.artwork.pins.isEmpty)
            #expect(try MarkupStore.load(from: capture.url) == canvas.artwork)
        }
    }

    @Test func doubleClickFinishesAtTheLastDotBeforeAddingComments() throws {
        try withCapture { capture, _ in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas, pointer = Pointer(canvas: canvas)
            canvas.choose(.connectDots)
            let a = CGPoint(x: 120, y: 140), b = CGPoint(x: 400, y: 140)
            pointer.doubleClick(a)
            #expect(canvas.dots.count == 1 && canvas.artwork.isEmpty)
            pointer.doubleClick(b)
            #expect(canvas.dots.isEmpty && canvas.artwork.isConnectedStroke(0))
            #expect(canvas.artwork.strokes[0].count == 2 && canvas.artwork.pins.isEmpty)
            pointer.click(CGPoint(x: 120, y: 270))
            pointer.click(CGPoint(x: 400, y: 270))
            pointer.doubleClick(CGPoint(x: 260, y: 370))
            #expect(canvas.dots.isEmpty && canvas.artwork.strokes[1].count == 4)
            #expect(try MarkupStore.load(from: capture.url) == canvas.artwork)
            pointer.doubleClick(CGPoint(x: 250, y: 140))
            #expect(canvas.isEditing && canvas.artwork.pins.count == 1)
            #expect(canvas.artwork.pins.first?.attachedStroke == 0)
        }
    }

    @Test func doubleClickOpensOneAttachedCommentOnFreehandAndDots() throws {
        try withCapture { capture, _ in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas, pointer = Pointer(canvas: canvas)
            let start = CGPoint(x: 120, y: 130)
            canvas.choose(.freehand)
            canvas.joinFreehand = true
            pointer.drag(start, to: CGPoint(x: 480, y: 130))
            pointer.doubleClick(start)
            #expect(canvas.isEditing && canvas.artwork.pins.count == 1)
            #expect(canvas.artwork.pins[0].attachedStroke == 0 && near(canvas.artwork.pins[0].point, start))
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            field.insertText("Extend this", replacementRange: NSRange(location: 0, length: 0))
            canvas.deselect()
            canvas.choose(.connectDots)
            pointer.click(CGPoint(x: 120, y: 380))
            pointer.click(CGPoint(x: 480, y: 380))
            pointer.secondaryClick()
            let mid = CGPoint(x: 300, y: 380)
            pointer.doubleClick(mid)
            #expect(canvas.isEditing && canvas.artwork.pins.count == 2)
            #expect(canvas.artwork.pins[1].attachedStroke == 1 && near(canvas.artwork.pins[1].point, mid))
            canvas.finishEditing(cancel: true)
            #expect(canvas.artwork.pins.count == 1 && canvas.artwork.pins[0].text == "Extend this")
            canvas.choose(.pin)
            pointer.doubleClick(CGPoint(x: 480, y: 380))
            #expect(canvas.artwork.pins.last?.attachedStroke == 1 && canvas.artwork.strokes.count == 2)
            canvas.deselect()
            #expect(try MarkupStore.load(from: capture.url) == canvas.artwork)
        }
    }

    @Test func continuingFromAnExactEndKeepsOneDrawingAndUndoesOnlyTheExtension() throws {
        try withCapture { capture, original in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas, pointer = Pointer(canvas: canvas)
            canvas.choose(.freehand)
            canvas.joinFreehand = true
            let a = CGPoint(x: 110, y: 150), b = CGPoint(x: 420, y: 150), c = CGPoint(x: 490, y: 260)
            pointer.drag(a, to: b)
            pointer.doubleClick(CGPoint(x: 220, y: 150))
            canvas.deselect()
            let before = canvas.artwork
            pointer.drag(b, to: c)
            let joined = canvas.artwork
            #expect(joined.strokes.count == 1 && joined.strokes[0].count == 3)
            #expect(near(joined.strokes[0][0], a) && near(joined.strokes[0][2], c))
            #expect(joined.pins[0].attachedStroke == 0)
            #expect(near(joined.closestPoint(on: 0, to: joined.pins[0].point), joined.pins[0].point))
            #expect(try MarkupStore.load(from: capture.url) == joined)
            canvas.undoChange()
            #expect(canvas.artwork == before)
            canvas.redoChange()
            #expect(canvas.artwork == joined)
            pointer.click(c)
            #expect(canvas.selection == .stroke(0))
            pointer.drag(c, to: CGPoint(x: c.x + 10, y: c.y + 10))
            #expect(near(canvas.artwork.strokes[0][0], CGPoint(x: a.x + 10, y: a.y + 10)))
            #expect(try Data(contentsOf: capture.url) == original)
        }
    }

    @Test func joiningIsOptionalAndUsesScreenDistanceAtDifferentZoomLevels() throws {
        try withCapture { capture, _ in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas, pointer = Pointer(canvas: canvas)
            let scroll = try #require(canvas.enclosingScrollView)
            canvas.choose(.freehand)
            for zoom: CGFloat in [0.5, 1, 2] {
                scroll.magnification = zoom
                for (enabled, gap, count) in [(false, 9, 2), (true, 9, 1), (true, 17, 1), (true, 19, 2)] {
                    canvas.clear()
                    canvas.joinFreehand = enabled
                    pointer.drag(CGPoint(x: 160, y: 220), to: CGPoint(x: 300, y: 220))
                    pointer.drag(CGPoint(x: 300 + CGFloat(gap) / zoom, y: 220), to: CGPoint(x: 490, y: 240))
                    #expect(canvas.artwork.strokes.count == count)
                }
            }
        }
    }

    @Test func freehandIgnoresRoundingAtReleaseAndWhenResuming() {
        var art = Markup()
        let a = CGPoint(x: 50, y: 80), b = CGPoint(x: 490, y: 260)
        let rounded = CGPoint(x: b.x.nextDown, y: b.y.nextUp)
        let next = CGPoint(x: 490.25, y: 260)
        art.strokes = [[a, b]]
        art.appendFreehandSample(rounded)
        #expect(art.strokes == [[a, b]])
        art.strokes.append([rounded, next, CGPoint(x: 600, y: 330)])
        #expect(art.joinLastFreehandStroke(within: 18) == 0)
        #expect(art.strokes == [[a, b, next, CGPoint(x: 600, y: 330)]])
    }

    @Test func joiningWorksInBothDirectionsAndSkipsClosedMarksAndIntersections() {
        let a = CGPoint(x: 20, y: 20), b = CGPoint(x: 90, y: 20)
        let left = CGPoint(x: 2, y: 20), right = CGPoint(x: 108, y: 20)
        for (extra, expected) in [([a, left], [left, a, b]), ([left, a], [left, a, b]),
                                  ([b, right], [a, b, right]), ([right, b], [a, b, right])] {
            var artwork = Markup()
            artwork.strokes = [[a, b], extra]
            #expect(artwork.joinLastFreehandStroke(within: 12) == 0)
            #expect(artwork.strokes == [expected])
        }
        var art = Markup()
        art.connect([a, b])
        art.strokes.append([a, left, b, a])
        art.strokes.append([a, right])
        #expect(art.joinLastFreehandStroke(within: 12) == nil)
        art.strokes.append([CGPoint(x: 60, y: 2), CGPoint(x: 60, y: 34)])
        #expect(art.joinLastFreehandStroke(within: 12) == nil)
    }

    @Test func joinChoosesTheClosestOpenEndAndProtectsCorrectedOvals() {
        var art = Markup()
        let oval = (0...60).map { i -> CGPoint in
            let angle = CGFloat(i) * .pi * 1.95 / 60
            return CGPoint(x: 60 * cos(angle), y: 60 * sin(angle))
        }
        art.strokes = [[CGPoint(x: 8, y: 7), CGPoint(x: 59, y: 3)],
                       [CGPoint(x: 12, y: 25), CGPoint(x: 59, y: 9)], oval]
        art.setCorrection(.strong, for: 2)
        #expect(art.freehandEnd(of: 2, near: oval[0], within: 12) == nil)
        let extra = [oval[0], CGPoint(x: 134, y: 0)]
        art.strokes.append(extra)
        art.setCorrection(.light, for: 3)
        #expect(art.joinLastFreehandStroke(within: 12) == 0)
        #expect(Array(art.strokes[0].suffix(2)) == extra)
        #expect(art.correction(for: 0) == .light && art.correction(for: 2) == .strong)
        #expect(art.strokes[2] == oval)
    }

    @Test func freehandSettingsFloatUnderAStableToolbarAndLeaveTheCanvasClickable() throws {
        let bar = MarkupToolbar()
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 1100, height: 500))
        host.addSubview(bar)
        bar.canShowOptions = true
        #expect(bar.connectDots.title == "Dots")
        #expect(bar.connectDots.toolTip == nil && bar.freehand.toolTip == nil)
        let buttons = [bar.pin, bar.freehand, bar.connectDots, bar.addComment, bar.stepBack,
                       bar.stepForward, bar.remove, bar.clear, bar.original, bar.copy]
        func frames() -> [CGRect] { buttons.map { $0.convert($0.bounds, to: host) } }
        for width: CGFloat in [650, 749, 750, 860, 1100] {
            bar.frame = CGRect(x: 0, y: 300, width: width, height: MarkupToolbar.height)
            bar.layoutSubtreeIfNeeded()
            let initial = frames()
            #expect(initial.allSatisfy { bar.frame.contains($0) })
            #expect(bar.slider.isHiddenOrHasHiddenAncestor && bar.join.isHiddenOrHasHiddenAncestor)
            bar.freehand.chosen = true
            bar.showOptions()
            bar.layoutSubtreeIfNeeded()
            let panel = try #require(bar.slider.superview)
            let rect = panel.convert(panel.bounds, to: host)
            let slider = bar.slider.convert(bar.slider.bounds, to: host)
            let point = CGPoint(x: slider.midX, y: slider.midY)
            #expect(bar.frame.contains(rect) && rect.maxY < initial[1].minY)
            #expect(abs(rect.midX - initial[1].midX) <= 1)
            #expect(bar.slider.frame.maxX < bar.join.frame.minX && bar.slider.frame.width <= 128)
            #expect(host.hitTest(point) === bar.slider)
            #expect(host.hitTest(CGPoint(x: rect.maxX + 10, y: point.y)) === host)
            #expect(initial == frames())
            bar.freehand.chosen = false
            bar.connectDots.chosen = true
            bar.addComment.isEnabled = true
            bar.hideOptions()
            bar.layoutSubtreeIfNeeded()
            #expect(host.hitTest(point) === host)
            #expect(initial == frames())
        }
    }

    @Test func openingFreehandSettingsKeepsTheLastStrokeAdjustable() throws {
        try withCapture { capture, _ in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas, pointer = Pointer(canvas: canvas)
            let bar = try #require(editor.window?.contentView?.subviews.compactMap { $0 as? MarkupToolbar }.first)
            canvas.choose(.freehand)
            canvas.setCorrection(.light)
            pointer.drag(CGPoint(x: 120, y: 110), to: CGPoint(x: 400, y: 140))
            bar.freehand.performClick(nil)
            #expect(!bar.join.isHiddenOrHasHiddenAncestor)
            canvas.setCorrection(.maximum)
            #expect(canvas.artwork.correction(for: 0) == .maximum)
            bar.connectDots.performClick(nil)
            #expect(canvas.tool == .connectDots && bar.join.isHiddenOrHasHiddenAncestor)
            pointer.click(CGPoint(x: 260, y: 270))
            bar.showOptions()
            #expect(bar.join.isHiddenOrHasHiddenAncestor)
        }
    }

    @Test func correctionSliderSnapsToSixStopsAndClampsOutsideItsTrack() {
        let slider = CorrectionSlider()
        #expect(slider.numberOfTickMarks == 6)
        #expect(slider.detent(at: -80) == .freehand)
        #expect(slider.detent(at: 240) == .maximum)
        for level in ShapeCorrection.allCases {
            let x = 13 + CGFloat(level.rawValue) * (slider.bounds.width - 26) / 5
            #expect(slider.detent(at: x - 10) == level)
            #expect(slider.detent(at: x + 10) == level)
        }
    }

    @Test func freehandKeepsSamplesAndStrongerCorrectionRoundsNearClosedLoops() throws {
        var raw: [CGPoint] = []
        for i in 0...90 {
            let angle = CGFloat(i) * .pi * 1.91 / 90
            let r = 65 + 6 * sin(angle * 5) + 3 * cos(angle * 13)
            raw.append(CGPoint(x: r * cos(angle), y: r * sin(angle)))
        }
        func spread(_ points: [CGPoint]) -> CGFloat {
            let radii = points.map { hypot($0.x, $0.y) }
            return radii.max()! - radii.min()!
        }
        #expect(ShapeCorrection.freehand.adjusted(raw) == raw)
        let drawing = ShapeCorrection.maximum.adjusted(raw, allowLoop: false)
        #expect(drawing.first == raw.first && drawing.last == raw.last)
        let strong = ShapeCorrection.strong.adjusted(raw)
        let maximum = ShapeCorrection.maximum.adjusted(raw)
        #expect(strong.first == strong.last)
        #expect(spread(strong) < spread(raw) * 0.55)
        #expect(spread(maximum) < spread(strong))
        // Clockwise, rotated oval with a deliberately longer major axis.
        let oval = raw.reversed().map { CGPoint(x: $0.x - 0.5 * $0.y, y: $0.x + 0.5 * $0.y) }
        let adjusted = ShapeCorrection.maximum.adjusted(oval)
        #expect(adjusted.first == adjusted.last)
        let major = try #require(adjusted.map { abs($0.x + $0.y) }.max())
        let minor = try #require(adjusted.map { abs($0.x - $0.y) }.max())
        #expect(major > minor * 1.7)
    }

    @Test func openLinesKeepEndpointsAndIntentionalCorners() {
        let wave = (0...80).map { CGPoint(x: CGFloat($0) * 2, y: 2 * sin(CGFloat($0) * 0.35)) }
        let corrected = ShapeCorrection.maximum.adjusted(wave)
        #expect(corrected.first == wave.first && corrected.last == wave.last)
        #expect(abs(corrected[20].y) < 0.6)
        let angle = [CGPoint.zero, CGPoint(x: 80, y: 0), CGPoint(x: 80, y: 80)]
        let turn = ShapeCorrection.maximum.adjusted(angle)
        #expect(turn.contains(angle[1]))
        #expect(turn.first != turn.last)
        let square = angle + [CGPoint(x: 0, y: 80), CGPoint.zero]
        #expect(ShapeCorrection.maximum.adjusted(square).contains(angle[1]))
    }

    @Test func copyingAddsOnlyTheOccupiedMarginsAndPreservesTheOriginal() throws {
        try withCapture { capture, raw in
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let size = CGSize(width: 960, height: 600)
            var art = drawing()
            for origin in [CGPoint(x: -400, y: 90), CGPoint(x: 1200, y: 90),
                           CGPoint(x: 100, y: -180), CGPoint(x: 100, y: 900)] {
                art.pins[0].origin = origin
                let frame = Markup.label(for: art.pins[0], in: size).frame
                let box = art.outputBounds(for: size)
                #expect(Markup.workspace(for: size).contains(box))
                #expect(box.contains(frame))
                #expect((box.minX < 0) == (origin.x < 0))
                #expect((box.maxX > size.width) == (origin.x > size.width))
                #expect((box.minY < 0) == (origin.y < 0))
                #expect((box.maxY > size.height) == (origin.y > size.height))
                try MarkupStore.save(art, for: capture)
                try ImageClipboard.copy(capture.url, to: board)
                let png = try #require(board.data(forType: .init("public.png")))
                let bitmap = try #require(NSBitmapImageRep(data: png))
                #expect(bitmap.pixelsWide == Int(ceil(box.width * 1.25)))
                #expect(bitmap.pixelsHigh == Int(ceil(box.height * 1.25)))
                let dotX = 200 + Int(ceil(-box.minX * 1.25))
                let dotY = 150 + Int(ceil(-box.minY * 1.25))
                let dot = try #require(bitmap.colorAt(x: dotX, y: dotY)?.usingColorSpace(.deviceRGB))
                #expect(dot.redComponent > 0.7 && dot.greenComponent < 0.4)
            }
            try ImageClipboard.copy(capture.url, to: board, includeMarkup: false)
            #expect(board.data(forType: .init("public.png")) == raw)
            #expect(try Data(contentsOf: capture.url) == raw)
        }
    }

    private func withCapture(_ check: (RecentCapture, Data) throws -> Void) throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let url = folder.appendingPathComponent("sample.png")
        let surface = try #require(CGContext(data: nil, width: 1200, height: 750, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        surface.setFillColor(NSColor.white.cgColor)
        surface.fill(CGRect(x: 0, y: 0, width: 1200, height: 750))
        let bytes = try Markup.png(#require(surface.makeImage()))
        try bytes.write(to: url)
        #expect(RecentCaptures.recordCapture(at: url, date: Date().addingTimeInterval(-40 * 86400)))
        try check(#require(RecentCaptures.capture(at: url, now: Date())), bytes)
    }

    private func drawing() -> Markup {
        var art = Markup()
        let size = CGSize(width: 960, height: 600)
        art.placePin(at: CGPoint(x: 160, y: 120), in: size)
        art.pins[0].text = "Move the heading to the right."
        art.placePin(at: CGPoint(x: 740, y: 450), in: size)
        art.pins[1].text = "Pasted comment\nwith two lines"
        art.strokes = [[CGPoint(x: 50, y: 230), CGPoint(x: 90, y: 200), CGPoint(x: 150, y: 250)]]
        return art
    }

    @Test func metadataFollowsTheScreenshotAndClearLeavesThePNGIntact() throws {
        try withCapture { capture, raw in
            let manager = FileManager.default
            let folder = capture.url.deletingLastPathComponent()
            let previousPlan = ScreenshotCleanup(folder: folder)
            let art = drawing()
            try MarkupStore.save(art, for: capture)
            let edited = try #require(RecentCaptures.scan(folder: folder).captures.first)
            #expect(edited.capturedAt == capture.capturedAt)
            #expect(edited.modifiedAt == capture.modifiedAt)
            #expect(edited.attributesModifiedAt != capture.attributesModifiedAt)
            #expect(try Data(contentsOf: edited.url) == raw)
            #expect(try MarkupStore.load(from: edited.url) == art)
            #expect(previousPlan.moveToTrash { _ in Issue.record("Moved a just-edited file") }.skipped == 1)

            let renamed = folder.appendingPathComponent("renamed.png")
            try manager.moveItem(at: capture.url, to: renamed)
            #expect(try MarkupStore.load(from: renamed) == art)
            let trash = folder.appendingPathComponent("test-trash")
            try manager.createDirectory(at: trash, withIntermediateDirectories: false)
            let fresh = try #require(RecentCaptures.scan(folder: folder).captures.first)
            let result = ScreenshotCleanup(capture: fresh).moveToTrash { url in
                if url.lastPathComponent == renamed.lastPathComponent { throw CocoaError(.fileWriteNoPermission) }
                try manager.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
            }
            #expect(result.moved == 1)
            #expect(try manager.contentsOfDirectory(atPath: folder.path) == ["test-trash"])
            let group = try #require(manager.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil).first)
            try #require(group.lastPathComponent.hasPrefix("Screenshot Utility Cleanup "))
            let moved = group.appendingPathComponent(renamed.lastPathComponent)
            try #require(manager.fileExists(atPath: moved.path))
            #expect(try MarkupStore.load(from: moved) == art)
            try manager.moveItem(at: moved, to: renamed)
            let restored = try #require(RecentCaptures.capture(at: renamed, now: Date()))
            try MarkupStore.save(Markup(), for: restored)
            #expect(try MarkupStore.load(from: renamed).isEmpty)
            #expect(try Data(contentsOf: renamed) == raw)
            #expect(getxattr(renamed.path, MarkupStore.attribute, nil, 0, 0, 0) == -1)
        }
    }

    @Test func autosaveCannotMarkAReplacementOrRecreateADeletedScreenshot() throws {
        try withCapture { capture, bytes in
            let renamed = capture.url.deletingLastPathComponent().appendingPathComponent("elsewhere.png")
            try FileManager.default.moveItem(at: capture.url, to: renamed)
            #expect(throws: (any Error).self) { try MarkupStore.save(drawing(), for: capture) }
            #expect(!FileManager.default.fileExists(atPath: capture.url.path))
            try bytes.write(to: capture.url)
            #expect(RecentCaptures.recordCapture(at: capture.url, date: capture.capturedAt))
            #expect(throws: (any Error).self) { try MarkupStore.save(drawing(), for: capture) }
            #expect(try MarkupStore.load(from: capture.url).isEmpty)
        }
    }

    @Test func clipboardFlattensAtSourceResolutionAndCanBypassMarkup() throws {
        try withCapture { capture, raw in
            let art = drawing()
            try MarkupStore.save(art, for: capture)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            try ImageClipboard.copy(capture.url, to: board)
            let copy = try #require(board.data(forType: .init("public.png")))
            #expect(copy != raw)
            let bitmap = try #require(NSBitmapImageRep(data: copy))
            #expect(bitmap.pixelsWide == 1200 && bitmap.pixelsHigh == 750)
            let red = try #require(bitmap.colorAt(x: 200, y: 150)?.usingColorSpace(.deviceRGB))
            #expect(red.redComponent > 0.7 && red.greenComponent < 0.4)
            let tiffBytes = try #require(board.data(forType: .tiff))
            let tiff = try #require(NSBitmapImageRep(data: tiffBytes))
            #expect(tiff.pixelsWide == 1200 && tiff.pixelsHigh == 750)
            #expect(try #require(tiff.colorAt(x: 200, y: 150)?.usingColorSpace(.deviceRGB)).greenComponent < 0.4)
            let source = try #require(CGImageSourceCreateWithData(raw as CFData, nil))
            let thumb = try #require(GalleryView.thumbnail(from: source, artwork: art))
            let preview = NSBitmapImageRep(cgImage: thumb)
            #expect(try #require(preview.colorAt(x: 58, y: 44)?.usingColorSpace(.deviceRGB)).greenComponent < 0.6)
            try ImageClipboard.copy(capture.url, to: board, includeMarkup: false)
            #expect(board.data(forType: .init("public.png")) == raw)
            #expect(try Data(contentsOf: capture.url) == raw)
            #expect(try MarkupStore.load(from: capture.url) == art)
        }
    }

    @Test func connectDotsCommitsOneStraightClosedShapeAndPreservesDrawStrength() throws {
        try withCapture { capture, original in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas
            let pointer = Pointer(canvas: canvas)
            canvas.choose(.freehand)
            canvas.setCorrection(.maximum)
            canvas.choose(.connectDots)
            #expect(canvas.tool == .connectDots && !canvas.showsCorrection)
            let corners = [CGPoint(x: 100, y: 120), CGPoint(x: 400, y: 110),
                           CGPoint(x: 320, y: 250), CGPoint(x: 155, y: 330)]
            for p in corners { pointer.click(p) }
            pointer.click(corners[3])
            #expect(canvas.dots.count == 4 && canvas.artwork.isEmpty)
            #expect(try MarkupStore.load(from: capture.url).isEmpty)
            pointer.delete()
            #expect(canvas.dots.count == 3 && canvas.canRedo)
            canvas.redoChange()
            let points = canvas.dots
            #expect(zip(points, corners).allSatisfy { near($0, $1) })
            pointer.enter()
            #expect(canvas.dots.isEmpty && canvas.tool == .connectDots)
            #expect(canvas.artwork.strokes == [points + [points[0]]])
            #expect(canvas.artwork.correction(for: 0) == .freehand)
            #expect(canvas.correction == .maximum && !canvas.showsCorrection)
            #expect(try MarkupStore.load(from: capture.url) == canvas.artwork)
            canvas.undoChange()
            #expect(canvas.artwork.isEmpty)
            canvas.redoChange()
            #expect(canvas.artwork.strokes.count == 1)
            pointer.click(CGPoint(x: 250, y: 115))
            #expect(canvas.selection == .stroke(0) && !canvas.showsCorrection && canvas.selectedShape == 0)
            pointer.escape()
            canvas.choose(.freehand)
            pointer.drag(CGPoint(x: 520, y: 40), to: CGPoint(x: 520, y: 400))
            #expect(canvas.artwork.correction(for: 1) == .maximum)
            #expect(try Data(contentsOf: capture.url) == original)
        }
    }

    @Test func dragDraftAndSavedCornersWithoutChangingTheOtherVertices() throws {
        try withCapture { capture, original in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas
            let pointer = Pointer(canvas: canvas)
            canvas.choose(.connectDots)
            let a = CGPoint(x: 100, y: 160), b = CGPoint(x: 480, y: 160), c = CGPoint(x: 430, y: 440)
            let b2 = CGPoint(x: 550, y: 120)
            for p in [a, b, c] { pointer.click(p) }
            pointer.drag(b, to: b2)
            #expect(canvas.dots.count == 3 && near(canvas.dots[1], b2))
            canvas.undoChange()
            #expect(canvas.dots.count == 3 && near(canvas.dots[1], b))
            canvas.redoChange()
            #expect(near(canvas.dots[1], b2) && canvas.artwork.isEmpty)
            pointer.enter()
            let first = canvas.artwork
            #expect(first.vertices(of: 0).count == 3)
            let a2 = CGPoint(x: -45, y: 120)
            pointer.hover(a)
            #expect(canvas.hovered == .stroke(0) && canvas.selection == nil)
            pointer.drag(a, to: a2)
            #expect(canvas.selectedShape == 0 && !canvas.showsCorrection)
            let changed = canvas.artwork
            let path = changed.strokes[0]
            #expect(path.count == 4 && path.first == path.last && near(path[0], a2))
            #expect(near(path[1], b2) && near(path[2], c))
            canvas.undoChange()
            #expect(canvas.artwork == first)
            canvas.redoChange()
            #expect(canvas.artwork == changed)
            let reopened = try MarkupWindowController(capture: capture)
            let again = reopened.canvas
            let second = Pointer(canvas: again)
            #expect(again.artwork == changed)
            again.choose(.freehand)
            #expect(again.showsCorrection)
            second.click(CGPoint(x: 220, y: 120))
            #expect(again.selectedShape == 0 && !again.showsCorrection)
            again.setCorrection(.maximum)
            #expect(again.artwork == changed)
            let c2 = CGPoint(x: 490, y: 500)
            second.drag(c, to: c2)
            #expect(near(again.artwork.strokes[0][2], c2))
            #expect(again.artwork.strokes[0].first == path.first && again.artwork.strokes[0].last == path.last)
            second.escape()
            #expect(again.tool == .freehand && again.showsCorrection)
            #expect(try MarkupStore.load(from: capture.url) == again.artwork)
            #expect(try Data(contentsOf: capture.url) == original)
        }
    }

    @Test func connectedEndpointsAndCommentAnchorsFollowTheCorrectEdge() throws {
        try withCapture { capture, _ in
            let size = CGSize(width: 960, height: 600)
            var art = Markup()
            let a = CGPoint(x: 150, y: 220), b = CGPoint(x: 550, y: 220)
            art.strokes = [[a, b]]
            art.setCorrection(.freehand, for: 0)
            art.connect([a, b])
            art.connect([a, b, CGPoint(x: 150, y: 520)])
            #expect(!art.isConnectedStroke(0) && art.isConnectedStroke(1))
            #expect(art.vertices(of: 1).count == 2)
            art.placePin(at: CGPoint(x: 250, y: 220), in: size, attachedTo: 1)
            art.placePin(at: CGPoint(x: 150, y: 370), in: size, attachedTo: 2)
            let oldLabels = art.pins.map(\.origin)
            art.removeStroke(at: 0)
            #expect(art.isConnectedStroke(0) && art.isConnectedStroke(1))
            art.moveVertex(1, of: 0, to: CGPoint(x: 550, y: 420))
            #expect(near(art.pins[0].point, CGPoint(x: 250, y: 270)))
            #expect(art.strokes[0].count == 2 && art.strokes[0].first == a)
            art.moveVertex(0, of: 1, to: CGPoint(x: 350, y: 220))
            #expect(near(art.pins[1].point, CGPoint(x: 250, y: 370)))
            #expect(art.pins.map(\.origin) == oldLabels)
            art.removeStroke(at: 0)
            #expect(art.isConnectedStroke(0) && !art.isConnectedStroke(1))
            try MarkupStore.save(art, for: capture)
            #expect(try MarkupStore.load(from: capture.url) == art)
            art.removeStroke(at: 0)
            #expect(art.isEmpty && !art.isConnectedStroke(0))
        }
    }

    @Test func dotsCanBeCancelledOrConnectedAcrossAnExistingStroke() throws {
        try withCapture { capture, _ in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas
            let pointer = Pointer(canvas: canvas)
            canvas.choose(.connectDots)
            let a = CGPoint(x: 80, y: 110), b = CGPoint(x: 650, y: 110)
            pointer.click(a)
            pointer.enter()
            #expect(canvas.dots.count == 1 && canvas.artwork.isEmpty)
            pointer.click(b)
            pointer.escape()
            #expect(canvas.dots.isEmpty && canvas.tool == .connectDots && !canvas.canUndo)
            pointer.click(a)
            pointer.click(b)
            pointer.key(76, "\r")
            #expect(canvas.artwork.strokes.map(\.count) == [2])
            pointer.click(CGPoint(x: 140, y: 360))
            pointer.click(CGPoint(x: 350, y: 110))
            pointer.click(CGPoint(x: 420, y: 380))
            #expect(canvas.selection == nil && canvas.dots.count == 3)
            canvas.finishDots()
            #expect(canvas.artwork.strokes.map(\.count) == [2, 4])
            #expect(try MarkupStore.load(from: capture.url) == canvas.artwork)
        }
    }

    @Test func linkedCommentsFollowTheStrokeButLeaveTheTextInPlace() throws {
        try withCapture { capture, raw in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas
            let pointer = Pointer(canvas: canvas)
            canvas.choose(.connectDots)
            for p in [CGPoint(x: 100, y: 200), CGPoint(x: 500, y: 200), CGPoint(x: 500, y: 450)] {
                pointer.click(p)
            }
            pointer.enter()
            pointer.click(CGPoint(x: 251, y: 204))
            canvas.addComment()
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            field.insertText("Align this edge", replacementRange: NSRange(location: 0, length: 0))
            #expect(canvas.textView(field, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            let pin = try #require(canvas.artwork.pins.first)
            #expect(pin.attachedStroke == 0 && near(pin.point, CGPoint(x: 251, y: 200)))
            let opened = try MarkupWindowController(capture: capture)
            let again = opened.canvas
            let other = Pointer(canvas: again)
            #expect(again.artwork == canvas.artwork)
            other.drag(CGPoint(x: 400, y: 200), to: CGPoint(x: 450, y: 300))
            let moved = again.artwork.pins[0]
            #expect(near(moved.point, CGPoint(x: 301, y: 300)) && moved.origin == pin.origin)
            other.drag(moved.point, to: CGPoint(x: 540, y: 412))
            let anchored = again.artwork.pins[0]
            #expect(near(anchored.point, CGPoint(x: 550, y: 412)) && anchored.origin == pin.origin)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            try ImageClipboard.copy(capture.url, to: board)
            let copy = try #require(board.data(forType: .init("public.png")))
            let bitmap = try #require(NSBitmapImageRep(data: copy))
            let dot = try #require(bitmap.colorAt(x: 688, y: 515)?.usingColorSpace(.deviceRGB))
            #expect(dot.redComponent > 0.7 && dot.greenComponent < 0.4)
            other.delete()
            #expect(again.artwork.pins.isEmpty && again.artwork.strokes.count == 1)
            again.undoChange()
            other.click(CGPoint(x: 400, y: 300))
            other.delete()
            #expect(again.artwork.isEmpty)
            again.undoChange()
            #expect(again.artwork.pins == [anchored] && again.artwork.strokes.count == 1)
            #expect(try MarkupStore.load(from: capture.url) == again.artwork)
            #expect(try Data(contentsOf: capture.url) == raw)
        }
    }

    @Test func attachmentsStayOnTheVisiblePathThroughCorrectionAndEarlierStrokeDeletion() throws {
        var art = drawing()
        let size = CGSize(width: 960, height: 600)
        art.strokes.append((0...60).map { i in
            let t = 2 * CGFloat.pi * CGFloat(i) / 60
            let r = 75 + 12 * cos(5 * t)
            return CGPoint(x: 400 + r * cos(t), y: 300 + r * sin(t))
        })
        art.setCorrection(.freehand, for: 1)
        art.placePin(at: CGPoint(x: 487, y: 300), in: size, attachedTo: 1)
        let initial = art.pins[2].point
        art.setCorrection(.maximum, for: 1)
        let corrected = art.pins[2].point
        #expect(!near(initial, corrected))
        #expect(art.path(for: 1).copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 0).contains(corrected))
        art.removeStroke(at: 0)
        #expect(art.pins[2].attachedStroke == 0)
        art.removeStroke(at: 0)
        #expect(art.pins == drawing().pins)
    }

    @Test func bothToolsCanEditJustOneOfThreeCirclesAndResumeWithoutMakingAMark() throws {
        for tool in [MarkupCanvas.Tool.freehand, .pin] {
            try withCapture { capture, _ in
                let editor = try MarkupWindowController(capture: capture)
                let canvas = editor.canvas
                let pointer = Pointer(canvas: canvas)
                canvas.choose(.freehand)
                canvas.setCorrection(.balanced)
                for center in [160, 420, 680] {
                    let start = CGPoint(x: center + 60, y: 180)
                    canvas.mouseDown(with: pointer.event(.leftMouseDown, start))
                    for i in 1...48 {
                        let a = CGFloat(i) * .pi / 24
                        let p = CGPoint(x: CGFloat(center) + 60 * cos(a), y: 180 + 60 * sin(a))
                        canvas.mouseDragged(with: pointer.event(.leftMouseDragged, p))
                    }
                    canvas.mouseUp(with: pointer.event(.leftMouseUp, start))
                }
                if tool == .pin { canvas.choose(.pin) }
                let original = canvas.artwork
                let first = CGPoint(x: 220, y: 180)
                let empty = CGPoint(x: 160, y: 180)
                pointer.hover(first)
                #expect(canvas.hovered == .stroke(0) && canvas.selection == nil)
                #expect(canvas.tool == tool && canvas.artwork == original)
                pointer.hover(empty)
                #expect(canvas.hovered == nil)
                pointer.click(first)
                #expect(canvas.tool == tool && canvas.selection == .stroke(0))
                #expect(canvas.showsCorrection && canvas.visibleCorrection == .balanced)
                canvas.setCorrection(.maximum)
                var expected = original
                expected.setCorrection(.maximum, for: 0)
                #expect(canvas.artwork == expected)
                canvas.undoChange()
                #expect(canvas.artwork == original && canvas.correction == .balanced)
                canvas.redoChange()
                #expect(canvas.visibleCorrection == .maximum && canvas.correction == .balanced)
                pointer.click(empty)
                #expect(canvas.selection == nil && canvas.tool == tool && !canvas.isEditing)
                #expect(canvas.artwork == expected && canvas.visibleCorrection == .balanced)
                pointer.click(first)
                pointer.escape()
                #expect(canvas.selection == nil && canvas.tool == tool && canvas.artwork == expected)
                #expect(try MarkupStore.load(from: capture.url) == expected)
                if tool == .freehand {
                    pointer.drag(CGPoint(x: 45, y: 180), to: CGPoint(x: 740, y: 180))
                    #expect(canvas.artwork.strokes.count == 4)
                    #expect(canvas.artwork.correction(for: 3) == .balanced)
                    #expect(Array(canvas.artwork.strokes.prefix(3)) == original.strokes)
                } else {
                    pointer.click(empty)
                    #expect(canvas.isEditing && canvas.artwork.pins.count == 1)
                    canvas.finishEditing()
                }
            }
        }
    }

    @Test func drawCanEditAndMovePinsAndCrossThemWithoutGrabbingThem() throws {
        try withCapture { capture, _ in
            let size = CGSize(width: 960, height: 600)
            var art = Markup()
            art.placePin(at: CGPoint(x: 150, y: 300), in: size)
            art.pins[0].origin = CGPoint(x: 400, y: 284)
            art.pins[0].text = "Note"
            try MarkupStore.save(art, for: capture)
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas
            let pointer = Pointer(canvas: canvas)
            canvas.choose(.freehand)
            let dot = art.pins[0].point
            pointer.hover(dot)
            #expect(canvas.hovered == .pin(0) && canvas.selection == nil)
            pointer.drag(dot, to: CGPoint(x: 190, y: 300))
            #expect(canvas.selection == .pin(0) && canvas.tool == .freehand && !canvas.showsCorrection)
            #expect(near(canvas.artwork.pins[0].point, CGPoint(x: 190, y: 300)))
            #expect(canvas.artwork.pins[0].origin == art.pins[0].origin)
            pointer.drag(CGPoint(x: 300, y: 300), to: CGPoint(x: 320, y: 350))
            #expect(near(canvas.artwork.pins[0].point, CGPoint(x: 210, y: 350)))
            #expect(near(canvas.artwork.pins[0].origin, CGPoint(x: 420, y: 334)))
            pointer.drag(CGPoint(x: 440, y: 350), to: CGPoint(x: 470, y: 350))
            #expect(near(canvas.artwork.pins[0].origin, CGPoint(x: 450, y: 334)))
            pointer.drag(CGPoint(x: 666, y: 350), to: CGPoint(x: 720, y: 350))
            #expect(abs(canvas.artwork.pins[0].width - 274) < 0.001)
            pointer.click(CGPoint(x: 507, y: 350))
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            field.insertText("Revised", replacementRange: NSRange(location: 0, length: 4))
            pointer.click(CGPoint(x: 300, y: 500))
            #expect(!canvas.isEditing && canvas.selection == nil && canvas.tool == .freehand)
            #expect(canvas.artwork.pins[0].text == "Revised" && canvas.artwork.strokes.isEmpty)
            let pin = canvas.artwork.pins[0]
            canvas.mouseDown(with: pointer.event(.leftMouseDown, CGPoint(x: 10, y: 350)))
            canvas.mouseDragged(with: pointer.event(.leftMouseDragged, pin.point))
            pointer.hover(pin.point)
            #expect(canvas.hovered == nil && canvas.selection == nil)
            canvas.mouseUp(with: pointer.event(.leftMouseUp, CGPoint(x: 480, y: 350)))
            #expect(canvas.artwork.strokes.count == 1 && canvas.artwork.pins == [pin])
            pointer.hover(pin.point)
            #expect(canvas.hovered == .pin(0))
            pointer.click(CGPoint(x: 110, y: 350))
            #expect(canvas.selection == .stroke(0))
            canvas.removeSelection()
            #expect(canvas.artwork.strokes.isEmpty && canvas.tool == .freehand)
        }
    }

    @Test func hoverFollowsMovedMarksAndEscapeKeepsTheActiveTool() throws {
        try withCapture { capture, _ in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas
            let pointer = Pointer(canvas: canvas)
            canvas.choose(.freehand)
            let start = CGPoint(x: 120, y: 120)
            let end = CGPoint(x: 380, y: 140)
            pointer.click(start)
            pointer.hover(start)
            #expect(canvas.hovered == .stroke(0))
            pointer.drag(start, to: end)
            #expect(canvas.artwork.strokes.count == 1)
            pointer.escape()
            pointer.hover(start)
            #expect(canvas.hovered == nil)
            pointer.hover(end)
            #expect(canvas.hovered == .stroke(0) && canvas.selection == nil)
            canvas.choose(.pin)
            pointer.click(start)
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            field.insertText("A note", replacementRange: NSRange(location: 0, length: 0))
            #expect(canvas.textView(field, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            #expect(canvas.selection == nil && canvas.tool == .pin && !canvas.isEditing)
            pointer.click(CGPoint(x: 450, y: 420))
            let newField = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            #expect(canvas.textView(newField, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            #expect(canvas.artwork.pins.count == 1 && canvas.tool == .pin)
            canvas.choose(.freehand)
            pointer.click(CGPoint(x: 230, y: 65))
            let reopened = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            reopened.insertText("Updated", replacementRange: NSRange(location: 0, length: 6))
            #expect(canvas.textView(reopened, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            #expect(canvas.artwork.pins.first?.text == "Updated")
            #expect(canvas.selection == nil && !canvas.isEditing && canvas.tool == .freehand)
        }
    }

    @Test func editingPinsDrawingUndoAndReopeningUseTheSameObjects() throws {
        try withCapture { capture, raw in
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas
            let pointer = Pointer(canvas: canvas)
            let point = CGPoint(x: 110, y: 170)
            pointer.click(point)
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            field.insertText("Align the heading with the text below.", replacementRange: NSRange(location: 0, length: 0))
            canvas.finishEditing()
            #expect(try MarkupStore.load(from: capture.url).pins.first?.text == "Align the heading with the text below.")
            @MainActor func label() -> CGRect { Markup.label(for: canvas.artwork.pins[0], in: canvas.imageRect.size).frame }
            let initial = label()
            pointer.drag(CGPoint(x: initial.midX, y: initial.midY), to: CGPoint(x: initial.midX + 60, y: initial.midY + 25))
            #expect(abs(label().minX - initial.minX - 60) < 0.0001)
            #expect(near(canvas.artwork.pins[0].point, point))
            let edge = CGPoint(x: label().maxX - 4, y: label().midY)
            pointer.drag(edge, to: CGPoint(x: edge.x + 170, y: edge.y))
            #expect(label().height < initial.height)
            let origin = label().origin
            pointer.drag(point, to: CGPoint(x: 123, y: 234))
            #expect(label().origin == origin)
            #expect(near(canvas.artwork.pins[0].point, CGPoint(x: 123, y: 234)))
            pointer.drag(CGPoint(x: label().midX, y: label().midY), to: CGPoint(x: -100, y: -60))
            #expect(label().minX < 0 && label().maxY < 0)
            #expect(canvas.bounds.contains(label()))
            #expect(near(canvas.artwork.pins[0].point, CGPoint(x: 123, y: 234)))
            canvas.choose(.freehand)
            pointer.drag(CGPoint(x: 245, y: 380), to: CGPoint(x: 610, y: 380))
            #expect(canvas.artwork.strokes.count == 1)
            let samples = canvas.artwork.strokes
            canvas.setCorrection(.freehand)
            canvas.setCorrection(.light, previewOnly: true)
            canvas.setCorrection(.balanced, previewOnly: true)
            #expect(canvas.visibleCorrection == .balanced)
            #expect(try MarkupStore.load(from: capture.url).correction(for: 0) == .freehand)
            canvas.setCorrection(.maximum)
            #expect(canvas.artwork.strokes == samples)
            #expect(try MarkupStore.load(from: capture.url).correction(for: 0) == .maximum)
            canvas.undoChange()
            #expect(canvas.artwork.correction(for: 0) == .freehand)
            #expect(canvas.visibleCorrection == .freehand)
            canvas.redoChange()
            #expect(canvas.artwork.correction(for: 0) == .maximum)
            #expect(canvas.visibleCorrection == .maximum)
            canvas.choose(.pin)
            pointer.drag(CGPoint(x: 375, y: 380), to: CGPoint(x: 425, y: 400))
            #expect(near(try #require(canvas.artwork.strokes.first?.first), CGPoint(x: 295, y: 400)))
            #expect(canvas.showsCorrection && canvas.visibleCorrection == .maximum)
            canvas.removeSelection()
            #expect(canvas.artwork.strokes.isEmpty)
            canvas.undoChange()
            let saved = canvas.artwork
            let reopened = try MarkupWindowController(capture: capture)
            #expect(reopened.canvas.artwork == saved)
            #expect(reopened.canvas.artwork.correction(for: 0) == .maximum)
            reopened.canvas.clear()
            #expect(try MarkupStore.load(from: capture.url).isEmpty)
            reopened.canvas.undoChange()
            #expect(try MarkupStore.load(from: capture.url) == saved)
            reopened.canvas.redoChange()
            #expect(try MarkupStore.load(from: capture.url).isEmpty)
            #expect(try Data(contentsOf: capture.url) == raw)
        }
    }
}

extension MarkupTests {
    @MainActor private final class Voice: CommentDictating {
        var receive: (@MainActor @Sendable (DictationEvent) -> Void)?
        var cancelled = false
        var stops = 0
        func start(_ update: @escaping @MainActor @Sendable (DictationEvent) -> Void) {
            receive = update
            update(.listening)
        }
        func stop() { stops += 1; receive?(.finishing) }
        func cancel() { cancelled = true }
    }

    @Test func microphoneFitsInsideTheActiveBubbleAndNeverAppearsInTheSavedLabel() throws {
        try withCapture { capture, _ in
            let controller = try MarkupWindowController(capture: capture)
            let canvas = controller.canvas
            let pointer = Pointer(canvas: canvas)
            canvas.makeDictation = { Voice() }
            pointer.click(CGPoint(x: 100, y: 230))
            let button = try #require(canvas.microphone)
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            var pin = canvas.artwork.pins[0]
            let label = Markup.label(for: pin, in: canvas.imageRect.size, editing: true, microphone: true)
            #expect(label.frame.contains(button.frame))
            #expect(!button.frame.intersects(field.frame))
            #expect(!button.frame.intersects(label.resizeArea))
            #expect(button.toolTip == "Dictate comment")
            pin.width = 108
            let small = Markup.label(for: pin, in: canvas.imageRect.size, editing: true, microphone: true)
            #expect(small.text.width >= 40 && !small.microphone.intersects(small.text))
            #expect(Markup.label(for: pin, in: canvas.imageRect.size).frame == Markup.label(for: pin, in: canvas.imageRect.size, microphone: true).frame)
            canvas.deselect()
            #expect(button.superview == nil && canvas.microphone == nil)
            canvas.makeDictation = nil
            pointer.click(CGPoint(x: 300, y: 300))
            #expect(canvas.isEditing && canvas.microphone == nil)
        }
    }

    @Test func dictationReplacesOnlyTheSelectionAndSavesOnlyTheFinalText() throws {
        try withCapture { capture, raw in
            let controller = try MarkupWindowController(capture: capture)
            let canvas = controller.canvas
            let voice = Voice()
            canvas.makeDictation = { voice }
            Pointer(canvas: canvas).click(CGPoint(x: 200, y: 180))
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            let original = "🐐 Move this left."
            field.insertText(original, replacementRange: field.selectedRange())
            field.setSelectedRange((original as NSString).range(of: "left"))
            let button = try #require(canvas.microphone)
            button.performClick(nil)
            #expect(button.isActive && field.isHidden)
            #expect(button.toolTip == "Stop dictation")
            voice.receive?(.preview("write"))
            #expect(button.preview == "🐐 Move this write.")
            #expect(controller.saveNow())
            #expect(try MarkupStore.load(from: capture.url).pins[0].text == original)
            button.performClick(nil)
            #expect(voice.stops == 1 && button.isActive)
            voice.receive?(.finished("right."))
            #expect(!button.isActive && !field.isHidden)
            #expect(field.string == "🐐 Move this right.")
            #expect(controller.window?.firstResponder === field)
            #expect(canvas.artwork.pins[0].text == field.string)
            field.insertText(" a little", replacementRange: field.selectedRange())
            #expect(field.string == "🐐 Move this right a little.")
            canvas.deselect()
            #expect(try MarkupStore.load(from: capture.url).pins[0].text == "🐐 Move this right a little.")
            #expect(try Data(contentsOf: capture.url) == raw)
        }
    }

    @Test func cancelledVoiceCannotChangeThisOrTheNextComment() throws {
        try withCapture { capture, _ in
            let controller = try MarkupWindowController(capture: capture)
            let canvas = controller.canvas
            let pointer = Pointer(canvas: canvas)
            let first = Voice()
            canvas.makeDictation = { first }
            pointer.click(CGPoint(x: 130, y: 100))
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            field.insertText("Keep this", replacementRange: field.selectedRange())
            let button = try #require(canvas.microphone)
            button.performClick(nil)
            first.receive?(.preview("change"))
            #expect(button.preview == "Keep this change")
            pointer.escape()
            #expect(first.cancelled && field.string == "Keep this" && !field.isHidden)
            #expect(canvas.isEditing)
            canvas.deselect()
            let second = Voice()
            canvas.makeDictation = { second }
            pointer.click(CGPoint(x: 490, y: 280))
            canvas.microphone?.performClick(nil)
            first.receive?(.finished("Late result"))
            #expect(canvas.artwork.pins.map(\.text) == ["Keep this", ""])
            second.receive?(.failed("Microphone unavailable"))
            #expect(canvas.isEditing && canvas.microphone?.hint == "Microphone unavailable")
            #expect(canvas.microphone?.isActive == false)
            #expect(canvas.artwork.pins[1].text.isEmpty)
        }
    }

    @Test func drawingCommentWaitsForDictationOnReturnOrClickAway() throws {
        for useReturn in [true, false] {
            try withCapture { capture, _ in
                let controller = try MarkupWindowController(capture: capture)
                let canvas = controller.canvas
                let pointer = Pointer(canvas: canvas)
                let voice = Voice()
                canvas.makeDictation = { voice }
                canvas.choose(.freehand)
                pointer.drag(CGPoint(x: 120, y: 220), to: CGPoint(x: 455, y: 220))
                pointer.doubleClick(CGPoint(x: 270, y: 220))
                let mic = try #require(canvas.microphone)
                mic.performClick(nil)
                voice.receive?(.preview("Move"))
                if useReturn { pointer.enter() } else { pointer.click(CGPoint(x: 470, y: 320)) }
                #expect(voice.stops == 1 && canvas.isEditing)
                voice.receive?(.finished("Move this line."))
                #expect(!canvas.isEditing && canvas.microphone == nil)
                #expect(canvas.artwork.pins.first?.attachedStroke == 0 && canvas.artwork.strokes.count == 1)
                #expect(try MarkupStore.load(from: capture.url).pins.first?.text == "Move this line.")
                canvas.undoChange()
                #expect(canvas.artwork.pins.isEmpty && canvas.artwork.strokes.count == 1)
                canvas.redoChange()
                #expect(canvas.artwork.pins.first?.text == "Move this line.")
            }
        }
    }

    @Test func switchingWindowsStopsVoiceAndSilenceLeavesTheCommentAlone() throws {
        try withCapture { capture, _ in
            let controller = try MarkupWindowController(capture: capture)
            let canvas = controller.canvas, voice = Voice()
            canvas.makeDictation = { voice }
            Pointer(canvas: canvas).click(CGPoint(x: 240, y: 200))
            let field = try #require(canvas.subviews.compactMap { $0 as? NSTextView }.first)
            field.insertText("Title", replacementRange: field.selectedRange())
            field.selectAll(nil)
            let button = try #require(canvas.microphone)
            button.performClick(nil)
            controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
            #expect(voice.stops == 1)
            voice.receive?(.finished("  "))
            #expect(field.string == "Title" && !button.isActive)
            #expect(button.hint?.contains("No speech") == true)
            field.insertText("Heading", replacementRange: field.selectedRange())
            #expect(field.string == "Heading" && button.hint == nil)
        }
    }

    @Test func aNarrowPinExpandsToFitLongDictationOnlyWhenAccepted() throws {
        try withCapture { capture, _ in
            var original = Markup()
            original.placePin(at: CGPoint(x: 200, y: 120), in: CGSize(width: 960, height: 600))
            original.pins[0].width = 108
            original.pins[0].text = "Title"
            try MarkupStore.save(original, for: capture)
            let editor = try MarkupWindowController(capture: capture)
            let canvas = editor.canvas, voice = Voice()
            canvas.makeDictation = { voice }
            let box = Markup.label(for: original.pins[0], in: canvas.imageRect.size)
            Pointer(canvas: canvas).click(CGPoint(x: box.badge.midX, y: box.badge.midY))
            let mic = try #require(canvas.microphone)
            mic.performClick(nil)
            let note = String(repeating: "Move the title to the right. ", count: 22).trimmingCharacters(in: .whitespaces)
            voice.receive?(.preview(note))
            #expect(canvas.artwork == original)
            mic.performClick(nil)
            voice.receive?(.finished(note))
            #expect(canvas.artwork.pins[0].width > 108)
            #expect(canvas.artwork.pins[0].text == "Title " + note)
            canvas.deselect()
            canvas.undoChange()
            #expect(canvas.artwork == original)
        }
    }
}
