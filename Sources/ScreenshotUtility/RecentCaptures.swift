import Foundation
import Darwin

struct RecentCapture: Equatable, Sendable {
    let url: URL
    let capturedAt: Date
    let modifiedAt: Date
    let size: Int
    var fileIdentifier: Data?
    var attributesModifiedAt: Date?
}

struct CaptureScan: Sendable {
    var captures: [RecentCapture]
    var error: String?
}

enum RecentCaptures {
    static let timestampAttribute = "local.screenshotutility.capturedAt"
    private static let keys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey, .creationDateKey,
        .contentModificationDateKey, .attributeModificationDateKey, .fileSizeKey, .fileResourceIdentifierKey
    ]
    private static let legacyName = #"^Screenshot-\d{4}-\d{2}-\d{2}-\d{2}\.\d{2}\.\d{2}(?:-[A-Fa-f0-9-]+)?\.png$"#

    // Extended attributes preserve an unambiguous capture instant across restarts and renames.
    // If the volume cannot store them, the original file's creation date remains a fallback.
    @discardableResult
    static func recordCapture(at url: URL, date: Date = Date()) -> Bool {
        var timestamp = date.timeIntervalSince1970
        return withUnsafeBytes(of: &timestamp) { bytes in
            setxattr(url.path, timestampAttribute, bytes.baseAddress, bytes.count, 0, 0) == 0
        }
    }

    static func recordedDate(at url: URL) -> Date? {
        var timestamp: Double = 0
        let count = withUnsafeMutableBytes(of: &timestamp) { bytes in
            getxattr(url.path, timestampAttribute, bytes.baseAddress, bytes.count, 0, 0)
        }
        guard count == MemoryLayout<Double>.size, timestamp.isFinite, timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }

    static func scan(folder: URL, now: Date = Date()) -> CaptureScan {
        do {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            let captures = files.compactMap { capture(at: $0, now: now) }.sorted { a, b in
                a.capturedAt == b.capturedAt ? a.url.lastPathComponent > b.url.lastPathComponent : a.capturedAt > b.capturedAt
            }
            return CaptureScan(captures: captures)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return CaptureScan(captures: [])
        } catch {
            return CaptureScan(captures: [], error: "Can’t read the save folder")
        }
    }

    static func capture(at url: URL, now: Date) -> RecentCapture? {
        guard url.pathExtension.lowercased() == "png",
              let values = try? url.resourceValues(forKeys: keys),
              values.isRegularFile == true, values.isSymbolicLink == false, values.isHidden != true else { return nil }
        let recorded = recordedDate(at: url)
        guard recorded != nil || url.lastPathComponent.range(of: legacyName, options: .regularExpression) != nil else { return nil }
        // Legacy capture names can disagree with creation time after a timezone change or selection delay.
        guard let date = recorded ?? values.creationDate ?? legacyDate(url),
              date.timeIntervalSince1970 <= now.timeIntervalSince1970 else { return nil }
        return RecentCapture(url: url, capturedAt: date, modifiedAt: values.contentModificationDate ?? date,
                             size: values.fileSize ?? 0, fileIdentifier: values.fileResourceIdentifier as? Data,
                             attributesModifiedAt: values.attributeModificationDate)
    }

    private static func legacyDate(_ url: URL) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd-HH.mm.ss"
        return formatter.date(from: String(url.deletingPathExtension().lastPathComponent.dropFirst(11).prefix(19)))
    }
}
