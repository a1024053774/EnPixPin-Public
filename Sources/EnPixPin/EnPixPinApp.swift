import AppKit
import ScreenCaptureKit
import ApplicationServices
import ServiceManagement

nonisolated(unsafe) var menuTitlesOutputURL: URL?

@main
enum EnPixPinMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var floatingBall: FloatingBallController?
    private let desktopDrop = DesktopDropController()
    private let collageController = CollageController()
    private var selectionController: SelectionController? {
        didSet { updateFloatingBallVisibility() }
    }
    private var longShotController: LongShotController? {
        didSet { updateFloatingBallVisibility() }
    }
    private var recordingController: RecordingController? {
        didSet { updateFloatingBallVisibility() }
    }
    private var saveWindowController: SaveImageWindowController?
    private let pinStore = PinStore()
    private let hotkeyManager = HotkeyManager()
    // Count work before scheduling it. A non-key panel or an in-flight first
    // frame need not have a visible window when an update is ready to restart.
    private var pendingCaptures = 0
    private func scheduleCapture(_ work: @escaping @MainActor () async -> Void) {
        pendingCaptures += 1
        Task { @MainActor in
            defer { pendingCaptures -= 1 }
            await work()
        }
    }

    private lazy var updateController: UpdateController = {
        let updater = UpdateController()
        updater.hasActiveWork = { [weak self] in
            guard let self else { return true }
            return self.pendingCaptures > 0 || self.countdownController.isActive ||
                self.selectionController != nil || self.recordingController != nil || self.longShotController != nil ||
                !self.pinStore.pins.isEmpty || !PreviewCardStore.shared.cards.isEmpty
        }
        return updater
    }()
    private lazy var settingsController = SettingsController(appDelegate: self)
    private let onboardingController = OnboardingController()
    private let welcomeController = WelcomeController()
    private let captureHistory = CaptureHistory()
    private lazy var customCaptureController: CustomCaptureController = {
        let controller = CustomCaptureController()
        controller.onStart = { [weak self] request in
            self?.startCustomCapture(request)
        }
        return controller
    }()
    private let countdownController = CountdownController()
    private var menu: NSMenu?
    private var hotkeyRegistrationErrors: [String] = []
    private var frozenFrameTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        CaptureService.pinWindowNumbers = { [weak self] in
            Set(self?.pinStore.pins.map(\.windowNumber) ?? [])
        }
        floatingBall = FloatingBallController { [weak self] action in
            self?.performMenuClickAction(action)
        }
        desktopDrop.onFilesDropped = { [weak self] urls, point in
            Task { @MainActor in self?.handleDroppedFiles(urls, at: point) }
        }
        desktopDrop.start()
        floatingBall?.onFilesDropped = { [weak self] urls, point in
            self?.handleDroppedFiles(urls, at: point)
        }
        updateFloatingBallVisibility()
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--automation-output-log"), args.count > flag + 1 {
            OutputService.automationLogURL = URL(fileURLWithPath: args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-capture-hotkey"), args.count > flag + 1 {
            UserDefaults.standard.set(args[flag + 1], forKey: "hotkey.capture")
        }
        if let flag = args.firstIndex(of: "--automation-custom-hotkey"), args.count > flag + 1 {
            UserDefaults.standard.set(args[flag + 1], forKey: "hotkey.customCapture")
        }
        if let flag = args.firstIndex(of: "--automation-preview-state"), args.count > flag + 1 {
            PreviewCardStore.automationStateURL = URL(fileURLWithPath: args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-ocr-state"), args.count > flag + 1 {
            OCRResultPanelController.automationStateURL = URL(fileURLWithPath: args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-pin-state"), args.count > flag + 1 {
            PinStore.automationStateURL = URL(fileURLWithPath: args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-qr-mode"), args.count > flag + 1 {
            UserDefaults.standard.set(args[flag + 1], forKey: "qr.detectionMode")
        }
        OCRResultPanelController.shared.onPinText = { [weak self] text in
            guard let self else { return }
            self.pinStore.pin(PinStore.renderTextForPin(text), scale: 1)
        }
        OCRResultPanelController.shared.onPinTranslatedImage = { [weak self] image in
            guard let self else { return }
            self.pinStore.pin(image, scale: 1, at: NSEvent.mouseLocation)
        }
        makeStatusItem()
        updateController.start()
        registerHotkeys()
        if CGPreflightScreenCaptureAccess() { ShareableContentCache.warm() }
        onboardingController.showIfNeeded()
        welcomeController.showIfNeeded { [weak self] in self?.startCapture() }
        startDebugAutomationIfRequested()
    }

    func showOnboardingGuide() {
        onboardingController.showForPermissionFailure()
    }

    private func startDebugAutomationIfRequested() {
        // Automation flags: inert unless explicitly passed; available in release builds
        let args = CommandLine.arguments
        if args.contains("--automation-dark-appearance") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        if args.contains("--automation-open-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                showSettings()
            }
        }
        if let flag = args.firstIndex(of: "--automation-bench-settings"), args.count > flag + 1 {
            let outPath = args[flag + 1]
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let t0 = Date()
                showSettings()
                let firstMs = Date().timeIntervalSince(t0) * 1000
                try? "first=\(firstMs)".write(toFile: outPath, atomically: true, encoding: .utf8)
            }
        }
        if let flag = args.firstIndex(of: "--automation-shell-state"), args.count > flag + 1 {
            writeShellState(to: args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-collage"), args.count > flag + 1 {
            runCollageAutomation(specPath: args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-pin-dynamic"), args.count > flag + 1 {
            pinDynamicAutomation(path: args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-pin-window"), args.count > flag + 1 {
            Task { @MainActor in
                await pinWindowAutomation(title: args[flag + 1])
            }
        }
        if let flag = args.firstIndex(of: "--automation-pin-clipboard") {
            _ = flag
            pinStore.pinClipboard()
        }
        if let flag = args.firstIndex(of: "--automation-pin-drop"), args.count > flag + 3,
           let x = Double(args[flag + 2]), let y = Double(args[flag + 3]) {
            handleDroppedFiles([URL(fileURLWithPath: args[flag + 1])], at: CGPoint(x: x, y: y))
        }
        if let flag = args.firstIndex(of: "--automation-group-create"), args.count > flag + 1 {
            pinStore.createGroup(args[flag + 1], switchTo: false)
        }
        if let flag = args.firstIndex(of: "--automation-pin-move-group"), args.count > flag + 1 {
            pinStore.moveFirstPinToGroup(args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-pin-lock"), args.count > flag + 1 {
            pinStore.setFirstPinLocked(args[flag + 1] == "1")
        }
        if let flag = args.firstIndex(of: "--automation-pin-set-title"), args.count > flag + 1 {
            pinStore.setFirstPinTitle(args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-group-switch"), args.count > flag + 1 {
            pinStore.switchGroup(args[flag + 1])
        }
        if args.contains("--automation-group-cycle") {
            pinStore.cycleGroup()
        }
        if let flag = args.firstIndex(of: "--automation-group-close"), args.count > flag + 1 {
            pinStore.closeGroup(args[flag + 1])
        }
        if args.contains("--automation-pin-close-attempt") {
            pinStore.closeFirstPinUnforced()
        }
        if args.contains("--automation-reset-defaults") {
            let removed = AppSettingsReset.resetToDefaults()
            if let stateURL = PinStore.automationStateURL {
                let payload = ["resetRemovedKeys": removed.sorted()]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                    try? data.write(to: stateURL, options: .atomic)
                }
            }
        }
        if let flag = args.firstIndex(of: "--automation-pin-layer-mode"), args.count > flag + 1 {
            pinStore.setFirstPinLayerMode(args[flag + 1])
        }
        if args.contains("--automation-pin-thumbnail") {
            pinStore.toggleFirstPinThumbnail()
        }
        if args.contains("--automation-pin-crop") {
            pinStore.cropFirstPin()
        }
        if let flag = args.firstIndex(of: "--automation-group-destroy-all"), args.count > flag + 1 {
            pinStore.destroyAllInGroup(args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-group-save-all"), args.count > flag + 2 {
            let written = pinStore.saveAllInGroup(args[flag + 1], to: URL(fileURLWithPath: args[flag + 2]))
            if let stateURL = PinStore.automationStateURL {
                let payload = ["saveAllWritten": written]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                    try? data.write(to: stateURL, options: .atomic)
                }
            }
        }
        if let flag = args.firstIndex(of: "--automation-group-rename"), args.count > flag + 2 {
            pinStore.renameGroup(args[flag + 1], to: args[flag + 2])
        }
        if let flag = args.firstIndex(of: "--automation-group-delete"), args.count > flag + 1 {
            pinStore.deleteGroup(args[flag + 1])
        }
        if let flag = args.firstIndex(of: "--automation-group-color"), args.count > flag + 2 {
            pinStore.setGroupColor(args[flag + 1], color: args[flag + 2])
        }
        if args.contains("--automation-pin-destroy") {
            pinStore.destroyFirstPin()
        }
        if args.contains("--automation-pin-hide-others") {
            pinStore.hideOthersForFirstPin()
        }
        if args.contains("--automation-pin-shade-toggle") {
            pinStore.toggleFirstPinShade()
        }
        if let flag = args.firstIndex(of: "--automation-menu-titles"), args.count > flag + 1 {
            menuTitlesOutputURL = URL(fileURLWithPath: args[flag + 1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                let menu = makeMenu()
                if let url = menuTitlesOutputURL {
                    try? menu.items.map { "\($0.title)\($0.submenu != nil ? " >" + ($0.submenu!.items.map { $0.title }.joined(separator: ",")) : "")" }.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
                }
            }
        }
        if args.contains("--automation-builtin-state") {
            if let stateURL = PinStore.automationStateURL {
                var bindings: [String: String] = [:]
                for action in BuiltinShortcuts.actions {
                    bindings["\(action.scope.rawValue).\(action.name)"] = BuiltinShortcuts.binding(for: action)
                }
                let payload = ["builtinBindings": bindings]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                    try? data.write(to: stateURL, options: .atomic)
                }
            }
        }
        if let flag = args.firstIndex(of: "--automation-pin-key"), args.count > flag + 1, let keyCode = UInt16(args[flag + 1]) {
            pinStore.dispatchKeyForAutomation(keyCode: keyCode)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let flag = args.firstIndex(of: "--automation-longshot"), args.count >= flag + 5,
               let x = Double(args[flag + 1]), let y = Double(args[flag + 2]),
               let width = Double(args[flag + 3]), let height = Double(args[flag + 4]) {
                selectionFinished(rect: CGRect(x: x, y: y, width: width, height: height), action: .longShot)
            } else if let flag = args.firstIndex(of: "--automation-record"), args.count >= flag + 5,
                      let x = Double(args[flag + 1]), let y = Double(args[flag + 2]),
                      let width = Double(args[flag + 3]), let height = Double(args[flag + 4]) {
                selectionFinished(rect: CGRect(x: x, y: y, width: width, height: height), action: .record)
            } else if let flag = args.firstIndex(of: "--automation-copy"), args.count >= flag + 5,
                      let x = Double(args[flag + 1]), let y = Double(args[flag + 2]),
                      let width = Double(args[flag + 3]), let height = Double(args[flag + 4]) {
                startCapture()
                for _ in 0..<100 where selectionController == nil {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                let screenHeight = NSScreen.screens.first?.frame.height ?? 0
                let cocoaRect = CGRect(x: x, y: screenHeight - y - height, width: width, height: height)
                selectionController?.selectForAutomation(cocoaRect)
            }
        }
    }

    @objc private func showCollage() {
        collageController.show()
    }

    /// --automation-collage <spec.json>: applies a collage spec (items/layout/spacing/margin/
    /// background/free positions), composes, and writes spec.result json + optional output files.
    private func runCollageAutomation(specPath: String) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: specPath)),
              let spec = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            FileHandle.standardError.write("collage automation: bad spec\n".data(using: .utf8)!)
            return
        }
        var state = CollageState(items: [], layout: .vertical, spacing: 24, margin: 0, background: .transparent)
        if let layout = spec["layout"] as? String, let value = CollageLayout(rawValue: layout) { state.layout = value }
        if let spacing = spec["spacing"] as? Double { state.spacing = spacing }
        if let margin = spec["margin"] as? Double { state.margin = margin }
        if let background = spec["background"] as? String, let value = CollageBackground(rawValue: background) { state.background = value }
        var items: [CollageItem] = []
        for entry in (spec["items"] as? [[String: Any]]) ?? [] {
            guard let path = entry["path"] as? String else { continue }
            var item = CollageItem(id: UUID(), path: path)
            item.freeX = entry["x"] as? Double
            item.freeY = entry["y"] as? Double
            items.append(item)
        }
        state.items = items
        collageController.applyState(state)
        guard let composed = collageController.composedImage() else {
            FileHandle.standardError.write("collage automation: compose failed\n".data(using: .utf8)!)
            return
        }
        if let out = spec["outPng"] as? String {
            _ = collageController.save(to: URL(fileURLWithPath: out), format: "png")
        }
        if let out = spec["outJpg"] as? String {
            _ = collageController.save(to: URL(fileURLWithPath: out), format: "jpg")
        }
        if spec["copy"] as? Bool == true {
            collageController.copyToClipboard()
        }
        if spec["showWindow"] as? Bool == true {
            collageController.show()
        }
        let sizes = state.items.compactMap { CollageController.loadImage(path: $0.path) }.map { CGSize(width: $0.width, height: $0.height) }
        let freePositions = state.items.enumerated().map { index, item -> CGPoint in
            if let x = item.freeX, let y = item.freeY { return CGPoint(x: x, y: y) }
            return CGPoint(x: Double(index) * 30, y: Double(index) * 30)
        }
        let canvas = CollageComposer.canvasSize(sizes: sizes, layout: state.layout, spacing: state.spacing, margin: state.margin, freePositions: state.layout == .free ? freePositions : [])
        let result: [String: Any] = [
            "width": Int(canvas.width.rounded(.up)),
            "height": Int(canvas.height.rounded(.up)),
            "saveOnly": CollageComposer.saveOnly(canvas: canvas),
            "jpegAllowed": CollageComposer.jpegAllowed(canvas: canvas, background: state.background),
            "imageWidth": composed.width,
            "imageHeight": composed.height
        ]
        if let resultPath = spec["result"] as? String,
           let resultData = try? JSONSerialization.data(withJSONObject: result) {
            try? resultData.write(to: URL(fileURLWithPath: resultPath))
        }
    }

    private func pinDynamicAutomation(path: String) {
        if !pinStore.pinAnimatedFile(URL(fileURLWithPath: path), at: CGPoint(x: 700, y: 500)) {
            FileHandle.standardError.write(Data("pin-dynamic: cannot load animated GIF\n".utf8))
        }
    }

    private func pinWindowAutomation(title: String) async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { ($0.title ?? "").contains(title) }) else {
                FileHandle.standardError.write("pin-window: no window titled \(title)\n".data(using: .utf8)!)
                return
            }
            let image = try await StillFrameGrabber.grab(window: window)
            pinStore.pinWindow(window.windowID, initial: image, scale: 1, at: CGPoint(x: 900, y: 500))
        } catch {
            FileHandle.standardError.write("pin-window failed: \(error)\n".data(using: .utf8)!)
        }
    }

    private func writeShellState(to path: String) {
        let actions = HotkeyAction.allCases.map { "\"\($0.rawValue)\":\"\(hotkeyStorageString(for: $0))\"" }.joined(separator: ",")
        let json = """
        {"bundleIdentifier":"\(Bundle.main.bundleIdentifier ?? "")","screenRecording":\(CGPreflightScreenCaptureAccess()),"accessibility":\(AXIsProcessTrusted()),"loginItem":"\(SMAppService.mainApp.status)","menuSingle":"\(MenuClickAction.stored("menuClick.single", defaultValue: .screenshot).rawValue)","menuDouble":"\(MenuClickAction.stored("menuClick.double", defaultValue: .none).rawValue)","menuMiddle":"\(MenuClickAction.stored("menuClick.middle", defaultValue: .pin).rawValue)","shortcutsDisabled":\(hotkeyManager.shortcutsDisabled),"hotkeyErrors":\(hotkeyRegistrationErrors),"hotkeys":{\(actions)}}
        """
        try? json.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.unregisterAll()
    }

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = AppMark.menuImage
        item.button?.image?.isTemplate = true
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp, .otherMouseUp])
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in windows {
            guard info[kCGWindowLayer as String] as? Int == 0,
                  info[kCGWindowOwnerPID as String] as? Int32 != ProcessInfo.processInfo.processIdentifier,
                  let id = info[kCGWindowNumber as String] as? NSNumber,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) >= 32, (bounds["Height"] ?? 0) >= 32,
                  let app = info[kCGWindowOwnerName as String] as? String else { continue }
            let title = info[kCGWindowName as String] as? String ?? ""
            let label = title.isEmpty ? "\(app) · \(id)" : "\(app) — \(title.prefix(72))"
            let item = menu.addItem(withTitle: label, action: #selector(pinLiveWindow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id
        }
        if menu.items.isEmpty {
            menu.addItem(withTitle: L("No windows available"), action: nil, keyEquivalent: "")
        }
    }

    @objc private func pinLiveWindow(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? NSNumber)?.uint32Value else { return }
        scheduleCapture { [self] in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                guard let window = content.windows.first(where: { $0.windowID == id }) else {
                    showError(L("This window is no longer available."))
                    return
                }
                let image = try await StillFrameGrabber.grab(window: window)
                let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
                let area = screen?.visibleFrame ?? window.frame
                let scale = max(CGFloat(image.width) / max(window.frame.width, 1),
                                CGFloat(image.width) / (area.width * 0.65), CGFloat(image.height) / (area.height * 0.65))
                pinStore.pinWindow(id, initial: image, scale: scale, at: CGPoint(x: area.midX, y: area.midY))
            } catch {
                showError(error.localizedDescription)
            }
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        addMenuItem(menu, title: L("Capture Area"), key: "1", action: #selector(startCapture))
        addMenuItem(menu, title: L("Custom Screenshot…"), key: "", action: #selector(showCustomCapture))
        addMenuItem(menu, title: L("Capture Full Screen"), key: "", action: #selector(captureFullScreen))
        addMenuItem(menu, title: L("Capture All Displays"), key: "", action: #selector(captureAllDisplays))
        addMenuItem(menu, title: L("Capture Previous Area"), key: "", action: #selector(capturePreviousArea))
        addMenuItem(menu, title: L("Pick Color"), key: "", action: #selector(startPickColor))
        addMenuItem(menu, title: L("Pin Clipboard"), key: "2", action: #selector(pinClipboard))
        let live = menu.addItem(withTitle: L("Pin Live Window"), action: nil, keyEquivalent: "")
        let windows = NSMenu()
        windows.addItem(withTitle: L("Loading windows…"), action: nil, keyEquivalent: "")
        windows.delegate = self
        live.submenu = windows
        addMenuItem(menu, title: L("Restore Last Pin"), key: "3", action: #selector(restoreLastPin))
        let groupMenu = NSMenu()
        groupMenu.autoenablesItems = false
        let activePins = pinStore.pins.filter { $0.groupName == pinStore.currentGroup }
        let records = pinStore.groupRecordCounts()
        for name in pinStore.groups {
            let counts = records[name] ?? ["unclosed": 0, "total": 0]
            let colorMark = pinStore.groupColor(name).map { "\($0) " } ?? ""
            let title = colorMark + PinStore.displayName(name) + "    " + String(format: L("%d open · %d total"), counts["unclosed"] ?? 0, counts["total"] ?? 0)
            let item = NSMenuItem(title: title, action: #selector(switchGroupMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = name == pinStore.currentGroup ? .on : .off
            groupMenu.addItem(item)
        }
        groupMenu.addItem(.separator())
        let create = NSMenuItem(title: L("Create New Group…"), action: #selector(createGroupPrompt), keyEquivalent: "")
        create.target = self
        groupMenu.addItem(create)
        let colorMenu = NSMenu()
        for (symbol, key) in [("", "No color"), ("🔴", "Red"), ("🟠", "Orange"), ("🟢", "Green"), ("🔵", "Blue"), ("🟣", "Purple")] {
            let item = NSMenuItem(title: symbol.isEmpty ? L(key) : symbol + "  " + L(key), action: #selector(changeGroupColor(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = symbol
            item.state = (pinStore.groupColor(pinStore.currentGroup) ?? "") == symbol ? .on : .off
            colorMenu.addItem(item)
        }
        let color = NSMenuItem(title: L("Group Color"), action: nil, keyEquivalent: "")
        color.submenu = colorMenu
        groupMenu.addItem(color)
        groupMenu.addItem(.separator())
        let toggleGroup = NSMenuItem(title: activePins.contains { !$0.isHidden } ? L("Hide Current Group") : L("Show Current Group"),
                                     action: #selector(toggleCurrentGroup), keyEquivalent: "")
        toggleGroup.target = self
        toggleGroup.isEnabled = !activePins.isEmpty
        groupMenu.addItem(toggleGroup)
        for (title, enabled) in [(L("Show All as Thumbnails"), true), (L("Restore All Thumbnails"), false)] {
            let toggle = NSMenuItem(title: title, action: #selector(setGroupThumbnails(_:)), keyEquivalent: "")
            toggle.target = self
            toggle.isEnabled = activePins.contains { $0.thumbnailMode != enabled }
            toggle.representedObject = enabled
            groupMenu.addItem(toggle)
        }
        let closeCurrent = NSMenuItem(title: L("Close Current Group Pins"), action: #selector(closeCurrentGroupPins), keyEquivalent: "")
        closeCurrent.target = self
        closeCurrent.isEnabled = activePins.contains { !$0.isLocked }
        groupMenu.addItem(closeCurrent)
        let saveAll = NSMenuItem(title: L("Save All As…"), action: #selector(saveAllGroupPins), keyEquivalent: "")
        saveAll.target = self
        saveAll.isEnabled = !activePins.isEmpty
        groupMenu.addItem(saveAll)
        let destroyAll = NSMenuItem(title: L("Destroy All in Current Group"), action: #selector(destroyAllGroupPins), keyEquivalent: "")
        destroyAll.target = self
        destroyAll.isEnabled = !activePins.isEmpty
        groupMenu.addItem(destroyAll)
        let rename = NSMenuItem(title: L("Rename Current Group…"), action: #selector(renameGroupPrompt), keyEquivalent: "")
        rename.target = self
        groupMenu.addItem(rename)
        let delete = NSMenuItem(title: L("Delete Current Group"), action: #selector(deleteCurrentGroup), keyEquivalent: "")
        delete.target = self
        delete.isEnabled = pinStore.groups.count > 1
        groupMenu.addItem(delete)
        let groupItem = NSMenuItem(title: L("Pin Groups"), action: nil, keyEquivalent: "")
        menu.addItem(groupItem)
        menu.setSubmenu(groupMenu, for: groupItem)
        menu.addItem(.separator())
        addMenuItem(menu, title: L("Clear Record"), key: "", action: #selector(clearRecord))
        menu.addItem(.separator())
        addMenuItem(menu, title: L("Open Collage Window"), key: "", action: #selector(showCollage))
        addMenuItem(menu, title: updateController.manualVersion == nil ? L("Check for Updates…") : L("Review Downloaded Update…"), key: "", action: #selector(checkForUpdates))
        addMenuItem(menu, title: L("Settings…"), key: ",", action: #selector(showSettings))
        menu.addItem(.separator())
        addMenuItem(menu, title: L("Quit EnPixPin"), key: "q", action: #selector(quit))
        return menu
    }

    @objc private func switchGroupMenu(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        pinStore.switchGroup(name)
    }

    @objc private func toggleCurrentGroup() { pinStore.toggleAllPins() }

    @objc private func changeGroupColor(_ sender: NSMenuItem) {
        guard let symbol = sender.representedObject as? String else { return }
        pinStore.setGroupColor(pinStore.currentGroup, color: symbol.isEmpty ? nil : symbol)
    }

    @objc private func createGroupPrompt() { editGroupName(nil) }
    @objc private func renameGroupPrompt() { editGroupName(pinStore.currentGroup) }

    private func editGroupName(_ previous: String?) {
        let alert = NSAlert()
        alert.messageText = L(previous == nil ? "Create Pin Group" : "Rename Group")
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 280, height: 26))
        field.stringValue = previous.map(PinStore.displayName) ?? ""
        field.placeholderString = L("Group name")
        alert.accessoryView = field
        alert.addButton(withTitle: L(previous == nil ? "Create" : "Rename"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            if let previous {
                if field.stringValue == PinStore.displayName(previous) || pinStore.renameGroup(previous, to: field.stringValue) { return }
            } else if pinStore.createGroup(field.stringValue) { return }
            alert.informativeText = L("Enter a name that is not empty or already in use.")
        }
    }

    @objc private func setGroupThumbnails(_ sender: NSMenuItem) {
        guard let enabled = sender.representedObject as? Bool else { return }
        pinStore.setThumbnails(enabled)
    }

    @objc private func closeCurrentGroupPins() {
        pinStore.closeGroup(pinStore.currentGroup)
    }

    @objc private func saveAllGroupPins() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            let group = pinStore.currentGroup
            let count = pinStore.pins.filter { $0.groupName == group }.count
            let saved = pinStore.saveAllInGroup(group, to: url)
            if saved < count {
                showError(String(format: L("Saved %d of %d images. Check folder access and free space."), saved, count))
            }
        }
    }

    private func confirmRemoval(deleteGroup: Bool) {
        let name = pinStore.currentGroup
        let count = pinStore.pins.filter { $0.groupName == name }.count
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L(deleteGroup ? "Delete Current Group" : "Destroy All in Current Group")
        alert.informativeText = String(format: L("This permanently removes %d open pins from “%@”, including locked pins. This cannot be undone."), count, PinStore.displayName(name))
        alert.addButton(withTitle: L("Cancel"))
        alert.addButton(withTitle: L(deleteGroup ? "Delete Group" : "Destroy Pins"))
        alert.buttons.last?.hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        if deleteGroup { pinStore.deleteGroup(name) } else { pinStore.destroyAllInGroup(name) }
    }

    @objc private func destroyAllGroupPins() { confirmRemoval(deleteGroup: false) }
    @objc private func deleteCurrentGroup() { confirmRemoval(deleteGroup: true) }

    private func addMenuItem(_ menu: NSMenu, title: String, key: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func statusItemClicked() {
        guard let event = NSApp.currentEvent, let button = statusItem?.button else { return }
        switch event.type {
        case .rightMouseUp:
            let menu = makeMenu()
            self.menu = menu
            menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.height + 4), in: button)
        case .otherMouseUp:
            performMenuClickAction(.stored("menuClick.middle", defaultValue: .pin))
        case .leftMouseUp:
            if event.clickCount >= 2 {
                performMenuClickAction(.stored("menuClick.double", defaultValue: .none))
            } else {
                performMenuClickAction(.stored("menuClick.single", defaultValue: .screenshot))
            }
        default: break
        }
    }

    private func updateFloatingBallVisibility() {
        let sessionActive = selectionController != nil || longShotController != nil || recordingController != nil
        floatingBall?.setSessionHidden(sessionActive)
    }

    private func handleDroppedFiles(_ urls: [URL], at point: CGPoint) {
        var imagePinned = false
        for url in urls {
            if pinStore.pinAnimatedFile(url, at: point) {
                imagePinned = true
                continue
            }
            if let image = NSImage(contentsOf: url) {
                var rect = CGRect(origin: .zero, size: image.size)
                if let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil), cg.width > 1 {
                    let scale = CGFloat(cg.width) / max(1, image.size.width)
                    pinStore.pin(cg, scale: scale, at: point)
                    imagePinned = true
                    continue
                }
            }
        }
        if !imagePinned {
            pinStore.pinFiles(urls, at: point)
        }
    }

    private func performMenuClickAction(_ action: MenuClickAction) {
        switch action {
        case .none: break
        case .screenshot: startCapture()
        case .pin: pinClipboard()
        case .configuration: showSettings()
        case .disableShortcuts:
            hotkeyManager.shortcutsDisabled.toggle()
        case .togglePins:
            pinStore.toggleAllPins()
        }
    }

    func hotkeyStorageString(for action: HotkeyAction) -> String {
        UserDefaults.standard.string(forKey: "hotkey.\(action.rawValue)") ?? action.defaultHotkey
    }

    func setHotkeyStorageString(_ value: String, for action: HotkeyAction) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, Hotkey.parse(trimmed) == nil {
            return L("Use a shortcut like ctrl+1, ctrl+option+1 or option+`.")
        }
        let previous = hotkeyStorageString(for: action)
        if !trimmed.isEmpty, let proposed = Hotkey.parse(trimmed) {
            if proposed.isSystemReserved {
                return L("That shortcut is reserved by macOS. Choose a different shortcut.")
            }
            for other in HotkeyAction.allCases where other != action {
                if Hotkey.parse(hotkeyStorageString(for: other)) == proposed {
                    return L("Already used by") + " " + L(other.title)
                }
            }
        }
        UserDefaults.standard.set(trimmed, forKey: "hotkey.\(action.rawValue)")
        let errors = registerHotkeys()
        if let error = errors.first(where: { $0.action == action }) {
            UserDefaults.standard.set(previous, forKey: "hotkey.\(action.rawValue)")
            _ = registerHotkeys()
            return error.description
        }
        return nil
    }

    /// another app) is visible instead of silently dead.
    var hotkeyErrorSummary: String? {
        hotkeyRegistrationErrors.isEmpty ? nil : hotkeyRegistrationErrors.joined(separator: "\n")
    }

    @discardableResult
    private func registerHotkeys() -> [HotkeyRegistrationError] {
        var bindings: [HotkeyAction: Hotkey] = [:]
        for action in HotkeyAction.allCases {
            let stored = hotkeyStorageString(for: action)
            if !stored.isEmpty, let hotkey = Hotkey.parse(stored) { bindings[action] = hotkey }
        }
        var handlers: [HotkeyAction: () -> Void] = [:]
        for action in HotkeyAction.allCases {
            handlers[action] = { [weak self] in
                Task { @MainActor in self?.performHotkeyAction(action) }
            }
        }
        let errors = hotkeyManager.register(bindings, handlers: handlers)
        hotkeyRegistrationErrors = errors.map { $0.description }
        return errors
    }

    private func performHotkeyAction(_ action: HotkeyAction) {
        switch action {
        case .capture, .captureCopy:
            startCapture()
        case .customCapture:
            showCustomCapture()
        case .pin:
            pinClipboard()
        case .restore:
            restoreLastPin()
        case .closeAllPins:
            pinStore.closeAllPins()
        case .toggleAllPins:
            pinStore.toggleAllPins()
        case .colorPicker:
            startPickColor()
        case .switchPinGroup:
            pinStore.cycleGroup()
        case .pinSelectedFile:
            pinFinderSelection()
        }
    }

    /// Primary path: Finder's accessibility tree — no AppleEvents consent friction.
    /// Fallback: AppleScript for users without the optional Accessibility permission.
    private func pinFinderSelection() {
        let axURLs = finderSelectionViaAccessibility()
        if !axURLs.isEmpty {
            pinStore.pinFiles(axURLs, at: NSEvent.mouseLocation)
            return
        }
        let source = """
        tell application "Finder"
            set sel to selection
            if (count of sel) is 0 then return ""
            set out to ""
            repeat with i in sel
                set out to out & POSIX path of (i as alias) & linefeed
            end repeat
            return out
        end tell
        """
        guard let script = NSAppleScript(source: source) else { return }
        // Off the main thread: a hung or slow Finder must not freeze the app (the
        // AppleEvent timeout can be minutes).
        DispatchQueue.global().async {
            var error: NSDictionary?
            let output = script.executeAndReturnError(&error)
            if let error {
                FileHandle.standardError.write("pinSelectedFile applescript error: \(error)\n".data(using: .utf8)!)
            }
            guard let result = output.stringValue, !result.isEmpty else { return }
            let urls = result.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                self.pinStore.pinFiles(urls, at: NSEvent.mouseLocation)
            }
        }
    }

    /// Walks Finder's AX tree for selected rows; rows expose the file URL on a child cell
    /// as a file-reference URL (file:///.file/id=…), resolved with CFURLCreateFilePathURL.
    private func finderSelectionViaAccessibility() -> [URL] {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return [] }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
              let wins = windows as? [AXUIElement], !wins.isEmpty else { return [] }
        var urls: [URL] = []
        func resolve(_ element: AXUIElement) {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, "AXURL" as CFString, &value) == .success,
                  let raw = value as? URL else { return }
            if raw.isFileURL, raw.path.hasPrefix("/.file/id=") || raw.absoluteString.contains("/.file/id=") {
                var err: Unmanaged<CFError>?
                if let resolved = CFURLCreateFilePathURL(nil, raw as CFURL, &err) {
                    urls.append(resolved.takeRetainedValue() as URL)
                }
            } else if raw.isFileURL {
                urls.append(raw)
            }
        }
        func explore(_ element: AXUIElement, _ depth: Int) {
            if depth > 7 { return }
            var sel: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, "AXSelectedChildren" as CFString, &sel) == .success,
               let items = sel as? [AXUIElement], !items.isEmpty {
                for item in items {
                    resolve(item)
                    var kids: CFTypeRef?
                    if AXUIElementCopyAttributeValue(item, kAXChildrenAttribute as CFString, &kids) == .success,
                       let children = kids as? [AXUIElement] {
                        for child in children { resolve(child) }
                    }
                }
            }
            var kids: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &kids) == .success,
               let children = kids as? [AXUIElement] {
                for child in children.prefix(25) { explore(child, depth + 1) }
            }
        }
        for window in wins { explore(window, 0) }
        var unique: [URL] = []
        for url in urls where !unique.contains(url) { unique.append(url) }
        return unique
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            showError(error.localizedDescription)
        }
    }

    /// (hotkey -> first-responder, up to ~150ms cold) would otherwise be dropped. A global
    /// monitor buffers confirm/cancel keys for a short forgiveness window; when the overlay
    /// becomes key-active they are executed as if pressed then. enter with no selection yet
    /// is meaningless, so only escape is truly flushed — enter is buffered and re-checked.
    private var coyoteMonitor: Any?
    private var coyoteKeys: [Int] = []
    private var coyoteInstalledAt: TimeInterval = 0

    private func installCoyoteMonitor() {
        removeCoyoteMonitor()
        coyoteKeys = []
        coyoteInstalledAt = ProcessInfo.processInfo.systemUptime
        coyoteMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return }
            guard ProcessInfo.processInfo.systemUptime - self.coyoteInstalledAt < 0.5 else { return }
            if event.keyCode == 36 || event.keyCode == 53 {  // enter, escape
                DispatchQueue.main.async { self.coyoteKeys.append(Int(event.keyCode)) }
            }
        }
        // the window is only needed during the appearance window
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.flushCoyoteKeys()
            self?.removeCoyoteMonitor()
        }
    }

    private func removeCoyoteMonitor() {
        if let coyoteMonitor { NSEvent.removeMonitor(coyoteMonitor) }
        coyoteMonitor = nil
    }

    private func flushCoyoteKeys() {
        guard !coyoteKeys.isEmpty, let controller = selectionController else { coyoteKeys = []; return }
        for key in coyoteKeys {
            if key == 53 { controller.cancel(); break }  // escape cancels even mid-appearance
            // enter with no selection is a no-op by design — nothing to confirm yet
        }
        coyoteKeys = []
    }

    @objc func startCapture() {
        installCoyoteMonitor()
        scheduleCapture { [self] in
            await beginCapture()
        }
    }

    @objc func startPickColor() {
        scheduleCapture { [self] in
            await beginCapture(mode: .colorPicker)
        }
    }

    private func colorPicked(_ color: PickedColor, pin: Bool) {
        selectionController = nil
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(color.string(for: ColorPickerFormat.stored), forType: .string)
        if pin {
            pinStore.pinColor(color)
        }
    }

    private func beginCapture(preselectedRect: CGRect? = nil, mode: SelectionMode = .capture, autoAction: CaptureAction? = nil) async {
        // A second hotkey can arrive before ScreenCaptureKit returns the first frame.
        // Let an already confirmed copy finish before handing Esc to the next overlay.
        if let current = selectionController, current.awaitingCopy {
            guard await current.waitToReopen(after: frozenFrameTask) else { return }
        }
        guard selectionController == nil, longShotController == nil else { return }
        guard ensureScreenPermission() else {
            // The onboarding window is the guidance — a blocking modal alert here would
            // both duplicate it and (since runModal blocks) prevent it from opening.
            onboardingController.showForPermissionFailure()
            return
        }
        var statePath: String?
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--automation-overlay-state"), args.count > flag + 1 {
            statePath = args[flag + 1]
        }
        // frozen frames (~20ms perceived latency instead of ~230ms), then swap the captured
        // frames in when they land. The capture excludes all own windows except pins — it
        // must, because the overlay is already on screen while frames are being grabbed.
        let controller = SelectionController(
            frozenDisplays: [],
            statePath: statePath,
            captureHistory: captureHistory,
            mode: mode,
            onAction: { [weak self] rect, action, shape, displays, annotations, includeCursor, effects in
                self?.selectionFinished(rect: rect, action: action, shape: shape, frozenDisplays: displays, annotations: annotations, includeCursor: includeCursor, effects: effects)
            },
            onColorPicked: { [weak self] color, pin in
                self?.colorPicked(color, pin: pin)
            },
            onCancel: { [weak self] in
                self?.selectionController = nil
            }
        )
        let tShow0 = Date()
        selectionController = controller
        controller.show()
        let showMs = Date().timeIntervalSince(tShow0) * 1000
        if let statePath {
            try? "showMs=\(showMs) at=\(Date().timeIntervalSince1970)".write(toFile: statePath + ".bench", atomically: true, encoding: .utf8)
        }
        frozenFrameTask = Task { @MainActor in
            do {
                let frozenDisplays = try await CaptureService.captureFrozenDisplays(excludeOwnWindows: true)
                ShareableContentCache.warm()
                guard self.selectionController === controller else { return }
                controller.updateFrozenDisplays(frozenDisplays)
            } catch {
                guard self.selectionController === controller else { return }
                controller.cancel()
                self.showError(error.localizedDescription)
            }
        }
        if let preselectedRect {
            controller.preselect(preselectedRect)
            if let autoAction {
                controller.finishForAutomation(autoAction)
            }
        }
    }

    @objc func showCustomCapture() {
        customCaptureController.show()
    }

    private func startCustomCapture(_ request: CustomCaptureRequest) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
        let size = CGSize(width: request.width, height: request.height)
        let cocoaRect: CGRect?
        if !request.useSize {
            cocoaRect = nil
        } else if request.usePosition {
            cocoaRect = CGRect(x: request.x, y: primaryHeight - request.y - request.height, width: request.width, height: request.height)
        } else {
            let mouse = NSEvent.mouseLocation
            cocoaRect = CGRect(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2, width: size.width, height: size.height)
        }
        if request.delay > 0 {
            countdownController.start(seconds: request.delay) { [weak self] in
                self?.scheduleCapture { [weak self] in
                    await self?.beginCapture(preselectedRect: cocoaRect, autoAction: request.action)
                }
            }
        } else {
            scheduleCapture { [self] in
                await beginCapture(preselectedRect: cocoaRect, autoAction: request.action)
            }
        }
    }

    @objc func captureFullScreen() {
        scheduleCapture { [self] in
            guard ensureScreenPermission() else { return }
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
            await beginCapture(preselectedRect: screen.frame)
        }
    }

    @objc func captureAllDisplays() {
        scheduleCapture { [self] in
            guard ensureScreenPermission(), var union = NSScreen.screens.first?.frame else { return }
            for screen in NSScreen.screens.dropFirst() {
                union = union.union(screen.frame)
            }
            await beginCapture(preselectedRect: union)
        }
    }

    @objc func capturePreviousArea() {
        scheduleCapture { [self] in
            guard ensureScreenPermission(), let rect = captureHistory.latest else { return }
            await beginCapture(preselectedRect: rect)
        }
    }

    @objc func pinClipboard() {
        pinStore.pinClipboard()
    }

    @objc func restoreLastPin() {
        pinStore.restoreLastClosed()
    }

    @objc private func checkForUpdates() { updateController.show() }

    @objc func showSettings() {
        settingsController.show()
    }

    @objc func clearRecord() {
        captureHistory.clearAll()
    }

    @objc func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func selectionFinished(rect: CGRect, action: CaptureAction, shape: CaptureShape? = nil, frozenDisplays: [FrozenDisplay]? = nil, annotations: [Annotation] = [], includeCursor: Bool = false, effects: CaptureEffects = CaptureEffects()) {
        selectionController = nil
        // before crop/flatten/pasteboard work — perceived copy latency is ~0ms even
        // though the write lands tens of ms later.
        switch action {
        case .copy, .copyOriginal, .quickSave, .pin:
            ImpactFlashController.shared.flash(cocoaRect: rect)
        default:
            break
        }
        if let frozenDisplays, !frozenDisplays.isEmpty {
            captureHistory.record(rect, displays: frozenDisplays)
        } else {
            captureHistory.record(rect)
        }
        if action == .longShot {
            longShotController = LongShotController(rect: rect, pinStore: pinStore) { [weak self] in
                self?.longShotController = nil
            }
            longShotController?.start()
            return
        }
        if action == .record {
            var outdir: String?
            let args = ProcessInfo.processInfo.arguments
            if let flag = args.firstIndex(of: "--automation-record"), args.count > flag + 5 {
                outdir = args[flag + 5]
            }
            recordingController = RecordingController(rect: rect, automationOutdir: outdir) { [weak self] in
                self?.recordingController = nil
            }
            recordingController?.start()
            return
        }

        scheduleCapture { [self] in
            do {
                let image: CGImage
                if let frozenDisplays, let frozen = CaptureService.captureFrozen(cocoaRect: rect, displays: frozenDisplays) {
                    image = frozen
                } else {
                    // Live re-capture must wait for overlay windows to close so they are not
                    // captured in the output.
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    image = try await CaptureService.capture(cocoaRect: rect)
                }
                var output = AnnotationRenderer.flattenedImage(base: image, annotations: annotations, selectionRect: rect)
                if includeCursor, let composited = CaptureService.compositingCursor(in: output, cocoaRect: rect) {
                    output = composited
                }
                var originalOutput = image
                let scale = CaptureService.backingScale(for: rect)
                output = CaptureService.applyingEffects(effects, to: output, scale: scale)
                originalOutput = CaptureService.applyingEffects(effects, to: originalOutput, scale: scale)
                output = CaptureShapeMask.applying(shape ?? CaptureShape.rectangle(rect), to: output)
                originalOutput = CaptureShapeMask.applying(shape ?? CaptureShape.rectangle(rect), to: originalOutput)
                let outputSettings = OutputSettings.stored()
                let store = PreviewCardStore.shared
                store.onSaveImage = { [weak self] img, scl in
                    let saver = SaveImageWindowController(image: img, scale: scl) { _ in }
                    self?.saveWindowController = saver
                    saver.show()
                }
                store.onPinImage = { [weak self] img, scl in
                    guard let self else { return }
                    self.pinStore.pin(img, scale: scl, at: CGPoint(x: rect.midX, y: rect.midY))
                }
                switch action {
                case .copy:
                    if let format = outputSettings.copyAsFile.format, format.encodableLocally {
                        try OutputService.copyAsFileRepresentation(output, format: format, settings: outputSettings)
                    } else {
                        try ImageIO.copyToPasteboard(output, scale: scale)
                        OutputService.logAutomation(action: "copy", image: output)
                    }
                    if outputSettings.autoSave { try? OutputService.quickSave(output, settings: outputSettings) }
                case .copyOriginal:
                    try ImageIO.copyToPasteboard(originalOutput, scale: scale)
                    OutputService.logAutomation(action: "copyOriginal", image: originalOutput)
                case .pin:
                    pinStore.pin(output, scale: scale, at: CGPoint(x: rect.midX, y: rect.midY))
                    if outputSettings.autoSave { try? OutputService.quickSave(output, settings: outputSettings) }
                case .save:
                    let saver = SaveImageWindowController(image: output, scale: scale) { _ in }
                    saveWindowController = saver
                    saver.show()
                case .quickSave:
                    _ = try OutputService.quickSave(output, settings: outputSettings)
                case .print:
                    OutputService.printImage(output, scale: scale)
                case .share:
                    OutputService.shareImage(output, scale: scale, anchor: nil)
                case .longShot, .record:
                    break
                }
                if action != .save {
                    store.add(image: output, scale: scale)
                }
            } catch {
                showError(error.localizedDescription)
            }
        }
    }

    private func ensureScreenPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        return CGRequestScreenCaptureAccess()
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L("EnPixPin")
        alert.informativeText = message
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
