import AppKit
import ApplicationServices
import EnPixPinUI

enum CaptureAction: String, Codable {
    case copy
    case copyOriginal
    case pin
    case save
    case quickSave
    case print
    case share
    case longShot
    case record
}

enum SelectionMode: String {
    case capture
    case colorPicker
}

struct HoverTarget {
    let frame: CGRect
    let role: String
}

class SelectionPanel: CaptureToolPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class GeometryInfoPanel: SelectionPanel {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            NSApp.activate()
            if !isKeyWindow {
                makeKeyAndOrderFront(nil)
            }
        }
        super.sendEvent(event)
    }
}

private enum GeometryUnit: String {
    case px
    case dp
}

private final class GeometryTextField: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
}

private final class GeometryInfoBarView: NSView, NSTextFieldDelegate {
    var onGeometryEdit: ((Int, String) -> Bool)?
    var onUnitToggle: (() -> Void)?

    private let xField = makeField(tag: 0, label: "Selection X")
    private let yField = makeField(tag: 1, label: "Selection Y")
    private let widthField = makeField(tag: 2, label: "Selection Width")
    private let heightField = makeField(tag: 3, label: "Selection Height")
    private let unitButton = NSButton(title: L("px"), target: nil, action: nil)
    private var updating = false
    private var lastValidValues = [0, 0, 0, 0]

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
        if !PinStyleGlass.applyBackdrop(to: self, cornerRadius: 8) {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }

        addCaption("x", x: 8)
        place(xField, x: 23)
        addCaption("y", x: 76)
        place(yField, x: 91)
        addCaption("w", x: 144)
        place(widthField, x: 160)
        addCaption("h", x: 214)
        place(heightField, x: 229)

        unitButton.frame = CGRect(x: 285, y: 4, width: 40, height: 22)
        unitButton.bezelStyle = .rounded
        unitButton.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        unitButton.target = self
        unitButton.action = #selector(unitPressed)
        unitButton.setAccessibilityLabel("Geometry unit")
        unitButton.toolTip = L("Switch between px and dp")
        addSubview(unitButton)
        ToolbarHint.install(in: unitButton)
    }

    required init?(coder: NSCoder) { nil }

    private static func makeField(tag: Int, label: String) -> NSTextField {
        let field = GeometryTextField(frame: CGRect(x: 0, y: 4, width: 48, height: 22))
        field.tag = tag
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .center
        field.setAccessibilityLabel(label)
        field.setAccessibilityHelp(L(label))
        field.setAccessibilityIdentifier("geometry-\(tag)")
        return field
    }

    private func isEditing(_ field: NSTextField) -> Bool {
        guard let editor = field.currentEditor() else { return false }
        return field.window?.firstResponder === editor || field.window?.firstResponder === field
    }

    private func place(_ field: NSTextField, x: CGFloat) {
        field.frame.origin.x = x
        field.delegate = self
        field.target = self
        field.action = #selector(fieldCommitted(_:))
        addSubview(field)
    }

    private func addCaption(_ text: String, x: CGFloat) {
        let caption = NSTextField(labelWithString: text)
        caption.frame = CGRect(x: x, y: 7, width: 14, height: 14)
        caption.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        caption.textColor = .secondaryLabelColor
        addSubview(caption)
    }

    func update(x: Int, y: Int, width: Int, height: Int, unit: GeometryUnit) {
        updating = true
        lastValidValues = [x, y, width, height]
        if !isEditing(xField) { xField.stringValue = String(x) }
        if !isEditing(yField) { yField.stringValue = String(y) }
        if !isEditing(widthField) { widthField.stringValue = String(width) }
        if !isEditing(heightField) { heightField.stringValue = String(height) }
        unitButton.title = unit.rawValue
        updating = false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !updating, let field = notification.object as? NSTextField else { return }
        commit(field)
    }

    @objc private func fieldCommitted(_ sender: NSTextField) {
        commit(sender)
    }

    private func commit(_ field: NSTextField) {
        guard !updating else { return }
        let accepted = onGeometryEdit?(field.tag, field.stringValue) ?? false
        if !accepted, field.tag >= 0, field.tag < lastValidValues.count {
            updating = true
            field.stringValue = String(lastValidValues[field.tag])
            updating = false
        }
    }

    @objc private func unitPressed() {
        onUnitToggle?()
    }
}

@MainActor
final class SelectionController: NSObject {
    private let onAction: (CGRect, CaptureAction, CaptureShape, [FrozenDisplay], [Annotation], Bool, CaptureEffects) -> Void
    private let onColorPicked: (PickedColor, Bool) -> Void
    private let onCancel: () -> Void
    private let mode: SelectionMode
    private var frozenDisplays: [FrozenDisplay]
    private var overlayWindows: [NSPanel] = []
    private var overlayViews: [SelectionView] = []
    private enum CaptureMode: Int, CaseIterable {
        case capture = 1, record, text, picker, scroll, qr

        var item: (label: String, symbol: String, help: String) {
            switch self {
            case .capture: ("Capture", "viewfinder", "Drag to select an area")
            case .record: ("Record", "video", "Record the selected area")
            case .text: ("Extract Text", "text.viewfinder", "Recognize text so you can edit, copy or translate it")
            case .picker: ("Picker", "eyedropper", "Pick a color anywhere on screen")
            case .scroll: ("Scrolling", "scroll", "Scroll to combine multiple screens into one image")
            case .qr: ("Scan QR", "qrcode.viewfinder", "Read a QR code or barcode in the selection")
            }
        }
    }
    private var pendingMode = CaptureMode.capture
    private var modeButtons: [ModeButton] = []
    private var toolbarWindow: NSPanel?
    private weak var undoButton: NSButton?
    private weak var redoButton: NSButton?
    private weak var clearButton: NSButton?
    private var toolbarHidden = false
    private var toolbarGroupSnapshots: [[String: Any]] = []
    private var toolbarGroupMenuButtons: [String: NSButton] = [:]
    private var infoBarWindow: NSPanel?
    private var infoBarView: GeometryInfoBarView?
    private var quickRailWindow: NSPanel?
    private var quickRailView: QuickRailView?
    private var styleWindow: NSPanel?
    private var watermarkPanel: NSPanel?
    private var watermarkInputView: WatermarkInputView?
    private var captureEffects = CaptureEffects.loadPersisted()
    private let captureHistory: CaptureHistory
    private var refreshing = false
    let annotationSession = AnnotationSession()
    private let autoMosaicReviewState = AutoMosaicReviewState()
    private var keyMonitor: Any?
    private var geometryUnit: GeometryUnit = .px
    private var selectionRect: CGRect?
    private var activeCaptureShape: CaptureShape?
    private var captureShapeMode: CaptureShapeMode = .rectangle
    private weak var activeSelectionView: SelectionView?
    private let statePath: String?

    init(
        frozenDisplays: [FrozenDisplay],
        statePath: String? = nil,
        captureHistory: CaptureHistory,
        mode: SelectionMode = .capture,
        onAction: @escaping (CGRect, CaptureAction, CaptureShape, [FrozenDisplay], [Annotation], Bool, CaptureEffects) -> Void,
        onColorPicked: @escaping (PickedColor, Bool) -> Void = { _, _ in },
        onCancel: @escaping () -> Void
    ) {
        self.frozenDisplays = frozenDisplays
        self.statePath = statePath
        self.captureHistory = captureHistory
        self.mode = mode
        self.onAction = onAction
        self.onColorPicked = onColorPicked
        self.onCancel = onCancel
        super.init()
        displaysLoaded = !frozenDisplays.isEmpty
        autoMosaicReviewState.onChange = { [weak self] in
            guard let self else { return }
            for view in self.overlayViews { view.needsDisplay = true }
            self.writeOverlayState()
        }
        annotationSession.onChange = { [weak self] in
            guard let self else { return }
            self.updateHistoryButtons()
            for view in self.overlayViews { view.needsDisplay = true }
            self.writeOverlayState()
        }
    }

    /// dimmed overlay appears in ~20ms; the real frames are swapped in when the capture
    /// completes (~170ms later). Finish paths wait for frames rather than capture nothing.
    private(set) var displaysLoaded = false

    func updateFrozenDisplays(_ displays: [FrozenDisplay]) {
        frozenDisplays = displays
        displaysLoaded = true
        for view in overlayViews {
            view.updateFrozenDisplays(displays)
            view.needsDisplay = true
        }
        let action = pendingAction
        pendingAction = nil
        awaitingCopy = false
        if let action { action() }
        else if selectionRect != nil { scanQRInSelection(manual: false) }
    }

    // Consume only the first confirmation while the frozen image is in flight.
    private var pendingAction: (() -> Void)?
    private(set) var awaitingCopy = false
    private var reopenQueued = false

    func waitToReopen(after frame: Task<Void, Never>?) async -> Bool {
        guard !reopenQueued else { return false }
        reopenQueued = true
        await frame?.value
        return reopenQueued
    }

    private func cancelFromOverlay() {
        if awaitingCopy && reopenQueued {
            // Esc belongs to the newer request, even while the previous copy is waiting.
            reopenQueued = false
        } else {
            cancel()
        }
    }

    private func chooseMode(_ item: CaptureMode) {
        overlayViews.forEach { $0.removeCaptureHint() }
        if selectionRect == nil && item != .picker {
            pendingMode = item
            for button in modeButtons {
                button.state = button.tag == item.rawValue ? .on : .off
                button.needsDisplay = true
            }
        } else {
            switch item {
            case .capture: finish(.copy)
            case .record: finish(.record)
            case .text: extractTextFromSelection()
            case .scroll: finish(.longShot)
            case .qr: scanQRInSelection(manual: true)
            case .picker: switchToColorPicker()
            }
        }
    }

