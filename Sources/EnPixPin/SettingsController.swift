import AppKit
import EnPixPinUI
import ServiceManagement

enum MenuClickAction: String, CaseIterable {
    case none = "No action"
    case screenshot = "Screenshot"
    case pin = "Pin To Screen"
    case configuration = "Open Configuration"
    case disableShortcuts = "Disable shortcuts"
    case togglePins = "Hide/Show all pin windows"

    static func stored(_ key: String, defaultValue: MenuClickAction) -> MenuClickAction {
        MenuClickAction(rawValue: UserDefaults.standard.string(forKey: key) ?? defaultValue.rawValue) ?? defaultValue
    }
}


/// Topics with a built-in animated demo; everything else shows text-only explanations.
enum ExplainerKind {
    case none, snap, watermark, mosaic, serial, auxiliary, effects, quickMark
}

/// Animated demo canvas: a tiny looping illustration drawn in code, no assets.
final class ExplainerDemoView: NSView {
    var kind: ExplainerKind = .none { didSet { needsDisplay = true } }
    private var timer: Timer?
    private var t: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { t = 1.15; return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.t += 1.0 / 30.0
                self?.needsDisplay = true
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    func stop() { timer?.invalidate(); timer = nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { timer?.invalidate(); timer = nil }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        let w = bounds.width, h = bounds.height
        switch kind {
        case .snap:
            // gray window rect; selection edge approaches then snaps with a flash
            let winRect = CGRect(x: w * 0.15, y: h * 0.2, width: w * 0.55, height: h * 0.6)
            NSColor.gray.withAlphaComponent(0.25).setFill()
            winRect.fill()
            NSColor.gray.setStroke()
            NSBezierPath(rect: winRect).stroke()
            let cycle = t.truncatingRemainder(dividingBy: 2.0)
            let edgeX = winRect.maxX
            let freeX = edgeX + 26
            let pos: CGFloat
            let snapped: Bool
            if cycle < 1.0 {
                pos = freeX - (freeX - edgeX - 5) * cycle
                snapped = false
            } else {
                pos = edgeX
                snapped = true
            }
            let line = NSBezierPath()
            line.move(to: CGPoint(x: pos, y: winRect.minY - 8))
            line.line(to: CGPoint(x: pos, y: winRect.maxY + 8))
            line.lineWidth = 2
            (snapped ? NSColor.systemBlue : NSColor.systemOrange).setStroke()
            line.stroke()
            if snapped, cycle < 1.3 {
                NSColor.systemBlue.withAlphaComponent(0.35 * (1.3 - cycle) / 0.3).setStroke()
                let flash = NSBezierPath(rect: winRect.insetBy(dx: -3, dy: -3))
                flash.lineWidth = 3
                flash.stroke()
            }
        case .watermark:
            let imgRect = CGRect(x: w * 0.1, y: h * 0.15, width: w * 0.8, height: h * 0.7)
            NSColor.systemTeal.withAlphaComponent(0.2).setFill()
            imgRect.fill()
            let alpha = 0.35 + 0.65 * abs(sin(t * 1.6))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: 15),
                .foregroundColor: NSColor.systemRed.withAlphaComponent(alpha)
            ]
            "EnPixPin".draw(at: CGPoint(x: imgRect.maxX - 76, y: imgRect.minY + 6), withAttributes: attrs)
        case .mosaic:
            let cols = 8, rows = 5
            let cw = w * 0.8 / CGFloat(cols), ch = h * 0.6 / CGFloat(rows)
            let ox = w * 0.1, oy = h * 0.2
            let phase = Int(t * 3) % 2
            for c in 0..<cols {
                for r in 0..<rows {
                    let seed = (c * 31 + r * 17 + (phase == 1 ? 7 : 0)) % 10
                    let gray = CGFloat(seed) / 10.0
                    NSColor(white: gray, alpha: 0.85).setFill()
                    CGRect(x: ox + CGFloat(c) * cw, y: oy + CGFloat(r) * ch, width: cw - 1, height: ch - 1).fill()
                }
            }
        case .serial:
            // numbered circles counting up
            let count = (Int(t * 1.5) % 4) + 1
            for i in 0..<count {
                let cx = w * 0.2 + CGFloat(i) * w * 0.2
                let cy = h * 0.5
                let rect = CGRect(x: cx - 11, y: cy - 11, width: 22, height: 22)
                NSColor.systemBlue.setFill()
                NSBezierPath(ovalIn: rect).fill()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.boldSystemFont(ofSize: 12),
                    .foregroundColor: NSColor.white
                ]
                let s = "\(i + 1)"
                let size = s.size(withAttributes: attrs)
                s.draw(at: CGPoint(x: cx - size.width / 2, y: cy - size.height / 2), withAttributes: attrs)
            }
        case .auxiliary:
            // crosshair lines following a moving point
            let px = w * (0.3 + 0.4 * abs(sin(t)))
            let py = h * (0.3 + 0.4 * abs(cos(t * 0.7)))
            NSColor.systemGreen.withAlphaComponent(0.6).setStroke()
            let v = NSBezierPath()
            v.move(to: CGPoint(x: px, y: 4)); v.line(to: CGPoint(x: px, y: h - 4))
            let hz = NSBezierPath()
            hz.move(to: CGPoint(x: 4, y: py)); hz.line(to: CGPoint(x: w - 4, y: py))
            v.stroke(); hz.stroke()
            NSColor.systemGreen.setFill()
            NSBezierPath(ovalIn: CGRect(x: px - 3, y: py - 3, width: 6, height: 6)).fill()
        case .effects:
            // plain rect vs bordered+shadowed rect alternating highlight
            let cycle = abs(sin(t * 1.2))
            let rect = CGRect(x: w * 0.25, y: h * 0.25, width: w * 0.5, height: h * 0.5)
            NSColor.systemIndigo.withAlphaComponent(0.25).setFill()
            rect.fill()
            NSColor.systemIndigo.withAlphaComponent(0.3 + 0.7 * cycle).setStroke()
            let border = NSBezierPath(rect: rect.insetBy(dx: -4, dy: -4))
            border.lineWidth = 3
            border.stroke()
        case .quickMark:
            // window rect + instant arrow appearing on right-click
            let winRect = CGRect(x: w * 0.2, y: h * 0.25, width: w * 0.5, height: h * 0.5)
            NSColor.gray.withAlphaComponent(0.25).setFill()
            winRect.fill()
            let cycle = t.truncatingRemainder(dividingBy: 1.6)
            if cycle > 0.5 {
                let arrow = NSBezierPath()
                arrow.move(to: CGPoint(x: winRect.midX - 20, y: winRect.midY + 14))
                arrow.line(to: CGPoint(x: winRect.midX + 20, y: winRect.midY - 14))
                arrow.lineWidth = 3
                NSColor.systemRed.setStroke()
                arrow.stroke()
            }
        case .none:
            break
        }
    }
}

