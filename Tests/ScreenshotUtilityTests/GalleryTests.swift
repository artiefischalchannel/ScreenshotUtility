import Testing
import Foundation
import AppKit
@testable import ScreenshotUtility

struct GalleryTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    @Test func allPastCapturesPersistInNewestFirstOrder() throws {
        try withFolder { folder in
            let now = Date()
            let day: TimeInterval = 24 * 60 * 60
            for i in 0..<14 {
                let url = folder.appendingPathComponent("capture-\(i).png")
                try Data([1]).write(to: url)
                #expect(RecentCaptures.recordCapture(at: url, date: now.addingTimeInterval(-Double(i) * day)))
            }
            let old = folder.appendingPathComponent("old.png")
            try Data([1]).write(to: old)
            #expect(RecentCaptures.recordCapture(at: old, date: now.addingTimeInterval(-365 * day)))
            let future = folder.appendingPathComponent("future.png")
            try Data([1]).write(to: future)
            #expect(RecentCaptures.recordCapture(at: future, date: now.addingTimeInterval(60)))
            let result = RecentCaptures.scan(folder: folder, now: now)
            let expected = (0..<14).map { "capture-\($0).png" } + ["old.png"]
            #expect(result.captures.map { $0.url.lastPathComponent } == expected)
            #expect(RecentCaptures.scan(folder: folder, now: now).captures == result.captures)
            let later = RecentCaptures.scan(folder: folder, now: now.addingTimeInterval(365 * day))
            #expect(later.captures.map { $0.url.lastPathComponent } == ["future.png"] + expected)
            #expect(FileManager.default.fileExists(atPath: old.path))
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 16)
        }
    }

    @Test func legacyCapturesUseBirthDateWithoutStrictFilenameAgreement() throws {
        try withFolder { folder in
            let legacy = folder.appendingPathComponent("Screenshot-2020-01-01-01.00.00.png")
            try Data([1]).write(to: legacy)
            try Data([1]).write(to: folder.appendingPathComponent("unrelated.png"))
            let result = RecentCaptures.scan(folder: folder)
            #expect(result.captures.map { $0.url.lastPathComponent } == [legacy.lastPathComponent])
            #expect(abs(result.captures[0].capturedAt.timeIntervalSinceNow) < 10)
        }
    }

    @Test func folderChangesDeletionRenamingAndMissingFolder() throws {
        try withFolder { folder in
            let one = folder.appendingPathComponent("one", isDirectory: true)
            let two = folder.appendingPathComponent("two", isDirectory: true)
            try FileManager.default.createDirectory(at: one, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: two, withIntermediateDirectories: true)
            let original = one.appendingPathComponent("Screenshot-2026-11-21-10.00.00.png")
            try Data([1]).write(to: original)
            RecentCaptures.recordCapture(at: original)
            let renamed = one.appendingPathComponent("renamed.png")
            try FileManager.default.moveItem(at: original, to: renamed)
            #expect(RecentCaptures.scan(folder: one).captures.map { $0.url.lastPathComponent } == [renamed.lastPathComponent])
            #expect(RecentCaptures.scan(folder: two).captures.isEmpty)
            try FileManager.default.removeItem(at: renamed)
            #expect(RecentCaptures.scan(folder: one).captures.isEmpty)
            let missing = folder.appendingPathComponent("missing")
            #expect(RecentCaptures.scan(folder: missing).captures.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: missing.path))
        }
    }

    @Test func trashingOneNewCaptureIgnoresAgeAndProtectsReplacements() throws {
        try withFolder { folder in
            let manager = FileManager.default
            let trash = folder.appendingPathComponent("test-trash", isDirectory: true)
            try manager.createDirectory(at: trash, withIntermediateDirectories: false)
            let now = Date()
            for n in 0..<3 {
                let url = folder.appendingPathComponent("capture-\(n).png")
                try Data([UInt8(n)]).write(to: url)
                #expect(RecentCaptures.recordCapture(at: url, date: now.addingTimeInterval(-Double(n))))
            }
            let captures = RecentCaptures.scan(folder: folder, now: now).captures
            try #require(captures.count == 3)
            #expect(ScreenshotCleanup(folder: folder).count == 0)
            let result = ScreenshotCleanup(capture: captures[1]).moveToTrash { url in
                try manager.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
            }
            #expect(result.moved == 1)
            #expect(try manager.contentsOfDirectory(atPath: trash.path) == ["capture-1.png"])
            #expect(RecentCaptures.scan(folder: folder).captures == [captures[0], captures[2]])

            // A fresh screenshot could reuse the path between a menu refresh and a click.
            let original = captures[0]
            try manager.moveItem(at: original.url, to: folder.appendingPathComponent("renamed.png"))
            try Data([9]).write(to: original.url)
            #expect(RecentCaptures.recordCapture(at: original.url, date: original.capturedAt))
            try manager.setAttributes([.modificationDate: original.modifiedAt], ofItemAtPath: original.url.path)
            let stale = ScreenshotCleanup(capture: original).moveToTrash { _ in Issue.record("Moved a replacement") }
            #expect(stale.skipped == 1)
            #expect(try Data(contentsOf: original.url) == Data([9]))
        }
    }

    @Test func cleanupOnlyMovesRecognizedCapturesStrictlyOlderThanThirtyDays() throws {
        try withFolder { folder in
            let files = FileManager.default
            let day: TimeInterval = 24 * 60 * 60
            // Simulate a visit next month so an untagged legacy capture is old enough too.
            let now = Date().addingTimeInterval(31 * day)
            let cutoff = now.addingTimeInterval(-30 * day)
            let nested = folder.appendingPathComponent("nested", isDirectory: true)
            let trash = folder.appendingPathComponent("test-trash", isDirectory: true)
            try files.createDirectory(at: nested, withIntermediateDirectories: false)
            try files.createDirectory(at: trash, withIntermediateDirectories: false)
            let legacy = "Screenshot-2020-01-01-01.00.00.png"
            let data = Data([1, 2, 3])
            for name in [legacy, "unrelated.png"] { try data.write(to: folder.appendingPathComponent(name)) }
            for (name, age) in [("renamed.png", -1), ("boundary.png", 0), ("recent.png", 1),
                                (".hidden.png", -1), ("other.txt", -1), ("nested/old.png", -1)] {
                let url = folder.appendingPathComponent(name)
                try data.write(to: url)
                #expect(RecentCaptures.recordCapture(at: url, date: cutoff.addingTimeInterval(Double(age))))
            }
            let link = folder.appendingPathComponent("Screenshot-2020-01-01-02.00.00.png")
            try files.createSymbolicLink(at: link, withDestinationURL: nested.appendingPathComponent("old.png"))
            let plan = ScreenshotCleanup(folder: folder, now: now)
            #expect(plan.error == nil)
            #expect(plan.count == 2)
            #expect(plan.bytes == 6)
            #expect(try files.contentsOfDirectory(atPath: trash.path).isEmpty)
            #expect(RecentCaptures.scan(folder: folder, now: now).captures.count == 4)
            let result = plan.moveToTrash { url in
                try files.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
            }
            #expect(result.moved == 2)
            #expect(result.failed == 0)
            #expect(result.skipped == 0)
            #expect(try files.contentsOfDirectory(atPath: trash.path).sorted() == [legacy, "renamed.png"])
            let remaining = RecentCaptures.scan(folder: folder, now: now).captures
            #expect(remaining.map { $0.url.lastPathComponent } == ["recent.png", "boundary.png"])
            #expect(ScreenshotCleanup(folder: folder, now: now).count == 0)
            #expect(files.fileExists(atPath: link.path))
            #expect(files.fileExists(atPath: folder.appendingPathComponent("unrelated.png").path))
        }
    }

    @Test func cleanupRechecksFilesAndNeverPermanentlyDeletesOnFailure() throws {
        try withFolder { folder in
            let files = FileManager.default
            let old = Date().addingTimeInterval(-60 * 24 * 60 * 60)
            func makeFile(_ name: String) throws -> URL {
                let url = folder.appendingPathComponent(name)
                try Data([1]).write(to: url)
                #expect(RecentCaptures.recordCapture(at: url, date: old))
                try files.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
                return url
            }
            let original = try makeFile("original.png")
            let changed = try makeFile("changed.png")
            let missing = try makeFile("missing.png")
            let locked = try makeFile("locked.png")
            let plan = ScreenshotCleanup(folder: folder)
            #expect(plan.count == 4)
            try files.moveItem(at: original, to: folder.appendingPathComponent("moved.png"))
            _ = try makeFile("original.png") // same size and timestamps, different file
            #expect(RecentCaptures.recordCapture(at: changed))
            try files.removeItem(at: missing)
            _ = try makeFile("added-after-confirmation.png")
            var attempts: [URL] = []
            let result = plan.moveToTrash { url in
                attempts.append(url)
                throw CocoaError(.fileWriteNoPermission)
            }
            #expect(attempts.count == 2)
            #expect(attempts.first?.resolvingSymlinksInPath() == locked.resolvingSymlinksInPath())
            #expect(attempts.last?.lastPathComponent.hasPrefix("Screenshot Utility Cleanup ") == true)
            #expect(result.moved == 0)
            #expect(result.skipped == 3)
            #expect(result.failed == 1)
            #expect(result.firstError != nil)
            #expect(result.recoveryFolder == nil)
            #expect(try Data(contentsOf: locked) == Data([1]))
            #expect(try files.contentsOfDirectory(atPath: folder.path).count == 5)
        }
    }

    @Test func cleanupGroupsOnlyDeniedFilesAndKeepsTheirNames() throws {
        try withFolder { folder in
            let files = FileManager.default
            let trash = folder.appendingPathComponent("test-trash", isDirectory: true)
            try files.createDirectory(at: trash, withIntermediateDirectories: false)
            let old = Date().addingTimeInterval(-45 * 86_400)
            let names = (0..<825).map { "capture-\($0).png" }
            for name in names + ["direct.png", "unavailable.png", "changed.png"] {
                let file = folder.appendingPathComponent(name)
                try Data(name.utf8).write(to: file)
                #expect(RecentCaptures.recordCapture(at: file, date: old))
            }
            let plan = ScreenshotCleanup(folder: folder)
            var group: URL?
            let result = plan.moveToTrash { url in
                let destination = trash.appendingPathComponent(url.lastPathComponent)
                switch url.lastPathComponent {
                case "direct.png":
                    try files.moveItem(at: url, to: destination)
                case "unavailable.png":
                    throw CocoaError(.fileWriteVolumeReadOnly)
                case "changed.png":
                    #expect(RecentCaptures.recordCapture(at: url))
                    throw CocoaError(.fileWriteNoPermission)
                default:
                    if url.pathExtension == "png" { throw CocoaError(.fileWriteNoPermission) }
                    #expect(group == nil)
                    try files.moveItem(at: url, to: destination)
                    group = destination
                }
            }
            #expect(result.moved == 826)
            #expect(result.skipped == 1)
            #expect(result.failed == 1)
            #expect(result.recoveryFolder == nil)
            let batched = try #require(group)
            #expect(try Set(files.contentsOfDirectory(atPath: batched.path)) == Set(names))
            for name in names {
                #expect(try Data(contentsOf: batched.appendingPathComponent(name)) == Data(name.utf8))
            }
            #expect(try files.contentsOfDirectory(atPath: folder.path).sorted() == ["changed.png", "test-trash", "unavailable.png"])
        }
    }

    @Test func cleanupPreservesBothFilesIfTheOriginalNameIsReusedDuringRollback() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("before.png")
            try Data([1]).write(to: file)
            #expect(RecentCaptures.recordCapture(at: file, date: Date().addingTimeInterval(-45 * 86_400)))
            let result = ScreenshotCleanup(folder: folder).moveToTrash { url in
                if url.hasDirectoryPath { try Data([2]).write(to: file, options: .withoutOverwriting) }
                throw CocoaError(.fileWriteNoPermission)
            }
            #expect(result.failed == 1)
            #expect(result.moved == 0)
            let recovery = try #require(result.recoveryFolder)
            #expect(try Data(contentsOf: recovery.appendingPathComponent(file.lastPathComponent)) == Data([1]))
            #expect(try Data(contentsOf: file) == Data([2]))
        }
    }

    @Test @MainActor func clipboardContainsOriginalImageAndRejectsCorruption() throws {
        try withFolder { folder in
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let png = bitmap.representation(using: .png, properties: [:])!
            let file = folder.appendingPathComponent("image.png")
            try png.write(to: file)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            try ImageClipboard.copy(file, to: board)
            #expect(board.data(forType: .init("public.png")) == png)
            let tiff = try #require(board.data(forType: .tiff))
            let pasted = try #require(NSBitmapImageRep(data: tiff))
            #expect(pasted.pixelsWide == 1200)
            #expect(pasted.pixelsHigh == 300)
            #expect(board.data(forType: .fileURL) == nil)
            let corrupt = folder.appendingPathComponent("corrupt.png")
            try Data("not an image".utf8).write(to: corrupt)
            #expect(throws: (any Error).self) { try ImageClipboard.copy(corrupt, to: board) }
            #expect(board.data(forType: .init("public.png")) == png)
        }
    }
    @Test @MainActor func largeImagesProvideTheirTIFFCopyOnDemand() throws {
        try withFolder { folder in
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 4000, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let png = bitmap.representation(using: .png, properties: [:])!
            let file = folder.appendingPathComponent("long.png")
            try png.write(to: file)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            try ImageClipboard.copy(file, to: board, lazyTIFFAbove: 1_000_000)
            #expect(board.data(forType: .init("public.png")) == png)
            let tiff = try #require(board.data(forType: .tiff))
            let pasted = try #require(NSBitmapImageRep(data: tiff))
            #expect(pasted.pixelsWide == 640)
            #expect(pasted.pixelsHigh == 4000)
        }
    }

    @Test func longCapturesPreviewTheirTopInsteadOfASliver() throws {
        try withFolder { folder in
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 12_000, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let long = folder.appendingPathComponent("long.png")
            try bitmap.representation(using: .png, properties: [:])!.write(to: long)
            let preview = try #require(CGImageSourceCreateWithURL(long as CFURL, nil).flatMap { GalleryView.thumbnail(from: $0) })
            #expect(preview.width == 352)
            #expect(GalleryView.isLongPreview(preview))
            let normal = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let wide = folder.appendingPathComponent("wide.png")
            try normal.representation(using: .png, properties: [:])!.write(to: wide)
            let fitted = try #require(CGImageSourceCreateWithURL(wide as CFURL, nil).flatMap { GalleryView.thumbnail(from: $0) })
            #expect(fitted.width == 352 && fitted.height == 88)
            #expect(!GalleryView.isLongPreview(fitted))
        }
    }

    @Test @MainActor func thumbnailTrashIsIndependentFromCopyAndTracksRapidRemovals() throws {
        let gallery = GalleryView()
        let now = Date()
        let captures = (0..<3).map { i in
            RecentCapture(url: URL(fileURLWithPath: "/nonexistent/test-\(i).png"),
                          capturedAt: now.addingTimeInterval(-Double(i)), modifiedAt: now, size: 1)
        }
        var copied: [URL] = []
        var marked: [RecentCapture] = []
        var requested: [RecentCapture] = []
        gallery.onCopy = { copied.append($0) }
        gallery.onMarkup = { marked.append($0) }
        gallery.onTrash = { requested.append($0) }
        gallery.update(captures, error: nil)
        gallery.prepareHeight(screenHeight: 800)
        let scroll = try #require(gallery.subviews.compactMap { $0 as? NSScrollView }.first)
        let document = try #require(scroll.documentView)
        let heading = try #require(gallery.heading.subviews.compactMap { $0 as? NSTextField }.first)
        func tiles() -> [CaptureTile] { document.subviews.compactMap { $0 as? CaptureTile } }
        let originals = tiles()
        try #require(originals.count == 3)
        for tile in originals {
            let x = tile.trashButton.frame
            let pencil = tile.markupButton.frame
            #expect(tile.hitTest(tile.convert(NSPoint(x: x.midX, y: x.midY), to: document)) === tile.trashButton)
            #expect(tile.hitTest(tile.convert(NSPoint(x: pencil.midX, y: pencil.midY), to: document)) === tile.markupButton)
            #expect(tile.hitTest(tile.convert(NSPoint(x: 85, y: 55), to: document)) === tile.copyButton)
            #expect(tile.trashButton.accessibilityLabel()?.contains(tile.capture.url.lastPathComponent) == true)
        }
        originals[1].markupButton.performClick(nil)
        originals[2].copyButton.performClick(nil)
        originals[0].trashButton.performClick(nil)
        originals[0].trashButton.performClick(nil)
        originals[1].trashButton.performClick(nil)
        #expect(requested == [captures[0], captures[1]])
        #expect(marked == [captures[1]])
        #expect(copied == [captures[2].url])
        #expect(!originals[0].copyButton.isEnabled)
        #expect(heading.stringValue == "Screenshots (3)")
        gallery.finishTrash(captures[0], moved: true)
        #expect(tiles().map(\.capture) == [captures[1], captures[2]])
        #expect(tiles().first?.trashButton.isEnabled == false)
        #expect(heading.stringValue == "Screenshots (2)")
        gallery.finishTrash(captures[1], moved: false)
        let retry = try #require(tiles().first)
        #expect(retry.trashButton.isEnabled)
        retry.trashButton.performClick(nil)
        gallery.finishTrash(captures[1], moved: true)
        let last = try #require(tiles().first)
        last.showPreview(nil)
        #expect(!last.copyButton.isEnabled)
        last.trashButton.performClick(nil)
        gallery.finishTrash(captures[2], moved: true)
        #expect(tiles().isEmpty)
        #expect(scroll.isHidden)
        #expect(heading.stringValue == "Screenshots (0)")
        #expect(requested == [captures[0], captures[1], captures[1], captures[2]])
        #expect(copied == [captures[2].url])
    }

    @Test @MainActor func galleryScrollsImmediatelyAndClampsToContent() throws {
        let gallery = GalleryView()
        let now = Date()
        let captures = (0..<16).map { index in
            RecentCapture(url: URL(fileURLWithPath: "/nonexistent/test-\(index).png"), capturedAt: now, modifiedAt: now, size: 0)
        }
        gallery.update(captures, error: nil)
        gallery.prepareHeight(screenHeight: 800)
        let scroll = try #require(gallery.subviews.compactMap { $0 as? NSScrollView }.first)
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -150, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        scroll.scrollWheel(with: event)
        #expect(scroll.contentView.bounds.minY > 0)
        for _ in 0..<100 { scroll.scrollWheel(with: event) }
        #expect(scroll.contentView.bounds.maxY <= (scroll.documentView?.bounds.height ?? 0) + 1)
        let up = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 150, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        for _ in 0..<100 { scroll.scrollWheel(with: up) }
        #expect(scroll.contentView.bounds.minY == 0)
        let tiles = try #require(scroll.documentView).subviews.compactMap { $0 as? CaptureTile }
        let inReadingOrder = tiles.sorted {
            $0.frame.minY == $1.frame.minY ? $0.frame.minX < $1.frame.minX : $0.frame.minY < $1.frame.minY
        }
        #expect(tiles == inReadingOrder)
        #expect(gallery.frame.height == 330)
        gallery.prepareHeight(screenHeight: 500)
        #expect(gallery.frame.height == 276) // keep all three capture commands visible
        gallery.update(Array(captures.prefix(1)), error: nil)
        gallery.prepareHeight(screenHeight: 800)
        #expect(scroll.documentView?.frame.height == gallery.frame.height)
    }

    @Test @MainActor func longHistoryLoadsOnlyNearbyRowsAndSelectsTheRightCapture() throws {
        let gallery = GalleryView()
        let now = Date()
        let captures = (0...2_000).map { index in
            RecentCapture(url: URL(fileURLWithPath: "/nonexistent/test-\(index).png"),
                          capturedAt: now.addingTimeInterval(-Double(index) * 3600), modifiedAt: now, size: 0)
        }
        var selected: URL?
        gallery.onCopy = { selected = $0 }
        gallery.update(captures, error: nil)
        gallery.prepareHeight(screenHeight: 800)
        let heading = try #require(gallery.heading.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(heading.stringValue == "Screenshots (\(captures.count.formatted()))")
        let scroll = try #require(gallery.subviews.compactMap { $0 as? NSScrollView }.first)
        let document = try #require(scroll.documentView)
        func tiles() -> [CaptureTile] { document.subviews.compactMap { $0 as? CaptureTile } }
        func jump(to y: CGFloat) {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        #expect(tiles().count <= 12)
        jump(to: document.bounds.height - scroll.contentView.bounds.height)
        #expect(tiles().count <= 12)
        let oldest = try #require(tiles().max { $0.frame.minY < $1.frame.minY })
        #expect(scroll.contentView.bounds.intersects(oldest.frame))
        oldest.copyButton.performClick(nil)
        #expect(selected == captures.last?.url)

        jump(to: 72_035)
        #expect(tiles().count <= 12)
        #expect(oldest.superview == nil)
        let before = scroll.contentView.bounds.minY
        gallery.update(Array(captures.dropFirst(2)), error: nil)
        #expect(heading.stringValue == "Screenshots (\((captures.count - 2).formatted()))")
        #expect(scroll.contentView.bounds.minY == before - 144)
        let anchor = try #require(tiles().first { $0.frame.contains(NSPoint(x: 60, y: scroll.contentView.bounds.minY)) })
        anchor.copyButton.performClick(nil)
        #expect(selected == captures[1_000].url)

        gallery.update(captures, error: nil, preservePosition: false)
        #expect(scroll.contentView.bounds.minY == 0)
        let newest = try #require(tiles().first { $0.frame.contains(NSPoint(x: 60, y: 30)) })
        newest.copyButton.performClick(nil)
        #expect(selected == captures.first?.url)
        gallery.update([], error: nil)
        #expect(tiles().isEmpty)
        #expect(scroll.isHidden)
        #expect(heading.stringValue == "Screenshots (0)")
        gallery.update([], error: "Can’t read the save folder")
        #expect(heading.stringValue == "Screenshots")
    }
}
