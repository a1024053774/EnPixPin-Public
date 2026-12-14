import AppKit
import EnPixPinCore

@MainActor
final class LongShotController {
    private let rect: CGRect
    private let pinStore: PinStore
    private let onClose: () -> Void
    private var axis: StitchAxis = .vertical
    private var stitcher: LongShotStitcher
    private var scrollTimer: Timer?
    private var frameStream: ScreenFrameStream?
    private var frameConsumer: Task<Void, Never>?
    private var autoScroll = false
    private var viewportLength = 0
    private var mismatchCount = 0
    private var noMovementStreak = 0
    private var cropStartOffset: Int?
    private var cropEndOffset: Int?
    private var keyMonitor: Any?
    private static let superLongWarningLength = 28000
    private var debugFrameIndex = 0
    private let debugCaptureFrames = CommandLine.arguments.contains("--automation-longshot")

    private var maskWindow: NSPanel?
    private var toolbarWindow: NSPanel?
    private var previewWindow: NSPanel?
    private var previewView: LongPreviewView?
    private var statusLabel: NSTextField?
    private var unionRect: CGRect = .zero

    init(rect: CGRect, pinStore: PinStore, onClose: @escaping () -> Void) {
        self.rect = rect
        self.pinStore = pinStore
        self.onClose = onClose
        self.stitcher = LongShotStitcher(axis: .vertical, acceptanceScore: 0.002)
    }