/// Floating explanation card shown after a short hover dwell on explained rows.
@MainActor final class ExplanationPanel {
    static let shared = ExplanationPanel()
    private var panel: NSPanel?
    private var demo: ExplainerDemoView?
    private var textLabel: NSTextField?
    private var dwellTimer: Timer?

    func schedule(text: String, kind: ExplainerKind, near view: NSView) {
        cancel()
        dwellTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(text: text, kind: kind, near: view) }
        }
    }

    func cancel() {
        dwellTimer?.invalidate()
        dwellTimer = nil
        panel?.close()
        demo?.stop()
        demo = nil
        textLabel = nil
        panel = nil
    }

    private func show(text: String, kind: ExplainerKind, near view: NSView) {
        guard let window = view.window else { return }
        let width: CGFloat = 300
        let demoHeight: CGFloat = kind == .none ? 0 : 110
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.preferredMaxLayoutWidth = width - 24
        let textHeight = ceil(label.fittingSize.height) + 8
        let height = demoHeight + textHeight + 20
        let container = NSView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        if kind != .none {
            let demo = ExplainerDemoView(frame: CGRect(x: 10, y: height - demoHeight - 8, width: width - 20, height: demoHeight))
            demo.kind = kind
            demo.wantsLayer = true
            demo.layer?.cornerRadius = 6
            container.addSubview(demo)
            self.demo = demo
        }
        label.frame = CGRect(x: 12, y: 8, width: width - 24, height: textHeight)
        container.addSubview(label)
        textLabel = label

        let viewRect = view.convert(view.bounds, to: nil)
        let screenRect = window.convertToScreen(viewRect)
        var origin = CGPoint(x: screenRect.maxX + 8, y: screenRect.maxY - height)
        if let screen = window.screen, origin.x + width > screen.visibleFrame.maxX - 8 {
            origin.x = screenRect.minX - width - 8
        }
        if let frame = window.screen?.visibleFrame {
            origin.x = min(max(origin.x, frame.minX + 8), frame.maxX - width - 8)
            origin.y = min(max(origin.y, frame.minY + 8), frame.maxY - height - 8)
        }
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: CGSize(width: width, height: height)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.contentView = container
        container.wantsLayer = true
        container.layer?.cornerRadius = 8
        if !PinStyleGlass.applyBackdrop(to: container, cornerRadius: 8) {
            container.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
        panel.alphaValue = 0
        panel.orderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }
}

// MARK: - Page builder

private final class SettingsDocument: NSView {
    override var isFlipped: Bool { true }
}

/// Each group measures itself as controls are installed. The document starts at
/// the top even when the system uses permanently visible scroll bars.
@MainActor final class SettingsPageBuilder {
    let view: NSView
    private var y: CGFloat = 6
    private let width: CGFloat
    private weak var controller: SettingsController?
    private var group: NSBox?
    private let inset: CGFloat = 36

    init(width: CGFloat, controller: SettingsController) {
        self.width = width
        self.controller = controller
        view = SettingsDocument(frame: CGRect(x: 0, y: 0, width: width, height: 0))
    }

    func header(_ text: String) {
        y += 18
        let title = NSTextField(labelWithString: text)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.frame = CGRect(x: 22, y: y, width: width - 44, height: 21)
        view.addSubview(title)
        y += 28
        let box = NSBox(frame: CGRect(x: 20, y: y, width: width - 40, height: 1))
        box.boxType = .custom
        box.cornerRadius = 13
        box.fillColor = .quaternarySystemFill
        box.borderWidth = 0
        view.addSubview(box)
        group = box
        y += 4
    }

