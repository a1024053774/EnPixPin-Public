import AppKit
import ApplicationServices

@MainActor
final class OnboardingController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var timer: Timer?
    private var screenLabel: NSTextField?
    private var accessibilityLabel: NSTextField?
    private var relaunchButton: NSButton?

    func showIfNeeded() {
        update(windowIsOpening: false)
        // Screen recording is the only hard requirement. Accessibility is optional
        // (desktop drop-to-pin); Carbon global hotkeys
        // work without it.
        guard !CGPreflightScreenCaptureAccess() else { return }
        show()
    }

    /// Reopen the window from the permission-failure path (hotkey pressed without permission).
    func showForPermissionFailure() {
        show()
    }

    private func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let size = NSSize(width: 524, height: 310)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L("Welcome to EnPixPin")
        window.center()
        window.isReleasedWhenClosed = false

        window.delegate = self
        let visual = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        visual.material = .underWindowBackground
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 12
        visual.layer?.masksToBounds = true
        window.contentView = visual

        let title = NSTextField(labelWithString: L("Set up EnPixPin"))
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.frame = CGRect(x: 26, y: 262, width: 260, height: 26)
        visual.addSubview(title)
        let subtitle = NSTextField(wrappingLabelWithString: L("Allow screen recording in System Settings, then reopen EnPixPin. Global shortcuts work without Accessibility."))
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.frame = CGRect(x: 26, y: 196, width: 470, height: 60)
        visual.addSubview(subtitle)

        screenLabel = row(L("Screen Recording"), y: 158, in: visual)
        let screenNote = NSTextField(wrappingLabelWithString: L("Required for screenshots, text recognition and recording."))
        screenNote.font = .systemFont(ofSize: 12)
        screenNote.textColor = .secondaryLabelColor
        screenNote.frame = CGRect(x: 48, y: 120, width: 250, height: 36)
        visual.addSubview(screenNote)

        accessibilityLabel = row(L("Accessibility (optional)"), y: 96, in: visual)
        let axNote = NSTextField(wrappingLabelWithString: L("Drop files on the desktop to pin them."))
        axNote.font = .systemFont(ofSize: 12)
        axNote.textColor = .secondaryLabelColor
        axNote.frame = CGRect(x: 48, y: 58, width: 250, height: 36)
        visual.addSubview(axNote)

        addButton(L("Grant Screen Recording"), x: 312, y: 152, action: #selector(requestScreen), to: visual)
        addButton(L("Grant Accessibility"), x: 312, y: 90, action: #selector(requestAccessibility), to: visual)

        relaunchButton = NSButton(title: L("Relaunch EnPixPin"), target: self, action: #selector(relaunch))
        relaunchButton?.frame = CGRect(x: 336, y: 26, width: 168, height: 30)
        relaunchButton?.bezelStyle = .rounded
        relaunchButton?.isHidden = true
        relaunchButton?.setAccessibilityIdentifier("onboarding.relaunch")
        visual.addSubview(relaunchButton!)

        let skip = NSButton(title: L("Continue without Accessibility"), target: self, action: #selector(closeWindow))
        skip.frame = CGRect(x: 26, y: 28, width: 252, height: 26)
        skip.bezelStyle = .accessoryBarAction
        skip.identifier = .init("onboarding.skip")
        visual.addSubview(skip)

        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update(windowIsOpening: false) }
        }
        update(windowIsOpening: true)
    }

    private func row(_ title: String, y: CGFloat, in visual: NSVisualEffectView) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.frame = CGRect(x: 48, y: y, width: 240, height: 18)
        visual.addSubview(label)
        let state = NSTextField(labelWithString: "•")
        state.font = .systemFont(ofSize: 18, weight: .bold)
        state.frame = CGRect(x: 26, y: y - 2, width: 18, height: 20)
        visual.addSubview(state)
        return state
    }

    private func addButton(_ title: String, x: CGFloat, y: CGFloat, action: Selector, to visual: NSVisualEffectView) {
        let button = NSButton(title: title, target: self, action: action)
        button.frame = CGRect(x: x, y: y, width: 192, height: 28)
        button.bezelStyle = .accessoryBarAction
        visual.addSubview(button)
    }

    private func update(windowIsOpening: Bool) {
        let screen = CGPreflightScreenCaptureAccess()
        let accessibility = AXIsProcessTrusted()
        screenLabel?.stringValue = screen ? "✓" : "•"
        screenLabel?.textColor = screen ? .systemGreen : .systemOrange
        accessibilityLabel?.stringValue = accessibility ? "✓" : "•"
        accessibilityLabel?.textColor = accessibility ? .systemGreen : .secondaryLabelColor
        // Ready state depends only on screen recording; accessibility is optional.
        relaunchButton?.isHidden = !screen
        window?.contentView?.subviews.first { $0.identifier?.rawValue == "onboarding.skip" }?.isHidden = accessibility
        if screen, !windowIsOpening {
            window?.title = L("EnPixPin is ready")
        }
    }

    @objc private func requestScreen() {
        // Registers EnPixPin in the Screen Recording list, then opens the pane so the
        // user can flip the toggle — ad-hoc signed builds often never show the system prompt.
        _ = CGRequestScreenCaptureAccess()
        openSettingsPane("Privacy_ScreenCapture")
        update(windowIsOpening: false)
    }

    @objc private func requestAccessibility() {
        let key = "AXTrustedCheckOptionPrompt"
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        openSettingsPane("Privacy_Accessibility")
        update(windowIsOpening: false)
    }

    private func openSettingsPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        window = nil
    }

    @objc private func closeWindow() {
        window?.close()
    }

    @objc private func relaunch() {
        let url = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}


