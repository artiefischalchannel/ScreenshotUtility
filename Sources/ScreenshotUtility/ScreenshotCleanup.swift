import Darwin
import Foundation

/// A one-time selection. Files added or changed after the confirmation appears stay in place.
struct ScreenshotCleanup: Sendable {
    private let candidates: [RecentCapture]
    private let now: Date
    let error: String?

    var count: Int { candidates.count }
    var bytes: Int64 { candidates.reduce(0) { $0 + Int64($1.size) } }

    /// An explicit gallery selection can be any age. Keep the exact file the
    /// user saw so the same identity and change checks apply before moving it.
    init(capture: RecentCapture) {
        candidates = [capture]
        now = Date()
        error = nil
    }

    init(folder: URL, now: Date = Date()) {
        let scan = RecentCaptures.scan(folder: folder, now: now)
        let cutoff = now.timeIntervalSince1970 - 30 * 24 * 60 * 60
        candidates = scan.captures.filter { $0.capturedAt.timeIntervalSince1970 < cutoff }
        self.now = now
        error = scan.error
    }

    struct Result: Sendable {
        var moved = 0
        var skipped = 0
        var failed = 0
        var firstError: String?
        var recoveryFolder: URL?

        mutating func recordFailure(_ error: Error, count: Int = 1) {
            failed += count
            if firstError == nil { firstError = error.localizedDescription }
        }
    }

    // Directory listings cache metadata. Always check a fresh URL, including
    // after a move within the same volume, when the path alone has changed.
    private func unchanged(_ capture: RecentCapture, at location: URL) -> Bool {
        var url = location
        url.removeAllCachedResourceValues()
        guard let current = RecentCaptures.capture(at: url, now: now) else { return false }
        return current.fileIdentifier == capture.fileIdentifier && current.size == capture.size
            && current.modifiedAt == capture.modifiedAt && current.capturedAt == capture.capturedAt
            && (location != capture.url || current.attributesModifiedAt == capture.attributesModifiedAt)
    }

    func moveToTrash(using trash: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) -> Result {
        var result = Result()
        var denied: [RecentCapture] = []
        for capture in candidates {
            guard unchanged(capture, at: capture.url) else {
                result.skipped += 1
                continue
            }
            do {
                try trash(capture.url)
                result.moved += 1
            } catch let error as CocoaError where error.code == .fileWriteNoPermission {
                denied.append(capture)
            } catch {
                result.recordFailure(error)
            }
        }
        if !denied.isEmpty { trashAsFolder(denied, using: trash, result: &result) }
        return result
    }

    // macOS can allow organizing existing Desktop files but refuse to trash
    // them individually. Keep the originals together in a visible, restorable
    // folder on the same volume. Never fall back to permanent deletion.
    private func trashAsFolder(_ denied: [RecentCapture], using trash: (URL) throws -> Void, result: inout Result) {
        let files = FileManager.default
        let parent = denied[0].url.deletingLastPathComponent()
        let folder = parent.appendingPathComponent("\(AppIdentity.name) Cleanup \(UUID().uuidString.prefix(8))", isDirectory: true)
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            result.recordFailure(error, count: denied.count)
            return
        }

        var grouped: [(capture: RecentCapture, url: URL)] = []
        for capture in denied {
            guard unchanged(capture, at: capture.url) else {
                result.skipped += 1
                continue
            }
            let destination = folder.appendingPathComponent(capture.url.lastPathComponent)
            do {
                try files.moveItem(at: capture.url, to: destination)
                grouped.append((capture, destination))
            } catch {
                result.recordFailure(error)
            }
        }

        do {
            if !grouped.isEmpty {
                // Include hidden entries in this check. Nothing added by another
                // process may be swept up in the confirmed set.
                guard grouped.allSatisfy({ unchanged($0.capture, at: $0.url) }),
                      try files.contentsOfDirectory(atPath: folder.path).count == grouped.count else {
                    throw CleanupChanged()
                }
                try trash(folder)
                result.moved += grouped.count
                return
            }
        } catch {
            result.recordFailure(error, count: grouped.count)
            for (capture, url) in grouped {
                do {
                    // moveItem refuses to overwrite a new file at the old path.
                    try files.moveItem(at: url, to: capture.url)
                } catch {
                    result.recoveryFolder = folder
                }
            }
        }
        // rmdir can only remove an empty folder, even if a new file just arrived.
        if rmdir(folder.path) != 0 && files.fileExists(atPath: folder.path) {
            result.recoveryFolder = folder
        }
    }

    private struct CleanupChanged: LocalizedError {
        var errorDescription: String? { "The contents of the cleanup folder changed during cleanup." }
    }
}