    private func row(_ control: NSView, label: String? = nil, size: CGSize,
                     explainer: String? = nil, kind: ExplainerKind = .none) {
        let height = max(40, size.height + 12)
        let x = label == nil ? inset : width - inset - size.width
        if let group, y > group.frame.minY + 4 {
            let line = NSBox(frame: CGRect(x: inset, y: y, width: width - 2*inset, height: 1))
            line.boxType = .separator
            view.addSubview(line)
        }
        if let label {
            let title = NSTextField(labelWithString: label)
            title.font = .systemFont(ofSize: 13)
            title.frame = CGRect(x: inset, y: y + height/2 - 9, width: x - inset - 10, height: 19)
            view.addSubview(title)
        }
        control.frame = CGRect(x: x, y: y + (height - size.height)/2, width: size.width, height: size.height)
        view.addSubview(control)
        if let explainer {
            let area = CGRect(x: inset, y: y, width: width - 2*inset, height: height)
            view.addSubview(ExplainerTrackingView(frame: area, text: explainer, kind: kind))
            control.setAccessibilityHelp(explainer)
        }
        y += height
        if let group { group.frame.size.height = y + 4 - group.frame.minY }
        view.frame.size.height = y + 28
    }

    func checkbox(title: String, key: String, defaultValue: Bool, action: Selector, explainer: String? = nil, kind: ExplainerKind = .none) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: controller, action: action)
        button.font = .systemFont(ofSize: 13)
        button.identifier = .init(key)
        button.setAccessibilityLabel(key)
        button.state = (UserDefaults.standard.object(forKey: key) as? Bool ?? defaultValue) ? .on : .off
        row(button, size: .init(width: width - 2*inset, height: 24), explainer: explainer, kind: kind)
        return button
    }

    func popupRow(label: String, key: String, titles: [String], selectedIndex: Int, action: Selector, explainer: String? = nil, kind: ExplainerKind = .none) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: titles)
        popup.selectItem(at: max(0, min(selectedIndex, titles.count - 1)))
        popup.identifier = .init(key)
        popup.setAccessibilityLabel(key)
        popup.target = controller
        popup.action = action
        row(popup, label: label, size: .init(width: 226, height: 26), explainer: explainer, kind: kind)
        return popup
    }

    func titledPopupRow(label: String, key: String, titles: [String], selectedTitle: String, action: Selector) -> NSPopUpButton {
        let popup = popupRow(label: label, key: key, titles: titles.map { L($0) },
                             selectedIndex: titles.firstIndex(of: selectedTitle) ?? 0, action: action)
        for (item, value) in zip(popup.itemArray, titles) { item.representedObject = value }
        return popup
    }

    func fieldRow(label: String, key: String, value: String, explainer: String) -> NSTextField {
        let field = NSTextField(string: value)
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.bezelStyle = .roundedBezel
        field.identifier = .init(key)
        field.setAccessibilityLabel(key)
        row(field, label: label, size: .init(width: 190, height: 26), explainer: explainer)
        return field
    }

    func buttonRow(label: String, buttonTitle: String, action: Selector, accessibility: String, explainer: String? = nil) -> NSButton {
        let button = NSButton(title: buttonTitle, target: controller, action: action)
        button.bezelStyle = .rounded
        button.setAccessibilityLabel(accessibility)
        row(button, label: label, size: .init(width: max(122, button.fittingSize.width + 12), height: 28), explainer: explainer)
        return button
    }

    func note(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = width - 2*inset
        place(label, height: ceil(label.fittingSize.height) + 4)
    }

    func place(_ subview: NSView, height: CGFloat) {
        row(subview, size: .init(width: width - 2*inset, height: height))
    }
}

/// Invisible overlay that watches hover dwell and triggers the explanation card.
final class ExplainerTrackingView: NSView {
    let text: String
    let kind: ExplainerKind
    private var trackingAreaRef: NSTrackingArea?

    init(frame: CGRect, text: String, kind: ExplainerKind) {
        self.text = text
        self.kind = kind
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    // Tracking areas receive hover events without intercepting control clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        ExplanationPanel.shared.schedule(text: text, kind: kind, near: self)
    }

    override func mouseExited(with event: NSEvent) {
        ExplanationPanel.shared.cancel()
    }
}

// MARK: - Settings controller

@MainActor
final class SettingsController: NSObject, NSTextFieldDelegate {
    private var window: NSWindow?
    private var fields: [HotkeyAction: NSTextField] = [:]
    private weak var appDelegate: AppDelegate?
    private var hotkeyWarningLabel: NSTextField?
    private var serialDefaultColorRadio: NSButton?
    private var serialCustomColorRadio: NSButton?
    private var serialColorWell: NSColorWell?
    private let toolbarCustomizationController = AnnotationToolbarCustomizationController()
    private let paletteCustomizationController = AnnotationPaletteCustomizationController()
    private let builtinShortcutsPanel = BuiltinShortcutsPanel()
    private var tabButtons: [NSButton] = []
    private var pages: [Int: NSScrollView] = [:]
    private let pageTitle = NSTextField(labelWithString: "")
    private var pageContainer: NSView?

