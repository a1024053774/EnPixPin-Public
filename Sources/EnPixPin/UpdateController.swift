import AppKit
import UniformTypeIdentifiers

@MainActor
final class UpdateController: NSObject, NSWindowDelegate {
    private let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 502, height: 294),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: true)
    private let status = NSTextField(labelWithString: "")
    private let details = NSTextField(wrappingLabelWithString: "")
    private let primary = NSButton()
    private let local = NSButton()
    private let spinner = NSProgressIndicator()
    // SwiftPM launches without an app Info.plist during development.
    private let installed = AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") ?? AppVersion("1.0.3")!
    private var job: Task<Void, Never>?
    private var scheduled: Task<Void, Never>?
    private var timer: Timer?
    private var packageVersion: AppVersion?
    private(set) var manualVersion: AppVersion?
    private let automatic = NSButton(checkboxWithTitle: L("Automatically update and restart when idle"), target: nil, action: nil)
    var hasActiveWork: () -> Bool = { true }
    private var canRestart: Bool {
        !hasActiveWork() && NSApp.modalWindow == nil && !NSApp.windows.contains {
            $0 !== window && $0.isVisible && $0.canBecomeKey
        }
    }

    override init() {
        super.init()
        window.isReleasedWhenClosed = false
        window.identifier = .init("software.update")
        window.title = L("Software Update")
        window.delegate = self
        let content = NSVisualEffectView(frame: window.contentView!.bounds)
        content.material = .underWindowBackground
        window.contentView = content
        let icon = NSImageView(frame: CGRect(x: 20, y: 195, width: 84, height: 84))
        icon.image = NSImage(size: icon.bounds.size, flipped: false) { rect in AppMark.draw(in: rect); return true }
        status.font = .systemFont(ofSize: 19, weight: .semibold)
        status.frame = CGRect(x: 112, y: 240, width: 355, height: 26)
        let version = NSTextField(labelWithString: "EnPixPin  \(installed)   ·   GitHub Releases")
        version.textColor = .secondaryLabelColor
        version.frame = CGRect(x: 112, y: 213, width: 360, height: 22)
        details.frame = CGRect(x: 30, y: 101, width: 442, height: 86)
        details.font = .systemFont(ofSize: 14)
        details.maximumNumberOfLines = 5
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.frame = CGRect(x: 449, y: 244, width: 16, height: 16)
        local.title = L("Choose Local Package…")
        local.frame = CGRect(x: 24, y: 22, width: 186, height: 32)
        local.action = #selector(chooseLocal)
        primary.frame = CGRect(x: 288, y: 22, width: 190, height: 32)
        primary.keyEquivalent = "\r"
        for button in [primary,local] {
            button.bezelStyle = .rounded
            button.target = self
        }
        for element in [icon, status, version, details, spinner, local, primary] as [NSView] {
            content.addSubview(element)
        }
        automatic.target = self
        automatic.action = #selector(changeAutomatic)
        automatic.frame = CGRect(x: 30, y: 67, width: 442, height: 24)
        automatic.isEnabled = SoftwareUpdate.supportsInstall
        automatic.state = automatic.isEnabled && UserDefaults.standard.bool(forKey: "update.automatic") ? .on : .off
        content.addSubview(automatic)
        window.center()
    }

    func start() {
        guard timer == nil, SoftwareUpdate.supportsInstall else { return }
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkWhenIdle() }
        }
        timer.fireDate = Date().addingTimeInterval(10)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func changeAutomatic() {
        UserDefaults.standard.set(automatic.state == .on, forKey: "update.automatic")
        if automatic.state == .off { scheduled?.cancel() }
    }

    func checkWhenIdle() {
        guard UserDefaults.standard.bool(forKey: "update.automatic"), SoftwareUpdate.supportsInstall,
              !window.isVisible, scheduled == nil, canRestart else { return }
        scheduled = Task {
            defer { scheduled = nil }
            do {
                guard let release = try await SoftwareUpdate.check(installed: installed),
                      release.version != manualVersion, !Task.isCancelled, canRestart else { return }
                let file = try await release.download(installed: installed, temporary: true)
                defer { try? FileManager.default.removeItem(at: file) }
                do {
                    try await install(file, version: release.version, background: true)
                } catch UpdateFailure.manualInstall {
                    if !Task.isCancelled { manualVersion = release.version }
                }
            } catch {
                if !Task.isCancelled { NSLog("EnPixPin automatic update deferred: %@", String(describing: type(of: error))) }
            }
        }
    }

    func show() {
        scheduled?.cancel()
        automatic.state = automatic.isEnabled && UserDefaults.standard.bool(forKey: "update.automatic") ? .on : .off
        if !window.isVisible { check() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        job?.cancel()
        job = nil
    }

    private func render(_ heading: String, _ message: String, button: String, action: Selector) {
        status.stringValue = L(heading)
        details.stringValue = L(message)
        primary.title = L(button)
        primary.action = action
        primary.isEnabled = true
        local.isEnabled = true
        spinner.stopAnimation(nil)
    }

    private func busy(_ title: String, _ message: String) {
        render(title, message, button: "Cancel", action: #selector(cancel))
        local.isEnabled = false
        spinner.startAnimation(nil)
    }

    @objc private func cancel() { window.close() }

    @objc private func check() {
        busy("Checking for updates…", "Looking for the latest public release of EnPixPin on GitHub.")
        local.isEnabled = true
        job = Task {
            do {
                let release = try await SoftwareUpdate.check(installed: installed)
                guard !Task.isCancelled else { return }
                if let release {
                    available = release
                    if release.version == manualVersion {
                        render("Manual installation required", "This download did not pass macOS distribution checks. Your current app is unchanged. Download the disk image to review it in Finder.",
                               button: "Download Update", action: #selector(download))
                        return
                    }
                    manualVersion = nil
                    let size = ByteCountFormatter.string(fromByteCount: Int64(release.size), countStyle: .file)
                    render("Update available", String(format: L("EnPixPin %@ is available (%@). The disk image will be checked before it is saved to Downloads."), release.version.description, size),
                           button: "Download Update", action: #selector(download))
                } else {
                    manualVersion = nil
                    render("You’re up to date", "You have the latest public version of EnPixPin.", button: "Done", action: #selector(cancel))
                }
            } catch { report(error) }
        }
    }

    private var available: SoftwareUpdate?
    private var package: URL?

    @objc private func download() {
        guard let release = available else { return }
        busy("Downloading update…", "Keep this window open while EnPixPin downloads and checks the disk image.")
        job = Task {
            do {
                let file = try await release.download(installed: installed)
                guard !Task.isCancelled else { return }
                if manualVersion == release.version {
                    package = file
                    manualInstructions()
                } else {
                    ready(file, version: release.version)
                }
            } catch { report(error) }
        }
    }

    @objc private func chooseLocal() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "dmg") ?? .diskImage]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let file = panel.url else { return }
            self?.inspect(file)
        }
    }

    func inspect(_ file: URL) {
        job?.cancel()
        busy("Checking package…", "Checking the app, version, signature and compatibility with this Mac.")
        let installed = installed
        job = Task {
            do {
                let version = try await Task.detached(priority: .userInitiated) {
                    try SoftwareUpdate.inspect(file, installed: installed)
                }.value
                if !Task.isCancelled { ready(file, version: version) }
            } catch { report(error) }
        }
    }

    private func ready(_ file: URL, version: AppVersion) {
        package = file
        packageVersion = version
        if SoftwareUpdate.supportsInstall {
            render("Ready to install", String(format: L("EnPixPin %@ has the same signing identity as this app. Finish your work and close open pins before restarting."), version.description),
                   button: "Install and Restart", action: #selector(installNow))
            return
        }
        render("Ready to install", String(format: L("EnPixPin %@ passed package checks. The publisher is unverified. Only open a trusted image. Finish recording, quit EnPixPin, drag the new app to Applications and reopen it."), version.description),
               button: "Open Disk Image", action: #selector(openPackage))
    }

    @objc private func installNow() {
        guard let file = package, let version = packageVersion else { return }
        busy("Installing update…", "Checking the app, version, signature and compatibility with this Mac.")
        job = Task {
            do { try await install(file, version: version, background: false) }
            catch UpdateFailure.manualInstall {
                if !Task.isCancelled {
                    manualVersion = version
                    manualInstructions()
                }
            } catch { report(error) }
        }
    }

    private func install(_ file: URL, version: AppVersion, background: Bool) async throws {
        func allowed() -> Bool {
            guard !Task.isCancelled else { return false }
            if background && (!UserDefaults.standard.bool(forKey: "update.automatic") || window.isVisible) { return false }
            if canRestart { return true }
            if !background {
                render("Finish your work first", "Close pins and editing windows, then finish capturing or recording. Your update is ready to retry.",
                       button: "Install and Restart", action: #selector(installNow))
            }
            return false
        }
        guard allowed() else { return }
        let installed = installed
        let staged = try await Task.detached(priority: .userInitiated) {
            try SoftwareUpdate.stage(file, installed: installed, expected: version)
        }.value
        defer { staged.discard() }
        guard allowed() else { return }
        try SoftwareUpdate.replaceAndScheduleRelaunch(staged)
        NSApp.terminate(nil)
    }

    private func manualInstructions() {
        render("Manual installation required", "This download did not pass macOS distribution checks. Your current app is unchanged. Review the disk image in Finder and install only if you trust the source.",
               button: "Show in Finder", action: #selector(revealPackage))
    }

    @objc private func revealPackage() {
        guard let package else { return }
        NSWorkspace.shared.activateFileViewerSelecting([package])
    }

    @objc private func openPackage() {
        guard let package, NSWorkspace.shared.open(package) else {
            report(UpdateFailure.invalidImage)
            return
        }
        window.close()
    }

    private func report(_ error: Error) {
        guard !Task.isCancelled else { return }
        let message: String
        switch error as? UpdateFailure {
        case .differentSigner: message = "This package was signed by a different publisher. Your app has not been changed."
        case .replaceFailed: message = "Cannot replace this app. Move EnPixPin to a writable Applications folder and try again."
        case .invalidImage: message = "The disk image, app or signature could not be verified. Choose a fresh EnPixPin disk image."
        case .notNewer: message = "This package is the same version or older. Choose a newer version."
        case .incompatible: message = "No compatible package was found for this Mac."
        case .saveFailed: message = "Could not save to Downloads. Check folder access and free space."
        case .invalidRelease: message = "The release information is invalid. Try again later."
        default: message = "Couldn’t read the public GitHub release. Check your connection, try again later or choose a trusted local disk image."
        }
        render("Update unavailable", message, button: "Check Again", action: #selector(check))
    }
}