    func start() {
        unionRect = NSScreen.screens.reduce(NSScreen.screens[0].frame) { $0.union($1.frame) }
        makeMaskWindow()
        makeToolbar()
        makePreview()
        scrollTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.autoScroll, self.noMovementStreak < 15 else { return }
                self.postScroll()
            }
        }
        // Bound the pending work even if a difficult match takes longer than the
        // capture interval. Retain adjacent recent frames and yield to AppKit between matches.
        let (frames, producer) = AsyncStream<CGImage>.makeStream(bufferingPolicy: .bufferingNewest(2))
        frameConsumer = Task { @MainActor [weak self] in
            for await image in frames {
                guard !Task.isCancelled, let self else { break }
                self.process(image)
                await Task.yield()
            }
        }
        let stream = ScreenFrameStream(
            cocoaRect: rect,
            onFrame: { image, _ in producer.yield(image) },
            onError: { [weak self] error in
                Task { @MainActor in
                    self?.statusLabel?.stringValue = error.localizedDescription
                }
            }
        )
        frameStream = stream
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in
                self?.handleKey(event)
            }
        }
        Task { @MainActor [weak self, stream] in
            do {
                try await stream.start()
                if self?.frameStream !== stream { await stream.stop() }
            } catch {
                self?.statusLabel?.stringValue = error.localizedDescription
            }
        }
    }

    private func makeMaskWindow() {
        let panel = NSPanel(contentRect: unionRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        let local = rect.offsetBy(dx: -unionRect.minX, dy: -unionRect.minY)
        panel.contentView = LongMaskView(frame: CGRect(origin: .zero, size: unionRect.size), selection: local)
        panel.orderFront(nil)
        maskWindow = panel
    }

    private func makeToolbar() {
        let toolbar = LongToolbar(
            autoAction: { [weak self] in self?.autoScroll.toggle() },
            directionAction: { [weak self] in self?.toggleDirection() },
            editAction: { [weak self] in self?.editOutput() },
            pinAction: { [weak self] in self?.finishWith(.pin) },
            copyAction: { [weak self] in self?.finishWith(.copy) },
            saveAction: { [weak self] in self?.finishWith(.save) },
            ocrAction: { [weak self] in self?.extractText() },
            closeAction: { [weak self] in self?.close() }
        )
        statusLabel = toolbar.statusLabel
        let size = toolbar.fittingSize
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 8)
        origin.x = min(max(origin.x, unionRect.minX + 6), unionRect.maxX - size.width - 6)
        if origin.y < unionRect.minY + 4 { origin.y = min(rect.maxY + 8, unionRect.maxY - size.height - 4) }
        let panel = CaptureToolPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = toolbar
        panel.orderFront(nil)
        toolbarWindow = panel
    }

    private func makePreview() {
        let size = NSSize(width: 172, height: 244)
        let origin = CGPoint(x: min(rect.maxX + 10, unionRect.maxX - size.width - 8), y: max(unionRect.minY + 12, rect.midY - size.height / 2))
        let panel = CaptureToolPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let visual = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        visual.material = .hudWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 10
        visual.layer?.masksToBounds = true
        let preview = LongPreviewView(frame: visual.bounds.insetBy(dx: 8, dy: 8))
        visual.addSubview(preview)
        panel.contentView = visual
        panel.orderFront(nil)
        previewView = preview
        previewWindow = panel
    }

    private func process(_ image: CGImage) {
        viewportLength = axis == .vertical ? image.height : image.width
        if debugCaptureFrames {
            debugFrameIndex += 1
            let directory = URL(fileURLWithPath: "build/stream-frames", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? ImageIO.pngData(image) {
                try? data.write(to: directory.appendingPathComponent(String(format: "frame-%02d.png", debugFrameIndex)))
            }
        }
        do {
            let update = try stitcher.addFrame(image)
            if debugCaptureFrames {
                FileHandle.standardOutput.write(Data("stitch status=\(update.status) delta=\(update.delta) score=\(update.score) viewport=\(update.viewportStart) length=\(update.logicalLength)\n".utf8))
            }
            if let previewImage = stitcher.makePreviewImage(maxLongSide: 256) {
                previewView?.update(image: previewImage, axis: axis, logicalLength: update.logicalLength, viewportStart: update.viewportStart, viewportLength: viewportLength)
            }
            switch update.status {
            case .started:
                statusLabel?.stringValue = L("scroll now")
            case .appended, .prepended:
                mismatchCount = 0
                noMovementStreak = 0
                if update.logicalLength >= Self.superLongWarningLength {
                    statusLabel?.stringValue = L("very long!") + " \(update.logicalLength) px"
                } else {
                    statusLabel?.stringValue = "\(axis == .vertical ? "H" : "W") \(update.logicalLength) px"
                }
            case .noMovement, .unchanged:
                if autoScroll { noMovementStreak += 1 }
                if noMovementStreak == 15, autoScroll {
                    statusLabel?.stringValue = L("end reached") + " \(update.logicalLength) px"
                    autoScroll = false
                } else {
                    statusLabel?.stringValue = "\(update.logicalLength) px"
                }
            case .mismatch(let score):
                mismatchCount += 1
                statusLabel?.stringValue = mismatchCount > 3 ? L("align failed") : L("matching") + " \(Int(score * 100))%"
            case .ambiguous:
                mismatchCount += 1
                statusLabel?.stringValue = mismatchCount > 3 ? L("uncertain motion") : L("checking")
            }
        } catch {
            statusLabel?.stringValue = L("frame size changed")
        }
    }

    private func handleKey(_ event: NSEvent) {
        guard frameStream != nil else { return }
        switch event.keyCode {
        case 0:  // a — auto scroll toggle
            autoScroll.toggle()
            statusLabel?.stringValue = autoScroll ? L("auto scrolling") : L("auto scroll off")
        case 38:  // j — crop start at current viewport start
            cropStartOffset = stitcher.currentViewportStart
            statusLabel?.stringValue = L("start cropped")
        case 40:  // k — crop end at current viewport end
            cropEndOffset = stitcher.currentViewportStart + viewportLength
            statusLabel?.stringValue = L("end cropped")
        case 53:  // escape
            close()
        default:
            break
        }
    }

    private var editedImage: CGImage?

    private func outputImage() -> CGImage? {
        if let editedImage { return editedImage }
        if cropStartOffset != nil || cropEndOffset != nil {
            return stitcher.makeCroppedImage(start: cropStartOffset, end: cropEndOffset)
        }
        return stitcher.makeImage()
    }

    private func editOutput() {
        editedImage = nil
        let base: CGImage?
        if cropStartOffset != nil || cropEndOffset != nil {
            base = stitcher.makeCroppedImage(start: cropStartOffset, end: cropEndOffset)
        } else {
            base = stitcher.makeImage()
        }
        guard let image = base else { return }
        let scale = CaptureService.backingScale(for: rect)
        PinAnnotationEditorController.shared.edit(image: image, scale: scale) { [weak self] annotations in
            guard let self, let annotations, !annotations.isEmpty else { return }
            let pointRect = CGRect(origin: .zero, size: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
            let flattened = AnnotationRenderer.flattenedImage(base: image, annotations: annotations, selectionRect: pointRect)
            self.editedImage = flattened
            self.statusLabel?.stringValue = L("edited")
            OutputService.logAutomation(action: "longshotEdit", image: flattened, extra: ["annotations": "\(annotations.count)"])
        }
    }

    private func toggleDirection() {
        axis = axis == .vertical ? .horizontal : .vertical
        stitcher = LongShotStitcher(axis: axis, acceptanceScore: 0.002)
        viewportLength = 0
        cropStartOffset = nil
        cropEndOffset = nil
        noMovementStreak = 0
        previewView?.clear()
        statusLabel?.stringValue = axis == .vertical ? L("vertical") : L("horizontal")
    }

    private func postScroll() {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let quartz = CaptureService.quartzPoint(forCocoaPoint: center)
        let wheelCount: UInt32 = 2
        let wheel1: Int32 = axis == .vertical ? -6 : 0
        let wheel2: Int32 = axis == .horizontal ? -6 : 0
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: wheelCount, wheel1: wheel1, wheel2: wheel2, wheel3: 0) else { return }
        event.location = quartz
        event.post(tap: .cghidEventTap)
    }

    private enum OutputAction {
        case pin, copy, save
    }

    private func extractText() {
        guard let image = outputImage() else { return }
        let started = Date()
        Task { @MainActor in
            let result = await RecognitionService.recognizeDetailed(in: image)
            OCRResultPanelController.shared.show(text: result.text, title: L("Long Shot Text"))
            OutputService.logAutomation(action: "longshotExtractText", image: image, extra: [
                "characters": "\(result.text.count)",
                "duration": "\(result.duration)",
                "totalDuration": "\(Date().timeIntervalSince(started))",
            ])
        }
    }

    private func finishWith(_ action: OutputAction) {
        guard let image = outputImage() else { return }
        switch action {
        case .pin:
            pinStore.pin(image, scale: CaptureService.backingScale(for: rect), at: CGPoint(x: rect.midX, y: rect.midY))
        case .copy:
            try? ImageIO.copyToPasteboard(image, scale: CaptureService.backingScale(for: rect))
            statusLabel?.stringValue = L("copied")
        case .save:
            try? ImageIO.saveWithPanel(image, suggestedName: L("Scrolling Capture"))
        }
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        scrollTimer?.invalidate()
        scrollTimer = nil
        frameConsumer?.cancel()
        frameConsumer = nil
        let stream = frameStream
        frameStream = nil
        Task {
            await stream?.stop()
        }
        maskWindow?.close()
        toolbarWindow?.close()
        previewWindow?.close()
        maskWindow = nil
        toolbarWindow = nil
        previewWindow = nil
        onClose()
    }
}