    private func installModes(in view: SelectionView, screen: NSScreen) {
        let width = min(86, floor((view.bounds.width - 36) / 6))
        let size = CGSize(width: width * 6 + 12, height: 68)
        let y = max(24, screen.visibleFrame.minY - screen.frame.minY + 12)
        let strip = NSView(frame: CGRect(x: floor(view.bounds.midX - size.width/2), y: y, width: size.width, height: size.height))
        strip.identifier = .init("capture.modes")
        strip.wantsLayer = true
        if !PinStyleGlass.applyBackdrop(to: strip, cornerRadius: 18) {
            strip.layer?.cornerRadius = 18
            strip.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        for item in CaptureMode.allCases {
            let spec = item.item
            let button = ModeButton(number: item.rawValue, label: L(spec.label))
            button.frame = CGRect(x: 6 + CGFloat(item.rawValue-1) * width, y: 6, width: width, height: 56)
            button.tag = item.rawValue
            button.state = item == pendingMode ? .on : .off
            button.image = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
            button.toolTip = "\(item.rawValue)  " + L(spec.help)
            button.onClick = { [weak self] in self?.chooseMode(item) }
            strip.addSubview(button)
            modeButtons.append(button)
        }
        ToolbarHint.install(in: strip)
        view.modeStrip = strip
        view.addSubview(strip)
    }

    func show() {
        guard !NSScreen.screens.isEmpty else { return }
        ElementHitTester.refreshSnapshot()
        overlayWindows.removeAll()
        overlayViews.removeAll()
        for screen in NSScreen.screens {
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size), frozenDisplays: frozenDisplays, screenFrame: screen.frame, annotationSession: annotationSession, autoMosaicReviewState: autoMosaicReviewState, mode: mode)
            if mode == .capture {
                installModes(in: view, screen: screen)
                view.prepareElementDetection()
            }
            view.onMode = { [weak self] number in
                if let item = CaptureMode(rawValue: number) { self?.chooseMode(item) }
            }
            view.aspectRatioLocked = captureEffects.aspectLocked
            view.captureShapeMode = captureShapeMode
            view.onCycleCaptureMode = { [weak self] reverse in
                self?.cycleCaptureMode(reverse: reverse)
            }
            view.onColorPicked = { [weak self, weak view] pin in
                guard let self, let view else { return }
                self.activeSelectionView = view
                self.pickColor(pin: pin, from: view)
            }
            view.onRectEdited = { [weak self] rect in
                self?.activeCaptureShape = .rectangle(rect)
                self?.refreshToolbar()
            }
            view.onFinished = { [weak self, weak view] rect in
                guard let self, let view else { return }
                self.activeSelectionView = view
                self.selectionFinished(rect)
            }
            view.onCancel = { [weak self] in self?.cancelFromOverlay() }
            view.onConfirmCopy = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.finish(.copy)
            }
            view.onLongShot = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.finish(.longShot)
            }
            view.onRecord = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.finish(.record)
            }
            view.onSaveImage = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.finish(.save)
            }
            view.onQuickSave = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.finish(.quickSave)
            }
            view.onPrintImage = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.finish(.print)
            }
            view.onToggleToolbar = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.toggleToolbarVisibility()
            }
            view.onRefresh = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.refreshFrozenDisplays()
            }
            view.onPreviousArea = { [weak self, weak view] in
                guard let self, let view, let rect = self.captureHistory.previous() else { return }
                self.activeSelectionView = view
                self.applyBrowsedArea(rect)
            }
            view.onNextArea = { [weak self, weak view] in
                guard let self, let view, let rect = self.captureHistory.next() else { return }
                self.activeSelectionView = view
                self.applyBrowsedArea(rect)
            }
            view.onPreviousScreenshot = { [weak self, weak view] in
                guard let self, let view, let entry = self.captureHistory.previousScreenshot() else { return }
                self.activeSelectionView = view
                self.applyBrowsedScreenshot(entry)
            }
            view.onNextScreenshot = { [weak self, weak view] in
                guard let self, let view, let entry = self.captureHistory.nextScreenshot() else { return }
                self.activeSelectionView = view
                self.applyBrowsedScreenshot(entry)
            }
            view.onStateChange = { [weak self, weak view] in
                guard let self, let view else { return }
                self.activeSelectionView = view
                self.selectionRect = view.selection
                for other in self.overlayViews where other !== view {
                    other.setSelection(view.selection)
                }
                self.writeOverlayState()
            }
            view.onAnnotationToolbarChange = { [weak self] in
                self?.refreshToolbar()
            }
            view.onPinScreen = { [weak self, weak view] in
                self?.activeSelectionView = view
                self?.finish(.pin)
            }
            view.onExtractText = { [weak self, weak view] in
                guard let self, let view else { return }
                self.activeSelectionView = view
                self.extractTextFromSelection()
            }
            view.onScanQR = { [weak self, weak view] in
                guard let self, let view else { return }
                self.activeSelectionView = view
                self.scanQRInSelection(manual: true)
            }
            view.onTranslate = { [weak self, weak view] in
                guard let self, let view else { return }
                self.activeSelectionView = view
                self.translateSelection()
            }
            let panel = SelectionPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hasShadow = false
            panel.contentView = view
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true
            panel.orderFront(nil)
            let overlayPanel = panel
            view.onStateChange = { [weak self, weak view, weak overlayPanel] in
                guard let self, let view else { return }
                self.activeSelectionView = view
                self.selectionRect = view.selection
                for other in self.overlayViews where other !== view {
                    other.setSelection(view.selection)
                }
                if self.overlayViews.contains(where: { $0.textEditorExistsState() }) == false,
                   overlayPanel?.isKeyWindow == false {
                    overlayPanel?.makeKeyAndOrderFront(nil)
                }
                self.writeOverlayState()
            }
            overlayWindows.append(panel)
            overlayViews.append(view)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.overlayViews.first?.removeCaptureHint()
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 48, modifiers.contains(.control) {
                self?.cycleCaptureMode(reverse: modifiers.contains(.shift))
                return nil
            }
            return event
        }
        NSApp.activate()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        if let panel = overlayWindows.first, let view = overlayViews.first {
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
            activeSelectionView = view
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, let panel = self.overlayWindows.first, let view = self.overlayViews.first else { return }
            NSApp.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
            self.writeOverlayState()
        }
        if !UserDefaults.standard.bool(forKey: "captureHint.shown"), let view = overlayViews.first {
            UserDefaults.standard.set(true, forKey: "captureHint.shown")
            view.addCaptureHint()
        }
        writeOverlayState()
    }

    func selectForAutomation(_ rect: CGRect) {
        preselect(rect)
    }

    func finishForAutomation(_ action: CaptureAction) {
        finish(action)
    }

    func preselect(_ rect: CGRect) {
        activeSelectionView = overlayViews.first(where: { $0.screenFrame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) ?? overlayViews.first
        for view in overlayViews {
            view.setSelection(rect)
        }
        selectionFinished(rect)
    }

    private func applyBrowsedScreenshot(_ entry: CaptureHistoryEntry) {
        let displays = captureHistory.loadDisplays(for: entry)
        guard !displays.isEmpty else { return }
        frozenDisplays = displays
        for view in overlayViews {
            view.updateFrozenDisplays(displays)
            view.needsDisplay = true
        }
        applyBrowsedArea(entry.area)
        writeOverlayState()
    }

    private func applyBrowsedArea(_ rect: CGRect) {
        for view in overlayViews {
            view.setSelection(rect)
        }
        selectionFinished(rect)
    }

    func cancel() {
        palettePopover?.close()
        palettePopover = nil
        closeWindows()
        writeOverlayState(visible: false)
        onCancel()
    }

    private func selectionFinished(_ rect: CGRect) {
        selectionRect = rect
        activeCaptureShape = activeSelectionView?.captureShape(fallback: rect) ?? CaptureShape.rectangle(rect)
        if pendingMode != .capture {
            let selected = pendingMode
            pendingMode = .capture
            chooseMode(selected)
            return
        }
        restoreRememberedScreenshotToolIfNeeded()
        annotationStripActive = annotationStripActive || annotationSession.tool != nil
        applyAutomaticWatermarkIfNeeded(in: rect)
        showToolbar(for: rect)
        updateInfoBar()
        writeOverlayState()
        scanQRInSelection(manual: false)
    }

    private func extractTextFromSelection() {
        recognizeSelection(translate: false)
    }

    private func translateSelection() {
        recognizeSelection(translate: true)
    }

    private func recognizeSelection(translate: Bool) {
        guard displaysLoaded else {
            if pendingAction == nil { pendingAction = { [weak self] in self?.recognizeSelection(translate: translate) } }
            return
        }
        guard let rect = selectionRect, let image = CaptureService.captureFrozen(cocoaRect: rect, displays: frozenDisplays) else { return }
        cancel()
        Task { @MainActor in
            let result = await RecognitionService.recognizeDetailed(in: image)
            let panel = OCRResultPanelController.shared
            if let error = result.recognitionError {
                panel.show(text: error, title: L("Text Recognition Unavailable"))
                return
            }
            panel.show(text: result.text, title: L(translate ? "Translate" : "Extracted Text"), sourceImage: image)
            if translate { panel.performTranslation() }
            OutputService.logAutomation(action: translate ? "overlayTranslate" : "overlayExtractText", image: image, extra: ["characters": "\(result.text.count)", "duration": "\(result.duration)"])
        }
    }

    private var qrTask: Task<Void, Never>?

    private func scanQRInSelection(manual: Bool) {
        let setting = QRDetectionMode.stored()
        guard setting != .disabled else {
            if manual {
                cancel()
                OCRResultPanelController.shared.show(text: L("QR recognition is disabled."), title: L("QR Code Recognition"))
            }
            return
        }
        guard manual || setting == .auto || setting == .direct else { return }
        guard displaysLoaded else {
            if manual, pendingAction == nil { pendingAction = { [weak self] in self?.scanQRInSelection(manual: true) } }
            return
        }
        guard let rect = selectionRect, let image = CaptureService.captureFrozen(cocoaRect: rect, displays: frozenDisplays) else { return }
        qrTask?.cancel()
        qrTask = Task { @MainActor [weak self] in
            let payloads = await RecognitionService.detectBarcodes(in: image)
            guard let self, !Task.isCancelled, self.selectionRect == rect, !self.overlayViews.isEmpty else { return }
            let text = payloads.joined(separator: "\n")
            if manual {
                self.cancel()
            } else if payloads.isEmpty { return }
            if setting == .direct, !payloads.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            OCRResultPanelController.shared.show(text: text, title: L(payloads.isEmpty ? "No QR code found" : "QR Code Recognition"), qrPayload: payloads.first)
            OutputService.logAutomation(action: "qrDetect", image: image, extra: ["payload": payloads.first ?? "", "mode": setting.rawValue])
        }
    }

    private func restoreRememberedScreenshotToolIfNeeded() {
        guard AnnotationInteractionSettings.stored().rememberToolInScreenshots,
              annotationSession.tool == nil,
              let tool = AnnotationInteractionSettings.rememberedTool() else { return }
        annotationSession.setTool(tool)
    }

    private func applyAutomaticWatermarkIfNeeded(in rect: CGRect) {
        guard UserDefaults.standard.bool(forKey: "annotation.autoWatermark") else { return }
        annotationSession.applyAutomaticWatermark(in: rect, values: WatermarkValues.stored())
    }

    private func cycleCaptureMode(reverse: Bool) {
        guard mode == .capture else { return }
        captureShapeMode = captureShapeMode.advanced(by: reverse ? -1 : 1)
        for view in overlayViews {
            view.setCaptureShapeMode(captureShapeMode)
        }
        writeOverlayState()
    }

    private func finish(_ action: CaptureAction) {
        guard !overlayWindows.isEmpty, selectionRect != nil else { return }
        guard displaysLoaded else {
            if pendingAction == nil {
                awaitingCopy = action == .copy || action == .copyOriginal
                pendingAction = { [weak self] in self?.finish(action) }
            }
            return
        }
        qrTask?.cancel()
        palettePopover?.close()
        palettePopover = nil
        activeSelectionView?.commitTextEditing()
        let globalRect: CGRect?
        if let view = activeSelectionView, let local = view.selection {
            globalRect = local
        } else if let selectionRect {
            globalRect = selectionRect
        } else {
            globalRect = nil
        }
        guard let globalRect else { return }
        let shape = activeCaptureShape ?? CaptureShape.rectangle(globalRect)
        let annotations = annotationSession.annotations
        let includeCursor = activeSelectionView?.cursorVisible ?? false
        let effects = captureEffects
        let displays = frozenDisplays
        // pasteboard without paying synchronous window-close latency first.
        let windowsToClose = overlayWindows
        let toolbar = toolbarWindow
        let infoBar = infoBarWindow
        let quickRail = quickRailWindow
        let style = styleWindow
        let watermark = watermarkPanel
        let views = overlayViews
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        autoMosaicReviewState.clear()
        overlayWindows.removeAll()
        overlayViews.removeAll()
        activeSelectionView = nil
        toolbarWindow = nil
        infoBarWindow = nil
        infoBarView = nil
        quickRailWindow = nil
        quickRailView = nil
        styleWindow = nil
        watermarkPanel = nil
        watermarkInputView = nil
        writeOverlayState(visible: false)
        onAction(globalRect, action, shape, displays, annotations, includeCursor, effects)
        DispatchQueue.main.async {
            for view in views { view.closeAnnotationAuxiliaryPanels() }
            for window in windowsToClose { window.close() }
            toolbar?.close()
            infoBar?.close()
            quickRail?.close()
            style?.close()
            watermark?.close()
        }
    }

    private func pickColor(pin: Bool, from view: SelectionView) {
        guard let color = view.currentPickedColor else { return }
        closeWindows()
        writeOverlayState(visible: false)
        onColorPicked(color, pin)
    }

    private func closeWindows() {
        qrTask?.cancel()
        pendingAction = nil
        awaitingCopy = false
        autoMosaicReviewState.clear()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        for view in overlayViews {
            view.cancelDetection()
            view.closeAnnotationAuxiliaryPanels()
        }
        for window in overlayWindows { window.close() }
        overlayWindows.removeAll()
        overlayViews.removeAll()
        activeSelectionView = nil
        toolbarWindow?.close()
        toolbarWindow = nil
        infoBarWindow?.close()
        infoBarWindow = nil
        infoBarView = nil
        quickRailWindow?.close()
        quickRailWindow = nil
        quickRailView = nil
        styleWindow?.close()
        styleWindow = nil
        watermarkPanel?.close()
        watermarkPanel = nil
        watermarkInputView = nil
    }

    private func frameDictionary(_ rect: CGRect) -> [String: Any] {
        ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]
    }

    private var primaryScreenHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
    }

    private func geometryScale(for rect: CGRect) -> CGFloat {
        let topLeftCocoa = CGPoint(x: rect.minX, y: rect.maxY)
        if let display = frozenDisplays.first(where: { $0.screenFrame.contains(topLeftCocoa) }) {
            return display.scale
        }
        let containingByIntersection = frozenDisplays
            .map { ($0, $0.screenFrame.intersection(rect)) }
            .filter { !$0.1.isNull }
            .max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }
        return containingByIntersection?.0.scale ?? NSScreen.screens.first?.backingScaleFactor ?? 1
    }

    private func geometryValues(for rect: CGRect) -> (x: Int, y: Int, width: Int, height: Int, scale: CGFloat) {
        let scale = geometryScale(for: rect)
        let quartzX = rect.minX
        let quartzY = primaryScreenHeight - rect.maxY
        return (
            Int(quartzX.rounded()),
            Int(quartzY.rounded()),
            Int(rect.width.rounded()),
            Int(rect.height.rounded()),
            scale
        )
    }

    private func updateInfoBar() {
        guard let rect = selectionRect, !overlayWindows.isEmpty else {
            infoBarWindow?.orderOut(nil)
            return
        }
        updateQuickRail()
        guard activeCaptureShape?.mode == .rectangle else {
            infoBarWindow?.orderOut(nil)
            return
        }
        let size = CGSize(width: 330, height: 30)
        if infoBarWindow == nil {
            let content = GeometryInfoBarView(frame: CGRect(origin: .zero, size: size))
            content.onUnitToggle = { [weak self] in
                guard let self else { return }
                self.geometryUnit = self.geometryUnit == .px ? .dp : .px
                self.updateInfoBar()
                self.writeOverlayState()
            }
            content.onGeometryEdit = { [weak self] tag, text in
                self?.applyGeometryEdit(tag: tag, text: text) ?? false
            }
            let panel = GeometryInfoPanel(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hasShadow = false
            panel.contentView = content
            infoBarWindow = panel
            infoBarView = content
        }
        guard let panel = infoBarWindow, let content = infoBarView else { return }
        let values = geometryValues(for: rect)
        content.update(x: values.x, y: values.y, width: values.width, height: values.height, unit: geometryUnit)

        let displayUnion = toolbarWindow?.screen?.frame ?? activeSelectionView?.screenFrame ?? rect
        var origin = CGPoint(
            x: min(max(rect.minX, displayUnion.minX + 4), displayUnion.maxX - size.width - 4),
            y: max(rect.maxY, [toolbarWindow, styleWindow].compactMap { $0?.frame.maxY }.max() ?? rect.maxY) + 8
        )
        if origin.y + size.height > displayUnion.maxY - 4 {
            let bottom = [toolbarWindow, styleWindow].compactMap { $0?.frame.minY }.min() ?? rect.minY
            origin.y = min(rect.minY, bottom) - size.height - 8
            if origin.y < displayUnion.minY + 4 {
                // A full-screen selection cannot accommodate controls outside the rect.
                let below = bottom - size.height - 8
                origin.y = below >= displayUnion.minY + 4 ? below : displayUnion.maxY - size.height - 6
            }
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFront(nil)
    }

    private func applyGeometryEdit(tag: Int, text: String) -> Bool {
        guard let rect = selectionRect,
              let input = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              input.isFinite else { return false }
        var quartzX = rect.minX
        var quartzY = primaryScreenHeight - rect.maxY
        var width = rect.width
        var height = rect.height
        let converted = input
        switch tag {
        case 0:
            quartzX = converted.rounded()
        case 1:
            quartzY = converted.rounded()
        case 2:
            width = converted.rounded()
        case 3:
            height = converted.rounded()
        default:
            return false
        }
        guard width >= 1, height >= 1 else { return false }
        let newRect = CGRect(
            x: quartzX,
            y: primaryScreenHeight - quartzY - height,
            width: width,
            height: height
        )
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        guard desktop.contains(newRect), NSScreen.screens.contains(where: { $0.frame.intersects(newRect) }) else { return false }
        selectionRect = newRect
        activeCaptureShape = .rectangle(newRect)
        for view in overlayViews {
            view.setSelection(newRect)
        }
        refreshToolbar()
        writeOverlayState()
        return true
    }

    private func updateQuickRail() {
        guard let rect = selectionRect, !overlayWindows.isEmpty else {
            quickRailWindow?.orderOut(nil)
            return
        }
        if quickRailWindow == nil {
            let content = QuickRailView(frame: CGRect(x: 0, y: 0, width: 38, height: 164))
            content.onRounded = { [weak self] in self?.toggleRoundedCorners() }
            content.onAspect = { [weak self] in self?.toggleAspectLock() }
            content.onEdgeEffects = { [weak self] in self?.cycleEdgeEffects() }
            content.onRefresh = { [weak self] in self?.refreshFrozenDisplays() }
            let panel = SelectionPanel(
                contentRect: CGRect(origin: .zero, size: content.frame.size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hasShadow = false
            panel.contentView = content
            quickRailWindow = panel
            quickRailView = content
        }
        guard let panel = quickRailWindow, let content = quickRailView else { return }
        content.update(effects: captureEffects)
        var origin = CGPoint(x: rect.maxX + 12, y: rect.midY - content.frame.height / 2)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) {
            if origin.x + 38 > screen.frame.maxX - 4 {
                origin.x = rect.minX - 50
            }
            origin.x = min(max(origin.x, screen.frame.minX + 4), screen.frame.maxX - 42)
            let minY = screen.frame.minY + 4
            let maxY = screen.frame.maxY - content.frame.height - 4
            origin.y = min(max(origin.y, minY), maxY)
            let occupied = [toolbarWindow, styleWindow].compactMap { $0?.frame }
            let nearby = CGRect(origin: origin, size: content.frame.size)
            if occupied.contains(where: { nearby.intersects($0) }) {
                let left = (occupied.map { $0.minX }.min() ?? rect.minX) - content.frame.width - 6
                let right = (occupied.map { $0.maxX }.max() ?? rect.maxX) + 6
                let room = (screen.frame.minX + 4)...(screen.frame.maxX - content.frame.width - 4)
                if let x = [left, right].filter(room.contains).min(by: { abs($0 - origin.x) < abs($1 - origin.x) }) {
                    origin.x = x
                }
            }
            for other in occupied {
                guard CGRect(origin: origin, size: content.frame.size).intersects(other) else { continue }
                origin.y = other.midY < rect.midY ? min(maxY, other.maxY + 4) : max(minY, other.minY - content.frame.height - 4)
            }
        }
        panel.setFrame(CGRect(origin: origin, size: content.frame.size), display: true)
        panel.orderFront(nil)
    }

    private func toggleRoundedCorners() {
        captureEffects.roundedCorners.toggle()
        captureEffects.persistIfNeeded()
        updateQuickRail()
        writeOverlayState()
    }

    private func toggleAspectLock() {
        captureEffects.aspectLocked.toggle()
        captureEffects.persistIfNeeded()
        for view in overlayViews {
            view.aspectRatioLocked = captureEffects.aspectLocked
        }
        updateQuickRail()
        writeOverlayState()
    }

    private func cycleEdgeEffects() {
        if !captureEffects.shadow && !captureEffects.border {
            captureEffects.shadow = true
        } else if captureEffects.shadow && !captureEffects.border {
            captureEffects.border = true
        } else if captureEffects.shadow && captureEffects.border {
            captureEffects.shadow = false
        } else {
            captureEffects.border = false
        }
        captureEffects.persistIfNeeded()
        updateQuickRail()
        writeOverlayState()
    }

    private func captureWindowsOnScreen() -> Bool {
        var windows = overlayWindows
        if let toolbarWindow { windows.append(toolbarWindow) }
        if let infoBarWindow { windows.append(infoBarWindow) }
        if let quickRailWindow { windows.append(quickRailWindow) }
        let numbers = Set(windows.map { $0.windowNumber })
        guard !numbers.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { window in
            guard let number = window[kCGWindowNumber as String] as? Int else { return false }
            return numbers.contains(number)
        }
    }

    private func refreshFrozenDisplays() {
        guard !refreshing else { return }
        refreshing = true
        writeOverlayState()
        for window in overlayWindows {
            window.alphaValue = 0
            window.orderOut(nil)
        }
        toolbarWindow?.alphaValue = 0
        toolbarWindow?.orderOut(nil)
        infoBarWindow?.alphaValue = 0
        infoBarWindow?.orderOut(nil)
        quickRailWindow?.alphaValue = 0
        quickRailWindow?.orderOut(nil)
        Task { @MainActor in
            do {
                for _ in 0..<20 {
                    if !self.captureWindowsOnScreen() { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                let fresh = try await CaptureService.captureFrozenDisplays()
                if let statePath, let rect = self.selectionRect,
                   let crop = CaptureService.captureFrozen(cocoaRect: rect, displays: fresh),
                   let data = try? ImageIO.pngData(crop) {
                    try? data.write(to: URL(fileURLWithPath: statePath).deletingLastPathComponent().appendingPathComponent("refresh-debug.png"))
                }
                self.frozenDisplays = fresh
                for view in self.overlayViews {
                    view.updateFrozenDisplays(fresh)
                    view.needsDisplay = true
                }
                for window in self.overlayWindows {
                    window.alphaValue = 1
                    window.orderFront(nil)
                }
                self.toolbarWindow?.alphaValue = 1
                self.toolbarWindow?.orderFront(nil)
                self.infoBarWindow?.alphaValue = 1
                self.infoBarWindow?.orderFront(nil)
                self.quickRailWindow?.alphaValue = 1
                self.quickRailWindow?.orderFront(nil)
            } catch {
                for window in self.overlayWindows {
                    window.alphaValue = 1
                    window.orderFront(nil)
                }
                self.toolbarWindow?.alphaValue = 1
                self.toolbarWindow?.orderFront(nil)
                self.infoBarWindow?.alphaValue = 1
                self.infoBarWindow?.orderFront(nil)
                self.quickRailWindow?.alphaValue = 1
                self.quickRailWindow?.orderFront(nil)
            }
            self.refreshing = false
            self.writeOverlayState()
        }
    }

    private var annotationStripActive = false
    private var palettePopover: NSPanel?

    private func setAnnotationStripActive(_ active: Bool) {
        annotationStripActive = active
        if active, annotationSession.tool == nil {
            restoreRememberedScreenshotToolIfNeeded()
        }
        if !active, annotationSession.tool != nil {
            annotationSession.clearTool()
        }
        guard let selectionRect else { return }
        palettePopover?.close()
        palettePopover = nil
        showToolbar(for: selectionRect)
        refreshStylePanel()
    }

    private func switchToColorPicker() {
        let app = NSApp.delegate as? AppDelegate
        cancel()
        app?.startPickColor()
    }

    private func showOverflowMenu() {
        let menu = NSMenu()
        for (title, action) in [
            (L("Quick save (no dialog)"), CaptureAction.quickSave),
            (L("Print"), CaptureAction.print),
            (L("Share"), CaptureAction.share),
        ] {
            let item = NSMenuItem(title: title, action: #selector(overflowMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            menu.addItem(item)
        }
        if let toolbarWindow, let view = toolbarWindow.contentView {
            menu.popUp(positioning: menu.items.first, at: CGPoint(x: 40, y: view.bounds.height + 4), in: view)
        }
    }

    @objc private func overflowMenuAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = CaptureAction(rawValue: raw) else { return }
        finish(action)
    }

    private func togglePalettePopover() {
        if let palettePopover {
            palettePopover.close()
            self.palettePopover = nil
            return
        }
        let paletteKind: AnnotationPaletteKind = annotationSession.tool == .marker ? .mark : .common
        let paletteColors = AnnotationPaletteSettings.colors(for: paletteKind)
        let strip = NSView(frame: CGRect(x: 0, y: 0, width: CGFloat(paletteColors.count) * 26 + 16, height: 34))
        for (index, color) in paletteColors.enumerated() {
            let button = CallbackButton(frame: CGRect(x: 8 + CGFloat(index) * 26, y: 7, width: 20, height: 20))
            button.title = ""
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 10
            button.layer?.backgroundColor = color.cgColor
            button.layer?.borderWidth = annotationSession.currentColor == color ? 2.5 : 0.5
            button.layer?.borderColor = annotationSession.currentColor == color ? PinStyleToolbarView.accentColorForChrome.cgColor : NSColor.black.withAlphaComponent(0.35).cgColor
            button.toolTip = L("Annotation color") + "  " + color.hex
            button.setAccessibilityLabel("annotation.color.\(index)")
            button.onClick = { [weak self] in
                self?.setAnnotationColor(color)
                self?.palettePopover?.close()
                self?.palettePopover = nil
            }
            strip.addSubview(button)
        }
        guard let toolbarWindow else { return }
        ToolbarHint.install(in: strip)
        let screen = toolbarWindow.screen?.frame ?? toolbarWindow.frame
        var origin = toolbarWindow.frame.origin
        origin.y = toolbarWindow.frame.maxY + 6
        if origin.y + strip.frame.height > screen.maxY - 4 { origin.y = toolbarWindow.frame.minY - strip.frame.height - 6 }
        origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - strip.frame.width - 4)
        let panel = SelectionPanel(
            contentRect: CGRect(origin: origin, size: strip.frame.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        strip.wantsLayer = true
        strip.layer?.cornerRadius = 8
        if !PinStyleGlass.applyBackdrop(to: strip, cornerRadius: 8) {
            strip.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
        panel.contentView = strip
        panel.orderFront(nil)
        palettePopover = panel
    }

    private func toggleToolbarVisibility() {
        guard selectionRect != nil else { return }
        if let toolbarWindow {
            if toolbarWindow.isVisible, !toolbarHidden {
                toolbarWindow.orderOut(nil)
                toolbarHidden = true
            } else {
                toolbarWindow.orderFront(nil)
                toolbarHidden = false
            }
        } else if let selectionRect {
            toolbarHidden = false
            restoreRememberedScreenshotToolIfNeeded()
            showToolbar(for: selectionRect)
        }
        writeOverlayState()
    }

    private func writeOverlayState(visible: Bool? = nil) {
        guard let statePath else { return }
        var object: [String: Any] = [
            "visible": visible ?? !overlayWindows.isEmpty,
            "mode": mode.rawValue,
            "captureMode": captureShapeMode.rawValue,
            "colorFormat": ColorPickerFormat.stored.rawValue,
        ]
        if let view = activeSelectionView {
            if let hover = view.hoverTarget {
                object["hover"] = [
                    "role": hover.role,
                    "frame": frameDictionary(hover.frame),
                ]
            }
            if let selection = view.selection {
                object["selection"] = frameDictionary(selection)
                let values = geometryValues(for: selection)
                object["geometry"] = [
                    "x": values.x,
                    "y": values.y,
                    "width": values.width,
                    "height": values.height,
                    "unit": geometryUnit.rawValue,
                    "scale": values.scale,
                ]
            }
            if let color = view.currentColorString {
                object["color"] = color
            }
            if let coordinate = view.currentCoordinateString {
                object["coordinate"] = coordinate
            }
            object["cursorVisible"] = view.cursorVisible
            object["auxiliaryVisible"] = view.auxiliaryVisible
            object["magnifierVisible"] = view.magnifierVisible
        }
        let textEditingView = overlayViews.first { $0.textEditorExistsState() }
        object["textEditorFirstResponder"] = textEditingView?.textEditorFirstResponderState() ?? false
        object["textEditorResponderResult"] = textEditingView?.textEditorResponderResultState() ?? false
        object["textEditorWindowExists"] = textEditingView?.textEditorWindowExistsState() ?? false
        object["textEditorExists"] = textEditingView != nil
        object["textEditorPanelKey"] = textEditingView?.textEditorPanelKeyState() ?? false
        object["appActive"] = NSApp.isActive
        object["toolbarVisible"] = toolbarWindow != nil && !toolbarHidden
        object["annotationToolbar"] = [
            "groups": toolbarGroupSnapshots,
            "palette": AnnotationPaletteSettings.hexColors(for: annotationSession.tool == .marker ? .mark : .common),
            "paletteKind": annotationSession.tool == .marker ? "mark" : "common",
            "quickMarkEnabled": AnnotationInteractionSettings.stored().quickMarkEnabled,
            "quickMarkPadding": AnnotationInteractionSettings.stored().quickMarkPadding,
            "mouseWheelAdjustmentDisabled": AnnotationInteractionSettings.stored().disableMouseWheelAdjustment,
            "rememberToolbarSelections": AnnotationToolbarSettings.rememberSelections(),
        ]
        object["autoMosaic"] = autoMosaicReviewState.stateDictionary()
        object["watermarkInputVisible"] = watermarkPanel?.isVisible == true
        let historyState = captureHistory.state
        object["effects"] = [
            "roundedCorners": captureEffects.roundedCorners,
            "shadow": captureEffects.shadow,
            "border": captureEffects.border,
            "aspectLocked": captureEffects.aspectLocked,
            "everyScreenshot": CaptureEffects.applyEveryScreenshot,
        ]
        object["refreshing"] = refreshing
        var annotationObject = annotationSession.stateDictionary()
        annotationObject["arrowCommentVisible"] = overlayViews.contains { $0.arrowCommentVisibleState() }
        annotationObject["stylePanelVisible"] = styleWindow?.isVisible == true
        annotationObject["roundedControlsVisible"] = activeSelectionView?.roundedControlsVisibleState() ?? false
        annotationObject["geometryResizeControlsVisible"] = activeSelectionView?.geometryResizeControlsVisibleState() ?? false
        object["annotation"] = annotationObject
        object["areaHistory"] = ["index": historyState.index, "count": historyState.count]
        let screenshotState = captureHistory.screenshotState
        object["screenshotHistory"] = ["index": screenshotState.index, "count": screenshotState.count]
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: statePath), options: .atomic)
    }


    private func showAnnotationToolMenu(for columnID: String) {
        guard let source = toolbarGroupMenuButtons[columnID],
              let column = AnnotationToolbarSettings.toolbarColumns().first(where: { $0.id == columnID }) else { return }
        let menu = NSMenu()
        for tool in column.tools {
            let item = NSMenuItem(title: tool.menuTitle, action: #selector(selectAnnotationMenuItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tool.rawValue
            item.image = NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.menuTitle)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: source.bounds.height + 3), in: source)
    }

    @objc private func selectAnnotationMenuItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tool = AnnotationTool(rawValue: raw) else { return }
        if AnnotationToolbarSettings.rememberSelections(),
           let column = AnnotationToolbarSettings.toolbarColumns().first(where: { $0.tools.contains(tool) }) {
            AnnotationToolbarSettings.setPrimaryTool(tool, inColumnID: column.id)
        }
        selectAnnotationTool(tool)
    }

    private func selectAnnotationTool(_ tool: AnnotationTool) {
        activeSelectionView?.commitTextEditing()
        if tool != .mosaic { autoMosaicReviewState.clear() }
        annotationSession.setTool(tool)
        refreshToolbar()
    }

    private func setAnnotationColor(_ color: AnnotationColor) {
        annotationSession.setColor(color)
        refreshToolbar()
    }

    private func setAnnotationStrokeWidth(_ width: Double) {
        annotationSession.setStrokeWidth(width)
        refreshToolbar()
    }

    private func toggleAnnotationFill() {
        annotationSession.toggleFill()
        refreshToolbar()
    }

    private func setAnnotationMosaicEffect(_ effect: AnnotationEffect) {
        annotationSession.setMosaicEffect(effect)
        refreshToolbar()
    }

    private func setAnnotationMosaicMode(_ mode: AnnotationMosaicMode) {
        annotationSession.setMosaicMode(mode)
        refreshToolbar()
    }

    private func updateHistoryButtons() {
        undoButton?.isEnabled = annotationSession.undoCount > 0
        redoButton?.isEnabled = annotationSession.redoCount > 0
        clearButton?.isEnabled = !annotationSession.annotations.isEmpty
    }

    private func undoAnnotation() {
        activeSelectionView?.commitTextEditing()
        annotationSession.undo()
        refreshToolbar()
    }

    private func redoAnnotation() {
        activeSelectionView?.commitTextEditing()
        annotationSession.redo()
        refreshToolbar()
    }

    private func clearAnnotations() {
        activeSelectionView?.commitTextEditing()
        annotationSession.clearAll()
        refreshToolbar()
    }

    private func deleteSelectedAnnotation() {
        annotationSession.deleteSelected()
        refreshToolbar()
    }

    private func refreshToolbar() {
        if annotationSession.tool != nil { annotationStripActive = true }
        guard let selectionRect, toolbarWindow != nil, !toolbarHidden else { return }
        showToolbar(for: selectionRect)
        if annotationSession.tool == .watermark {
            presentWatermarkInput()
        } else {
            closeWatermarkInput(cancelDraft: true)
        }
        refreshStylePanel()
        updateInfoBar()
    }

    private func refreshStylePanel() {
        guard AnnotationStyleView.supports(annotationSession.tool), let toolbarWindow, !toolbarHidden else {
            styleWindow?.close()
            styleWindow = nil
            return
        }
        let content = AnnotationStyleView(
            tool: annotationSession.tool ?? .arrow,
            session: annotationSession,
            onArrowStyle: { [weak self] style in self?.annotationSession.setArrowStyle(style); self?.writeOverlayState() },
            onLineStyle: { [weak self] style in self?.annotationSession.setLineStyle(style); self?.writeOverlayState() },
            onJoinStyle: { [weak self] style in self?.annotationSession.setJoinStyle(style); self?.writeOverlayState() },
            onCapStyle: { [weak self] style in self?.annotationSession.setCapStyle(style); self?.writeOverlayState() },
            onHighlighterMode: { [weak self] mode in self?.annotationSession.setHighlighterMode(mode); self?.writeOverlayState() }
        )
        let width = content.requiredWidth
        let toolbarFrame = toolbarWindow.frame
        let displayUnion = toolbarWindow.screen?.frame ?? toolbarFrame
        var origin = CGPoint(x: toolbarFrame.minX, y: toolbarFrame.minY - PinStyle.toolbarHeight - 7)
        if origin.y < displayUnion.minY + 4 {
            origin.y = toolbarFrame.maxY + 7
        }
        origin.x = min(max(origin.x, displayUnion.minX + 4), displayUnion.maxX - width - 4)
        styleWindow?.close()
        let panel = SelectionPanel(
            contentRect: CGRect(origin: origin, size: CGSize(width: width, height: PinStyle.toolbarHeight)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = false
        panel.contentView = content
        panel.orderFront(nil)
        styleWindow = panel
    }

    private func presentWatermarkInput() {
        guard let selectionRect else { return }
        if watermarkPanel == nil {
            let content = WatermarkInputView(frame: CGRect(x: 0, y: 0, width: 440, height: 205))
            if let existing = annotationSession.annotations.last(where: { $0.tool == .watermark }) {
                content.load(WatermarkValues(text: existing.text, layout: existing.watermarkLayout, opacity: existing.watermarkOpacity, fontSize: existing.fontSize, spacing: existing.watermarkSpacing, fontName: existing.fontName, timeFormat: WatermarkValues.stored().timeFormat))
            } else {
                content.load(WatermarkValues.stored())
            }
            content.onChange = { [weak self] values in
                guard let self, let rect = self.selectionRect else { return }
                self.annotationSession.updateWatermarkDraft(in: rect, text: values.text, layout: values.layout, opacity: values.opacity, fontSize: values.fontSize, spacing: values.spacing, fontName: values.fontName)
            }
            content.onApply = { [weak self] values in
                guard let self, let rect = self.selectionRect else { return }
                self.annotationSession.updateWatermarkDraft(in: rect, text: values.text, layout: values.layout, opacity: values.opacity, fontSize: values.fontSize, spacing: values.spacing, fontName: values.fontName)
                self.annotationSession.commitWatermarkDraft()
                values.persist()
                self.closeWatermarkInput(cancelDraft: false)
                self.restoreOverlayKeyFocus()
            }
            content.onCancel = { [weak self] in
                self?.closeWatermarkInput(cancelDraft: true)
                self?.restoreOverlayKeyFocus()
            }
            let panel = NSPanel(contentRect: CGRect(origin: .zero, size: content.frame.size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = L("Input Watermark")
            panel.isFloatingPanel = true
            panel.level = .screenSaver
            panel.contentView = content
            watermarkPanel = panel
            watermarkInputView = content
        }
        guard let panel = watermarkPanel, let content = watermarkInputView else { return }
        if !panel.isVisible {
            var origin = CGPoint(x: selectionRect.minX, y: max(20, selectionRect.minY - 220))
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: selectionRect.midX, y: selectionRect.midY)) }) {
                origin.x = min(max(origin.x, screen.frame.minX + 8), screen.frame.maxX - 448)
                origin.y = min(max(origin.y, screen.frame.minY + 8), screen.frame.maxY - 220)
            }
            panel.setFrameOrigin(origin)
            panel.orderFront(nil)
            panel.makeKey()
            content.focusText()
        }
        writeOverlayState()
    }

    private func closeWatermarkInput(cancelDraft: Bool) {
        if cancelDraft { annotationSession.cancelWatermarkDraft() }
        watermarkPanel?.close()
        watermarkPanel = nil
        watermarkInputView = nil
        writeOverlayState()
    }

    private func restoreOverlayKeyFocus() {
        guard let panel = overlayWindows.first, let view = overlayViews.first else { return }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
    }

    private func showToolbar(for rect: CGRect) {
        toolbarWindow?.close()
        toolbarWindow = nil
        let globalRect = rect
        let sizeText = "\(Int(globalRect.width)) × \(Int(globalRect.height))"
        let content = PinStyleToolbarView()

        // After selection the numbered launcher gives way to compact contextual actions.
        content.addIconButton("xmark", tooltip: BuiltinShortcuts.hint(L("Discard this selection and exit"), "close")) { [weak self] in self?.cancel() }

        if !annotationStripActive {
            for item in [CaptureMode.record, .text, .picker, .scroll, .qr] {
                let spec = item.item
                let button = content.addIconButton(spec.symbol, tooltip: "\(item.rawValue)  " + L(spec.help)) { [weak self] in
                    self?.chooseMode(item)
                }
                button.showToolbarLabel(L(spec.label))
                button.setAccessibilityLabel(L(spec.label))
            }
            content.addSeparator()
            let pin = content.addIconButton("pin", tooltip: BuiltinShortcuts.hint(L("Keep this selection in a floating window"), "pin")) { [weak self] in self?.finish(.pin) }
            pin.showToolbarLabel(L("Pin"))
            let save = content.addIconButton("square.and.arrow.down", tooltip: BuiltinShortcuts.hint(L("Choose where to save this image"), "save")) { [weak self] in self?.finish(.save) }
            save.showToolbarLabel(L("Save"))
            let more = content.addIconButton("ellipsis", tooltip: L("More actions: quick save, print, share")) { [weak self] in
                self?.showOverflowMenu()
            }
            more.showToolbarLabel(L("More"))
            more.setAccessibilityLabel("toolbar.moreActions")
            content.addSeparator()
            let annotate = content.addIconButton("scribble", tooltip: L("Annotate: arrows, shapes, text, mosaic")) { [weak self] in
                self?.setAnnotationStripActive(true)
            }
            annotate.showToolbarLabel(L("Annotate"))
            annotate.setAccessibilityLabel("toolbar.annotate")
        } else {
            // ---- Annotation state: back, tool groups, contextual controls ----
            let back = content.addIconButton("chevron.left", tooltip: L("Back to capture modes")) { [weak self] in
                self?.setAnnotationStripActive(false)
            }
            back.setAccessibilityLabel("toolbar.backToModes")
            content.addSeparator()

            toolbarGroupSnapshots = []
            toolbarGroupMenuButtons = [:]
            for column in AnnotationToolbarSettings.toolbarColumns() {
                let visibleTools = column.tools
                guard !visibleTools.isEmpty else { continue }
                let storedPrimary = AnnotationToolbarSettings.primaryTool(in: column)
                let activeTool = annotationSession.tool.flatMap { visibleTools.contains($0) ? $0 : nil }
                let displayTool = activeTool ?? storedPrimary
                let button = content.addIconButton(displayTool.symbolName, tooltip: displayTool.help(inCapture: true), selected: activeTool != nil) { [weak self] in
                    self?.selectAnnotationTool(displayTool)
                }
                button.setAccessibilityLabel("annotation.\(displayTool.buttonTitle)")
                let title = AnnotationToolbarSettings.columnTitle(column)
                toolbarGroupSnapshots.append([
                    "name": column.id,
                    "title": title,
                    "primaryTool": storedPrimary.rawValue,
                    "displayTool": displayTool.rawValue,
                    "tools": visibleTools.map(\.rawValue),
                    "selected": activeTool != nil,
                ])
                if visibleTools.count > 1 {
                    let created = content.addIconButton("chevron.down", tooltip: String(format: L("More %@ tools"), title)) { [weak self] in
                        self?.showAnnotationToolMenu(for: column.id)
                    }
                    created.setAccessibilityLabel("annotation.group.\(title)")
                    toolbarGroupMenuButtons[column.id] = created
                }
            }
            content.addSeparator()
            let undo = content.addIconButton("arrow.uturn.backward", tooltip: BuiltinShortcuts.hint(L("Undo mark"), "undoMark")) { [weak self] in self?.undoAnnotation() }
            undo.setAccessibilityLabel("annotation.Undo")
            undoButton = undo
            let redo = content.addIconButton("arrow.uturn.forward", tooltip: BuiltinShortcuts.hint(L("Redo mark"), "redoMark")) { [weak self] in self?.redoAnnotation() }
            redo.setAccessibilityLabel("annotation.Redo")
            redoButton = redo
            let clear = content.addIconButton("trash", tooltip: BuiltinShortcuts.hint(L("Clear all marks"), "clearMarks")) { [weak self] in self?.clearAnnotations() }
            clear.setAccessibilityLabel("annotation.ClearAll")
            clearButton = clear
            updateHistoryButtons()
            content.addSeparator()

            // that opens a popover strip, instead of 8-9 always-visible dots.
            let currentColorButton = CallbackButton(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
            currentColorButton.title = ""
            currentColorButton.isBordered = false
            currentColorButton.wantsLayer = true
            currentColorButton.layer?.cornerRadius = 10
            currentColorButton.layer?.backgroundColor = annotationSession.currentColor.cgColor
            currentColorButton.layer?.borderWidth = 2.5
            currentColorButton.layer?.borderColor = PinStyleToolbarView.accentColorForChrome.cgColor
            currentColorButton.widthAnchor.constraint(equalToConstant: 20).isActive = true
            currentColorButton.heightAnchor.constraint(equalToConstant: 20).isActive = true
            currentColorButton.toolTip = L("Annotation color — click to open the palette")
            currentColorButton.setAccessibilityLabel("annotation.color.current")
            currentColorButton.onClick = { [weak self] in self?.togglePalettePopover() }
            content.addCustomView(currentColorButton)

            // Contextual controls: only rendered when the active tool needs them.
            let tool = annotationSession.tool
            let isShape = tool == .rectangle || tool == .ellipse || tool == .arrow || tool == .line || tool == .pen || tool == .marker || tool == .brokenLine
            let isMosaicFamily = tool == .mosaic || tool == .eraser
            if isShape || isMosaicFamily {
                content.addSeparator()
                for width in [4.0, 8.0, 12.0] {
                    let button = CallbackButton(frame: CGRect(x: 0, y: 0, width: 24, height: 20))
                    button.title = ""
                    button.isBordered = false
                    button.wantsLayer = true
                    button.layer?.cornerRadius = 5
                    let selected = annotationSession.currentStrokeWidth == width
                    button.layer?.backgroundColor = selected ? PinStyleToolbarView.accentColorForChrome.withAlphaComponent(0.28).cgColor : NSColor.black.withAlphaComponent(0.08).cgColor
                    let dot = NSView(frame: CGRect(x: 0, y: 0, width: width * 0.9 + 2, height: width * 0.9 + 2))
                    dot.wantsLayer = true
                    dot.layer?.cornerRadius = (width * 0.9 + 2) / 2
                    dot.layer?.backgroundColor = (selected ? PinStyleToolbarView.accentColorForChrome : NSColor.labelColor).cgColor
                    dot.translatesAutoresizingMaskIntoConstraints = false
                    button.addSubview(dot)
                    dot.centerXAnchor.constraint(equalTo: button.centerXAnchor).isActive = true
                    dot.centerYAnchor.constraint(equalTo: button.centerYAnchor).isActive = true
                    dot.widthAnchor.constraint(equalToConstant: width * 0.9 + 2).isActive = true
                    dot.heightAnchor.constraint(equalToConstant: width * 0.9 + 2).isActive = true
                    button.widthAnchor.constraint(equalToConstant: 24).isActive = true
                    button.heightAnchor.constraint(equalToConstant: 20).isActive = true
                    button.toolTip = L("Annotation stroke width") + " \(Int(width))"
                    button.setAccessibilityLabel("annotation.strokeWidth.\(Int(width))")
                    button.onClick = { [weak self] in self?.setAnnotationStrokeWidth(width) }
                    content.addCustomView(button)
                }
            }
            if tool == .rectangle || tool == .ellipse {
                let fillButton = CallbackButton(frame: CGRect(x: 0, y: 0, width: 34, height: 26))
                fillButton.title = L("Fill")
                fillButton.font = NSFont.systemFont(ofSize: 12, weight: .medium)
                fillButton.isBordered = false
                fillButton.wantsLayer = true
                fillButton.layer?.cornerRadius = 5
                fillButton.layer?.backgroundColor = annotationSession.currentFill ? NSColor.controlAccentColor.cgColor : NSColor.black.withAlphaComponent(0.08).cgColor
                fillButton.contentTintColor = annotationSession.currentFill ? NSColor.white : NSColor.labelColor
                fillButton.widthAnchor.constraint(equalToConstant: 46).isActive = true
                fillButton.heightAnchor.constraint(equalToConstant: 26).isActive = true
                fillButton.toolTip = L("Fill the shape interior")
                fillButton.setAccessibilityLabel("annotation.Fill")
                fillButton.onClick = { [weak self] in self?.toggleAnnotationFill() }
                content.addCustomView(fillButton)
            }
            if isMosaicFamily {
                for (effect, label) in [(AnnotationEffect.mosaic, L("Mosaic")), (AnnotationEffect.blur, L("Blur"))] {
                    let button = CallbackButton(frame: CGRect(x: 0, y: 0, width: 44, height: 26))
                    button.title = label
                    button.font = NSFont.systemFont(ofSize: 12, weight: .medium)
                    button.isBordered = false
                    button.wantsLayer = true
                    button.layer?.cornerRadius = 5
                    let selected = annotationSession.currentMosaicEffect == effect
                    button.layer?.backgroundColor = selected ? PinStyleToolbarView.accentColorForChrome.withAlphaComponent(0.85).cgColor : NSColor.black.withAlphaComponent(0.08).cgColor
                    button.contentTintColor = selected ? NSColor.white : NSColor.labelColor
                    button.widthAnchor.constraint(equalToConstant: ceil(label.size(withAttributes: [.font: button.font!]).width) + 16).isActive = true
                    button.heightAnchor.constraint(equalToConstant: 26).isActive = true
                    button.toolTip = effect == .mosaic ? L("Pixelate the covered content") : L("Blur the covered content")
                    button.setAccessibilityLabel("annotation.effect.\(effect.rawValue)")
                    button.onClick = { [weak self] in self?.setAnnotationMosaicEffect(effect) }
                    content.addCustomView(button)
                }
                for (mode, label) in [(AnnotationMosaicMode.area, L("Area")), (AnnotationMosaicMode.brush, L("Brush"))] {
                    let button = CallbackButton(frame: CGRect(x: 0, y: 0, width: 42, height: 26))
                    button.title = label
                    button.font = NSFont.systemFont(ofSize: 12, weight: .medium)
                    button.isBordered = false
                    button.wantsLayer = true
                    button.layer?.cornerRadius = 5
                    let selected = (annotationSession.tool == .eraser ? annotationSession.currentEraserMode : annotationSession.currentMosaicMode) == mode
                    button.layer?.backgroundColor = selected ? PinStyleToolbarView.accentColorForChrome.withAlphaComponent(0.85).cgColor : NSColor.black.withAlphaComponent(0.08).cgColor
                    button.contentTintColor = selected ? NSColor.white : NSColor.labelColor
                    button.widthAnchor.constraint(equalToConstant: ceil(label.size(withAttributes: [.font: button.font!]).width) + 16).isActive = true
                    button.heightAnchor.constraint(equalToConstant: 26).isActive = true
                    button.toolTip = mode == .area ? L("Drag rectangles over content") : L("Paint freely over content")
                    button.setAccessibilityLabel("annotation.mode.\(mode.rawValue)")
                    button.onClick = { [weak self] in self?.setAnnotationMosaicMode(mode) }
                    content.addCustomView(button)
                }
            }
        }

        content.addSeparator()
        _ = content.addPill(sizeText)
        let copy = content.addPrimaryButton(L("Copy")) { [weak self] in self?.finish(.copy) }
        copy.toolTip = BuiltinShortcuts.hint(L("Copy the selection to the clipboard (Enter)"), "copyAndClose")
        ToolbarHint.install(in: content)
        let displayUnion = NSScreen.screens.map(\.frame).max {
            let a = $0.intersection(globalRect), b = $1.intersection(globalRect)
            return a.width * a.height < b.width * b.height
        } ?? globalRect
        let naturalWidth = ceil(content.fittingSize.width)
        let fitting = CGSize(width: min(naturalWidth, displayUnion.width - 12), height: PinStyle.toolbarHeight)
        content.frame = CGRect(x: 0, y: 0, width: naturalWidth, height: fitting.height)
        var origin = CGPoint(
            x: min(max(globalRect.minX, displayUnion.minX + 4), displayUnion.maxX - fitting.width - 4),
            y: globalRect.minY - fitting.height - 8
        )
        if origin.y < displayUnion.minY + 4 {
            origin.y = min(globalRect.maxY + 8, displayUnion.maxY - fitting.height - 4)
        }
        let panel = SelectionPanel(
            contentRect: CGRect(origin: origin, size: fitting),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        if naturalWidth > fitting.width {
            let scroll = NSScrollView(frame: CGRect(origin: .zero, size: fitting))
            scroll.drawsBackground = false
            scroll.hasHorizontalScroller = true
            scroll.scrollerStyle = .overlay
            scroll.documentView = content
            panel.contentView = scroll
        } else {
            panel.contentView = content
        }
        panel.orderFront(nil)
        toolbarWindow = panel
        toolbarHidden = false
    }


}

private final class QuickRailView: NSView {
    var onRounded: (() -> Void)?
    var onAspect: (() -> Void)?
    var onEdgeEffects: (() -> Void)?
    var onRefresh: (() -> Void)?
    private var buttons: [CallbackButton] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let specs = [
            ("rectangle.dashed", "Rounded screenshot"),
            ("aspectratio", "Lock aspect ratio"),
            ("circle.lefthalf.filled", "Shadow/border effects"),
            ("arrow.clockwise", "Refresh screenshot"),
        ]
        for (index, spec) in specs.enumerated() {
            let button = CallbackButton(frame: CGRect(x: 4, y: frameRect.height - CGFloat(index + 1) * 38 - 2, width: 30, height: 30))
            button.image = NSImage(systemSymbolName: spec.0, accessibilityDescription: spec.1)
            button.toolTip = L(spec.1)
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 15
            button.imageScaling = .scaleProportionallyDown
            button.setAccessibilityLabel("quickRail." + spec.1)
            addSubview(button)
            buttons.append(button)
        }
        ToolbarHint.install(in: self)
        buttons[0].onClick = { [weak self] in self?.onRounded?() }
        buttons[1].onClick = { [weak self] in self?.onAspect?() }
        buttons[2].onClick = { [weak self] in self?.onEdgeEffects?() }
        buttons[3].onClick = { [weak self] in self?.onRefresh?() }
    }

    required init?(coder: NSCoder) { nil }

    func update(effects: CaptureEffects) {
        let active = [effects.roundedCorners, effects.aspectLocked, effects.shadow || effects.border, false]
        for (index, button) in buttons.enumerated() {
            button.layer?.backgroundColor = active[index] ? PinStyle.lightAccent.cgColor : NSColor.black.withAlphaComponent(0.72).cgColor
            button.contentTintColor = .white
        }
    }
}

private enum SelectionHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
}

private final class SelectionView: NSView {
    var onPinScreen: (() -> Void)?
    var onExtractText: (() -> Void)?
    var onScanQR: (() -> Void)?
    var onMode: ((Int) -> Void)?
    weak var modeStrip: NSView?
    var onTranslate: (() -> Void)?
    var onFinished: ((CGRect) -> Void)?
    var onRectEdited: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    var onConfirmCopy: (() -> Void)?
    var onSaveImage: (() -> Void)?
    var onQuickSave: (() -> Void)?
    var onPrintImage: (() -> Void)?
    var onLongShot: (() -> Void)?
    var onRecord: (() -> Void)?
    var onToggleToolbar: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onPreviousArea: (() -> Void)?
    var onNextArea: (() -> Void)?
    var onPreviousScreenshot: (() -> Void)?
    var onNextScreenshot: (() -> Void)?
    var onStateChange: (() -> Void)?
    var onAnnotationToolbarChange: (() -> Void)?
    var onColorPicked: ((Bool) -> Void)?
    var onCycleCaptureMode: ((Bool) -> Void)?

    private var frozenDisplays: [FrozenDisplay]
    let screenFrame: CGRect
    private let annotationSession: AnnotationSession
    private let autoMosaicReviewState: AutoMosaicReviewState
    private let mode: SelectionMode
    private let elementQuery = ElementQuery()
    private var hoverTask: Task<Void, Never>?
    private var hoverPoint: CGPoint?
    private var hoverBounds: CGRect?
    private var hoverPID: pid_t?
    private var samplingElement = false
    private var pressPoint = CGPoint.zero
    private var startPoint: CGPoint?
    private var initialSelection: CGRect?
    private var dragMode: String?
    private var dragHandle: SelectionHandle?
    private var tracking = false
    private var colorFormatIndex: Int {
        get { ColorPickerFormat.storedIndex }
        set { ColorPickerFormat.storedIndex = newValue }
    }
    private var detection = CaptureDetection.stored
    var captureShapeMode: CaptureShapeMode = .rectangle
    private var freeformPoints: [CGPoint] = []
    private var polygonPoints: [CGPoint] = []
    private var polygonPreviewPoint: CGPoint?
    private var finalizedShape: CaptureShape?

    private(set) var selection: CGRect? {
        didSet { modeStrip?.isHidden = selection != nil }
    }
    private(set) var hoverTarget: HoverTarget?
    private(set) var currentColorString: String?
    private(set) var currentCoordinateString: String?
    private(set) var currentPickedColor: PickedColor?
    private var currentRGB: (red: Int, green: Int, blue: Int)?
    private var optionActive = false
    private var movingAnnotation = false
    private var movingVertexIndex: Int?
    private var movingArrowStartEndpoint: Bool?
    private var movingMarkerStartEndpoint: Bool?
    private var movingCurveControl = false
    private var movingCorner: CGPoint?
    private var movingGeometryHandle: GeometryResizeHandle?
    private var movingGeometryRotation = false
    private var movingEllipseControl: EllipseControlKind?
    private var geometryEditInitial: Annotation?
    private var geometryEditStartPoint: CGPoint?
    private var movingEraserCorner: CGPoint?
    private var movingEraserHorizontalOriginIsMin = false
    private var movingEraserVerticalOriginIsMin = false
    private var roundedControlHovering = false
    private var penCursorActive = false
    private var pencilCursorCache: [PencilCursorType: NSCursor] = [:]
    private var lastAnnotationMovePoint: CGPoint?
    private var lastBrokenLineClick: (point: CGPoint, time: TimeInterval)?
    private var drawingAnnotation = false
    private var textEditor: AnnotationTextEditor?
    private var textEditorPanel: NSPanel?
    private var arrowCommentPanel: NSPanel?
    private var arrowCommentField: NSTextField?
    private var arrowCommentDirectionPopup: NSPopUpButton?
    private var textEditorResponderResult = false
    private(set) var cursorVisible = false
    private(set) var auxiliaryVisible = false
    private(set) var magnifierVisible = false
    var aspectRatioLocked = false

    init(frame frameRect: NSRect, frozenDisplays: [FrozenDisplay], screenFrame: CGRect, annotationSession: AnnotationSession, autoMosaicReviewState: AutoMosaicReviewState, mode: SelectionMode) {
        self.frozenDisplays = frozenDisplays
        self.screenFrame = screenFrame
        self.annotationSession = annotationSession
        self.autoMosaicReviewState = autoMosaicReviewState
        self.mode = mode
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let modeStrip, !modeStrip.isHidden, let button = modeStrip.hitTest(point) as? ModeButton { return button }
        return bounds.contains(point) ? self : nil
    }

    func setSelection(_ rect: CGRect?) {
        cancelDetection()
        selection = rect
        finalizedShape = rect.map { CaptureShape.rectangle($0) }
        needsDisplay = true
    }

    func setCaptureShapeMode(_ mode: CaptureShapeMode) {
        captureShapeMode = mode
        freeformPoints.removeAll()
        polygonPoints.removeAll()
        polygonPreviewPoint = nil
        tracking = false
        dragMode = nil
        dragHandle = nil
        needsDisplay = true
        onStateChange?()
    }

    func captureShape(fallback rect: CGRect) -> CaptureShape {
        if let finalizedShape, finalizedShape.bounds == rect {
            return finalizedShape
        }
        return CaptureShape.rectangle(rect)
    }

    func updateFrozenDisplays(_ displays: [FrozenDisplay]) {
        frozenDisplays = displays
        needsDisplay = true
    }

    private func globalPoint(for event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x + screenFrame.minX, y: local.y + screenFrame.minY)
    }

    private func localPoint(forGlobal point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: point.y - screenFrame.minY)
    }

    private func localRect(fromGlobal rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    private func captureClipPath(for rect: CGRect) -> NSBezierPath {
        let shape = finalizedShape ?? CaptureShape.rectangle(rect)
        switch shape.mode {
        case .rectangle:
            return NSBezierPath(rect: localRect(fromGlobal: rect))
        case .freeform, .polygon:
            let path = NSBezierPath()
            let sourcePoints = shape.points.isEmpty ? freeformPoints : shape.points
            if let first = sourcePoints.first {
                path.move(to: localPoint(forGlobal: first))
                for point in sourcePoints.dropFirst() {
                    path.line(to: localPoint(forGlobal: point))
                }
                path.close()
            }
            return path
        case .multiWindow:
            let path = NSBezierPath()
            for windowRect in shape.windowRects {
                path.append(NSBezierPath(rect: localRect(fromGlobal: windowRect)))
            }
            return path
        }
    }

    private func drawShapeOutline(_ path: NSBezierPath) {
        NSColor(calibratedRed: 0.12, green: 0.5, blue: 1.0, alpha: 0.95).setStroke()
        path.lineWidth = 2
        path.stroke()
    }

    private func drawShapeInProgress() {
        guard selection == nil else { return }
        var points: [CGPoint] = []
        var closePath = false
        if captureShapeMode == .freeform, freeformPoints.count > 1 {
            points = freeformPoints
            closePath = true
        } else if captureShapeMode == .polygon, !polygonPoints.isEmpty {
            points = polygonPoints
            if let preview = polygonPreviewPoint, points.count > 1 {
                points.append(preview)
            }
            closePath = points.count > 2
        }
        guard points.count > 1 else { return }
        let path = NSBezierPath()
        path.move(to: localPoint(forGlobal: points[0]))
        for point in points.dropFirst() {
            path.line(to: localPoint(forGlobal: point))
        }
        if closePath { path.close() }
        NSColor(calibratedRed: 0.12, green: 0.5, blue: 1.0, alpha: 0.24).setFill()
        if closePath { path.fill() }
        NSColor(calibratedRed: 0.12, green: 0.5, blue: 1.0, alpha: 0.95).setStroke()
        path.lineWidth = 2
        path.stroke()
        NSColor(calibratedRed: 0.12, green: 0.5, blue: 1.0, alpha: 1).setFill()
        for point in points {
            NSBezierPath(ovalIn: CGRect(x: localPoint(forGlobal: point).x - 3, y: localPoint(forGlobal: point).y - 3, width: 6, height: 6)).fill()
        }
    }

    private func magnifierCrop(for sourceRect: CGRect) -> CGImage? {
        guard let display = frozenDisplays.first(where: { $0.contains(cocoaRect: sourceRect) }) else { return nil }
        return display.crop(cocoaRect: sourceRect)
    }

    private func drawFrozenContent() {
        for display in frozenDisplays where display.screenFrame.intersects(screenFrame) {
            let destination = display.screenFrame.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
            let image = NSImage(cgImage: display.image, size: display.screenFrame.size)
            image.draw(in: destination)
        }
    }

    private func auxiliaryBool(_ key: String, defaultValue: Bool) -> Bool {
        guard let value = UserDefaults.standard.object(forKey: "auxiliary." + key) as? Bool else { return defaultValue }
        return value
    }

    private func auxiliaryConfiguration() -> (mouse: Bool, center: Bool, border: Bool, magnifier: Bool, thirds: Bool) {
        (
            auxiliaryBool("mouseIndicator", defaultValue: true),
            auxiliaryBool("selectionCenter", defaultValue: true),
            auxiliaryBool("selectionBorder", defaultValue: true),
            auxiliaryBool("magnifier", defaultValue: true),
            auxiliaryBool("ruleOfThirds", defaultValue: false)
        )
    }

    private func auxiliaryModeIsActive() -> Bool {
        switch UserDefaults.standard.string(forKey: "auxiliary.visibility") ?? "option" {
        case "always": return true
        case "never": return false
        default: return optionActive
        }
    }

    private func refreshAuxiliaryState() {
        let active = auxiliaryModeIsActive()
        let magnifier = (mode == .colorPicker || (active && auxiliaryConfiguration().magnifier)) && currentRGB != nil
        let changed = active != auxiliaryVisible || magnifier != magnifierVisible
        auxiliaryVisible = active
        magnifierVisible = magnifier
        if changed {
            needsDisplay = true
            onStateChange?()
        }
    }

    private func strokeAuxiliaryLine(from start: CGPoint, to end: CGPoint, width: CGFloat = 1, dashed: Bool = false) {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: floor(start.x) + 0.5, y: floor(start.y) + 0.5))
        path.line(to: CGPoint(x: floor(end.x) + 0.5, y: floor(end.y) + 0.5))
        path.lineWidth = width
        if dashed {
            var lengths: [CGFloat] = [8, 5]
            path.setLineDash(&lengths, count: lengths.count, phase: 0)
        }
        path.stroke()
    }

    private func drawAuxiliaryLines() {
        guard auxiliaryVisible else { return }
        let configuration = auxiliaryConfiguration()
        let mouse = localPoint(forGlobal: NSEvent.mouseLocation)
        if configuration.mouse {
            NSColor(calibratedRed: 0.76, green: 0.43, blue: 0.2, alpha: 0.95).setStroke()
            strokeAuxiliaryLine(from: CGPoint(x: 0, y: mouse.y), to: CGPoint(x: bounds.maxX, y: mouse.y))
            strokeAuxiliaryLine(from: CGPoint(x: mouse.x, y: 0), to: CGPoint(x: mouse.x, y: bounds.maxY))
        }
        guard let selection, selection.width >= 1, selection.height >= 1 else { return }
        let rect = localRect(fromGlobal: selection)
        NSColor(calibratedRed: 0, green: 0.478, blue: 1, alpha: 0.95).setStroke()
        if configuration.center {
            strokeAuxiliaryLine(from: CGPoint(x: 0, y: rect.midY), to: CGPoint(x: bounds.maxX, y: rect.midY), width: 2.5, dashed: true)
            strokeAuxiliaryLine(from: CGPoint(x: rect.midX, y: 0), to: CGPoint(x: rect.midX, y: bounds.maxY), width: 2.5, dashed: true)
        }
        if configuration.border {
            for x in [rect.minX, rect.maxX] {
                strokeAuxiliaryLine(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: bounds.maxY), width: 2.5, dashed: true)
            }
            for y in [rect.minY, rect.maxY] {
                strokeAuxiliaryLine(from: CGPoint(x: 0, y: y), to: CGPoint(x: bounds.maxX, y: y), width: 2.5, dashed: true)
            }
        }
        if configuration.thirds {
            for divisor in [CGFloat(1), CGFloat(2)] {
                let x = rect.minX + rect.width * divisor / 3
                let y = rect.minY + rect.height * divisor / 3
                strokeAuxiliaryLine(from: CGPoint(x: x, y: rect.minY), to: CGPoint(x: x, y: rect.maxY), width: 1.5, dashed: true)
                strokeAuxiliaryLine(from: CGPoint(x: rect.minX, y: y), to: CGPoint(x: rect.maxX, y: y), width: 1.5, dashed: true)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawFrozenContent()
        NSColor.black.withAlphaComponent(0.35).setFill()
        dirtyRect.fill()

        if let context = NSGraphicsContext.current?.cgContext {
            if let selection, selection.width > 0, selection.height > 0 {
                let clipPath = captureClipPath(for: selection)
                context.saveGState()
                clipPath.addClip()
                drawFrozenContent()
                context.restoreGState()
                let localSelection = localRect(fromGlobal: selection)
                drawSelectionChrome(localSelection)
                if captureShapeMode != .rectangle {
                    drawShapeOutline(clipPath)
                }
            } else if let hover = hoverTarget {
                let localHover = localRect(fromGlobal: hover.frame)
                context.saveGState()
                context.clip(to: localHover)
                drawFrozenContent()
                context.restoreGState()
                NSColor(calibratedRed: 0.1, green: 0.48, blue: 1.0, alpha: 0.9).setStroke()
                let path = NSBezierPath(rect: localHover.insetBy(dx: 0.5, dy: 0.5))
                path.lineWidth = 1.5
                path.stroke()
            }
        }

        if let selection, selection.width >= 1, selection.height >= 1, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            if AnnotationInteractionSettings.stored().limitToSelection {
                captureClipPath(for: selection).addClip()
            }
            AnnotationRenderer.drawAnnotations(
                annotationSession.annotations,
                draft: annotationSession.draft,
                selectedID: annotationSession.selectedID,
                transform: { [weak self] point in
                    guard let self else { return point }
                    return self.localPoint(forGlobal: point)
                },
                scale: 1,
                showSelection: true,
                magnifierImageProvider: { [weak self] sourceRect in
                    self?.magnifierCrop(for: sourceRect)
                },
                canvasSize: bounds.size,
                showRoundedHandles: roundedControlsVisible()
            )
            context.restoreGState()
        }

        drawShapeInProgress()
        drawAutoMosaicCandidateReview()
        drawAuxiliaryLines()
        drawMagnifier()
    }

    private func drawAutoMosaicCandidateReview() {
        guard autoMosaicReviewState.active,
              let candidate = autoMosaicReviewState.hoveredCandidate else { return }
        let local = localRect(fromGlobal: candidate.rect).insetBy(dx: 0.5, dy: 0.5)
        guard !local.isNull, local.intersects(bounds) else { return }
        NSColor(calibratedRed: 0.92, green: 0.08, blue: 0.08, alpha: 0.95).setStroke()
        let path = NSBezierPath(rect: local)
        path.lineWidth = 1.5
        path.stroke()
    }

    private func drawSelectionChrome(_ selection: CGRect) {
        NSColor.white.withAlphaComponent(0.88).setStroke()
        let border = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        // L-shaped corner brackets just outside each corner
        let arm: CGFloat = 8
        let offset: CGFloat = 3
        let bracketWidth: CGFloat = 2
        NSColor.white.setStroke()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            // (corner point, x direction, y direction) — directions point INTO the selection
            (CGPoint(x: selection.minX - offset, y: selection.minY - offset), 1, 1),
            (CGPoint(x: selection.maxX + offset, y: selection.minY - offset), -1, 1),
            (CGPoint(x: selection.minX - offset, y: selection.maxY + offset), 1, -1),
            (CGPoint(x: selection.maxX + offset, y: selection.maxY + offset), -1, -1),
        ]
        for (corner, dx, dy) in corners {
            let path = NSBezierPath()
            path.lineWidth = bracketWidth
            path.lineCapStyle = .round
            path.move(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
            path.line(to: corner)
            path.line(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
            path.stroke()
        }

        // pill-shaped handles at edge midpoints (still draggable via rectForHandle hit areas)
        NSColor.white.setFill()
        NSColor.black.withAlphaComponent(0.35).setStroke()
        let pillLong: CGFloat = 16
        let pillShort: CGFloat = 5
        let midpoints: [(CGPoint, Bool)] = [
            (CGPoint(x: selection.midX, y: selection.minY), false),
            (CGPoint(x: selection.midX, y: selection.maxY), false),
            (CGPoint(x: selection.minX, y: selection.midY), true),
            (CGPoint(x: selection.maxX, y: selection.midY), true),
        ]
        for (center, vertical) in midpoints {
            let size = vertical ? CGSize(width: pillShort, height: pillLong) : CGSize(width: pillLong, height: pillShort)
            let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
            let path = NSBezierPath(roundedRect: rect, xRadius: pillShort / 2, yRadius: pillShort / 2)
            path.fill()
            path.lineWidth = 0.5
            path.stroke()
        }
    }

    private func display(at globalPoint: CGPoint) -> FrozenDisplay? {
        frozenDisplays.first { $0.screenFrame.contains(globalPoint) }
    }

    private func updatePointerState(at globalPoint: CGPoint) {
        guard let display = display(at: globalPoint),
              let color = display.color(atCocoaPoint: globalPoint),
              let picked = PickedColor(nsColor: color) else {
            currentRGB = nil
            currentPickedColor = nil
            currentColorString = nil
            currentCoordinateString = nil
            return
        }
        currentRGB = (picked.red, picked.green, picked.blue)
        currentPickedColor = picked
        currentColorString = picked.string(for: ColorPickerFormat.stored)
        let quartz = CaptureService.quartzPoint(forCocoaPoint: globalPoint)
        currentCoordinateString = "(\(Int(quartz.x)), \(Int(quartz.y)))"
        refreshAuxiliaryState()
    }

    private func drawMagnifier() {
        guard magnifierVisible, currentRGB != nil else { return }
        let mouse = NSEvent.mouseLocation
        let localMouse = localPoint(forGlobal: mouse)
        let panelSize = CGSize(width: 165, height: 163)
        var origin = CGPoint(x: localMouse.x + 20, y: localMouse.y + 20)
        origin.x = min(max(origin.x, 4), bounds.width - panelSize.width - 4)
        origin.y = min(max(origin.y, 4), bounds.height - panelSize.height - 4)
        let panel = CGRect(origin: origin, size: panelSize)

        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: panel, xRadius: 7, yRadius: 7).fill()
        NSColor.white.withAlphaComponent(0.25).setStroke()
        NSBezierPath(roundedRect: panel.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7).stroke()

        let gridSize: CGFloat = 99
        let cell = gridSize / 9
        let grid = CGRect(x: panel.minX + 33, y: panel.maxY - gridSize - 2, width: gridSize, height: gridSize)
        if let display = display(at: mouse) {
            for row in 0..<9 {
                for column in 0..<9 {
                    let pixelOffsetX = CGFloat(column - 4) / display.scale
                    let pixelOffsetY = CGFloat(4 - row) / display.scale
                    let samplePoint = CGPoint(x: mouse.x + pixelOffsetX, y: mouse.y + pixelOffsetY)
                    let color = display.color(atCocoaPoint: samplePoint) ?? NSColor.black
                    color.setFill()
                    CGRect(x: grid.minX + CGFloat(column) * cell, y: grid.minY + CGFloat(row) * cell, width: cell, height: cell).fill()
                }
            }
        }
        NSColor.white.withAlphaComponent(0.28).setStroke()
        for index in 0...9 {
            let offset = CGFloat(index) * cell
            NSBezierPath.strokeLine(from: CGPoint(x: grid.minX + offset, y: grid.minY), to: CGPoint(x: grid.minX + offset, y: grid.maxY))
            NSBezierPath.strokeLine(from: CGPoint(x: grid.minX, y: grid.minY + offset), to: CGPoint(x: grid.maxX, y: grid.minY + offset))
        }
        NSColor.red.withAlphaComponent(0.8).setStroke()
        NSBezierPath(rect: CGRect(x: grid.minX + 4 * cell, y: grid.minY + 4 * cell, width: cell, height: cell)).stroke()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.white
        ]
        let hintAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9),
            .foregroundColor: NSColor.white.withAlphaComponent(0.72)
        ]
        (currentCoordinateString ?? "").draw(at: CGPoint(x: panel.minX + 7, y: panel.minY + 48), withAttributes: attributes)
        (currentColorString ?? "").draw(at: CGPoint(x: panel.minX + 7, y: panel.minY + 32), withAttributes: attributes)
        L("⇧: Switch color format").draw(at: CGPoint(x: panel.minX + 7, y: panel.minY + 18), withAttributes: hintAttributes)
        let actionHint = mode == .colorPicker ? "Click: Copy   ⌥Click: Pin color" : "C: Copy color value   ⌥C: Copy coordinates"
        L(actionHint).draw(at: CGPoint(x: panel.minX + 7, y: panel.minY + 5), withAttributes: hintAttributes)
    }

    private func updateHover(at globalPoint: CGPoint) {
        if annotationSession.tool == .pen {
            let cursorType = AnnotationDrawingSettings.stored().pencilCursorType
            let cursor = pencilCursorCache[cursorType] ?? cursorType.cursor
            pencilCursorCache[cursorType] = cursor
            cursor.set()
            penCursorActive = true
        } else if penCursorActive {
            NSCursor.arrow.set()
            penCursorActive = false
        }
        updatePointerState(at: globalPoint)
        autoMosaicReviewState.updateHovered(at: globalPoint)
        if let selected = annotationSession.selectedAnnotation, selected.tool == .rectangle || selected.tool == .ellipse {
            let local = selected.unrotatedGeometryPoint(globalPoint)
            roundedControlHovering = selected.unrotatedRect.insetBy(dx: -14, dy: -14).contains(local)
        } else {
            roundedControlHovering = false
        }
        if mode == .capture, dragMode == nil {
            detect(at: globalPoint)
        }
        needsDisplay = true
        onStateChange?()
    }

    func prepareElementDetection() {
        guard detection == .elements, AXIsProcessTrusted(),
              let pid = ElementHitTester.snapshotWindows.first(where: { $0.frame.intersects(screenFrame) })?.pid else { return }
        let query = elementQuery
        Task { await query.prepare(pid) }
    }

    func cancelDetection() {
        hoverTask?.cancel()
        hoverPoint = nil
        hoverTarget = nil
    }

    private func detect(at point: CGPoint, action: ElementQuery.Action = .hit) {
        hoverPoint = point
        guard detection != .none,
              selection == nil || annotationSession.tool?.supportsQuickMark == true,
              let window = ElementHitTester.snapshotWindows.first(where: { $0.frame.contains(point) }) else {
            cancelDetection()
            return
        }
        let bounds = window.frame.intersection(screenFrame)
        guard bounds.contains(point) else { cancelDetection(); return }
        let sameWindow = hoverPID == window.pid && hoverBounds == bounds
        if case .hit = action {
            if detection != .elements || !sameWindow || hoverTarget?.frame.contains(point) != true {
                hoverTarget = HoverTarget(frame: bounds, role: "AXWindow")
            }
            hoverBounds = bounds
            hoverPID = window.pid
            // Sample the latest location instead of restarting a dwell timer on
            // every event. A single query per window can be in flight at a time.
            if detection == .elements, sameWindow, samplingElement,
               hoverTask?.isCancelled == false { return }
        }
        hoverTask?.cancel()
        samplingElement = false
        guard detection == .elements else { return }
        let height = NSScreen.screens.first?.frame.height ?? 0
        let query = elementQuery
        if case .hit = action { samplingElement = true }
        hoverTask = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.samplingElement = false }
            }
            repeat {
                if case .hit = action {
                    do { try await Task.sleep(for: .milliseconds(24)) } catch { return }
                }
                guard !Task.isCancelled, let sample = self?.hoverPoint else { return }
                let result = await query.resolve(action, pid: window.pid, at: sample, primaryHeight: height, inside: bounds)
                guard !Task.isCancelled, let self, self.window?.isVisible == true,
                      self.dragMode == nil, let latest = self.hoverPoint else { return }
                if let result, result.frame.contains(latest),
                   result.frame != self.hoverTarget?.frame || result.role != self.hoverTarget?.role {
                    self.hoverTarget = result
                    self.needsDisplay = true
                    self.onStateChange?()
                }
                guard case .hit = action, latest != sample else { return }
            } while !Task.isCancelled
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let global = globalPoint(for: event)
        if captureShapeMode == .polygon, selection == nil, !polygonPoints.isEmpty {
            polygonPreviewPoint = global
            needsDisplay = true
        }
        if annotationSession.draft?.tool == .brokenLine {
            annotationSession.updateBrokenLinePreview(at: clampedToSelection(global))
        }
        updateHover(at: global)
    }

    private func clampedToSelection(_ point: CGPoint) -> CGPoint {
        guard let selection, AnnotationInteractionSettings.stored().limitToSelection else { return point }
        return CGPoint(
            x: min(max(point.x, selection.minX), selection.maxX),
            y: min(max(point.y, selection.minY), selection.maxY)
        )
    }

    private func roundedControlsVisible() -> Bool {
        switch AnnotationInteractionSettings.stored().roundedControlDisplay {
        case .notShown:
            return false
        case .keepsShowing:
            return true
        case .hover:
            return roundedControlHovering
        }
    }

    func roundedControlsVisibleState() -> Bool {
        roundedControlsVisible()
    }

    func geometryResizeControlsVisibleState() -> Bool {
        guard let selected = annotationSession.selectedAnnotation else { return false }
        return selected.tool == .rectangle || selected.tool == .ellipse
    }

    private func startAnnotationMove(_ annotation: Annotation, at point: CGPoint) {
        let wasSelected = annotationSession.selectedID == annotation.id
        annotationSession.select(id: annotation.id)
        movingAnnotation = true
        movingVertexIndex = nil
        movingArrowStartEndpoint = nil
        movingMarkerStartEndpoint = nil
        movingCurveControl = false
        movingCorner = nil
        movingGeometryHandle = nil
        movingGeometryRotation = false
        movingEllipseControl = nil
        geometryEditInitial = nil
        geometryEditStartPoint = nil
        movingEraserCorner = nil
        if annotation.tool == .marker {
            if hypot(point.x - annotation.start.x, point.y - annotation.start.y) <= 10 {
                movingMarkerStartEndpoint = true
            } else if hypot(point.x - annotation.end.x, point.y - annotation.end.y) <= 10 {
                movingMarkerStartEndpoint = false
            }
        }
        if annotation.tool == .arrow {
            if hypot(point.x - annotation.start.x, point.y - annotation.start.y) <= 10 {
                movingArrowStartEndpoint = true
            } else if hypot(point.x - annotation.end.x, point.y - annotation.end.y) <= 10 {
                movingArrowStartEndpoint = false
            } else if !AnnotationDrawingSettings.stored().hideCurveControlPoints, hypot(point.x - annotation.curveHandle.x, point.y - annotation.curveHandle.y) <= 11 {
                movingCurveControl = true
                movingArrowStartEndpoint = nil
            }
        } else if annotation.tool == .rectangle || annotation.tool == .ellipse {
            if wasSelected, annotation.tool == .ellipse, roundedControlsVisible() {
                for (kind, handlePoint) in annotation.ellipseControlPoints() where hypot(point.x - handlePoint.x, point.y - handlePoint.y) <= 10 {
                    movingEllipseControl = kind
                    geometryEditInitial = annotation
                    break
                }
            }
            if wasSelected, movingEllipseControl == nil {
                for (handle, handlePoint) in annotation.geometryResizeHandlePoints() where hypot(point.x - handlePoint.x, point.y - handlePoint.y) <= 10 {
                    movingGeometryHandle = handle
                    geometryEditInitial = annotation
                    geometryEditStartPoint = point
                    break
                }
            }
            if wasSelected, movingGeometryHandle == nil, movingEllipseControl == nil, annotation.tool == .rectangle, roundedControlsVisible() {
                let corners = [
                    CGPoint(x: annotation.unrotatedRect.minX, y: annotation.unrotatedRect.minY),
                    CGPoint(x: annotation.unrotatedRect.maxX, y: annotation.unrotatedRect.minY),
                    CGPoint(x: annotation.unrotatedRect.minX, y: annotation.unrotatedRect.maxY),
                    CGPoint(x: annotation.unrotatedRect.maxX, y: annotation.unrotatedRect.maxY),
                ]
                for (index, handle) in annotation.roundedControlPoints().enumerated() where hypot(point.x - handle.x, point.y - handle.y) <= 10 {
                    movingCorner = corners[min(index, corners.count - 1)]
                    break
                }
            }
        } else if annotation.tool == .brokenLine {
            for (index, vertex) in annotation.points.enumerated() where hypot(point.x - vertex.x, point.y - vertex.y) <= 10 {
                movingVertexIndex = index
                break
            }
        }
        lastAnnotationMovePoint = point
    }

    private func editTextAnnotation(_ annotation: Annotation, existing: Bool) {
        commitTextEditing()
        if existing {
            annotationSession.beginEditingText(id: annotation.id)
        }
        var frame = CGRect(x: annotation.start.x, y: annotation.start.y - 90, width: 220, height: 90)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(annotation.start) }) {
            frame.origin.x = min(max(frame.origin.x, screen.frame.minX + 2), screen.frame.maxX - frame.width - 2)
            frame.origin.y = min(max(frame.origin.y, screen.frame.minY + 2), screen.frame.maxY - frame.height - 2)
        }
        let editor = AnnotationTextEditor(frame: CGRect(origin: .zero, size: frame.size), textContainer: nil)
        editor.string = annotation.text
        editor.setSelectedRange(NSRange(location: annotation.text.utf16.count, length: 0))
        editor.font = NSFont.systemFont(ofSize: annotation.fontSize, weight: .semibold)
        editor.textColor = annotation.color.nsColor
        editor.insertionPointColor = annotation.color.nsColor
        editor.backgroundColor = NSColor.black.withAlphaComponent(0.16)
        editor.drawsBackground = true
        editor.onCommit = { [weak self] in
            self?.commitTextEditing()
        }
        let panel = SelectionPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = false
        panel.contentView = editor
        panel.orderFront(nil)
        textEditor = editor
        textEditorPanel = panel
        textEditorResponderResult = false
        DispatchQueue.main.async { [weak self, weak editor, weak panel] in
            guard let self, let editor, let panel else { return }
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate()
            self.textEditorResponderResult = panel.makeFirstResponder(editor)
            self.onStateChange?()
        }
        onStateChange?()
    }

    func textEditorFirstResponderState() -> Bool {
        guard let editor = textEditor, let editorWindow = editor.window else { return false }
        return editorWindow.firstResponder === editor
    }

    func textEditorResponderResultState() -> Bool {
        textEditorResponderResult
    }

    func textEditorWindowExistsState() -> Bool {
        textEditor?.window != nil
    }

    func textEditorPanelKeyState() -> Bool {
        textEditorPanel?.isKeyWindow ?? false
    }

    func textEditorExistsState() -> Bool {
        textEditor != nil
    }

    func commitTextEditing() {
        guard let editor = textEditor else { return }
        annotationSession.commitEditingText(editor.string)
        textEditorPanel?.close()
        textEditorPanel = nil
        textEditor = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
        onStateChange?()
    }

    func arrowCommentVisibleState() -> Bool {
        arrowCommentPanel?.isVisible == true
    }

    func closeAnnotationAuxiliaryPanels() {
        textEditorPanel?.close()
        textEditorPanel = nil
        textEditor = nil
        arrowCommentPanel?.close()
        arrowCommentPanel = nil
        arrowCommentField = nil
        arrowCommentDirectionPopup = nil
    }

    private func editArrowComment(_ annotation: Annotation) {
        closeArrowComment(commit: false)
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 112))
        let field = NSTextField(frame: CGRect(x: 18, y: 66, width: 264, height: 24))
        field.stringValue = annotation.commentText
        field.setAccessibilityLabel("annotation.comment.input")
        content.addSubview(field)
        let direction = NSPopUpButton(frame: CGRect(x: 18, y: 28, width: 104, height: 24))
        direction.addItems(withTitles: [L("Follow"), L("Flat")])
        direction.selectItem(at: annotation.commentDirection == .follow ? 0 : 1)
        direction.setAccessibilityLabel("annotation.comment.direction")
        content.addSubview(direction)
        let apply = CallbackButton(frame: CGRect(x: 134, y: 25, width: 68, height: 28))
        apply.title = L("Apply")
        apply.bezelStyle = .rounded
        apply.setAccessibilityLabel("annotation.comment.apply")
        apply.onClick = { [weak self] in self?.closeArrowComment(commit: true) }
        content.addSubview(apply)
        let cancel = CallbackButton(frame: CGRect(x: 210, y: 25, width: 68, height: 28))
        cancel.title = L("Cancel")
        cancel.bezelStyle = .rounded
        cancel.setAccessibilityLabel("annotation.comment.cancel")
        cancel.onClick = { [weak self] in self?.closeArrowComment(commit: false) }
        content.addSubview(cancel)
        let midpoint = annotation.curveHandle
        let frame = CGRect(x: midpoint.x - 150, y: midpoint.y + 24, width: 300, height: 112)
        let panel = NSPanel(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = L("Comment Text")
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.contentView = content
        panel.orderFront(nil)
        panel.makeKey()
        panel.makeFirstResponder(field)
        arrowCommentPanel = panel
        arrowCommentField = field
        arrowCommentDirectionPopup = direction
        onStateChange?()
    }

    private func closeArrowComment(commit: Bool) {
        if commit {
            let direction: ArrowCommentDirection = arrowCommentDirectionPopup?.indexOfSelectedItem == 1 ? .flat : .follow
            annotationSession.setArrowComment(arrowCommentField?.stringValue ?? "", direction: direction)
        }
        arrowCommentPanel?.close()
        arrowCommentPanel = nil
        arrowCommentField = nil
        arrowCommentDirectionPopup = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
        onStateChange?()
    }

    private func appendPolygonPoint(_ point: CGPoint) {
        if let last = polygonPoints.last, hypot(point.x - last.x, point.y - last.y) < 2 {
            return
        }
        polygonPoints.append(point)
        polygonPreviewPoint = point
        needsDisplay = true
        onStateChange?()
    }

    private func finalizePolygon() {
        guard let shape = CaptureShape.polygon(points: polygonPoints) else { return }
        selection = shape.bounds
        finalizedShape = shape
        polygonPoints.removeAll()
        polygonPreviewPoint = nil
        needsDisplay = true
        onStateChange?()
        onFinished?(shape.bounds)
    }

    private func finalizeFreeform(at point: CGPoint) {
        if let last = freeformPoints.last, hypot(point.x - last.x, point.y - last.y) >= 1 {
            freeformPoints.append(point)
        }
        guard let shape = CaptureShape.freeform(points: freeformPoints) else {
            freeformPoints.removeAll()
            selection = nil
            finalizedShape = nil
            needsDisplay = true
            onStateChange?()
            return
        }
        selection = shape.bounds
        finalizedShape = shape
        freeformPoints.removeAll()
        needsDisplay = true
        onStateChange?()
        onFinished?(shape.bounds)
    }

    private func finalizeRectangularModeShape(_ rect: CGRect) {
        switch captureShapeMode {
        case .multiWindow:
            finalizedShape = CaptureShape.multiWindow(bounds: rect, windowRects: WindowShapeDetector.windowRects(intersecting: rect))
        case .rectangle:
            finalizedShape = CaptureShape.rectangle(rect)
        case .freeform, .polygon:
            break
        }
    }

    private func editingTool(_ activeTool: AnnotationTool, compatibleWith annotationTool: AnnotationTool) -> Bool {
        if activeTool == annotationTool { return true }
        let geometryTools: Set<AnnotationTool> = [.rectangle, .ellipse, .line]
        return geometryTools.contains(activeTool) && geometryTools.contains(annotationTool)
    }

    private func annotationHitForEditing(at point: CGPoint) -> Annotation? {
        guard annotationSession.reoperateEnabled,
              let activeTool = annotationSession.tool,
              let hit = annotationSession.hitTest(at: point),
              editingTool(activeTool, compatibleWith: hit.tool) else { return nil }
        let settings = AnnotationInteractionSettings.stored()
        switch settings.secondaryEditingMode {
        case .enable:
            break
        case .completelyDisable:
            return nil
        case .disable:
            guard hit.id == annotationSession.selectedID else { return nil }
        case .onlyText:
            guard hit.tool == .text || hit.id == annotationSession.selectedID else { return nil }
        }
        if hit.tool == .eraser {
            guard settings.eraserSecondaryEditing, settings.secondaryEditingMode == .enable else { return nil }
        }
        return hit
    }

    private func eraserResizeHandle(at point: CGPoint) -> CGPoint? {
        let settings = AnnotationInteractionSettings.stored()
        guard settings.eraserSecondaryEditing,
              settings.secondaryEditingMode == .enable,
              annotationSession.reoperateEnabled,
              let selected = annotationSession.selectedAnnotation,
              selected.tool == .eraser,
              selected.points.isEmpty else { return nil }
        let rect = selected.bounds
        for corner in [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
        ] where hypot(point.x - corner.x, point.y - corner.y) <= 9 {
            return corner
        }
        return nil
    }

    private func beginGeometryRotationIfNeeded(at point: CGPoint) -> Bool {
        guard annotationSession.reoperateEnabled,
              let selected = annotationSession.selectedAnnotation,
              selected.tool == .rectangle || selected.tool == .ellipse,
              let activeTool = annotationSession.tool,
              editingTool(activeTool, compatibleWith: selected.tool) else { return false }
        let local = selected.unrotatedGeometryPoint(point)
        let rect = selected.unrotatedRect
        guard !rect.insetBy(dx: -8, dy: -8).contains(local),
              rect.insetBy(dx: -30, dy: -30).contains(local) else { return false }
        annotationSession.select(id: selected.id)
        movingAnnotation = true
        movingVertexIndex = nil
        movingArrowStartEndpoint = nil
        movingMarkerStartEndpoint = nil
        movingCurveControl = false
        movingCorner = nil
        movingGeometryHandle = nil
        movingGeometryRotation = true
        movingEllipseControl = nil
        geometryEditInitial = selected
        geometryEditStartPoint = point
        movingEraserCorner = nil
        lastAnnotationMovePoint = point
        return true
    }

    private func handleAnnotationMouseDown(global: CGPoint, local: CGPoint, clickCount: Int, timestamp: TimeInterval) -> Bool {
        guard let selection, !AnnotationInteractionSettings.stored().limitToSelection || localRect(fromGlobal: selection).contains(local) else {
            if textEditor != nil { commitTextEditing() }
            return false
        }
        if autoMosaicReviewState.active,
           let candidateIndex = autoMosaicReviewState.candidateIndex(at: global),
           let candidate = autoMosaicReviewState.consumeCandidate(at: candidateIndex) {
            commitTextEditing()
            annotationSession.addMosaicRegions([candidate.rect])
            onAnnotationToolbarChange?()
            onStateChange?()
            return true
        }
        if let corner = eraserResizeHandle(at: global), let selected = annotationSession.selectedAnnotation {
            movingAnnotation = true
            movingVertexIndex = nil
            movingArrowStartEndpoint = nil
            movingMarkerStartEndpoint = nil
            movingCurveControl = false
            movingCorner = nil
            movingGeometryHandle = nil
            movingGeometryRotation = false
            movingEllipseControl = nil
            geometryEditInitial = nil
            geometryEditStartPoint = nil
            movingEraserCorner = corner
            movingEraserHorizontalOriginIsMin = abs(corner.x - selected.bounds.minX) < 0.5
            movingEraserVerticalOriginIsMin = abs(corner.y - selected.bounds.minY) < 0.5
            lastAnnotationMovePoint = global
            return true
        }
        if beginGeometryRotationIfNeeded(at: global) {
            return true
        }
        let hit = annotationHitForEditing(at: global)
        if annotationSession.tool == .brokenLine {
            if annotationSession.draft?.tool == .brokenLine {
                let point = clampedToSelection(global)
                let now = timestamp
                let repeatedClick = lastBrokenLineClick.map { hypot($0.point.x - point.x, $0.point.y - point.y) <= 3 && now - $0.time < 0.55 } ?? false
                if clickCount >= 2 || repeatedClick {
                    annotationSession.finishBrokenLine(at: point)
                    lastBrokenLineClick = nil
                } else {
                    annotationSession.appendBrokenLineVertex(at: point)
                    lastBrokenLineClick = (point, now)
                }
                return true
            }
            if let hit {
                startAnnotationMove(hit, at: global)
                return true
            }
            commitTextEditing()
            let point = clampedToSelection(global)
            annotationSession.appendBrokenLineVertex(at: point)
            lastBrokenLineClick = (point, timestamp)
            return true
        }
        if annotationSession.tool == .text {
            if let hit, hit.tool == .text {
                editTextAnnotation(hit, existing: true)
                return true
            }
            if let hit {
                startAnnotationMove(hit, at: global)
                return true
            }
            let annotation = annotationSession.addText(at: clampedToSelection(global))
            editTextAnnotation(annotation, existing: false)
            return true
        }
        if annotationSession.tool == .eraser {
            if let hit, hit.tool == .eraser {
                startAnnotationMove(hit, at: global)
                return true
            }
            commitTextEditing()
            annotationSession.beginDraft(at: clampedToSelection(global))
            drawingAnnotation = true
            return true
        }
        if let hit, hit.tool == .arrow, clickCount >= 2, !AnnotationDrawingSettings.stored().doubleClickArrowDisablesComment {
            annotationSession.select(id: hit.id)
            editArrowComment(hit)
            return true
        }
        if let hit {
            startAnnotationMove(hit, at: global)
            return true
        }
        guard annotationSession.tool != nil else { return false }
        commitTextEditing()
        annotationSession.beginDraft(at: clampedToSelection(global))
        drawingAnnotation = true
        return true
    }

    private func clampedMoveDelta(_ delta: CGPoint) -> CGPoint {
        guard AnnotationInteractionSettings.stored().limitToSelection else { return delta }
        guard let selection, let annotation = annotationSession.selectedAnnotation else { return delta }
        let bounds = annotation.bounds
        var result = delta
        if bounds.minX + result.x < selection.minX { result.x = selection.minX - bounds.minX }
        if bounds.maxX + result.x > selection.maxX { result.x = selection.maxX - bounds.maxX }
        if bounds.minY + result.y < selection.minY { result.y = selection.minY - bounds.minY }
        if bounds.maxY + result.y > selection.maxY { result.y = selection.maxY - bounds.maxY }
        return result
    }

    private func handleAnnotationMouseDragged(global: CGPoint, event: NSEvent) -> Bool {
        if movingAnnotation, let handle = movingGeometryHandle, let initial = geometryEditInitial {
            annotationSession.resizeSelectedGeometry(handle: handle, to: clampedToSelection(global), constrained: event.modifierFlags.contains(.shift), initial: initial)
            return true
        }
        if movingAnnotation, movingGeometryRotation, let initial = geometryEditInitial, let initialPoint = geometryEditStartPoint {
            annotationSession.rotateSelectedGeometry(to: global, snapped: event.modifierFlags.contains(.shift), initial: initial, initialPoint: initialPoint)
            return true
        }
        if movingAnnotation, let control = movingEllipseControl, let initial = geometryEditInitial {
            annotationSession.updateSelectedEllipseControl(control, to: clampedToSelection(global), initial: initial)
            return true
        }
        if movingAnnotation, let startEndpoint = movingMarkerStartEndpoint {
            annotationSession.moveSelectedMarkerEndpoint(startEndpoint: startEndpoint, to: clampedToSelection(global), constrained: event.modifierFlags.contains(.shift))
            return true
        }
        if movingAnnotation, movingCurveControl {
            annotationSession.moveSelectedCurveControl(to: clampedToSelection(global))
            return true
        }
        if movingAnnotation, let startEndpoint = movingArrowStartEndpoint {
            annotationSession.moveSelectedArrowEndpoint(startEndpoint: startEndpoint, to: clampedToSelection(global))
            return true
        }
        if movingAnnotation, movingEraserCorner != nil {
            annotationSession.resizeSelectedEraser(horizontalOriginIsMin: movingEraserHorizontalOriginIsMin, verticalOriginIsMin: movingEraserVerticalOriginIsMin, to: clampedToSelection(global))
            return true
        }
        if movingAnnotation, let corner = movingCorner {
            annotationSession.updateSelectedCornerRadius(corner: corner, point: clampedToSelection(global))
            return true
        }
        if movingAnnotation, let vertexIndex = movingVertexIndex {
            annotationSession.moveSelectedVertex(vertexIndex, to: clampedToSelection(global))
            return true
        }
        if movingAnnotation, let last = lastAnnotationMovePoint {
            let rawDelta = CGPoint(x: global.x - last.x, y: global.y - last.y)
            let delta = clampedMoveDelta(rawDelta)
            if delta.x != 0 || delta.y != 0 {
                annotationSession.moveSelected(by: delta)
                lastAnnotationMovePoint = CGPoint(x: last.x + delta.x, y: last.y + delta.y)
            }
            return true
        }
        if drawingAnnotation {
            let point = clampedToSelection(global)
            annotationSession.updateDraft(end: point, constrained: event.modifierFlags.contains(.shift))
            return true
        }
        return false
    }

    private func handleAnnotationMouseUp() -> Bool {
        if movingAnnotation {
            movingAnnotation = false
            movingVertexIndex = nil
            movingArrowStartEndpoint = nil
            movingMarkerStartEndpoint = nil
            movingCurveControl = false
            movingCorner = nil
            movingGeometryHandle = nil
            movingGeometryRotation = false
            movingEllipseControl = nil
            geometryEditInitial = nil
            geometryEditStartPoint = nil
            movingEraserCorner = nil
            lastAnnotationMovePoint = nil
            annotationSession.endMove()
            return true
        }
        if drawingAnnotation {
            drawingAnnotation = false
            annotationSession.commitDraft()
            return true
        }
        return false
    }

    private static let snapThreshold: CGFloat = 8
    static var snappingEnabled: Bool {
        UserDefaults.standard.object(forKey: "snap.enabled") as? Bool ?? true
    }

    static func snappedMovedRect(_ rect: CGRect, lockX: Bool = false, lockY: Bool = false) -> CGRect {
        func delta(_ lo: CGFloat, _ hi: CGFloat, vertical: Bool, span: ClosedRange<CGFloat>) -> CGFloat {
            let first = ElementHitTester.offset(lo, vertical: vertical, span: span, threshold: snapThreshold)
            let last = ElementHitTester.offset(hi, vertical: vertical, span: span, threshold: snapThreshold)
            return abs(first ?? .infinity) <= abs(last ?? .infinity) ? first ?? 0 : last ?? 0
        }
        let dx = lockX ? 0 : delta(rect.minX, rect.maxX, vertical: true, span: rect.minY...rect.maxY)
        let dy = lockY ? 0 : delta(rect.minY, rect.maxY, vertical: false, span: rect.minX...rect.maxX)
        return rect.offsetBy(dx: dx, dy: dy)
    }

    override func mouseDown(with event: NSEvent) {
        removeCaptureHint()
        onStateChange?()
        let local = convert(event.locationInWindow, from: nil)
        let global = globalPoint(for: event)
        pressPoint = global
        if hoverPoint != global { updateHover(at: global) }
        hoverTask?.cancel()

        if mode == .colorPicker {
            return
        }

        if handleAnnotationMouseDown(global: global, local: local, clickCount: event.clickCount, timestamp: event.timestamp) {
            return
        }

        if selection == nil {
            switch captureShapeMode {
            case .freeform:
                freeformPoints = [global]
                finalizedShape = nil
                startPoint = global
                initialSelection = nil
                tracking = true
                dragMode = "freeform"
                needsDisplay = true
                onStateChange?()
                return
            case .polygon:
                if event.clickCount >= 2 {
                    finalizePolygon()
                } else {
                    appendPolygonPoint(global)
                }
                return
            case .rectangle, .multiWindow:
                break
            }
        }

        if event.clickCount == 2 {
            if let selection, localRect(fromGlobal: selection).contains(local) {
                onConfirmCopy?()
                return
            }
            if selection == nil, let hover = hoverTarget {
                selection = hover.frame
                needsDisplay = true
                onStateChange?()
                onConfirmCopy?()
                return
            }
        }

        startPoint = global
        initialSelection = selection
        tracking = true
        dragHandle = nil
        if let selection {
            let localSelection = localRect(fromGlobal: selection)
            if let handle = hitHandle(at: local, selection: localSelection) {
                dragMode = "resize"
                dragHandle = handle
            } else if localSelection.contains(local) {
                dragMode = "move"
            } else {
                dragMode = "create"
                self.selection = CGRect(origin: global, size: .zero)
            }
        } else {
            dragMode = "create"
            selection = CGRect(origin: global, size: .zero)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let annotationPoint = globalPoint(for: event)
        if mode == .colorPicker {
            updatePointerState(at: annotationPoint)
            needsDisplay = true
            onStateChange?()
            return
        }
        if handleAnnotationMouseDragged(global: annotationPoint, event: event) {
            return
        }
        if dragMode == "freeform" {
            if let last = freeformPoints.last, hypot(annotationPoint.x - last.x, annotationPoint.y - last.y) >= 1.5 {
                freeformPoints.append(annotationPoint)
            }
            if let shape = CaptureShape.freeform(points: freeformPoints) {
                selection = shape.bounds
                finalizedShape = shape
            }
            updatePointerState(at: annotationPoint)
            needsDisplay = true
            onStateChange?()
            return
        }
        guard tracking, let startPoint, let dragMode else { return }
        let point = annotationPoint
        let snap = Self.snappingEnabled && (captureShapeMode == .rectangle || captureShapeMode == .multiWindow)
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        let shift = event.modifierFlags.contains(.shift)
        let option = event.modifierFlags.contains(.option)
        switch dragMode {
        case "create":
            let proposed = normalizedRect(from: startPoint, to: point, square: shift)
            if snap {
                let end = CGPoint(x: dx < 0 ? proposed.minX : proposed.maxX, y: dy < 0 ? proposed.minY : proposed.maxY)
                let origin = ElementHitTester.snappedPoint(startPoint, threshold: Self.snapThreshold, along: proposed)
                let corner = ElementHitTester.snappedPoint(end, threshold: Self.snapThreshold, along: proposed)
                selection = normalizedRect(from: origin, to: corner, square: shift)
            } else {
                selection = proposed
            }
        case "move":
            guard let initialSelection else { return }
            var moveDX = dx
            var moveDY = dy
            if shift {
                if abs(moveDX) >= abs(moveDY) { moveDY = 0 } else { moveDX = 0 }
            }
            var moved = initialSelection.offsetBy(dx: moveDX, dy: moveDY)
            if snap {
                moved = Self.snappedMovedRect(moved, lockX: shift && moveDX == 0, lockY: shift && moveDY == 0)
            }
            selection = moved
        case "resize":
            guard let initialSelection, let dragHandle else { return }
            func resized(_ x: CGFloat, _ y: CGFloat) -> CGRect {
                resizedRect(initial: initialSelection, handle: dragHandle, dx: x, dy: y, centered: option, square: shift, lockAspect: aspectRatioLocked)
            }
            let proposed = resized(dx, dy)
            if snap {
                let handle = rectForHandle(dragHandle, selection: proposed)
                let corner = CGPoint(x: handle.midX, y: handle.midY)
                let target = ElementHitTester.snappedPoint(corner, threshold: Self.snapThreshold, along: proposed)
                let x = dragHandle == .top || dragHandle == .bottom ? dx : dx + (target.x - corner.x)
                let y = dragHandle == .left || dragHandle == .right ? dy : dy + (target.y - corner.y)
                selection = resized(x, y)
            } else {
                selection = proposed
            }
        default:
            break
        }
        updatePointerState(at: globalPoint(for: event))
        needsDisplay = true
        onStateChange?()
    }

    override func mouseUp(with event: NSEvent) {
        if mode == .colorPicker {
            let global = globalPoint(for: event)
            updatePointerState(at: global)
            needsDisplay = true
            onStateChange?()
            onColorPicked?(event.modifierFlags.contains(.option))
            return
        }
        if handleAnnotationMouseUp() {
            return
        }
        if dragMode == "freeform" {
            tracking = false
            dragMode = nil
            dragHandle = nil
            startPoint = nil
            finalizeFreeform(at: globalPoint(for: event))
            return
        }
        guard tracking else { return }
        tracking = false
        let global = globalPoint(for: event)
        let wasCreate = dragMode == "create"
        dragMode = nil
        dragHandle = nil

        if wasCreate, hypot(global.x - pressPoint.x, global.y - pressPoint.y) < 8 {
            if captureShapeMode == .rectangle, let hover = hoverTarget {
                selection = hover.frame
            } else {
                selection = nil
            }
        }
        if let selection, selection.width >= 8, selection.height >= 8 {
            finalizeRectangularModeShape(selection)
            needsDisplay = true
            onStateChange?()
            onFinished?(selection)
        } else {
            selection = nil
            needsDisplay = true
            onStateChange?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let settings = AnnotationInteractionSettings.stored()
        if mode == .capture,
           settings.quickMarkEnabled,
           let selection,
           let tool = annotationSession.tool,
           tool.supportsQuickMark,
           annotationSession.selectedAnnotation == nil,
           let target = hoverTarget {
            let padding = CGFloat(settings.quickMarkPadding)
            let expanded = target.frame.insetBy(dx: -padding, dy: -padding)
            let clipped = expanded.intersection(selection)
            if !clipped.isNull, clipped.width >= 2, clipped.height >= 2, annotationSession.addQuickAnnotation(in: clipped) {
                needsDisplay = true
                onAnnotationToolbarChange?()
                onStateChange?()
                return
            }
        }
        if selection != nil {
            selection = nil
            needsDisplay = true
            onStateChange?()
        } else {
            onCancel?()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let global = globalPoint(for: event)
        if mode == .capture, !AnnotationInteractionSettings.stored().disableMouseWheelAdjustment, annotationSession.tool != nil {
            let steps: Double = event.deltaY > 0 ? 1 : -1
            let opacityAdjustment = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control)
            if annotationSession.adjustAnnotationParameters(by: steps, opacity: opacityAdjustment) {
                needsDisplay = true
                onAnnotationToolbarChange?()
                onStateChange?()
                return
            }
        }
        if var rect = selection {
            let delta: CGFloat = event.deltaY > 0 ? 1 : -1
            rect = rect.insetBy(dx: -delta, dy: -delta)
            if rect.width >= 8, rect.height >= 8 {
                selection = rect
                needsDisplay = true
                onStateChange?()
            }
            return
        }
        guard hoverTarget != nil, event.deltaY != 0 else { return }
        detect(at: global, action: event.deltaY > 0 ? .parent : .child)
    }

    private func applyAutoMosaic() {
        guard let selection, let image = CaptureService.captureFrozen(cocoaRect: selection, displays: frozenDisplays) else { return }
        if AnnotationInteractionSettings.stored().automaticPrivacyMosaic {
            autoMosaicReviewState.clear()
            let rects = AutoPrivacyMosaic.sensitiveRects(in: image, selection: selection)
            annotationSession.addMosaicRegions(rects)
        } else {
            autoMosaicReviewState.begin(candidates: AutoPrivacyMosaic.candidates(in: image, selection: selection))
            annotationSession.setTool(.mosaic, remember: false)
        }
    }

    override func keyDown(with originalEvent: NSEvent) {
        var event = BuiltinShortcuts.remap(originalEvent, scope: .capture)
        if event === originalEvent {
            event = BuiltinShortcuts.remap(originalEvent, scope: .annotation)
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasCommand = modifiers.contains(.command)
        let hasShift = modifiers.contains(.shift)
        let hasOtherModifier = modifiers.contains(.option) || modifiers.contains(.control)
        if mode == .colorPicker {
            if event.keyCode == 53 {
                onCancel?()
            } else if event.keyCode == 8 {
                if event.modifierFlags.contains(.option) {
                    copyToPasteboard(currentCoordinateString)
                } else {
                    copyToPasteboard(currentColorString)
                }
            } else if event.keyCode == 36 {
                onColorPicked?(event.modifierFlags.contains(.option))
            }
            return
        }
        if event.keyCode == 51, !hasCommand {
            annotationSession.deleteSelected()
            onAnnotationToolbarChange?()
            onStateChange?()
            return
        }
        if hasCommand, hasShift, event.keyCode == 6 {
            annotationSession.clearAll()
            onAnnotationToolbarChange?()
            onStateChange?()
            return
        }
        if hasCommand, !hasShift, event.keyCode == 6 {
            annotationSession.undo()
            onAnnotationToolbarChange?()
            onStateChange?()
            return
        }
        if hasCommand, event.keyCode == 16 {
            annotationSession.redo()
            onAnnotationToolbarChange?()
            onStateChange?()
            return
        }
        if hasCommand, event.keyCode == 14 {
            annotationSession.reoperateEnabled.toggle()
            onStateChange?()
            return
        }
        if hasShift, !hasCommand, !hasOtherModifier, event.keyCode == 33 {
            commitTextEditing()
            applyAutoMosaic()
            onAnnotationToolbarChange?()
            onStateChange?()
            return
        }
        if hasShift, !hasCommand, !hasOtherModifier {
            let tool: AnnotationTool?
            switch Int(event.keyCode) {
            case 24: tool = .magnifier
            case 27: tool = .watermark
            case 29: tool = .spotlight
            case 18: tool = .rectangle
            case 19: tool = .brokenLine
            case 21: tool = .serial
            case 20: tool = .arrow
            case 23: tool = .pen
            case 22: tool = .marker
            case 26: tool = .mosaic
            case 28: tool = .text
            case 25: tool = .eraser
            default: tool = nil
            }
            if let tool {
                if tool != .mosaic { autoMosaicReviewState.clear() }
                commitTextEditing()
                annotationSession.setTool(tool)
                onAnnotationToolbarChange?()
                onStateChange?()
                return
            }
        }
        if event.keyCode == 49 {
            onToggleToolbar?()
            onStateChange?()
            return
        }
        if event.keyCode == 50 {
            cursorVisible.toggle()
            onStateChange?()
            return
        }
        if event.keyCode == 48, modifiers.contains(.control) {
            onCycleCaptureMode?(modifiers.contains(.shift))
            return
        }
        if event.keyCode == 48 {
            if annotationSession.tool == .rectangle || annotationSession.tool == .ellipse {
                commitTextEditing()
                annotationSession.setTool(annotationSession.tool == .rectangle ? .ellipse : .rectangle)
                onAnnotationToolbarChange?()
                onStateChange?()
            } else {
                detection = detection == .elements ? .window : .elements
                updateHover(at: hoverPoint ?? NSEvent.mouseLocation)
            }
            return
        }
        if event.keyCode == 96 {
            onRefresh?()
            onStateChange?()
            return
        }
        if event.keyCode == 15, !event.modifierFlags.contains(.command) {
            if event.modifierFlags.contains(.shift) {
                onNextArea?()
            } else {
                onPreviousArea?()
            }
            return
        }
        if event.keyCode == 43, !event.modifierFlags.contains(.command) {
            onPreviousScreenshot?()
            return
        }
        if event.keyCode == 47, !event.modifierFlags.contains(.command) {
            onNextScreenshot?()
            return
        }
        if event.keyCode == 0, event.modifierFlags.contains(.command) {
            selectScreenOrAll()
            return
        }
        if [24, 27].contains(Int(event.keyCode)) {
            scaleSelection(by: event.keyCode == 24 ? 1 : -1)
            return
        }
        if event.keyCode == 1, event.modifierFlags.contains(.command) {
            if event.modifierFlags.contains(.shift) {
                onQuickSave?()
            } else {
                onSaveImage?()
            }
            return
        }
        if event.keyCode == 35, event.modifierFlags.contains(.command) {
            onPrintImage?()
            return
        }
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        if event.keyCode == 36 {
            onConfirmCopy?()
            return
        }
        if event.keyCode == 17, event.modifierFlags.contains(.command), selection != nil {
            onPinScreen?()
            return
        }
        if event.keyCode == 37 {
            onLongShot?()
            return
        }
        if event.keyCode == 5, selection != nil {
            onRecord?()
            return
        }
        if event.keyCode == 8 {
            if event.modifierFlags.contains(.command) {
                onConfirmCopy?()
            } else if event.modifierFlags.contains(.shift), selection != nil {
                onExtractText?()
            } else if event.modifierFlags.contains(.option) {
                copyToPasteboard(currentCoordinateString)
            } else {
                copyToPasteboard(currentColorString)
            }
            return
        }
        if event.keyCode == 12, !event.modifierFlags.contains(.command), selection != nil {
            if event.modifierFlags.contains(.option) {
                onTranslate?()
            } else {
                onScanQR?()
            }
            return
        }
        if [123, 124, 125, 126].contains(Int(event.keyCode)) {
            editSelection(with: event)
            return
        }
        if !hasCommand, !hasShift, !hasOtherModifier,
           let index = [18, 19, 20, 21, 23, 22].firstIndex(of: Int(event.keyCode)) {
            onMode?(index + 1)
            return
        }
        if [0, 1, 2, 13].contains(Int(event.keyCode)) {
            movePointer(for: event)
            return
        }
        super.keyDown(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        optionActive = event.modifierFlags.contains(.option)
        refreshAuxiliaryState()
        if event.modifierFlags.contains(.shift), selection == nil {
            colorFormatIndex += 1
            updatePointerState(at: NSEvent.mouseLocation)
            needsDisplay = true
            onStateChange?()
        }
        super.flagsChanged(with: event)
    }

    private func selectScreenOrAll() {
        let rect = selection == screenFrame
            ? NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
            : screenFrame
        if selection == nil {
            setSelection(rect)
            onStateChange?()
            onFinished?(rect)
        } else {
            updateKeyboardSelection(rect)
        }
    }

    private func scaleSelection(by delta: CGFloat) {
        guard let selection else { return }
        let rect = selection.insetBy(dx: -delta, dy: -delta)
        guard rect.width >= 8, rect.height >= 8 else { return }
        updateKeyboardSelection(rect)
    }

    private func copyToPasteboard(_ value: String?) {
        guard let value else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func editSelection(with event: NSEvent) {
        guard var rect = selection else { return }
        let key = Int(event.keyCode)
        if event.modifierFlags.contains(.command) {
            switch key {
            case 123: rect.origin.x -= 1; rect.size.width += 1
            case 124: rect.size.width += 1
            case 125: rect.origin.y -= 1; rect.size.height += 1
            case 126: rect.size.height += 1
            default: break
            }
        } else if event.modifierFlags.contains(.shift) {
            switch key {
            case 123: rect.origin.x += 1; rect.size.width -= 1
            case 124: rect.size.width -= 1
            case 125: rect.origin.y += 1; rect.size.height -= 1
            case 126: rect.size.height -= 1
            default: break
            }
        } else {
            switch key {
            case 123: rect.origin.x -= 1
            case 124: rect.origin.x += 1
            case 125: rect.origin.y -= 1
            case 126: rect.origin.y += 1
            default: break
            }
        }
        updateKeyboardSelection(rect)
    }

    private func updateKeyboardSelection(_ rect: CGRect) {
        guard rect.width >= 1, rect.height >= 1, finalizedShape?.mode == .rectangle,
              NSScreen.screens.contains(where: { $0.frame.intersects(rect) }) else { return }
        setSelection(rect)
        onStateChange?()
        onRectEdited?(rect)
    }

    private func movePointer(for event: NSEvent) {
        var point = NSEvent.mouseLocation
        switch Int(event.keyCode) {
        case 0: point.x -= 10
        case 1: point.y -= 10
        case 2: point.x += 10
        case 13: point.y += 10
        default: return
        }
        let quartz = CaptureService.quartzPoint(forCocoaPoint: point)
        guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: quartz, mouseButton: .left) else { return }
        move.post(tap: .cghidEventTap)
    }

    private func hitHandle(at point: CGPoint, selection: CGRect) -> SelectionHandle? {
        for handle in SelectionHandle.allCases where rectForHandle(handle, selection: selection).insetBy(dx: -4, dy: -4).contains(point) {
            return handle
        }
        return nil
    }

    private func rectForHandle(_ handle: SelectionHandle, selection: CGRect) -> CGRect {
        let size: CGFloat = 6
        let x: CGFloat
        let y: CGFloat
        switch handle {
        case .topLeft, .left, .bottomLeft: x = selection.minX - size / 2
        case .top, .bottom: x = selection.midX - size / 2
        case .topRight, .right, .bottomRight: x = selection.maxX - size / 2
        }
        switch handle {
        case .bottomLeft, .bottom, .bottomRight: y = selection.minY - size / 2
        case .left, .right: y = selection.midY - size / 2
        case .topLeft, .top, .topRight: y = selection.maxY - size / 2
        }
        return CGRect(x: x, y: y, width: size, height: size)
    }

    private func resizedRect(initial: CGRect, handle: SelectionHandle, dx: CGFloat, dy: CGFloat, centered: Bool, square: Bool, lockAspect: Bool = false) -> CGRect {
        var rect: CGRect
        if centered {
            var width = initial.width
            var height = initial.height
            switch handle {
            case .left, .topLeft, .bottomLeft: width -= 2 * dx
            case .right, .topRight, .bottomRight: width += 2 * dx
            case .top, .bottom: break
            }
            switch handle {
            case .bottom, .bottomLeft, .bottomRight: height -= 2 * dy
            case .top, .topLeft, .topRight: height += 2 * dy
            case .left, .right: break
            }
            width = max(8, width)
            height = max(8, height)
            rect = CGRect(x: initial.midX - width / 2, y: initial.midY - height / 2, width: width, height: height)
        } else {
            rect = initial
            switch handle {
            case .left, .topLeft, .bottomLeft:
                let change = min(dx, initial.width - 8)
                rect.origin.x += change
                rect.size.width -= change
            case .right, .topRight, .bottomRight:
                rect.size.width = max(8, initial.width + dx)
            case .top, .bottom:
                break
            }
            switch handle {
            case .bottom, .bottomLeft, .bottomRight:
                let change = min(dy, initial.height - 8)
                rect.origin.y += change
                rect.size.height -= change
            case .top, .topLeft, .topRight:
                rect.size.height = max(8, initial.height + dy)
            case .left, .right:
                break
            }
        }
        if lockAspect, !square, initial.width >= 1, initial.height >= 1 {
            let ratio = initial.width / initial.height
            if abs(dx) / max(initial.width, 1) >= abs(dy) / max(initial.height, 1) {
                rect.size.height = max(8, rect.width / ratio)
            } else {
                rect.size.width = max(8, rect.height * ratio)
            }
            if !centered {
                switch handle {
                case .left, .topLeft, .bottomLeft: rect.origin.x = initial.maxX - rect.width
                default: break
                }
                switch handle {
                case .bottom, .bottomLeft, .bottomRight: rect.origin.y = initial.maxY - rect.height
                default: break
                }
            } else {
                rect.origin.x = initial.midX - rect.width / 2
                rect.origin.y = initial.midY - rect.height / 2
            }
        }
        if square, ![.top, .bottom, .left, .right].contains(handle) {
            let side = max(8, abs(dx) > abs(dy) ? rect.width : rect.height)
            switch handle {
            case .bottomRight:
                rect = CGRect(x: initial.minX, y: initial.maxY - side, width: side, height: side)
            case .bottomLeft:
                rect = CGRect(x: initial.maxX - side, y: initial.maxY - side, width: side, height: side)
            case .topRight:
                rect = CGRect(x: initial.minX, y: initial.minY, width: side, height: side)
            case .topLeft:
                rect = CGRect(x: initial.maxX - side, y: initial.minY, width: side, height: side)
            default:
                break
            }
        }
        return rect
    }

    private func normalizedRect(from start: CGPoint, to end: CGPoint, square: Bool = false) -> CGRect {
        var width = abs(end.x - start.x)
        var height = abs(end.y - start.y)
        if square {
            let side = max(width, height)
            width = side
            height = side
        }
        return CGRect(
            x: end.x >= start.x ? start.x : start.x - width,
            y: end.y >= start.y ? start.y : start.y - height,
            width: width,
            height: height
        )
    }
}



extension SelectionView {
    /// One-line legend shown once on the very first capture. Non-interactive; removed
    /// by the first mouse or key input. Zero cost afterwards: the view is removed
    /// from the hierarchy, no timers involved.
    func addCaptureHint() {
        let hintID = NSUserInterfaceItemIdentifier("captureHint")
        guard subviews.first(where: { $0.identifier == hintID }) == nil else { return }
        let text = L("Drag to select an area  ·  Enter copies  ·  Esc cancels  ·  digits 1-6 switch capture / record / text / picker / scroll / QR modes")
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = PinStyleGlass.isAvailable ? .labelColor : .white
        label.sizeToFit()
        let padding: CGFloat = 16
        let width = label.frame.width + padding * 2
        let height: CGFloat = 34
        let container = NSView(frame: CGRect(x: (bounds.width - width) / 2, y: bounds.height - 90, width: width, height: height))
        container.identifier = hintID
        container.wantsLayer = true
        container.layer?.cornerRadius = 10
        if !PinStyleGlass.applyBackdrop(to: container, cornerRadius: 10) {
            container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        }
        label.frame = CGRect(x: padding, y: (height - label.frame.height) / 2, width: label.frame.width, height: label.frame.height)
        // Hint text must stay legible over the dimmed overlay in both appearances.
        container.addSubview(label)
        addSubview(container)
    }

    func removeCaptureHint() {
        let hintID = NSUserInterfaceItemIdentifier("captureHint")
        subviews.first(where: { $0.identifier == hintID })?.removeFromSuperview()
    }
}
