import Foundation
import Darwin

/// Store editable objects on the same file as the PNG, just like the capture
/// timestamp. A move to Trash, Put Back or a rename carries them automatically.
enum MarkupStore {
    static let attribute = "com.artiefischal.snipgoat.markup.v1"
    private static let limit = 16 * 1024 * 1024

    struct SaveError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func load(from url: URL) throws -> Markup {
        let size = getxattr(url.path, attribute, nil, 0, 0, XATTR_NOFOLLOW)
        if size < 0 && (errno == ENOATTR || errno == ENOTSUP) { return Markup() }
        guard size > 0, size <= limit else { throw CocoaError(.fileReadCorruptFile) }
        var data = Data(count: size)
        let count = data.withUnsafeMutableBytes { bytes in
            getxattr(url.path, attribute, bytes.baseAddress, size, 0, XATTR_NOFOLLOW)
        }
        guard count == size else { throw CocoaError(.fileReadUnknown) }
        let artwork = try PropertyListDecoder().decode(Markup.self, from: data)
        guard artwork.isValid else { throw CocoaError(.fileReadCorruptFile) }
        return artwork
    }

    static func save(_ artwork: Markup, for capture: RecentCapture) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = artwork.isEmpty ? Data() : try encoder.encode(artwork)
        guard data.count <= limit else { throw SaveError("This markup is too large to store on the screenshot.") }
        // Open first and write through this descriptor so a replacement at the
        // original path cannot receive an old editor's pending autosave.
        let fd = open(capture.url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw SaveError("The original screenshot is no longer available.") }
        defer { close(fd) }
        var url = capture.url
        url.removeAllCachedResourceValues()
        guard let current = RecentCaptures.capture(at: url, now: Date()),
              current.fileIdentifier == capture.fileIdentifier, current.size == capture.size,
              current.modifiedAt == capture.modifiedAt, current.capturedAt == capture.capturedAt else {
            throw SaveError("The screenshot changed or moved. Its original pixels have been left alone.")
        }
        if artwork.isEmpty {
            if fremovexattr(fd, attribute, 0) == 0 || errno == ENOATTR { return }
        } else {
            let status = data.withUnsafeBytes { fsetxattr(fd, attribute, $0.baseAddress, data.count, 0, 0) }
            if status == 0 { return }
        }
        throw SaveError("macOS couldn’t save the editable markup in this folder. \(String(cString: strerror(errno)))")
    }
}

private extension Markup {
    var isValid: Bool {
        func valid(_ point: CGPoint) -> Bool { point.x.isFinite && point.y.isFinite }
        return nextNumber > 0 && nextNumber < Int.max
            && (connectedStrokes ?? []).allSatisfy { i in
                guard strokes.indices.contains(i), correction(for: i) == .freehand else { return false }
                let points = strokes[i]
                return points.count == 2 || (points.count >= 4 && points.first == points.last)
            }
            && pins.allSatisfy { pin in
                valid(pin.point) && valid(pin.origin) && pin.width.isFinite && pin.number > 0 && pin.number < nextNumber
                    && (pin.attachedStroke.map(strokes.indices.contains) ?? true)
            }
            && strokes.allSatisfy { !$0.isEmpty && $0.allSatisfy(valid) }
    }
}
