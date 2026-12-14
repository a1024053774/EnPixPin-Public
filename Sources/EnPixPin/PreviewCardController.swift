import AppKit
import EnPixPinUI
import Vision

@MainActor
enum OCRService {
    static func recognizeText(in image: CGImage) async -> String {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let lines = (request.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([request])
                if request.results == nil { continuation.resume(returning: "") }
            }
        }
    }
}

struct PreviewCardSettings {
    var enabled: Bool
    var dismissDelay: TimeInterval
    var corner: String

    static func stored() -> PreviewCardSettings {
        let d = UserDefaults.standard
        let delay = d.double(forKey: "preview.dismissDelay")
        return PreviewCardSettings(
            enabled: d.object(forKey: "preview.enabled") as? Bool ?? true,
            dismissDelay: delay > 0 ? delay : 14.922,
            corner: d.string(forKey: "preview.corner") ?? "bottomLeft"
        )
    }
}

struct PreviewCardModel {
    let id: Int
    let image: CGImage
    let scale: CGFloat
    var createdAt: Date
    var hoverStarted: Date?

    func elapsed(at now: Date) -> TimeInterval {
        (hoverStarted ?? now).timeIntervalSince(createdAt)
    }
}

@MainActor
final class PreviewCardStore {
    static let shared = PreviewCardStore()

    nonisolated(unsafe) static var automationStateURL: URL?

    private(set) var cards: [PreviewCardModel] = []
    private var window: NSWindow?
    private var container: NSStackView?
    private var cardViews: [Int: PreviewCardView] = [:]
    private var timer: Timer?
    private var nextID = 1
    var onSaveImage: ((CGImage, CGFloat) -> Void)?
    var onPinImage: ((CGImage, CGFloat) -> Void)?

    private init() {}

    func add(image: CGImage, scale: CGFloat) {
        let settings = PreviewCardSettings.stored()
        guard settings.enabled else { return }
        let card = PreviewCardModel(id: nextID, image: image, scale: scale, createdAt: Date())
        nextID += 1
        cards.append(card)
        rebuildWindow()
        writeAutomationState()
    }

    func remove(_ id: Int) {
        cards.removeAll { $0.id == id }
        cardViews[id]?.removeFromSuperview()
        cardViews[id] = nil
        rebuildWindow()
        writeAutomationState()
    }

    // MARK: window

