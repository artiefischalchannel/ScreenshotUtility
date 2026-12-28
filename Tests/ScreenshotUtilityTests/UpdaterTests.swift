import CryptoKit
import Foundation
import Testing
@testable import ScreenshotUtility

/// Builds tiny signed app bundles and update feeds in a temporary folder.
final class UpdateFixture {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("snipgoat-update-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    static var developerIDHash: String? {
        let output = run("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"]).output
        return output.split(separator: "\n")
            .first { $0.contains("\"Developer ID Application:") }?
            .split(separator: " ", omittingEmptySubsequences: true)
            .dropFirst().first.map(String.init)
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try? process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func makeApp(at folder: URL, bundleIdentifier: String = "test.snipgoat.updater", version: String, signWith identity: String = "-") throws -> URL {
        let app = folder.appendingPathComponent("SnipGoat.app", isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent("SnipGoat"))
        let info: [String: Any] = [
            "CFBundleExecutable": "SnipGoat",
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": version
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let signed = Self.run("/usr/bin/codesign", ["--force", "--timestamp=none", "--sign", identity, app.path])
        #expect(signed.status == 0, "codesign: \(signed.output)")
        return app
    }

    /// Zips `app` and writes a `latest.json` that describes it. Returns the feed URL.
    func publish(_ app: URL, version: String, tamper: (inout UpdateRelease) -> Void = { _ in }) throws -> (feed: URL, release: UpdateRelease) {
        let feedFolder = root.appendingPathComponent("feed", isDirectory: true)
        let path = "releases/\(version)/SnipGoat-\(version).zip"
        let archive = feedFolder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        Self.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, archive.path])

        let data = try Data(contentsOf: archive)
        var release = UpdateRelease(
            version: version,
            path: path,
            sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            size: data.count,
            notes: "Test release",
            minimumSystemVersion: "14.0"
        )
        tamper(&release)
        let feed = feedFolder.appendingPathComponent("latest.json")
        try JSONEncoder().encode(release).write(to: feed)
        return (feed, release)
    }

    func prepare(_ release: UpdateRelease, feedURL: URL, bundleIdentifier: String, teamID: String?) throws -> URL {
        let work = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let archive = feedURL.deletingLastPathComponent().appendingPathComponent(release.path)
        return try UpdateInstaller.unpack(archive, release: release, into: work, bundleIdentifier: bundleIdentifier, teamID: teamID)
    }

    func version(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }
}

@Suite struct UpdaterTests {
    @Test func versionsCompareNumerically() {
        #expect(UpdateInstaller.isVersion("0.2.0", newerThan: "0.1.9"))
        #expect(UpdateInstaller.isVersion("0.10.0", newerThan: "0.9.0"))
        #expect(UpdateInstaller.isVersion("1.0", newerThan: "0.9.9"))
        #expect(!UpdateInstaller.isVersion("0.2.0", newerThan: "0.2.0"))
        #expect(!UpdateInstaller.isVersion("0.2", newerThan: "0.2.0"))
        #expect(!UpdateInstaller.isVersion("0.1.9", newerThan: "0.2.0"))
    }