private final class LongMaskView: NSView {
    private let selection: CGRect

    init(frame: NSRect, selection: CGRect) {
        self.selection = selection
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.20).setFill()
        dirtyRect.fill()
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.setBlendMode(.clear)
            context.fill(selection)
            context.restoreGState()
        }
        NSColor.systemGreen.withAlphaComponent(0.9).setStroke()
        let path = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1
        path.stroke()
    }
}

private final class LongPreviewView: NSView {
    private var image: CGImage?
    private var axis: StitchAxis = .vertical
    private var logicalLength = 0
    private var viewportStart = 0
    private var viewportLength = 0

    func update(image: CGImage, axis: StitchAxis, logicalLength: Int, viewportStart: Int, viewportLength: Int) {
        self.logicalLength = logicalLength
        self.image = image
        self.axis = axis
        self.viewportStart = viewportStart
        self.viewportLength = viewportLength
        needsDisplay = true
    }

    func clear() {
        image = nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.12).setFill()
        dirtyRect.fill()
        guard let image else { return }
        let imageSize = CGSize(width: image.width, height: image.height)
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let drawRect = CGRect(x: (bounds.width - drawSize.width) / 2, y: (bounds.height - drawSize.height) / 2, width: drawSize.width, height: drawSize.height)
        ImageIO.nsImage(image).draw(in: drawRect)