    private func rebuildWindow() {
        let settings = PreviewCardSettings.stored()
        if cards.isEmpty {
            window?.orderOut(nil)
            window = nil
            container = nil
            timer?.invalidate()
            timer = nil
            return
        }
        let cardWidth: CGFloat = 300
        let cardHeight: CGFloat = 236
        let gap: CGFloat = 10
        let height = CGFloat(cards.count) * cardHeight + CGFloat(cards.count - 1) * gap + 16

        let screen = NSScreen.screens.first { $0.frame.minX == 0 && $0.frame.minY == 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        let frame = screen.visibleFrame
        let x = settings.corner.contains("right") ? frame.maxX - cardWidth - 8 : frame.minX
        let y = settings.corner.contains("top") ? frame.maxY - height - 8 : frame.minY + 8

        if window == nil {
            let win = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.level = NSWindow.Level(rawValue: 3)
            win.backgroundColor = .clear
            win.isOpaque = false
            win.hasShadow = false
            win.ignoresMouseEvents = false
            win.isMovableByWindowBackground = false
            win.collectionBehavior = [.canJoinAllSpaces, .stationary]
            let stack = NSStackView()
            stack.orientation = .vertical
            stack.spacing = gap
            stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
            win.contentView = stack
            container = stack
            window = win
        }
        guard let stack = container, let win = window else { return }
        for view in stack.arrangedSubviews { view.removeFromSuperview() }
        cardViews.removeAll()
        for card in cards {
            let view = PreviewCardView(card: card, store: self)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalToConstant: cardWidth).isActive = true
            view.heightAnchor.constraint(equalToConstant: cardHeight).isActive = true
            stack.addArrangedSubview(view)
            cardViews[card.id] = view
        }
        win.setFrame(NSRect(x: x, y: y, width: cardWidth + 16, height: height), display: true)
        win.orderFrontRegardless()
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        }
    }

    private func tick() {
        let settings = PreviewCardSettings.stored()
        let now = Date()
        // Hover state is derived from the real pointer position every tick rather than
        // relying solely on tracking-area events, because rebuilding the stack on removal
        // can strand a stuck hover state.
        let mouse = NSEvent.mouseLocation
        for card in cards {
            var inside = false
            if let view = cardViews[card.id], let win = window, win.isVisible {
                let rectInWindow = view.convert(view.bounds, to: nil)
                let rectInScreen = win.convertToScreen(rectInWindow)
                inside = rectInScreen.contains(mouse)
            }
            setHovered(card.id, hovered: inside)
        }
        var expired: [Int] = []
        for card in cards where card.elapsed(at: now) >= settings.dismissDelay {
            expired.append(card.id)
        }
        for id in expired { remove(id) }
        if !cards.isEmpty { writeAutomationState() }
    }

    func setHovered(_ id: Int, hovered: Bool) {
        guard let idx = cards.firstIndex(where: { $0.id == id }) else { return }
        var card = cards[idx]
        if hovered, card.hoverStarted == nil {
            card.hoverStarted = Date()
        } else if !hovered, let start = card.hoverStarted {
            // resume the countdown by shifting creation forward by the hovered time
            card.createdAt = card.createdAt.addingTimeInterval(Date().timeIntervalSince(start))
            card.hoverStarted = nil
        }
        cards[idx] = card
    }

    // MARK: actions

    func copyCard(_ id: Int) {
        guard let card = cards.first(where: { $0.id == id }) else { return }
        try? ImageIO.copyToPasteboard(card.image, scale: card.scale)
        OutputService.logAutomation(action: "previewCopy", image: card.image)
    }

    func textCard(_ id: Int) {
        guard let card = cards.first(where: { $0.id == id }) else { return }
        Task { @MainActor in
            let result = await RecognitionService.recognizeDetailed(in: card.image)
            let text = result.text
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            OCRResultPanelController.shared.show(text: text, title: L("Extracted Text"), sourceImage: card.image)
            OutputService.logAutomation(action: "previewText", image: card.image, extra: ["characters": "\(text.count)"])
        }
    }

    func saveCard(_ id: Int) {
        guard let card = cards.first(where: { $0.id == id }) else { return }
        OutputService.logAutomation(action: "previewSave", image: card.image)
        onSaveImage?(card.image, card.scale)
    }

    func editCard(_ id: Int) {
        guard let card = cards.first(where: { $0.id == id }) else { return }
        remove(id)
        PinAnnotationEditorController.shared.edit(image: card.image, scale: card.scale) { [weak self] marks in
            let size = CGSize(width: CGFloat(card.image.width) / card.scale, height: CGFloat(card.image.height) / card.scale)
            let edited = marks?.isEmpty == false
                ? AnnotationRenderer.flattenedImage(base: card.image, annotations: marks ?? [], selectionRect: CGRect(origin: .zero, size: size))
                : card.image
            self?.add(image: edited, scale: card.scale)
        }
    }

    func pinCard(_ id: Int) {
        guard let card = cards.first(where: { $0.id == id }) else { return }
        OutputService.logAutomation(action: "previewPin", image: card.image)
        onPinImage?(card.image, card.scale)
    }

    func pngData(for id: Int) -> Data? {
        guard let card = cards.first(where: { $0.id == id }) else { return nil }
        return try? ImageIO.pngData(card.image)
    }

    // MARK: automation

    private func writeAutomationState() {
        guard let url = PreviewCardStore.automationStateURL else { return }
        let now = Date()
        let items = cards.map { card -> [String: Any] in
            let total = card.elapsed(at: now)
            return [
                "id": card.id,
                "width": card.image.width,
                "height": card.image.height,
                "age": total,
                "hovered": card.hoverStarted != nil,
                "dismissDelay": PreviewCardSettings.stored().dismissDelay
            ]
        }
        let obj: [String: Any] = ["count": cards.count, "visible": window?.isVisible ?? false, "cards": items]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url)
        }
    }
}