    @Test func manifestsWithUnsafeValuesAreRejected() async throws {
        let fixture = try UpdateFixture()
        let app = try fixture.makeApp(at: fixture.root.appendingPathComponent("new"), version: "1.2.3")
        let good = try fixture.publish(app, version: "1.2.3")
        #expect(good.release.isValid)

        for tamper: (inout UpdateRelease) -> Void in [
            { $0 = UpdateRelease(version: $0.version, path: "../../etc/evil.zip", sha256: $0.sha256, size: $0.size, notes: "", minimumSystemVersion: "14.0") },
            { $0 = UpdateRelease(version: $0.version, path: "https://elsewhere.example/x.zip", sha256: $0.sha256, size: $0.size, notes: "", minimumSystemVersion: "14.0") },
            { $0 = UpdateRelease(version: "1.2.3-beta", path: $0.path, sha256: $0.sha256, size: $0.size, notes: "", minimumSystemVersion: "14.0") },
            { $0 = UpdateRelease(version: $0.version, path: $0.path, sha256: "abc", size: $0.size, notes: "", minimumSystemVersion: "14.0") }
        ] {
            let bad = try fixture.publish(app, version: "1.2.3", tamper: tamper)
            #expect(throws: UpdateInstaller.Failure.self) {
                _ = try UpdateInstaller.decodeRelease(Data(contentsOf: bad.feed))
            }
        }
    }

    @Test func aPreparedAppIsSwappedIn() async throws {
        let fixture = try UpdateFixture()
        let installed = try fixture.makeApp(at: fixture.root.appendingPathComponent("Applications"), version: "1.0.0")
        let newApp = try fixture.makeApp(at: fixture.root.appendingPathComponent("build"), version: "1.2.3")
        let (feed, _) = try fixture.publish(newApp, version: "1.2.3")

        let release = try UpdateInstaller.decodeRelease(Data(contentsOf: feed))
        #expect(UpdateInstaller.isVersion(release.version, newerThan: "1.0.0"))
        // Signature trust is tested separately; this fixture exercises the filesystem swap only.
        try UpdateInstaller.replace(installed, with: newApp)

        #expect(fixture.version(of: installed) == "1.2.3")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: installed.deletingLastPathComponent().path)
        #expect(leftovers == ["SnipGoat.app"], "no staging copies are left behind")
    }

    @Test func postSwapFailureRestoresThePreviousSignedAppAndSourceRevision() throws {
        let fixture = try UpdateFixture()
        let installed = try fixture.makeApp(at: fixture.root.appendingPathComponent("Applications"), version: "1.0.0")
        let newApp = try fixture.makeApp(at: fixture.root.appendingPathComponent("build"), version: "1.2.3")
        let infoURL = installed.appendingPathComponent("Contents/Info.plist")
        let info = try #require(NSMutableDictionary(contentsOf: infoURL))
        info["SnipGoatSourceRevision"] = "fixture-old-source"
        #expect(info.write(to: infoURL, atomically: true))
        #expect(UpdateFixture.run("/usr/bin/codesign", ["--force", "--timestamp=none", "--sign", "-", installed.path]).status == 0)
        let before = try Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist"))
        #expect(throws: UpdateInstaller.Failure.self) {
            try UpdateInstaller.replace(installed, with: newApp, afterSwap: {
                #expect(fixture.version(of: installed) == "1.2.3")
                throw UpdateInstaller.Failure(message: "Injected post-swap launch check failure")
            })
        }
        #expect(fixture.version(of: installed) == "1.0.0")
        #expect(NSDictionary(contentsOf: infoURL)?["SnipGoatSourceRevision"] as? String == "fixture-old-source")
        #expect(try Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist")) == before)
        try UpdateInstaller.verifyCodeIntegrity(of: installed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: installed.deletingLastPathComponent().path) == ["SnipGoat.app"])
    }

    @Test func invalidStagedUpdateLeavesInstalledAppUntouched() throws {
        let fixture = try UpdateFixture()
        let installed = try fixture.makeApp(at: fixture.root.appendingPathComponent("Applications"), version: "1.0.0")
        let newApp = try fixture.makeApp(at: fixture.root.appendingPathComponent("build"), version: "1.2.3")
        try Data("broken executable".utf8).write(to: newApp.appendingPathComponent("Contents/MacOS/SnipGoat"))
        let before = try Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist"))
        #expect(throws: UpdateInstaller.Failure.self) { try UpdateInstaller.replace(installed, with: newApp) }
        #expect(try Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist")) == before)
    }

    @Test func tamperedOrWrongUpdatesAreRefused() async throws {
        let fixture = try UpdateFixture()
        let newApp = try fixture.makeApp(at: fixture.root.appendingPathComponent("build"), version: "1.2.3")

        let corrupted = try fixture.publish(newApp, version: "1.2.3") { release in
            release = UpdateRelease(version: release.version, path: release.path, sha256: String(repeating: "0", count: 64),
                                    size: release.size, notes: "", minimumSystemVersion: "14.0")
        }
        do {
            _ = try fixture.prepare(corrupted.release, feedURL: corrupted.feed, bundleIdentifier: "test.snipgoat.updater", teamID: "AAAAAAAAAA")
            Issue.record("Expected the hash check to reject the archive")
        } catch let failure as UpdateInstaller.Failure {
            #expect(failure.message.contains("didn't match the published update"))
        }

        let good = try fixture.publish(newApp, version: "1.2.3")
        do {
            _ = try fixture.prepare(good.release, feedURL: good.feed, bundleIdentifier: "local.snipgoat.app", teamID: "AAAAAAAAAA")
            Issue.record("Expected the bundle identity check to reject the archive")
        } catch let failure as UpdateInstaller.Failure {
            #expect(failure.message.contains("isn't the expected Screenshot Utility version"))
        }
        do {
            _ = try fixture.prepare(good.release, feedURL: good.feed, bundleIdentifier: "test.snipgoat.updater", teamID: "YSDHLRM8J9")
            Issue.record("Expected the developer certificate check to reject the archive")
        } catch let failure as UpdateInstaller.Failure {
            #expect(failure.message.contains("trusted Developer ID Application certificate"))
        }
    }

    @Test func unconfiguredAndAdHocUpdatesAreRejected() throws {
        let fixture = try UpdateFixture()
        let app = try fixture.makeApp(at: fixture.root, version: "1.0.0")
        for team in [nil, "", " ", "not a team", "AAAAAAAAAA"] as [String?] {
            #expect(throws: UpdateInstaller.Failure.self) { try UpdateInstaller.verifySignature(of: app, teamID: team) }
        }
        // This same integrity check accepts the ad-hoc fixture before corruption and rejects it after.
        try UpdateInstaller.verifyCodeIntegrity(of: app)
        try Data("tampered".utf8).write(to: app.appendingPathComponent("Contents/MacOS/SnipGoat"))
        do {
            try UpdateInstaller.verifyCodeIntegrity(of: app)
            Issue.record("Expected corrupted code to fail integrity verification")
        } catch let failure as UpdateInstaller.Failure {
            #expect(failure.message.contains("code signature isn't valid"))
        }
    }

    @Test(.enabled(if: UpdateFixture.developerIDHash != nil, "needs a Developer ID certificate"),
          arguments: ["SnipGoat.app", "Screenshot Utility.app"])
    func anUpdateSignedByOurTeamIsAccepted(_ bundleName: String) async throws {
        let fixture = try UpdateFixture()
        let build = fixture.root.appendingPathComponent("build")
        let original = try fixture.makeApp(at: build, version: "1.2.3", signWith: UpdateFixture.developerIDHash!)
        let newApp = build.appendingPathComponent(bundleName, isDirectory: true)
        if original != newApp { try FileManager.default.moveItem(at: original, to: newApp) }
        let (feed, release) = try fixture.publish(newApp, version: "1.2.3")
        let prepared = try fixture.prepare(release, feedURL: feed, bundleIdentifier: "test.snipgoat.updater", teamID: "YSDHLRM8J9")
        #expect(fixture.version(of: prepared) == "1.2.3")
        #expect(prepared.lastPathComponent == bundleName)
    }

    @Test func renamedUpdateMustBeTheOnlyAppInTheArchive() throws {
        let fixture = try UpdateFixture()
        let parent = fixture.root.appendingPathComponent("build")
        let legacy = try fixture.makeApp(at: parent, version: "1.2.3")
        let renamed = parent.appendingPathComponent("Screenshot Utility.app", isDirectory: true)
        try FileManager.default.moveItem(at: legacy, to: renamed)
        let (feed, release) = try fixture.publish(renamed, version: "1.2.3")
        let archive = feed.deletingLastPathComponent().appendingPathComponent(release.path)
        #expect(try UpdateArchive.validate(Data(contentsOf: archive)) == "Screenshot Utility.app")

        try FileManager.default.copyItem(at: renamed, to: legacy)
        let mixed = fixture.root.appendingPathComponent("mixed.zip")
        let result = UpdateFixture.run("/usr/bin/ditto", ["-c", "-k", parent.path, mixed.path])
        #expect(result.status == 0)
        let data = try Data(contentsOf: mixed)
        #expect(throws: UpdateInstaller.Failure.self) { try UpdateArchive.validate(data) }
    }

    @Test func installLocationProblemsAreExplained() {
        #expect(UpdateInstaller.installLocationProblem(for: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/SnipGoat.app")) != nil)
        #expect(UpdateInstaller.installLocationProblem(for: URL(fileURLWithPath: "/System/Applications/SnipGoat.app")) != nil)
        #expect(UpdateInstaller.installLocationProblem(for: FileManager.default.temporaryDirectory.appendingPathComponent("SnipGoat.app")) == nil)
    }

    @Test func unsafeArchivePathsAndSymlinksAreRejectedBeforeExtraction() throws {
        let fixture = try UpdateFixture()
        let app = try fixture.makeApp(at: fixture.root.appendingPathComponent("build"), version: "1.2.3")
        let (feed, release) = try fixture.publish(app, version: "1.2.3")
        let archive = feed.deletingLastPathComponent().appendingPathComponent(release.path)
        let good = try Data(contentsOf: archive)
        #expect(try UpdateArchive.validate(good) == "SnipGoat.app")
        // A central-directory/local-header disagreement must never reach ditto.
        var mismatch = good
        let central = try #require(good.range(of: Data([0x50, 0x4b, 0x01, 0x02])))
        mismatch[central.lowerBound + 46] = 0x2f
        #expect(throws: UpdateInstaller.Failure.self) { try UpdateArchive.validate(mismatch) }
        // A Unix symlink entry is refused even if its path otherwise looks harmless.
        var link = good
        link[central.lowerBound + 40] = 0xff
        link[central.lowerBound + 41] = 0xa1
        #expect(throws: UpdateInstaller.Failure.self) { try UpdateArchive.validate(link) }
        #expect(throws: UpdateInstaller.Failure.self) { try UpdateArchive.validate(Data(good.prefix(100))) }
    }

    @Test func symlinkAtInstalledAppPathIsNeverReplaced() throws {
        let fixture = try UpdateFixture()
        let real = try fixture.makeApp(at: fixture.root.appendingPathComponent("real"), version: "1.0.0")
        let link = fixture.root.appendingPathComponent("SnipGoat.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let update = try fixture.makeApp(at: fixture.root.appendingPathComponent("new"), version: "1.2.3")
        #expect(throws: UpdateInstaller.Failure.self) { try UpdateInstaller.replace(link, with: update) }
        #expect(fixture.version(of: real) == "1.0.0")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
    }

    @Test func aDifferentDeveloperTeamCannotAuthorizeAnUpdate() throws {
        guard let signingIdentity = UpdateFixture.developerIDHash else { return }
        let fixture = try UpdateFixture()
        let app = try fixture.makeApp(at: fixture.root, version: "1.2.3", signWith: signingIdentity)
        #expect(throws: UpdateInstaller.Failure.self) { try UpdateInstaller.verifySignature(of: app, teamID: "AAAAAAAAAA") }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNIPGOAT_RELEASE_ARCHIVE"] != nil, "optional prepared-release validation"))
    func thePreparedNotarizedReleasePassesTheActualInstaller() throws {
        let file = try #require(ProcessInfo.processInfo.environment["SNIPGOAT_RELEASE_ARCHIVE"])
        let archive = URL(fileURLWithPath: file)
        let release = try UpdateInstaller.decodeRelease(Data(contentsOf: archive.deletingLastPathComponent().appendingPathComponent("latest.json")))
        let fixture = try UpdateFixture()
        let app = try UpdateInstaller.unpack(archive, release: release, into: fixture.root,
                                            bundleIdentifier: "com.artiefischal.snipgoat", teamID: "YSDHLRM8J9")
        #expect(fixture.version(of: app) == release.version)
    }
}