    private static let pageWidth: CGFloat = 844
    private static let pageHeight: CGFloat = 562
    private static let tabNames = ["General", "Capture", "Recording", "Pin", "Annotation", "Shortcuts", "Privacy"]

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
    }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let bounds = CGRect(x: 0, y: 0, width: Self.pageWidth, height: Self.pageHeight)
        let window = NSWindow(contentRect: bounds, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L("EnPixPin Settings")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.backgroundColor = .windowBackgroundColor
        let content = NSVisualEffectView(frame: bounds)
        content.material = .underWindowBackground
        content.blendingMode = .behindWindow
        content.state = .active
        window.contentView = content
        self.window = window

        let sidebar = NSView(frame: CGRect(x: 10, y: 10, width: 190, height: bounds.height - 20))
        sidebar.wantsLayer = true
        if !PinStyleGlass.applyBackdrop(to: sidebar, cornerRadius: 18) {
            sidebar.layer?.cornerRadius = 18
            sidebar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        content.addSubview(sidebar)
        let brand = NSTextField(labelWithString: "EnPixPin")
        brand.font = .systemFont(ofSize: 17, weight: .bold)
        brand.frame = CGRect(x: 20, y: sidebar.bounds.height - 44, width: 154, height: 24)
        sidebar.addSubview(brand)
        let symbols = ["gearshape", "viewfinder", "video", "pin", "pencil.tip", "keyboard", "hand.raised"]
        for (index, name) in Self.tabNames.enumerated() {
            let button = NSButton(title: "  " + L(name), target: self, action: #selector(tabSelected(_:)))
            if let symbol = NSImage(systemSymbolName: symbols[index], accessibilityDescription: nil) {
                let icon = NSImage(size: .init(width: 37, height: 24), flipped: false) { _ in
                    symbol.draw(at: CGPoint(x: 20 - symbol.size.width/2, y: 12 - symbol.size.height/2), from: .zero, operation: .sourceOver, fraction: 1)
                    return true
                }
                icon.isTemplate = true
                button.image = icon
            }
            button.imagePosition = .imageLeading
            button.alignment = .left
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 10
            button.tag = index
            button.frame = CGRect(x: 10, y: sidebar.bounds.height - 98 - CGFloat(index) * 42, width: 170, height: 37)
            button.setAccessibilityLabel("settings.tab.\(name)")
            sidebar.addSubview(button)
            tabButtons.append(button)
        }
        let pane = NSBox(frame: CGRect(x: 210, y: 10, width: bounds.width - 220, height: bounds.height - 20))
        pane.boxType = .custom
        pane.borderWidth = 0
        pane.cornerRadius = 16
        pane.fillColor = .controlBackgroundColor
        pane.contentViewMargins = .zero
        content.addSubview(pane)
        pageTitle.font = .systemFont(ofSize: 21, weight: .bold)
        pageTitle.frame = CGRect(x: 22, y: pane.bounds.height - 46, width: 500, height: 28)
        pane.contentView?.addSubview(pageTitle)
        let container = NSView(frame: CGRect(x: 0, y: 0, width: pane.bounds.width, height: pane.bounds.height - 49))
        pane.contentView?.addSubview(container)
        pageContainer = container
        selectTab(0)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func tabSelected(_ sender: NSButton) { selectTab(sender.tag) }

    private func selectTab(_ index: Int) {
        guard let container = pageContainer else { return }
        ExplanationPanel.shared.cancel()
        pageTitle.stringValue = L(Self.tabNames[index])
        for (i, button) in tabButtons.enumerated() {
            let active = i == index
            button.state = active ? .on : .off
            button.font = .systemFont(ofSize: 14, weight: active ? .semibold : .regular)
            button.contentTintColor = active ? .white : .labelColor
            button.layer?.backgroundColor = active ? NSColor.controlAccentColor.cgColor : nil
        }
        if pages[index] == nil {
            let builders = [buildGeneralPage, buildCapturePage, buildRecordingPage, buildPinPage,
                            buildAnnotationPage, buildShortcutsPage, buildPrivacyPage]
            let scroll = NSScrollView(frame: container.bounds)
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            let width = scroll.bounds.width - (NSScroller.preferredScrollerStyle == .legacy ? 16 : 0)
            scroll.documentView = builders[index](SettingsPageBuilder(width: width, controller: self))
            container.addSubview(scroll)
            pages[index] = scroll
        }
        for (i, page) in pages { page.isHidden = i != index }
    }

    // MARK: Pages

    private func buildGeneralPage(_ b: SettingsPageBuilder) -> NSView {
        b.header(L("Startup"))
        let login = NSButton(checkboxWithTitle: L("Launch at login"), target: self, action: #selector(loginItemChanged(_:)))
        login.identifier = NSUserInterfaceItemIdentifier("settings.launchAtLogin")
        login.setAccessibilityLabel("settings.launchAtLogin")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        login.font = .systemFont(ofSize: 13)
        b.place(login, height: 24)
        b.note(L("The interface follows your Mac’s language."))
        b.header(L("Maintenance"))
        _ = b.buttonRow(label: L("Annotation settings"), buttonTitle: L("Restore Default"), action: #selector(restoreAnnotationDefaults), accessibility: "Restore Default",
                        explainer: L("Restores only annotation-related preferences; toolbar layout and color palette use their own restore controls."))
        _ = b.buttonRow(label: L("All settings"), buttonTitle: L("Reset All Settings…"), action: #selector(resetAllSettings), accessibility: "Reset All Settings",
                        explainer: L("Resets every preference to factory defaults. Pin groups and pin history are preserved."))
        return b.view
    }

    private func buildCapturePage(_ b: SettingsPageBuilder) -> NSView {
        b.header(L("Selection and output"))
        let detection = b.popupRow(label: L("Hover detection"), key: "capture.detection",
                                   titles: [L("Windows only"), L("Windows and controls"), L("Disabled")],
                                   selectedIndex: CaptureDetection.allCases.firstIndex(of: .stored) ?? 1,
                                   action: #selector(storedChoiceChanged(_:)),
                                   explainer: L("Click a highlighted window to select it. Pause over a control to select it instead. Tab switches modes."))
        for (item, mode) in zip(detection.itemArray, CaptureDetection.allCases) { item.representedObject = mode.rawValue }
        _ = b.checkbox(title: L("Snap to window edges"), key: "snap.enabled", defaultValue: true, action: #selector(snapEnabledChanged(_:)),
                       explainer: L("While dragging a capture selection, edges snap onto nearby window borders — precise window captures without pixel-perfect aiming."), kind: .snap)
        _ = b.checkbox(title: L("Apply capture effects to every screenshot"), key: "captureEffects.everyScreenshot", defaultValue: false, action: #selector(everyScreenshotEffectsChanged(_:)),
                       explainer: L("Applies border/shadow effects even outside annotation — output pixels differ from the raw screen capture."), kind: .effects)
        _ = b.checkbox(title: L("Automatically add watermark when taking screenshot"), key: "annotation.autoWatermark", defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("Every copied/saved screenshot gets the configured watermark text burned in — turn off if you share unmarked images."), kind: .watermark)
        let qrModes: [QRDetectionMode] = [.auto, .manual, .direct, .disabled]
        let qr = b.popupRow(label: L("QR Code Recognition"), key: "qr.detectionMode",
                            titles: [L("Automatic"), L("Manual"), L("Detect and copy"), L("Disabled")],
                            selectedIndex: qrModes.firstIndex(of: .stored()) ?? 0,
                            action: #selector(storedChoiceChanged(_:)),
                            explainer: L("Manual scans on 6 or Q. Detect and copy replaces the clipboard with the detected content."))
        for (item, mode) in zip(qr.itemArray, qrModes) { item.representedObject = mode.rawValue }
        b.header(L("Capture auxiliary lines"))
        let storedVisibility = UserDefaults.standard.string(forKey: "auxiliary.visibility") ?? "option"
        _ = b.popupRow(label: L("Visibility"), key: "auxiliary.visibility",
                       titles: [L("Do not show"), L("Press Option to display"), L("Always show")],
                       selectedIndex: ["never", "option", "always"].firstIndex(of: storedVisibility) ?? 1,
                       action: #selector(auxiliaryVisibilityChanged(_:)),
                       explainer: L("Auxiliary lines are crosshair guides, center lines and grids shown while picking a capture area."), kind: .auxiliary)
        for (key, title, defaultValue) in [
            ("mouseIndicator", L("Mouse indicator line"), true),
            ("selectionCenter", L("Selection center line"), true),
            ("selectionBorder", L("Selection border line"), true),
            ("magnifier", L("Magnifier"), true),
            ("ruleOfThirds", L("Rule-of-thirds grid"), false)
        ] {
            _ = b.checkbox(title: title, key: "auxiliary." + key, defaultValue: defaultValue, action: #selector(auxiliaryComponentChanged(_:)))
        }
        b.header(L("Desktop"))
        let storedMode = UserDefaults.standard.string(forKey: "desktop.mode") ?? "floatingBall"
        _ = b.popupRow(label: L("Desktop tool bar display"), key: "desktop.mode",
                       titles: [L("Floating ball mode"), L("Toolbar mode"), L("Disabled")],
                       selectedIndex: ["floatingBall", "toolbar", "disabled"].firstIndex(of: storedMode) ?? 0,
                       action: #selector(desktopModeChanged(_:)),
                       explainer: L("Floating ball / toolbar gives one-click capture on the desktop but floats above other windows; Disabled removes it entirely."))
        for (row, key, defaultAction) in [
            (0, "menuClick.single", MenuClickAction.screenshot),
            (1, "menuClick.double", MenuClickAction.none),
            (2, "menuClick.middle", MenuClickAction.pin)
        ] {
            let names = [L("Menu bar: single click"), L("Menu bar: double click"), L("Menu bar: middle click")]
            _ = b.titledPopupRow(label: names[row], key: key, titles: MenuClickAction.allCases.map(\.rawValue),
                                 selectedTitle: MenuClickAction.stored(key, defaultValue: defaultAction).rawValue,
                                 action: #selector(storedChoiceChanged(_:)))
        }
        return b.view
    }

    private func buildRecordingPage(_ b: SettingsPageBuilder) -> NSView {
        b.header(L("Video output"))
        let fps = UserDefaults.standard.integer(forKey: "recording.fps")
        _ = b.popupRow(label: L("Frame rate"), key: "recording.fps.popup",
                       titles: ["12 fps", "24 fps", "30 fps"],
                       selectedIndex: [12, 24, 30].firstIndex(of: fps > 0 ? fps : 24) ?? 1,
                       action: #selector(recordingFpsChanged(_:)),
                       explainer: L("Higher frame rates are smoother but produce larger files and use more CPU while recording."))
        let scale = UserDefaults.standard.double(forKey: "recording.scale")
        let scaleIndex = [1.0, 0.5, 0.25].firstIndex(of: scale > 0 ? scale : 1.0) ?? 0
        _ = b.popupRow(label: L("Resolution scale"), key: "recording.scale.popup",
                       titles: [L("Full size"), L("Half size (0.5x)"), L("Quarter size (0.25x)")],
                       selectedIndex: scaleIndex,
                       action: #selector(recordingScaleChanged(_:)),
                       explainer: L("Recording at half/quarter resolution makes files much smaller and encoding cheaper, at reduced sharpness. Static content is always compressed — a still screen produces a tiny file either way."))
        let format = UserDefaults.standard.string(forKey: "recording.format") ?? "mp4"
        _ = b.popupRow(label: L("Default output format"), key: "recording.format.popup",
                       titles: ["MP4", "GIF"],
                       selectedIndex: format == "gif" ? 1 : 0,
                       action: #selector(recordingFormatChanged(_:)),
                       explainer: L("MP4 (H.264 hardware-encoded) is small, smooth and plays everywhere modern; GIF plays in any context without a video player but is much larger for motion. The recording bar can still switch format per recording."))
        b.note(L("Recordings are saved automatically when you stop; a completion card appears at the screen corner with quick actions."))
        return b.view
    }

    private func buildPinPage(_ b: SettingsPageBuilder) -> NSView {
        b.header(L("Pin windows"))
        _ = b.checkbox(title: L("Remember the last used annotation tool in pin"), key: AnnotationInteractionSettings.rememberToolInPinKey, defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("When you annotate a pinned image, the same tool is pre-selected next time you edit any pin."))
        b.header(L("Thumbnail"))
        _ = b.checkbox(title: L("Zoom thumbnails with the scroll wheel"), key: "pin.thumbnail.wheel", defaultValue: true, action: #selector(auxiliaryComponentChanged(_:)))
        _ = b.checkbox(title: L("Zoom the content without resizing the thumbnail"), key: "pin.thumbnail.contentOnly", defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("Scroll to zoom the image inside a fixed frame. Shift-drag to move the visible area."))
        _ = b.checkbox(title: L("Allow text selection in thumbnails"), key: "pin.thumbnail.text", defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("Press E in a thumbnail to select text. Press E again to move the image."))
        b.note(L("Pin windows float above other windows. Use the pin hotkey with an image in the clipboard, or pin a capture directly from the toolbar. Keys inside a pin window: 1/2 rotate, space annotates, T toggles always-on-top, esc closes."))
        return b.view
    }

    private func buildAnnotationPage(_ b: SettingsPageBuilder) -> NSView {
        b.header(L("Serial numbering"))
        _ = b.checkbox(title: L("Serial number starts from 0 by default"), key: "annotation.serial.startAtZero", defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("The serial tool stamps incrementing numbered markers. This chooses whether counting starts at 0 or 1."), kind: .serial)
        _ = b.checkbox(title: L("Global serial numbering"), key: "annotation.serial.globalNumbering", defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("Numbering continues across screenshots instead of restarting at 1 for each capture."), kind: .serial)
        _ = b.checkbox(title: L("Modify other item when deleting serial item"), key: "annotation.serial.modifyOnDelete", defaultValue: true, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("Deleting a numbered marker renumbers the remaining ones so the sequence stays continuous."), kind: .serial)
        let serialSettings = SerialAnnotationSettings.stored()
        _ = b.titledPopupRow(label: L("Serial text size"), key: "annotation.serial.textSize", titles: SerialTextSize.allCases.map(\.rawValue), selectedTitle: serialSettings.textSize.rawValue, action: #selector(serialPopupChanged(_:)))
        _ = b.titledPopupRow(label: L("Serial arrow size"), key: "annotation.serial.arrowSize", titles: SerialArrowSize.allCases.map(\.rawValue), selectedTitle: serialSettings.arrowSize.rawValue, action: #selector(serialPopupChanged(_:)))

        b.header(L("Drawing / text"))
        let drawingSettings = AnnotationDrawingSettings.stored()
        _ = b.titledPopupRow(label: L("Pencil cursor type"), key: AnnotationDrawingSettings.pencilCursorTypeKey, titles: PencilCursorType.allCases.map(\.title), selectedTitle: drawingSettings.pencilCursorType.title, action: #selector(serialPopupChanged(_:)))
        _ = b.titledPopupRow(label: L("Pencil shift mode"), key: AnnotationDrawingSettings.pencilShiftModeKey, titles: PencilShiftMode.allCases.map(\.title), selectedTitle: drawingSettings.pencilShiftMode.title, action: #selector(serialPopupChanged(_:)))
        _ = b.checkbox(title: L("Smooth handwriting"), key: AnnotationDrawingSettings.pencilSmoothingKey, defaultValue: true, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("Smooths freehand strokes as you draw; turn off for exact raw input."))
        _ = b.titledPopupRow(label: L("Text wrap mode"), key: AnnotationDrawingSettings.textWrapModeKey, titles: AnnotationTextWrapMode.allCases.map(\.title), selectedTitle: drawingSettings.textWrapMode.title, action: #selector(serialPopupChanged(_:)))

        b.header(L("Toolbar / quick mark"))
        let quickEnabled = AnnotationInteractionSettings.stored().quickMarkEnabled
        _ = b.popupRow(label: L("Quick setting mark"), key: AnnotationInteractionSettings.quickMarkEnabledKey, titles: [L("Disable"), L("Enable")], selectedIndex: quickEnabled ? 1 : 0, action: #selector(serialPopupChanged(_:)),
                       explainer: L("Right-click a window during capture to instantly mark it with the active tool — no manual drawing."), kind: .quickMark)
        _ = b.checkbox(title: L("Remember toolbar tool selections"), key: AnnotationToolbarSettings.rememberSelectionsKey, defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)))
        _ = b.checkbox(title: L("Remember the last used annotation tool in screenshots"), key: AnnotationInteractionSettings.rememberToolInScreenshotsKey, defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)))
        _ = b.checkbox(title: L("Use the same color for all tools"), key: AnnotationInteractionSettings.useSameColorKey, defaultValue: true, action: #selector(auxiliaryComponentChanged(_:)))
        _ = b.checkbox(title: L("Limit annotation content to the selection"), key: AnnotationInteractionSettings.limitToSelectionKey, defaultValue: true, action: #selector(auxiliaryComponentChanged(_:)))
        _ = b.checkbox(title: L("Disable mouse wheel to adjust annotation tools"), key: AnnotationInteractionSettings.disableMouseWheelAdjustmentKey, defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)))
        _ = b.checkbox(title: L("Eraser enables secondary editing"), key: AnnotationInteractionSettings.eraserSecondaryEditingKey, defaultValue: false, action: #selector(auxiliaryComponentChanged(_:)))
        _ = b.checkbox(title: L("Automatically process privacy mosaic"), key: AnnotationInteractionSettings.automaticPrivacyMosaicKey, defaultValue: true, action: #selector(auxiliaryComponentChanged(_:)),
                       explainer: L("Sensitive-looking regions (password fields etc.) are pre-covered with mosaic for review before you copy."), kind: .mosaic)
        _ = b.buttonRow(label: L("Color palette"), buttonTitle: L("Edit Color Palette"), action: #selector(openPaletteEditor), accessibility: "Edit Color Palette")
        _ = b.buttonRow(label: L("Mark buttons layout"), buttonTitle: L("Edit Button"), action: #selector(openToolbarEditor), accessibility: "Edit Button")
        return b.view
    }

    private func buildShortcutsPage(_ b: SettingsPageBuilder) -> NSView {
        b.header(L("In-app shortcuts"))
        _ = b.buttonRow(label: L("Capture, pins and annotation"), buttonTitle: L("Built-in Keys…"), action: #selector(showBuiltinKeys), accessibility: "Built-in Keys")
        b.header(L("Global shortcuts"))
        b.note(L("Works in any app. Enter a shortcut like ctrl+1 or clear the field to disable it."))
        let warning = NSTextField(wrappingLabelWithString: "")
        warning.font = .systemFont(ofSize: 12)
        warning.textColor = .systemRed
        warning.identifier = NSUserInterfaceItemIdentifier("hotkey.registrationWarning")
        warning.setAccessibilityLabel("hotkey.registrationWarning")
        hotkeyWarningLabel = warning
        refreshHotkeyWarning()
        if !warning.stringValue.isEmpty {
            warning.preferredMaxLayoutWidth = b.view.frame.width - 72
            b.place(warning, height: ceil(warning.fittingSize.height) + 4)
        }
        for action in HotkeyAction.allCases {
            let field = b.fieldRow(label: L(action.title), key: "hotkey.\(action.rawValue)",
                                   value: appDelegate?.hotkeyStorageString(for: action) ?? action.defaultHotkey,
                                   explainer: L("This shortcut fires in ANY app — if another app claims the same keys, the last registrar wins silently."))
            field.delegate = self
            field.placeholderString = L("Not set")
            fields[action] = field
        }
        _ = b.buttonRow(label: L("Apply edited shortcuts"), buttonTitle: L("Apply Shortcuts"), action: #selector(applyHotkeys), accessibility: "settings.applyShortcuts")
        return b.view
    }

    private func buildPrivacyPage(_ b: SettingsPageBuilder) -> NSView {
        b.header(L("Permissions"))
        _ = b.buttonRow(label: L("Screen recording / accessibility"), buttonTitle: L("Open Permission Guide…"), action: #selector(reopenOnboarding), accessibility: "settings.reopenOnboarding",
                        explainer: L("Screen recording permission is required for capture. Accessibility permission is optional — only needed for desktop drop-to-pin."))
        b.header(L("Privacy"))
        b.note(L("All processing is local: text recognition uses Apple Vision, translation uses the on-device Apple Translation model. Nothing leaves the machine."))
        return b.view
    }

    @objc private func reopenOnboarding() {
        appDelegate?.showOnboardingGuide()
    }

    func close() {
        ExplanationPanel.shared.cancel()
        window?.close()
        window = nil
        pageContainer = nil
        pages.removeAll()
        tabButtons.removeAll()
        fields.removeAll()
    }

    // MARK: Handlers (unchanged semantics, same defaults keys)

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field.identifier?.rawValue == AnnotationDrawingSettings.pencilMaximumWidthKey {
            let value = Int(field.stringValue) ?? 50
            UserDefaults.standard.set(max(1, min(200, value)), forKey: AnnotationDrawingSettings.pencilMaximumWidthKey)
        }
        if field.identifier?.rawValue == AnnotationInteractionSettings.quickMarkPaddingKey {
            let value = Int(field.stringValue) ?? 0
            UserDefaults.standard.set(max(0, min(999, value)), forKey: AnnotationInteractionSettings.quickMarkPaddingKey)
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField,
              let action = fields.first(where: { $0.value === field })?.key else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = appDelegate?.setHotkeyStorageString(value, for: action) {
            let alert = NSAlert()
            alert.messageText = L("Shortcut not available")
            alert.informativeText = error
            alert.alertStyle = .warning
            alert.runModal()
            field.stringValue = appDelegate?.hotkeyStorageString(for: action) ?? action.defaultHotkey
        }
        refreshHotkeyWarning()
    }

    @objc private func applyHotkeys() {
        for (action, field) in fields {
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let error = appDelegate?.setHotkeyStorageString(value, for: action) {
                let alert = NSAlert()
                alert.messageText = L("Shortcut not available")
                alert.informativeText = error
                alert.alertStyle = .warning
                alert.runModal()
                field.stringValue = appDelegate?.hotkeyStorageString(for: action) ?? action.defaultHotkey
                return
            }
        }
        refreshHotkeyWarning()
    }

    private func refreshHotkeyWarning() {
        hotkeyWarningLabel?.stringValue = appDelegate?.hotkeyErrorSummary.map {
            L("Not registered (held by another app?):") + " " + $0
        } ?? ""
    }

    @objc private func storedChoiceChanged(_ sender: NSPopUpButton) {
        guard let key = sender.identifier?.rawValue, let item = sender.selectedItem else { return }
        UserDefaults.standard.set(item.representedObject as? String ?? item.title, forKey: key)
    }

    @objc private func desktopModeChanged(_ sender: NSPopUpButton) {
        let modes = ["floatingBall", "toolbar", "disabled"]
        UserDefaults.standard.set(modes[min(sender.indexOfSelectedItem, 2)], forKey: "desktop.mode")
    }

    @objc private func auxiliaryVisibilityChanged(_ sender: NSPopUpButton) {
        let values = ["never", "option", "always"]
        UserDefaults.standard.set(values[max(0, min(sender.indexOfSelectedItem, values.count - 1))], forKey: "auxiliary.visibility")
    }

    @objc private func auxiliaryComponentChanged(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue else { return }
        UserDefaults.standard.set(sender.state == .on, forKey: key)
    }

    @objc private func serialPopupChanged(_ sender: NSPopUpButton) {
        guard let key = sender.identifier?.rawValue else { return }
        if key == "recording.fps.popup" || key == "recording.scale.popup" || key == "recording.format.popup" { return }
        // quickMark enable popup uses index mapping
        if key == AnnotationInteractionSettings.quickMarkEnabledKey {
            // reader compares against the literal string "Disable"; write canonical English
            // regardless of UI locale so the setting survives language switches.
            UserDefaults.standard.set(sender.indexOfSelectedItem == 1 ? "Enable" : "Disable", forKey: key)
            return
        }
        guard let item = sender.selectedItem else { return }
        UserDefaults.standard.set(item.representedObject as? String ?? item.title, forKey: key)
    }

    @objc private func recordingFpsChanged(_ sender: NSPopUpButton) {
        let values = [12, 24, 30]
        UserDefaults.standard.set(values[max(0, min(sender.indexOfSelectedItem, 2))], forKey: "recording.fps")
    }

    @objc private func recordingScaleChanged(_ sender: NSPopUpButton) {
        let values = [1.0, 0.5, 0.25]
        UserDefaults.standard.set(values[max(0, min(sender.indexOfSelectedItem, 2))], forKey: "recording.scale")
    }

    @objc private func recordingFormatChanged(_ sender: NSPopUpButton) {
        let formats = ["mp4", "gif"]
        UserDefaults.standard.set(formats[max(0, min(sender.indexOfSelectedItem, 1))], forKey: "recording.format")
    }

    @objc private func snapEnabledChanged(_ sender: NSButton) {
        UserDefaults.standard.set(sender.state == .on, forKey: "snap.enabled")
    }

    @objc private func everyScreenshotEffectsChanged(_ sender: NSButton) {
        UserDefaults.standard.set(sender.state == .on, forKey: "captureEffects.everyScreenshot")
    }

    @objc private func loginItemChanged(_ sender: NSButton) {
        appDelegate?.setLaunchAtLogin(sender.state == .on)
        sender.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func serialColorModeChanged(_ sender: NSButton) {
        let custom = sender === serialCustomColorRadio
        UserDefaults.standard.set(custom, forKey: "annotation.serial.useCustomColor")
        serialDefaultColorRadio?.state = custom ? .off : .on
        serialCustomColorRadio?.state = custom ? .on : .off
        serialColorWell?.isEnabled = custom
    }

    @objc private func serialColorChanged(_ sender: NSColorWell) {
        guard let color = sender.color.usingColorSpace(.sRGB) else { return }
        let hex = String(format: "#%02X%02X%02X", Int((color.redComponent * 255).rounded()), Int((color.greenComponent * 255).rounded()), Int((color.blueComponent * 255).rounded()))
        UserDefaults.standard.set(hex, forKey: "annotation.serial.customColor")
    }

    @objc private func openToolbarEditor() {
        toolbarCustomizationController.show()
    }

    @objc private func openPaletteEditor() {
        paletteCustomizationController.show()
    }

    @objc private func showBuiltinKeys() {
        builtinShortcutsPanel.show()
    }

    @objc private func resetAllSettings() {
        let alert = NSAlert()
        alert.messageText = L("Reset all settings to defaults?")
        alert.informativeText = L("Pin groups and pin history are preserved.")
        alert.addButton(withTitle: L("Reset"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AppSettingsReset.resetToDefaults()
        close()
        show()
    }

    @objc private func restoreAnnotationDefaults() {
        let alert = NSAlert()
        alert.messageText = L("Restore Default?")
        alert.informativeText = L("Restore the annotation settings registered on this page to their default values. Toolbar layout and color palette use their own restore controls.")
        alert.addButton(withTitle: L("Restore"))
        alert.addButton(withTitle: L("Cancel"))
        guard let window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            AnnotationInteractionSettings.restoreAnnotationPageDefaults()
            DispatchQueue.main.async {
                self?.close()
                self?.show()
            }
        }
    }
}


extension SettingsController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        ExplanationPanel.shared.cancel()
    }
}
