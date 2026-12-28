import AppKit

/// The menu stays focused on captures; preferences and help live in this window.
@MainActor
final class SettingsWindowController: NSWindowController {
    var onChooseFolder: (() -> Void)?
    var onCleanup: (() -> Void)?
    var onCheckUpdates: (() -> Void)?
    var onAutomaticUpdates: ((Bool) -> Void)?
    var onAbout: (() -> Void)?
    private let folder = NSTextField(labelWithString: "")
    private var saveFolder: URL?
    private let choose = NSButton(title: "Choose…", target: nil, action: nil)
    private let cleanup = NSButton(title: "Clean Up Screenshots…", target: nil, action: nil)
    private static let cleanupHint = "Move screenshots older than 30 days to the Trash."
    private let cleanupStatus = NSTextField(labelWithString: SettingsWindowController.cleanupHint)
    private let version = NSTextField(labelWithString: "")
    private let automatic = NSButton(checkboxWithTitle: "Check for updates automatically", target: nil, action: nil)
    private let check = NSButton(title: "Check for Updates…", target: nil, action: nil)

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 520),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "\(AppIdentity.name) Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let content = window.contentView!
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24)
        ])

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let name = label(AppIdentity.name, size: 25, weight: .bold)
        version.font = .systemFont(ofSize: 12)
        version.textColor = .secondaryLabelColor
        let identity = NSStackView(views: [name, version])
        identity.orientation = .vertical
        identity.alignment = .leading
        identity.spacing = 5
        let header = NSStackView(views: [icon, identity])
        header.spacing = 14
        stack.addArrangedSubview(header)
        divider(in: stack)

        stack.addArrangedSubview(label("Save screenshots to", weight: .semibold))
        folder.lineBreakMode = .byTruncatingMiddle
        folder.isSelectable = true
        folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        choose.target = self
        choose.action = #selector(chooseFolder)
        let location = NSStackView(views: [folder, choose])
        location.spacing = 12
        location.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(location)
        location.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        cleanup.target = self
        cleanup.action = #selector(cleanUpScreenshots)
        cleanup.toolTip = Self.cleanupHint
        cleanupStatus.font = .systemFont(ofSize: 12)
        cleanupStatus.textColor = .secondaryLabelColor
        let cleanupRow = NSStackView(views: [cleanup, cleanupStatus])
        cleanupRow.spacing = 12
        stack.addArrangedSubview(cleanupRow)
        divider(in: stack)

        automatic.target = self
        automatic.action = #selector(changeAutomaticUpdates)
        stack.addArrangedSubview(automatic)
        let explanation = label("Checks daily. Installation asks before restarting.", size: 12)
        explanation.textColor = .secondaryLabelColor
        stack.addArrangedSubview(explanation)
        check.target = self
        check.action = #selector(checkUpdates)
        stack.addArrangedSubview(check)
        divider(in: stack)

        stack.addArrangedSubview(label("How to use \(AppIdentity.name)", weight: .semibold))
        let help = label("""
        Click the camera or press ⌃⌥4, then click two corners or drag.
        With Accessibility enabled, scroll the page before your first click.
        Right-click before the first corner for full screen (⌃⌥3).
        Right-click the second corner for scrolling capture.
        On a trackpad, use a two-finger click to right-click. Esc cancels.
        Option-click the camera or press ⌃⌥5 to pick a scrolling window.
        Right-click the camera for the menu and your screenshots.
        """)
        help.maximumNumberOfLines = 7
        stack.addArrangedSubview(help)
        let about = NSButton(title: "About \(AppIdentity.name)", target: self, action: #selector(showAbout))
        stack.addArrangedSubview(about)
        content.layoutSubtreeIfNeeded()
        // Fit the window to the native controls, including the system font size.
        window.setContentSize(NSSize(width: 540, height: stack.fittingSize.height + 48))
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refresh(folder url: URL, version currentVersion: String, automaticallyChecks: Bool,
                 updateStatus: String, canCheck: Bool) {
        if saveFolder != url || (window?.isVisible == false && cleanup.isEnabled) {
            cleanupStatus.stringValue = Self.cleanupHint
        }
        saveFolder = url
        folder.stringValue = (url.path as NSString).abbreviatingWithTildeInPath
        folder.toolTip = url.path
        version.stringValue = "Version \(currentVersion)"
        automatic.state = automaticallyChecks ? .on : .off
        check.title = updateStatus
        check.isEnabled = canCheck
    }

    @objc private func cleanUpScreenshots() {
        guard let url = saveFolder, let window, cleanup.isEnabled else { return }
        choose.isEnabled = false
        cleanup.isEnabled = false
        cleanupStatus.stringValue = "Checking screenshots…"
        Task {
            defer {
                choose.isEnabled = true
                cleanup.isEnabled = true
            }
            let plan = await Task.detached(priority: .userInitiated) { ScreenshotCleanup(folder: url) }.value
            guard window.isVisible, url == saveFolder else { return }
            guard plan.count > 0 else {
                cleanupStatus.stringValue = plan.error ?? "No screenshots older than 30 days."
                return
            }

            let size = ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file)
            let alert = NSAlert()
            alert.messageText = "Move \(screenshotCount(plan.count)) to the Trash?"
            alert.informativeText = "Only screenshots older than 30 days (\(size)) will be moved from this folder. You can restore them from the Trash, where some may be grouped in a \(AppIdentity.name) Cleanup folder.\n\n\(url.path)"
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
            cleanupStatus.stringValue = Self.cleanupHint
            guard await alert.beginSheetModal(for: window) == .alertSecondButtonReturn, url == saveFolder else { return }

            cleanupStatus.stringValue = "Moving screenshots to the Trash…"
            let result = await Task.detached(priority: .userInitiated) { plan.moveToTrash() }.value
            onCleanup?()
            cleanupStatus.stringValue = result.moved == 0
                ? "No screenshots moved to the Trash."
                : "Moved \(screenshotCount(result.moved)) to the Trash."
            if result.skipped > 0 || result.failed > 0 {
                let report = NSAlert()
                report.messageText = cleanupStatus.stringValue
                var details = [String]()
                if result.skipped > 0 {
                    details.append("Skipped \(screenshotCount(result.skipped)) that changed or became unavailable.")
                }
                if let error = result.firstError {
                    details.append("Couldn’t move \(screenshotCount(result.failed)). \(error)")
                }
                if let recovery = result.recoveryFolder {
                    details.append("Check this folder for files that couldn’t be put back.\n\(recovery.path)")
                    report.addButton(withTitle: "OK")
                    report.addButton(withTitle: "Show in Finder")
                }
                report.informativeText = details.joined(separator: "\n\n")
                if window.isVisible, await report.beginSheetModal(for: window) == .alertSecondButtonReturn,
                   let recovery = result.recoveryFolder {
                    NSWorkspace.shared.activateFileViewerSelecting([recovery])
                }
            }
        }
    }

    private func screenshotCount(_ count: Int) -> String {
        count == 1 ? "1 screenshot" : "\(count.formatted()) screenshots"
    }

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSTextField {
        let result = NSTextField(labelWithString: text)
        result.font = .systemFont(ofSize: size, weight: weight)
        return result
    }

    private func divider(in stack: NSStackView) {
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(line)
        line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    @objc private func chooseFolder() { onChooseFolder?() }
    @objc private func checkUpdates() { onCheckUpdates?() }
    @objc private func changeAutomaticUpdates() { onAutomaticUpdates?(automatic.state == .on) }
    @objc private func showAbout() { onAbout?() }
}
