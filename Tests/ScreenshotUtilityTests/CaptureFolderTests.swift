import Testing
import Foundation
@testable import ScreenshotUtility

struct CaptureFolderTests {
    @Test func newInstallUsesSnipGoatFolder() {
        let pictures = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(CaptureFolder.initialDirectory(pictures: pictures, legacyPath: nil) == pictures.appendingPathComponent("SnipGoat", isDirectory: true))
    }

    @Test func explicitLegacyFolderIsPreservedEvenWhenOffline() {
        let selected = "/Volumes/Offline Disk/My Captures"
        #expect(CaptureFolder.initialDirectory(pictures: URL(fileURLWithPath: "/unused"), legacyPath: selected).path == selected)
    }

    @Test func existingLegacyLibraryIsReusedWithoutMovingFiles() throws {
        let pictures = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = pictures.appendingPathComponent("ScreenshotUtility", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pictures) }
        let capture = legacy.appendingPathComponent("Screenshot-existing.png")
        try Data([1, 2, 3]).write(to: capture)
        #expect(CaptureFolder.initialDirectory(pictures: pictures, legacyPath: nil) == legacy)
        #expect(try Data(contentsOf: capture) == Data([1, 2, 3]))
        #expect(!FileManager.default.fileExists(atPath: pictures.appendingPathComponent("SnipGoat").path))
    }
}
