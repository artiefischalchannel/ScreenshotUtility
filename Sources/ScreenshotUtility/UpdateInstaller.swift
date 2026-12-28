import Foundation
import CryptoKit
import Security
import Darwin

/// One published version, as described by the update feed's `latest.json`.
struct UpdateRelease: Codable, Equatable, Sendable {
    let version: String
    /// The archive's location, relative to the feed URL.
    let path: String
    let sha256: String
    let size: Int
    let notes: String
    let minimumSystemVersion: String

    var isValid: Bool {
        version.range(of: #"^\d+(\.\d+){0,2}$"#, options: .regularExpression) != nil
            && path.range(of: #"^[A-Za-z0-9._/-]+\.zip$"#, options: .regularExpression) != nil
            && !path.hasPrefix("/") && !path.contains("..")
            && sha256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
            && (1...200_000_000).contains(size)
            && notes.utf8.count <= 8_000
            && minimumSystemVersion.range(of: #"^\d+(\.\d+){0,2}$"#, options: .regularExpression) != nil
    }
}

/// The steps of an update, kept free of UI so they can be tested on their own.
enum UpdateInstaller {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func fetchLatest(from feedURL: URL) async throws -> UpdateRelease {
        guard feedURL.scheme == "https", feedURL.user == nil, feedURL.password == nil else {
            throw Failure(message: "The update address must use HTTPS.")
        }
        let request = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        try validateResponse(response, expectedURL: feedURL)
        var data = Data()
        for try await byte in bytes {
            guard data.count < 64_000 else { throw Failure(message: "The update information is too large.") }
            data.append(byte)
        }
        return try decodeRelease(data)
    }

    static func decodeRelease(_ data: Data) throws -> UpdateRelease {
        guard data.count < 64_000,
              let release = try? JSONDecoder().decode(UpdateRelease.self, from: data), release.isValid else {
            throw Failure(message: "The update information isn't valid.")
        }
        return release
    }

    private static func validateResponse(_ response: URLResponse, expectedURL: URL) throws {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let finalURL = http.url, finalURL.scheme == "https", finalURL.host == expectedURL.host,
              finalURL.port == expectedURL.port else {
            throw Failure(message: "The update server didn't return the expected secure download.")
        }
    }

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let lhs = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let rhs = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right {
                return left > right
            }
        }
        return false
    }

    static func systemSupports(_ minimumVersion: String) -> Bool {
        let parts = minimumVersion.split(separator: ".").map { Int($0) ?? 0 }
        let version = OperatingSystemVersion(
            majorVersion: parts.first ?? 0,
            minorVersion: parts.count > 1 ? parts[1] : 0,
            patchVersion: parts.count > 2 ? parts[2] : 0
        )
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(version)
    }

    /// Screenshot Utility can only replace itself where it's allowed to write.
    static func installLocationProblem(for appURL: URL) -> String? {
        if appURL.path.contains("/AppTranslocation/") {
            return "macOS is running \(AppIdentity.name) from a temporary location. Move it to your Applications folder, open it from there, and try again."
        }
        let folder = appURL.deletingLastPathComponent()
        if !FileManager.default.isWritableFile(atPath: folder.path) {
            return "\(AppIdentity.name) can't write to \(folder.path). Move it to a folder you can change, such as Applications, and try again."
        }
        return nil
    }

    /// Download into a private directory; the caller removes it after installation.
    struct PreparedUpdate: Sendable {
        let folder: URL
        let app: URL
        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    static func prepare(_ release: UpdateRelease, feedURL: URL, bundleIdentifier: String, teamID: String?) async throws -> PreparedUpdate {
        try validateTrustConfiguration(teamID)
        guard release.isValid, !bundleIdentifier.isEmpty, feedURL.scheme == "https",
              let archiveURL = URL(string: release.path, relativeTo: feedURL)?.absoluteURL,
              archiveURL.host == feedURL.host else {
            throw Failure(message: "The update's download address isn't valid.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SnipGoat-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let request = URLRequest(url: archiveURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 60)
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            try validateResponse(response, expectedURL: archiveURL)
            guard response.expectedContentLength < 0 || response.expectedContentLength == release.size else {
                throw Failure(message: "The download size didn't match the published update.")
            }
            let archive = folder.appendingPathComponent("update.zip")
            guard FileManager.default.createFile(atPath: archive.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw Failure(message: "Couldn't create a temporary update file.")
            }
            let output = try FileHandle(forWritingTo: archive)
            do {
                var chunk = Data()
                var received = 0
                for try await byte in bytes {
                    guard received < release.size else { throw Failure(message: "The download was larger than the published update.") }
                    chunk.append(byte)
                    received += 1
                    if chunk.count == 65_536 {
                        try Task.checkCancellation()
                        try output.write(contentsOf: chunk)
                        chunk.removeAll(keepingCapacity: true)
                    }
                }
                try output.write(contentsOf: chunk)
                try output.close()
            } catch {
                try? output.close()
                throw error
            }
            let app = try await Task.detached(priority: .userInitiated) {
                try unpack(archive, release: release, into: folder, bundleIdentifier: bundleIdentifier, teamID: teamID)
            }.value
            try Task.checkCancellation()
            return PreparedUpdate(folder: folder, app: app)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    static func unpack(_ archive: URL, release: UpdateRelease, into folder: URL, bundleIdentifier: String, teamID: String?) throws -> URL {
        guard release.isValid else { throw Failure(message: "The update information isn't valid.") }
        let attributes = try FileManager.default.attributesOfItem(atPath: archive.path)
        guard (attributes[.size] as? NSNumber)?.intValue == release.size else {
            throw Failure(message: "The download was incomplete. Try again.")
        }
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == release.sha256 else {
            throw Failure(message: "The download didn't match the published update, so it wasn't installed.")
        }
        // Before extraction, reject paths, links and expansion sizes that could escape the temporary folder.
        let bundleName = try UpdateArchive.validate(data)
        let extracted = folder.appendingPathComponent("extracted", isDirectory: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, extracted.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Failure(message: "The update archive couldn't be opened.") }
        let app = extracted.appendingPathComponent(bundleName, isDirectory: true)
        try validateApp(app, release: release, bundleIdentifier: bundleIdentifier, teamID: teamID)
        return app
    }

    static func validateApp(_ app: URL, release: UpdateRelease, bundleIdentifier: String, teamID: String?) throws {
        let info = try readAppInfo(app)
        guard info["CFBundleIdentifier"] as? String == bundleIdentifier,
              info["CFBundleExecutable"] as? String == "SnipGoat",
              info["CFBundleShortVersionString"] as? String == release.version else {
            throw Failure(message: "The update isn't the expected \(AppIdentity.name) version.")
        }
        try verifySignature(of: app, teamID: teamID)
    }

    /// The real safeguard: only an app signed by our own team is installed, even if the download server were tampered with.
    static func validateTrustConfiguration(_ teamID: String?) throws {
        guard let teamID, teamID.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else {
            throw Failure(message: "Updates are disabled because this build has no valid trusted developer team configured.")
        }
    }

    static func verifySignature(of app: URL, teamID: String?) throws {
        try validateTrustConfiguration(teamID)
        guard let teamID else { throw Failure(message: "Missing trusted developer team.") }
        var requirement: SecRequirement?
        // Developer ID Application requirements: Apple TN3127.
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement else {
            throw Failure(message: "Could not create the developer signature requirement.")
        }
        let staticCode = try verifiedCode(of: app)
        guard SecStaticCodeCheckValidity(staticCode, validationFlags, requirement) == errSecSuccess else {
            throw Failure(message: "The update isn't signed with the trusted Developer ID Application certificate, so it wasn't installed.")
        }

        var information: CFDictionary?
        SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        let signingTeam = (information as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
        guard signingTeam == teamID else {
            throw Failure(message: "The update isn't signed by \(AppIdentity.name)'s developer, so it wasn't installed.")
        }
    }

    private static var validationFlags: SecCSFlags {
        SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
    }

    /// Integrity alone is testable with ad-hoc fixtures; it never authorizes installation.
    static func verifyCodeIntegrity(of app: URL) throws { _ = try verifiedCode(of: app) }

    private static func verifiedCode(of app: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, validationFlags, nil) == errSecSuccess else {
            throw Failure(message: "The update's code signature isn't valid, so it wasn't installed.")
        }
        return code
    }

    /// Swaps the app at `appURL` for `newApp`, keeping the same location.
    static func readAppInfo(_ app: URL) throws -> [String: Any] {
        // Bundle caches the old Info.plist at a running app's path, even after replacement.
        let file = app.appendingPathComponent("Contents/Info.plist")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? NSNumber)?.intValue ?? Int.max < 1_000_000 else {
            throw Failure(message: "The update's app information is invalid.")
        }
        let data = try Data(contentsOf: file)
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw Failure(message: "The update's app information is invalid.")
        }
        return info
    }

    static func replace(_ appURL: URL, with newApp: URL,
                        validate: (URL) throws -> Void = UpdateInstaller.verifyCodeIntegrity,
                        afterSwap: () throws -> Void = {}) throws {
        let original = try DirectoryIdentity(appURL)
        _ = try DirectoryIdentity(newApp)
        // Both entries exist throughout an atomic exchange. An interruption leaves the
        // previous version beside the current path, rather than leaving that path missing.
        let staged = appURL.deletingLastPathComponent().appendingPathComponent(".SnipGoat-update-\(UUID().uuidString).app")
        try FileManager.default.copyItem(at: newApp, to: staged)
        let candidate = try DirectoryIdentity(staged)
        func exchange() throws {
            let failure = renamex_np(appURL.path, staged.path, UInt32(RENAME_SWAP)) == 0 ? 0 : errno
            guard failure == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure)) }
        }
        var exchanged = false
        do {
            try validate(staged)
            try original.validate(appURL); try candidate.validate(staged)
            try exchange(); exchanged = true
            guard try DirectoryIdentity(appURL) == candidate, try DirectoryIdentity(staged) == original else {
                throw Failure(message: "An app changed during installation. The previous version was retained for recovery.")
            }
            try validate(appURL)
            try afterSwap()
        } catch {
            if exchanged {
                do {
                    guard try DirectoryIdentity(appURL) == candidate, try DirectoryIdentity(staged) == original else {
                        throw Failure(message: "The app paths changed before rollback.")
                    }
                    try exchange()
                } catch {
                    throw Failure(message: "Update rollback could not finish. Keep the recovery app at \(staged.path). \(error.localizedDescription)")
                }
            }
            // After a successful rollback this is the rejected candidate, never the old app.
            if (try? DirectoryIdentity(staged)) == candidate { try? FileManager.default.removeItem(at: staged) }
            throw error
        }
        if (try? DirectoryIdentity(staged)) == original { try? FileManager.default.removeItem(at: staged) }
    }

    /// Start the relaunch helper before committing the swap. If it cannot start, rollback is still possible.
    static func scheduleRelaunch(_ appURL: URL) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"", appURL.path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }
}

/// lstat prevents a symlink being treated as either app during the atomic swap.
private struct DirectoryIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
    init(_ url: URL) throws {
        var value = stat()
        guard lstat(url.path, &value) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard value.st_mode & S_IFMT == S_IFDIR else {
            throw UpdateInstaller.Failure(message: "The current app or update is not a regular app directory.")
        }
        device = value.st_dev
        inode = value.st_ino
    }
    func validate(_ url: URL) throws {
        guard try Self(url) == self else { throw UpdateInstaller.Failure(message: "An app changed during installation.") }
    }
}
