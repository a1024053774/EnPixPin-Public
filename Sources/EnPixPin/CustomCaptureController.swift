import AppKit

struct CustomCaptureRequest {
    var useSize: Bool
    var width: Double
    var height: Double
    var usePosition: Bool
    var x: Double
    var y: Double
    var delay: Double
    var action: CaptureAction?
}

struct CustomCapturePreset: Codable {
    var title: String
    var width: Double
    var height: Double
    var usePosition: Bool
    var x: Double
    var y: Double
    var delay: Double
    var action: CaptureAction?
}

@MainActor
final class CustomCaptureController: NSObject, NSTextFieldDelegate {
    private var aspect: Double = 1
    var onStart: ((CustomCaptureRequest) -> Void)?
    private var window: NSWindow?
    private var widthField: NSTextField?
    private var heightField: NSTextField?
    private var xField: NSTextField?
    private var yField: NSTextField?
    private var sizeSwitch: NSSwitch?
    private var positionSwitch: NSSwitch?
    private var aspectSwitch: NSSwitch?
    private var delayPopup: NSPopUpButton?
    private var actionPopup: NSPopUpButton?
    private var presetsPopup: NSPopUpButton?
    private let delayValues = [0.0, 0.5, 1.0, 3.0, 5.0, 10.0, 30.0, 60.0]
    private let delayLabels = [L("No delay"), "0.5 s", "1 s", "3 s", "5 s", "10 s", "30 s", "60 s"]

