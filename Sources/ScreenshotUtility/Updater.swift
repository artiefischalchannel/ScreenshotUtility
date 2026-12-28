import AppKit

/// Quiet daily checks; installation always requires the user's confirmation.
@MainActor
final class Updater {
    private(set) var availableUpdate: UpdateRelease?
    private(set) var isBusy = false { didSet { onChange?() } }
    private(set) var isInstalling = false
    private(set) var status = "Check for Updates…"
    var onChange: (() -> Void)?
    var captureIsActive: () -> Bool = { false }
    private var timer: Timer?
    private let defaults: UserDefaults
    private let bundle: Bundle

    init(defaults: UserDefaults = .standard, bundle: Bundle = .main) {
        self.defaults = defaults
        self.bundle = bundle
        defaults.register(defaults: ["automaticallyCheckForUpdates": true])
    }

    var automaticallyChecks: Bool {
        get { defaults.bool(forKey: "automaticallyCheckForUpdates") }
        set {
            defaults.set(newValue, forKey: "automaticallyCheckForUpdates")
            onChange?()
            if newValue { Task { await checkIfDue() } }
        }
    }
    var currentVersion: String { bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private var teamID: String? { bundle.object(forInfoDictionaryKey: "SnipGoatTeamID") as? String }
    private var feedURL: URL? {
        guard let value = bundle.object(forInfoDictionaryKey: "SnipGoatUpdateFeedURL") as? String,
              let url = URL(string: value), url.scheme == "https" else { return nil }
        return url
    }

    func start() {
        guard feedURL != nil else { return } // command-line development builds have no feed
        Task { await checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkIfDue() }
        }
    }

    func checkIfDue() async {
        let last = defaults.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        guard automaticallyChecks, Date().timeIntervalSince(last) >= 24 * 60 * 60 else { return }
        await check(userInitiated: false)
    }

    func check(userInitiated: Bool = true) async {
        guard !isBusy else { return }
        guard let feedURL else {
            if userInitiated { show("Updates aren't configured", "Download a release build from artiefischal.com.") }
            return
        }
        status = "Checking for Updates…"
        isBusy = true
        // Failed background requests also wait a day, instead of retrying every hour.
        defaults.set(Date(), forKey: "lastUpdateCheck")
        do {
            try UpdateInstaller.validateTrustConfiguration(teamID)
            let release = try await UpdateInstaller.fetchLatest(from: feedURL)
            let newer = UpdateInstaller.isVersion(release.version, newerThan: currentVersion)
            let supported = UpdateInstaller.systemSupports(release.minimumSystemVersion)
            availableUpdate = newer && supported ? release : nil
            status = availableUpdate.map { "Update to \(AppIdentity.name) \($0.version)…" } ?? "Check for Updates…"
            isBusy = false
            if userInitiated {
                if newer && !supported {
                    show("A newer \(AppIdentity.name) needs a newer macOS", "\(AppIdentity.name) \(release.version) needs macOS \(release.minimumSystemVersion) or later. You can keep using \(currentVersion).")
                } else if availableUpdate != nil {
                    await confirmAndInstall()
                } else {
                    show("\(AppIdentity.name) is up to date", "You have the latest version, \(currentVersion).")
                }
            }
        } catch {
            status = availableUpdate.map { "Update to \(AppIdentity.name) \($0.version)…" } ?? "Check for Updates…"
            isBusy = false
            if userInitiated { show("Couldn't check for updates", error.localizedDescription) }
        }
    }

    func menuAction() async {
        if availableUpdate != nil { await confirmAndInstall() }
        else { await check() }
    }

    private func confirmAndInstall() async {
        guard !isBusy, let release = availableUpdate, let feedURL else { return }
        guard !captureIsActive() else {
            show("Finish your capture first", "Then choose Check for Updates again to install \(AppIdentity.name) \(release.version).")
            return
        }
        if let problem = UpdateInstaller.installLocationProblem(for: bundle.bundleURL) {
            show("Move \(AppIdentity.name) before updating", problem)
            return
        }
        let alert = NSAlert()
        alert.messageText = "\(AppIdentity.name) \(release.version) is available"
        alert.informativeText = "You have \(currentVersion). \(AppIdentity.name) will restart to finish updating. Your screenshots and settings stay in place.\n\n" + release.notes
        alert.addButton(withTitle: "Install and Restart")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        status = "Downloading Update…"
        isBusy = true
        defer {
            isInstalling = false
            status = availableUpdate.map { "Update to \(AppIdentity.name) \($0.version)…" } ?? "Check for Updates…"
            isBusy = false
        }
        do {
            let identifier = bundle.bundleIdentifier ?? ""
            let team = teamID
            let app = bundle.bundleURL
            let prepared = try await UpdateInstaller.prepare(release, feedURL: feedURL, bundleIdentifier: identifier, teamID: team)
            defer { prepared.remove() }
            // Reserve the lifecycle on the main actor before waiting. Existing capture can finish;
            // new captures are held until the swap/restart, so none can be interrupted.
            isInstalling = true
            status = captureIsActive() ? "Waiting for Capture to Finish…" : "Installing Update…"
            onChange?()
            while captureIsActive() { try await Task.sleep(for: .milliseconds(250)) }
            try await Task.detached(priority: .userInitiated) {
                try UpdateInstaller.replace(app, with: prepared.app, validate: { candidate in
                    try UpdateInstaller.validateApp(candidate, release: release, bundleIdentifier: identifier, teamID: team)
                }, afterSwap: {
                    try UpdateInstaller.scheduleRelaunch(app)
                })
            }.value
            NSApp.terminate(nil)
        } catch {
            show("Couldn't install the update", error.localizedDescription)
        }
    }

    private func show(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