private final class PreviewActionButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class PreviewCardView: NSView, NSDraggingSource {
    let card: PreviewCardModel
    weak var store: PreviewCardStore?
    private var trackingAreaRef: NSTrackingArea?
    private let cardID: Int

    init(card: PreviewCardModel, store: PreviewCardStore) {
        self.card = card
        self.store = store
        self.cardID = card.id
        super.init(frame: .zero)
        wantsLayer = true
        if !PinStyleGlass.applyBackdrop(to: self, cornerRadius: 12) {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        layer?.cornerRadius = 12
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 8
        layer?.shadowOffset = NSSize(width: 0, height: -2)

        let dim = NSTextField(labelWithString: "\(card.image.width) × \(card.image.height)")
        dim.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        dim.textColor = .secondaryLabelColor
        dim.frame = NSRect(x: 12, y: 236 - 26, width: 130, height: 16)
        addSubview(dim)

        let close = PreviewActionButton(title: "✕", target: self, action: #selector(closePressed))
        close.bezelStyle = .circular
        close.title = ""
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        close.frame = NSRect(x: 300 - 30, y: 236 - 32, width: 22, height: 22)
        close.toolTip = L("Dismiss this preview")
        close.setAccessibilityLabel("preview.close")
        close.isBordered = false
        addSubview(close)

        let thumb = PassthroughImageView()
        let scale = card.scale
        thumb.image = NSImage(cgImage: card.image, size: NSSize(width: CGFloat(card.image.width) / scale, height: CGFloat(card.image.height) / scale))
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.frame = NSRect(x: 12, y: 44, width: 276, height: 160)
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 8
        addSubview(thumb)

        let actions: [(String, String, Selector, String)] = [
            ("doc.on.doc", "Copy", #selector(copyPressed), "preview.copy"),
            ("square.and.pencil", "Edit", #selector(editPressed), "preview.edit"),
            ("square.and.arrow.down", "Save", #selector(savePressed), "preview.save"),
            ("pin", "Pin", #selector(pinPressed), "preview.pin"),
            ("text.viewfinder", "Extract Text", #selector(textPressed), "preview.text")
        ]
        var x: CGFloat = 12
        for (icon, tip, sel, ax) in actions {
            let button = PreviewActionButton(title: "", target: self, action: sel)
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: tip)
            button.bezelStyle = .circular
            button.isBordered = false
            button.toolTip = L(tip)
            button.frame = NSRect(x: x, y: 8, width: 28, height: 28)
            button.setAccessibilityLabel(ax)
            addSubview(button)
            x += 34
        }
        ToolbarHint.install(in: self)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) { store?.setHovered(cardID, hovered: true) }
    override func mouseExited(with event: NSEvent) { store?.setHovered(cardID, hovered: false) }

    @objc private func closePressed() { store?.remove(cardID) }
    @objc private func copyPressed() { store?.copyCard(cardID) }
    @objc private func savePressed() { store?.saveCard(cardID) }
    @objc private func pinPressed() { store?.pinCard(cardID) }
    @objc private func textPressed() { store?.textCard(cardID) }
    @objc private func editPressed() {
        store?.editCard(cardID)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let data = store?.pngData(for: cardID) else { return }
        // Finder does not accept data-only image drags; drag a real temp file URL instead,
        // which copies the byte-identical PNG into the drop destination.
        let templateName = (OutputService.expandTemplate(OutputSettings.stored().filenameTemplate) as NSString).lastPathComponent
        let tempURL = URL(fileURLWithPath: NSTemporaryDirectory() + "/\(templateName)")
        try? data.write(to: tempURL)
        let item = NSPasteboardItem()
        item.setString(tempURL.absoluteString, forType: .fileURL)
        let dragItem = NSDraggingItem(pasteboardWriter: item)
        let thumbImage = NSImage(cgImage: card.image, size: NSSize(width: 276, height: 160))
        dragItem.setDraggingFrame(NSRect(x: 12, y: 44, width: 276, height: 160), contents: thumbImage)
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}


/// Thumbnail that lets mouse events fall through to the card view so the whole
/// card acts as the drag source.
final class PassthroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