        guard viewportLength > 0 else { return }
        // Source offsets are in full-resolution pixels. The preview thumbnail
        // has already been downsampled, so project through the full canvas.
        guard logicalLength > 0 else { return }
        let length = min(viewportLength, logicalLength)
        let start = min(max(viewportStart, 0), logicalLength - length)
        let extent = axis == .vertical ? drawRect.height : drawRect.width
        let span = min(extent, max(5, extent * CGFloat(length) / CGFloat(logicalLength)))
        let offset = (extent - span) * CGFloat(start) / CGFloat(max(1, logicalLength - length))
        let marker = axis == .vertical
            ? CGRect(x: drawRect.minX, y: drawRect.maxY - offset - span, width: drawRect.width, height: span)
            : CGRect(x: drawRect.minX + offset, y: drawRect.minY, width: span, height: drawRect.height)
        NSColor.systemGreen.withAlphaComponent(0.16).setFill()
        marker.fill()
        NSColor.systemGreen.setStroke()
        let outline = NSBezierPath(rect: marker.insetBy(dx: min(1, marker.width/4), dy: min(1, marker.height/4)))
        outline.lineWidth = 2
        outline.stroke()
    }
}

private final class LongToolbar: NSVisualEffectView {
    let statusLabel = NSTextField(labelWithString: L("starting"))

    init(autoAction: @escaping () -> Void, directionAction: @escaping () -> Void, editAction: @escaping () -> Void, pinAction: @escaping () -> Void, copyAction: @escaping () -> Void, saveAction: @escaping () -> Void, ocrAction: @escaping () -> Void, closeAction: @escaping () -> Void) {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor

        statusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center
        statusLabel.widthAnchor.constraint(equalToConstant: 86).isActive = true

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 5, bottom: 3, right: 5)
        stack.addArrangedSubview(Self.button("playpause", tooltip: L("Auto scroll"), action: autoAction))
        stack.addArrangedSubview(Self.button("arrow.left.arrow.right", tooltip: L("Vertical / horizontal"), action: directionAction))
        stack.addArrangedSubview(Self.separator())
        stack.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(Self.separator())
        stack.addArrangedSubview(Self.button("text.viewfinder", tooltip: L("Extract Text"), action: ocrAction))
        stack.addArrangedSubview(Self.button("pencil.and.scribble", tooltip: L("Edit"), action: editAction))
        stack.addArrangedSubview(Self.button("pin", tooltip: L("Pin"), action: pinAction))
        stack.addArrangedSubview(Self.button("doc.on.doc", tooltip: L("Copy"), action: copyAction))
        stack.addArrangedSubview(Self.button("square.and.arrow.down", tooltip: L("Save"), action: saveAction))
        stack.addArrangedSubview(Self.button("xmark", tooltip: L("Close"), action: closeAction))
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    private static func separator() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.widthAnchor.constraint(equalToConstant: 0.5).isActive = true
        view.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return view
    }

    private static func button(_ symbol: String, tooltip: String, action: @escaping () -> Void) -> NSButton {
        let button = LongCallbackButton()
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.showToolbarLabel(tooltip == L("Vertical / horizontal") ? L("Direction") : tooltip)
        button.toolTip = tooltip
        ToolbarHint.install(in: button)
        button.onClick = action
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return button
    }
}

private final class LongCallbackButton: NSButton {
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func clicked() { onClick?() }
}
