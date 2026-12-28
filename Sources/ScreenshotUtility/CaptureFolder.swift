import Foundation

enum CaptureFolder {
    /// Preserve an explicitly chosen folder or an existing ScreenshotUtility library.
    /// New installations save in Pictures/SnipGoat. Files are never moved or deleted.
    static func initialDirectory(pictures: URL, legacyPath: String?) -> URL {
        if let legacyPath, !legacyPath.isEmpty {
            return URL(fileURLWithPath: legacyPath, isDirectory: true)
        }
        let previous = pictures.appendingPathComponent("ScreenshotUtility", isDirectory: true)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: previous.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return previous
        }
        return pictures.appendingPathComponent("SnipGoat", isDirectory: true)
    }
}
