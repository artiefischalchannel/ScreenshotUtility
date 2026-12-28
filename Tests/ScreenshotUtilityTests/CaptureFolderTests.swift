import Testing
import Foundation
@testable import ScreenshotUtility

struct CaptureFolderTests {
    @Test func newInstallUsesScreenshotUtilityFolder() {
        let pictures = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(CaptureFolder.initialDirectory(pictures: pictures, legacyPath: nil) == pictures.appendingPathComponent("Screenshot Utility", isDirectory: true))
    }

    @Test func explicitLegacyFolderIsPreservedEvenWhenOffline() {
        let selected = "/Volumes/Offline Disk/My Captures"
        #expect(CaptureFolder.initialDirectory(pictures: URL(fileURLWithPath: "/unused"), legacyPath: selected).path == selected)
    }

    @Test(arguments: ["ScreenshotUtility", "SnipGoat"])
    func existingLegacyLibraryIsReusedWithoutMovingFiles(_ name: String) throws {
        let pictures = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = pictures.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pictures) }
        let capture = legacy.appendingPathComponent("Screenshot-existing.png")
        try Data([1, 2, 3]).write(to: capture)
        #expect(CaptureFolder.initialDirectory(pictures: pictures, legacyPath: nil) == legacy)
        #expect(try Data(contentsOf: capture) == Data([1, 2, 3]))
        #expect(!FileManager.default.fileExists(atPath: pictures.appendingPathComponent("Screenshot Utility").path))
    }
}
