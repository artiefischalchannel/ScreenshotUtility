import Foundation

enum CaptureFolder {
    /// Keep the chosen path, even on an offline volume. When no preference is
    /// available, reuse an existing library without moving any screenshots.
    static func initialDirectory(pictures: URL, legacyPath: String?) -> URL {
        if let legacyPath, !legacyPath.isEmpty {
            return URL(fileURLWithPath: legacyPath, isDirectory: true)
        }
        let current = pictures.appendingPathComponent(AppIdentity.name, isDirectory: true)
        for name in [AppIdentity.name, AppIdentity.legacyName, "ScreenshotUtility"] {
            let folder = pictures.appendingPathComponent(name, isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return folder
            }
        }
        return current
    }
}