    func show() {
        if let window {
            rebuildPresetMenu()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let contentRect = CGRect(x: 0, y: 0, width: 465, height: 382)
        let window = NSWindow(contentRect: contentRect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L("Custom Screenshot")
        window.isReleasedWhenClosed = false
        window.center()
        guard let content = window.contentView else { return }

        func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat = 190) {
            let field = NSTextField(labelWithString: L(text))
            field.frame = CGRect(x: x, y: y, width: width, height: 22)
            field.font = .systemFont(ofSize: 13)
            content.addSubview(field)
        }
        func textField(_ value: String, x: CGFloat, y: CGFloat, accessibility: String) -> NSTextField {
            let field = NSTextField(frame: CGRect(x: x, y: y, width: 72, height: 24))
            field.stringValue = value
            field.setAccessibilityLabel(accessibility)
            content.addSubview(field)
            return field
        }

        label("Screenshot size (px)", x: 24, y: 326)
        let sizeSwitch = NSSwitch(frame: CGRect(x: 386, y: 324, width: 52, height: 28))
        sizeSwitch.state = .on
        sizeSwitch.setAccessibilityLabel("custom.sizeEnabled")
        content.addSubview(sizeSwitch)
        self.sizeSwitch = sizeSwitch

        label("Width x height", x: 24, y: 288)
        widthField = textField("500", x: 210, y: 286, accessibility: "custom.width")
        heightField = textField("500", x: 326, y: 286, accessibility: "custom.height")
        label("Lock aspect ratio", x: 24, y: 250)
        let aspectSwitch = NSSwitch(frame: CGRect(x: 386, y: 248, width: 52, height: 28))
        aspectSwitch.setAccessibilityLabel("custom.aspectLock")
        content.addSubview(aspectSwitch)
        self.aspectSwitch = aspectSwitch

        label("Screenshot position", x: 24, y: 204)
        let positionSwitch = NSSwitch(frame: CGRect(x: 386, y: 202, width: 52, height: 28))
        positionSwitch.setAccessibilityLabel("custom.positionEnabled")
        content.addSubview(positionSwitch)
        self.positionSwitch = positionSwitch
        label("Top-left coordinates (X, Y)", x: 24, y: 166, width: 210)
        xField = textField("0", x: 250, y: 164, accessibility: "custom.x")
        yField = textField("0", x: 346, y: 164, accessibility: "custom.y")

        label("Screenshot delay", x: 24, y: 112)
        let delayPopup = NSPopUpButton(frame: CGRect(x: 258, y: 108, width: 180, height: 26), pullsDown: false)
        delayPopup.addItems(withTitles: delayLabels)
        delayPopup.setAccessibilityLabel("Screenshot delay")
        content.addSubview(delayPopup)
        self.delayPopup = delayPopup

        let presets = NSPopUpButton(frame: CGRect(x: 24, y: 54, width: 130, height: 26), pullsDown: false)
        presets.target = self
        presets.action = #selector(presetSelectionAction)
        presets.setAccessibilityLabel("custom.presets")
        content.addSubview(presets)
        presetsPopup = presets
        if let menu = presets.menu {
            NotificationCenter.default.addObserver(self, selector: #selector(presetMenuDidEndTracking(_:)), name: NSMenu.didEndTrackingNotification, object: menu)
        }

        let action = NSPopUpButton(frame: CGRect(x: 162, y: 54, width: 72, height: 26), pullsDown: false)
        action.addItems(withTitles: [L("Manual"), L("Copy"), L("Pin"), L("Save")])
        action.setAccessibilityLabel("custom.action")
        content.addSubview(action)
        actionPopup = action

        let cancel = NSButton(frame: CGRect(x: 238, y: 50, width: 90, height: 30))
        cancel.title = L("Cancel")
        cancel.bezelStyle = .rounded
        cancel.target = self
        cancel.action = #selector(cancelled)
        content.addSubview(cancel)

        let start = NSButton(frame: CGRect(x: 340, y: 50, width: 90, height: 30))
        start.title = L("Start")
        start.bezelStyle = .rounded
        start.keyEquivalent = "\r"
        start.target = self
        start.action = #selector(startPressed)
        content.addSubview(start)

        for toggle in [sizeSwitch, positionSwitch, aspectSwitch] {
            toggle.target = self
            toggle.action = #selector(updateOptions)
        }
        widthField?.delegate = self
        heightField?.delegate = self
        updateOptions()
        self.window = window
        rebuildPresetMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func updateOptions() {
        let fixed = sizeSwitch?.state == .on
        widthField?.isEnabled = fixed
        heightField?.isEnabled = fixed
        aspectSwitch?.isEnabled = fixed
        positionSwitch?.isEnabled = fixed
        xField?.isEnabled = fixed && positionSwitch?.state == .on
        yField?.isEnabled = fixed && positionSwitch?.state == .on
        presetsPopup?.isEnabled = fixed
        actionPopup?.isEnabled = fixed
        if aspectSwitch?.state == .on {
            aspect = max(1, number(widthField, fallback: 500)) / max(1, number(heightField, fallback: 500))
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard aspectSwitch?.state == .on, let field = obj.object as? NSTextField,
              let value = Int(field.stringValue), value > 0 else { return }
        let paired = field === widthField ? heightField : widthField
        let size = field === widthField ? Double(value) / aspect : Double(value) * aspect
        if let n = Int(exactly: size.rounded()) { paired?.integerValue = max(1, n) }
    }

    private func loadPresets() -> [CustomCapturePreset] {
        guard let text = UserDefaults.standard.string(forKey: "customCapture.presets"),
              let data = text.data(using: .utf8),
              let presets = try? JSONDecoder().decode([CustomCapturePreset].self, from: data) else { return [] }
        return presets
    }

    private func storePresets(_ presets: [CustomCapturePreset]) {
        guard let data = try? JSONEncoder().encode(presets),
              let text = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(text, forKey: "customCapture.presets")
    }

    private func rebuildPresetMenu() {
        guard let presetsPopup else { return }
        presetsPopup.removeAllItems()
        presetsPopup.addItem(withTitle: L("Presets..."))
        if let placeholder = presetsPopup.item(withTitle: L("Presets...")) {
            placeholder.isEnabled = false
        }
        presetsPopup.addItem(withTitle: L("Save Current as Preset"))
        for preset in loadPresets() {
            presetsPopup.addItem(withTitle: preset.title)
        }
        presetsPopup.selectItem(at: 0)
    }

    private func number(_ field: NSTextField?, fallback: Double) -> Double {
        guard let text = field?.stringValue, let value = Double(text), value.isFinite, abs(value) <= 1_000_000 else { return fallback }
        return value
    }

    private func currentRequest() -> CustomCaptureRequest {
        CustomCaptureRequest(
            useSize: sizeSwitch?.state == .on,
            width: max(1, number(widthField, fallback: 500)),
            height: max(1, number(heightField, fallback: 500)),
            usePosition: positionSwitch?.state == .on,
            x: number(xField, fallback: 0),
            y: number(yField, fallback: 0),
            delay: delayValues[max(0, min(delayPopup?.indexOfSelectedItem ?? 0, delayValues.count - 1))],
            action: sizeSwitch?.state == .on ? selectedAction() : nil
        )
    }

    private func selectedAction() -> CaptureAction? {
        switch actionPopup?.indexOfSelectedItem ?? 0 {
        case 1: return .copy
        case 2: return .pin
        case 3: return .save
        default: return nil
        }
    }

    private func apply(_ preset: CustomCapturePreset) {
        widthField?.stringValue = String(Int(preset.width))
        heightField?.stringValue = String(Int(preset.height))
        xField?.stringValue = String(Int(preset.x))
        yField?.stringValue = String(Int(preset.y))
        positionSwitch?.state = preset.usePosition ? .on : .off
        updateOptions()
        if let delayIndex = delayValues.firstIndex(where: { abs($0 - preset.delay) < 0.01 }) {
            delayPopup?.selectItem(at: delayIndex)
        }
        switch preset.action {
        case .copy: actionPopup?.selectItem(at: 1)
        case .pin: actionPopup?.selectItem(at: 2)
        case .save: actionPopup?.selectItem(at: 3)
        default: actionPopup?.selectItem(at: 0)
        }
    }

    private func saveCurrentAsPreset() {
        let request = currentRequest()
        let presetTitle = "\(Int(request.width)) × \(Int(request.height))"
        var presets = loadPresets().filter { $0.title != presetTitle }
        presets.append(CustomCapturePreset(
            title: presetTitle,
            width: request.width,
            height: request.height,
            usePosition: request.usePosition,
            x: request.x,
            y: request.y,
            delay: request.delay,
            action: request.action
        ))
        storePresets(presets)
        rebuildPresetMenu()
    }

    @objc private func presetSelectionAction() {
        handlePresetSelection()
    }

    @objc private func presetMenuDidEndTracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu, menu == presetsPopup?.menu else { return }
        handlePresetSelection()
    }

    private func handlePresetSelection() {
        guard let title = presetsPopup?.selectedItem?.title else { return }
        if title == L("Save Current as Preset") {
            saveCurrentAsPreset()
            return
        }
        if let preset = loadPresets().first(where: { $0.title == title }) {
            apply(preset)
        }
        presetsPopup?.selectItem(at: 0)
    }

    @objc private func cancelled() {
        window?.close()
    }

    @objc private func startPressed() {
        let request = currentRequest()
        window?.close()
        onStart?(request)
    }
}

@MainActor
final class CountdownController: NSObject {
    private var panel: NSPanel?
    private var label: NSTextField?
    private var timer: Timer?
    private var endDate: Date?
    private var onFinish: (() -> Void)?
    private var handoff: Task<Void, Never>?
    var isActive: Bool { timer != nil || handoff != nil }

    func start(seconds: Double, onFinish: @escaping () -> Void) {
        cancel()
        self.onFinish = onFinish
        endDate = Date().addingTimeInterval(seconds)
        let size = CGSize(width: 220, height: 42)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        let content = NSView(frame: CGRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.cornerRadius = 21
        content.layer?.backgroundColor = NSColor(calibratedRed: 0.12, green: 0.48, blue: 0.95, alpha: 0.92).cgColor
        let label = NSTextField(labelWithString: String(format: L("Screenshot in %ds"), Int(ceil(seconds))))
        label.textColor = .white
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.frame = CGRect(x: 24, y: 11, width: 145, height: 20)
        label.setAccessibilityLabel("countdown.label")
        content.addSubview(label)
        let cancelButton = NSButton(frame: CGRect(x: 178, y: 9, width: 24, height: 24))
        cancelButton.title = "×"
        cancelButton.isBordered = false
        cancelButton.font = .systemFont(ofSize: 17, weight: .medium)
        cancelButton.contentTintColor = .white
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed)
        content.addSubview(cancelButton)
        panel.contentView = content
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens[0]
        panel.setFrameOrigin(CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - 82))
        panel.orderFront(nil)
        self.panel = panel
        self.label = label
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let endDate else { return }
        let remaining = endDate.timeIntervalSinceNow
        if remaining <= 0 {
            let finish = onFinish
            closePanel()
            timer?.invalidate()
            timer = nil
            self.endDate = nil
            self.onFinish = nil
            handoff = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let self else { return }
                self.handoff = nil
                finish?()
            }
        } else {
            label?.stringValue = String(format: L("Screenshot in %ds"), Int(ceil(remaining)))
        }
    }

    @objc private func cancelPressed() { cancel() }

    func cancel() {
        handoff?.cancel()
        handoff = nil
        timer?.invalidate()
        timer = nil
        endDate = nil
        onFinish = nil
        closePanel()
    }

    private func closePanel() {
        panel?.close()
        panel = nil
        label = nil
    }
}