/// One-time welcome shown on the first launch where screen permission is already
/// granted (i.e. after the permission onboarding flow completed). Lists the user's
/// actual configured hotkeys and offers an immediate try.
@MainActor
final class WelcomeController: NSObject {
    private var window: NSWindow?
    private var onTryCapture: (() -> Void)?

    func showIfNeeded(tryCapture: @escaping () -> Void) {
        guard CGPreflightScreenCaptureAccess() else { return }
        guard !UserDefaults.standard.bool(forKey: "welcome.shown") else { return }
        UserDefaults.standard.set(true, forKey: "welcome.shown")
        self.onTryCapture = tryCapture

        let size = NSSize(width: 440, height: 320)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L("Welcome to EnPixPin")
        window.center()
        window.isReleasedWhenClosed = false

        let host = NSView(frame: CGRect(origin: .zero, size: size))
        window.contentView = host

        let title = NSTextField(labelWithString: L("You're all set"))
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.frame = CGRect(x: 26, y: 272, width: 300, height: 26)
        host.addSubview(title)

        let subtitle = NSTextField(wrappingLabelWithString: L("EnPixPin lives in your menu bar and answers these global hotkeys in any app:"))
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.frame = CGRect(x: 26, y: 236, width: 388, height: 32)
        host.addSubview(subtitle)

        let featured: [HotkeyAction] = [.capture, .pin, .captureCopy, .restore]
        var rowY: CGFloat = 196
        for action in featured {
            let stored = UserDefaults.standard.string(forKey: "hotkey.\(action.rawValue)") ?? action.defaultHotkey
            guard !stored.isEmpty, let hotkey = Hotkey.parse(stored) else { continue }
            let nameLabel = NSTextField(labelWithString: L(action.title))
            nameLabel.font = .systemFont(ofSize: 13)
            nameLabel.frame = CGRect(x: 26, y: rowY, width: 210, height: 18)
            host.addSubview(nameLabel)
            let keyLabel = NSTextField(labelWithString: hotkey.displayString)
            keyLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            keyLabel.textColor = .secondaryLabelColor
            keyLabel.alignment = .right
            keyLabel.frame = CGRect(x: 240, y: rowY, width: 174, height: 18)
            host.addSubview(keyLabel)
            rowY -= 26
        }

        let note = NSTextField(wrappingLabelWithString: L("While capturing, press digits 1-6 to switch modes, Enter to copy, Esc to cancel. Change these any time in Settings → Shortcuts."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.frame = CGRect(x: 26, y: 66, width: 388, height: 40)
        host.addSubview(note)

        let tryButton = NSButton(title: L("Try a screenshot now"), target: self, action: #selector(tryNow))
        tryButton.frame = CGRect(x: 26, y: 22, width: 180, height: 32)
        tryButton.bezelStyle = .rounded
        tryButton.keyEquivalent = "\r"
        tryButton.setAccessibilityLabel("welcome.tryNow")
        host.addSubview(tryButton)

        let laterButton = NSButton(title: L("Maybe later"), target: self, action: #selector(closeWelcome))
        laterButton.frame = CGRect(x: 218, y: 22, width: 110, height: 32)
        laterButton.bezelStyle = .rounded
        laterButton.setAccessibilityLabel("welcome.later")
        host.addSubview(laterButton)

        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func tryNow() {
        window?.close()
        window = nil
        let action = onTryCapture
        onTryCapture = nil
        action?()
    }

    @objc private func closeWelcome() {
        window?.close()
        window = nil
        onTryCapture = nil
    }
}
