import Foundation

enum CaptureResult: Equatable {
    case saved
    case failed(Int32)

    /// The rectangle is in global display points. Let macOS handle native scale and PNG metadata.
    static func capture(_ rect: CGRect, to url: URL) throws -> CaptureResult {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let area = rect.integral
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-R\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", url.path]
        try process.run()
        process.waitUntilExit()
        return from(exitStatus: process.terminationStatus, outputExists: FileManager.default.fileExists(atPath: url.path))
    }

    /// Escape ends the picker before we launch a process. Missing output is now a real failure.
    static func from(exitStatus: Int32, outputExists: Bool) -> CaptureResult {
        if exitStatus == 0 && outputExists { return .saved }
        return .failed(exitStatus)
    }
}
