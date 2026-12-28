import Foundation

/// Releases are small, plain ZIPs with one app and optional macOS metadata.
/// Inspect the directory AND local names before giving an archive to ditto.
enum UpdateArchive {
    static func validate(_ data: Data) throws -> String {
        func fail() -> UpdateInstaller.Failure {
            .init(message: "The update archive contains an unsupported or unsafe entry.")
        }
        func u16(_ offset: Int) throws -> Int {
            guard offset >= 0, offset + 2 <= data.count else { throw fail() }
            return Int(data[offset]) | Int(data[offset + 1]) << 8
        }
        func u32(_ offset: Int) throws -> Int {
            try u16(offset) | u16(offset + 2) << 16
        }
        guard data.count >= 22 else { throw fail() }
        var end: Int?
        for offset in stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1) {
            if try u32(offset) == 0x06054b50, try offset + 22 + u16(offset + 20) == data.count {
                end = offset
                break
            }
        }
        guard let end, try u16(end + 4) == 0, try u16(end + 6) == 0,
              try u16(end + 8) == u16(end + 10) else { throw fail() }
        let count = try u16(end + 10)
        let directorySize = try u32(end + 12)
        let directoryStart = try u32(end + 16)
        guard count > 0, count < 10_000, directoryStart + directorySize == end else { throw fail() }
        var offset = directoryStart
        var expanded = 0
        var names = Set<String>()
        var bundleName: String?
        for _ in 0..<count {
            guard try u32(offset) == 0x02014b50 else { throw fail() }
            let flags = try u16(offset + 8)
            let method = try u16(offset + 10)
            let compressed = try u32(offset + 20)
            let uncompressed = try u32(offset + 24)
            let length = try u16(offset + 28)
            let extra = try u16(offset + 30)
            let comment = try u16(offset + 32)
            let attributes = try u32(offset + 38)
            let local = try u32(offset + 42)
            let next = offset + 46 + length + extra + comment
            guard flags & 1 == 0, [0, 8].contains(method), length > 0, next <= end,
                  let name = String(data: data[(offset + 46)..<(offset + 46 + length)], encoding: .utf8) else { throw fail() }
            let components = name.split(separator: "/", omittingEmptySubsequences: false)
            guard !name.hasPrefix("/"), !name.contains("\\"), !name.contains(":"),
                  !name.unicodeScalars.contains(where: { $0.value < 32 }),
                  !components.contains(".."), !components.contains("."),
                  names.insert(name.lowercased()).inserted else { throw fail() }
            // A release may use the original or the new Finder name, never both.
            let root = String(components[0])
            if root != "__MACOSX" {
                guard root == AppIdentity.bundleName || root == AppIdentity.legacyBundleName,
                      bundleName == nil || bundleName == root else { throw fail() }
                bundleName = root
            }
            let type = (attributes >> 16) & 0o170000
            guard [0, 0o040000, 0o100000].contains(type) else { throw fail() } // no links, devices, FIFOs
            expanded += uncompressed
            guard expanded <= 500_000_000, compressed <= data.count else { throw fail() }
            guard try u32(local) == 0x04034b50, try u16(local + 6) == flags, try u16(local + 8) == method,
                  try u16(local + 26) == length else { throw fail() }
            let localExtra = try u16(local + 28)
            let body = local + 30 + length + localExtra
            guard body + compressed <= directoryStart,
                  data[(local + 30)..<(local + 30 + length)] == data[(offset + 46)..<(offset + 46 + length)] else { throw fail() }
            offset = next
        }
        guard offset == end, let bundleName,
              names.contains(bundleName.lowercased() + "/contents/info.plist") else { throw fail() }
        return bundleName
    }
}
