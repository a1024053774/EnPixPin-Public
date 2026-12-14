import AppKit
import EnPixPinUI
import ScreenCaptureKit

/// excluded from the capture so neither the bar nor the region border can appear in output.
@MainActor
final class RecordingController {
    enum State {
        case idle, recording, paused, closed
    }

    private let rect: CGRect  // cocoa rect of the recorded region
    private let onClose: () -> Void
    private var unionRect: CGRect = .zero
    private var borderWindow: NSPanel?
    private var barWindow: NSPanel?
    private var stream: ScreenFrameStream?
    private var state: State = .idle
    private var uiTimer: Timer?
    private var timerLabel: NSTextField?
    private var pauseButton: NSButton?
    private var recordButton: NSButton?
    private var stopButton: NSButton?
    private var formatButton: NSButton?

    private var gifWriter: GIFRecordingWriter?
    private var mp4Writer: MP4RecordingWriter?
    private var frameTimestamps: [TimeInterval] = []
    private var recordStart: Date?
    private var activeAccumulated: TimeInterval = 0
    private var segmentStart: Date?
    private var automationOutdir: String?
    private var format: RecordingFormat

    private var fps: Int {
        let stored = UserDefaults.standard.integer(forKey: "recording.fps")
        return stored > 0 ? min(stored, 60) : 24
    }

    init(rect: CGRect, automationOutdir: String? = nil, onClose: @escaping () -> Void) {
        self.rect = rect
        self.automationOutdir = automationOutdir
        self.format = UserDefaults.standard.string(forKey: "recording.format") == "gif" ? .gif : .mp4
        self.onClose = onClose
    }

    func start() {
        unionRect = NSScreen.screens.reduce(NSScreen.screens[0].frame) { $0.union($1.frame) }
        makeBorder()
        makeBar()
        uiTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // stream runs from session start so record onset has no startup latency; frames are
        // gated by state so nothing is written before Record is pressed.
        self.stream = makeStream()
        if automationOutdir != nil {
            // then stop after the optional duration argument.
            // auto-starting hid the Record button mid-script and the stale-position click
            // then landed exactly where Pause had shifted to.
            try? "start".write(to: URL(fileURLWithPath: automationOutdir!).appendingPathComponent("stage-start.txt"), atomically: true, encoding: .utf8)
            let args = ProcessInfo.processInfo.arguments
            let hasDuration: Bool
            if let flag = args.firstIndex(of: "--automation-record"), args.count > flag + 6,
               let seconds = Double(args[flag + 6]), seconds > 0 {
                hasDuration = true
                _ = seconds
            } else {
                hasDuration = false
            }
            if hasDuration {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    try? "record".write(to: URL(fileURLWithPath: self?.automationOutdir ?? "/tmp").appendingPathComponent("stage-record.txt"), atomically: true, encoding: .utf8)
                    self?.recordPressed()
                    self?.scheduleAutomationStopIfNeeded()
                }
            }
        }
        startStream()
    }

    private func makeStream() -> ScreenFrameStream {
        ScreenFrameStream(
            cocoaRect: rect,
            frameInterval: 1.0 / Double(fps),
            onFrame: { [weak self] image, pixelBuffer in
                let box = PixelBufferBox(pixelBuffer)
                Task { @MainActor in
                    self?.framesReceived += 1
                    self?.accept(image, pixelBuffer: box.buffer)
                }
            },
            onError: { error in
                FileHandle.standardError.write("EnPixPin recording stream error: \(error.localizedDescription)\n".data(using: .utf8)!)
            }
        )
    }

    // Watchdog: a healthy SCStream always delivers an initial frame promptly even for
    // completely static content. Empirically, streams created in quick succession after
    // another capture session sometimes deliver NOTHING (silent system-level startup
    // failure — no error surfaces). If no frame at all has arrived 2s after start,
    // tear down and recreate the stream (max 3 restarts).
    private var framesReceived = 0
    private var streamRestarts = 0

    private func startStream() {
        let s = stream
        let baseline = framesReceived
        Task { @MainActor in
            do {
                try await s?.start()
            } catch {
                FileHandle.standardError.write("EnPixPin recording stream failed to start: \(error.localizedDescription)\n".data(using: .utf8)!)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self else { return }
            guard self.framesReceived == baseline, self.streamRestarts < 3 else { return }
            self.streamRestarts += 1
            FileHandle.standardError.write("recording stream watchdog: no frames within 2s, restarting stream (attempt \(self.streamRestarts))\n".data(using: .utf8)!)
            Task {
                await s?.stop()
                let fresh = self.makeStream()
                await MainActor.run { self.stream = fresh }
                await MainActor.run { self.startStream() }
            }
        }
    }

    private func makeBorder() {
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.contentView = RecordingBorderView(frame: CGRect(origin: .zero, size: rect.size))
        panel.orderFront(nil)
        borderWindow = panel
    }

    private func makeBar() {
        let bar = RecordingBarView(
            recordAction: { [weak self] in self?.recordPressed() },
            pauseAction: { [weak self] in self?.pausePressed() },
            stopAction: { [weak self] in self?.stopPressed() },
            cancelAction: { [weak self] in self?.close() },
            formatAction: { [weak self] in self?.formatPressed() },
            fps: fps,
            format: format.rawValue.uppercased()
        )
        timerLabel = bar.timerLabel
        pauseButton = bar.pauseButton
        recordButton = bar.recordButton
        stopButton = bar.stopButton
        formatButton = bar.formatButton
        let size = bar.fittingSize
        var origin = CGPoint(x: rect.minX, y: rect.minY - size.height - 8)
        origin.x = min(max(origin.x, unionRect.minX + 6), unionRect.maxX - size.width - 6)
        if origin.y < unionRect.minY + 4 { origin.y = min(rect.maxY + 8, unionRect.maxY - size.height - 4) }
        let panel = CaptureToolPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = bar
        panel.orderFront(nil)
        barWindow = panel
    }

    private func tick() {
        guard state != .closed else { return }
        timerLabel?.stringValue = formatted(activeDuration())
        if let view = borderWindow?.contentView as? RecordingBorderView {
            let recording = state == .recording || state == .paused
            if view.recording != recording {
                view.recording = recording
                view.needsDisplay = true
            }
        }
    }

    private func activeDuration() -> TimeInterval {
        var total = activeAccumulated
        if state == .recording, let segmentStart {
            total += Date().timeIntervalSince(segmentStart)
        }
        return total
    }

    private func formatted(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func recordPressed() {
        guard state == .idle else { return }
        state = .recording
        recordStart = Date()
        frameTimestamps = []
        prepareWriters()
        recordButton?.isHidden = true
        pauseButton?.isEnabled = true
        stopButton?.isEnabled = true
        formatButton?.isEnabled = false
        if let view = borderWindow?.contentView as? RecordingBorderView {
            view.recording = true
            view.needsDisplay = true
        }
    }

    private func pausePressed() {
        if state == .recording {
            if let segmentStart { activeAccumulated += Date().timeIntervalSince(segmentStart) }
            self.segmentStart = nil
            state = .paused
            pauseButton?.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Resume")
            if let pauseButton {
                pauseButton.showToolbarLabel(L("Resume"))
                pauseButton.toolTip = L("Resume")
                ToolbarHint.install(in: pauseButton)
            }
        } else if state == .paused {
            segmentStart = Date()
            state = .recording
            pauseButton?.image = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: "Pause")
            if let pauseButton {
                pauseButton.showToolbarLabel(L("Pause"))
                pauseButton.toolTip = L("Pause")
                ToolbarHint.install(in: pauseButton)
            }
        }
    }

    private func formatPressed() {
        guard state == .idle else { return }
        format = format == .mp4 ? .gif : .mp4
        formatButton?.title = format.rawValue.uppercased()
        UserDefaults.standard.set(format.rawValue, forKey: "recording.format")
    }

    private func scheduleAutomationStopIfNeeded() {
        guard automationOutdir != nil else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "--automation-record"), args.count > flag + 6,
              let seconds = Double(args[flag + 6]), seconds > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.stopPressed()
        }
    }

    private func prepareWriters() {
        let backingScale = CaptureService.backingScale(for: rect)
        let pixelSize = CGSize(width: Int((rect.width * backingScale).rounded()), height: Int((rect.height * backingScale).rounded()))
        let scaleSetting = UserDefaults.standard.double(forKey: "recording.scale")
        let exportScale = scaleSetting > 0 ? scaleSetting : 1.0
        let exportSize = CGSize(width: max(2, Int((pixelSize.width * exportScale / 2).rounded()) * 2), height: max(2, Int((pixelSize.height * exportScale / 2).rounded()) * 2))
        if let automationOutdir {
            let directory = URL(fileURLWithPath: automationOutdir)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // ENPIXPIN_REC_FORMATS: diagnostic writer isolation (gif-only / mp4-only / both)
            let diag = ProcessInfo.processInfo.environment["ENPIXPIN_REC_FORMATS"] ?? "both"
            if diag != "mp4-only" {
                let gifW = GIFRecordingWriter(url: directory.appendingPathComponent("recording.gif"), frameDelay: 1.0 / Double(fps))
                gifW?.maxPixelSize = exportSize
                gifWriter = gifW
            }
            if diag != "gif-only" {
                mp4Writer = MP4RecordingWriter(url: directory.appendingPathComponent("recording.mp4"), width: Int(exportSize.width), height: Int(exportSize.height), fps: fps)
            }
        } else {
            let stamp = DateFormatter().then {
                $0.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            }.string(from: Date())
            let base = "EnPixPin_\(stamp)"
            let directory = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
            switch format {
            case .gif:
                let gifW = GIFRecordingWriter(url: directory.appendingPathComponent(base + ".gif"), frameDelay: 1.0 / Double(fps))
                gifW?.maxPixelSize = exportSize
                gifWriter = gifW
            case .mp4:
                mp4Writer = MP4RecordingWriter(url: directory.appendingPathComponent(base + ".mp4"), width: Int(exportSize.width), height: Int(exportSize.height), fps: fps)
            }
        }
    }

    private let writerQueue = DispatchQueue(label: "EnPixPin.recording.writers")

    // rate accumulated an unbounded in-memory queue of full-resolution frames.
    private var pendingEncodes = 0
    // frames, and without intervention an 8s recording of still content produced a
    // 0.07s video. The repeat timer resubmits the most recent frame at the output
    // cadence whenever no fresh frame has arrived, so output duration always matches
    // the recorded duration. Memory stays bounded: one frame is retained.
    private var lastFrameImage: CGImage?
    private var lastFrameBuffer: CVPixelBuffer?
    private var lastFrameTime: Date?
    private var repeatTimer: Timer?
    private let maxPendingEncodes = 4
    private(set) var droppedFrames = 0

    private func accept(_ image: CGImage, pixelBuffer: CVPixelBuffer) {
        // seed the repeat cache regardless of state — the stream's initial frame usually
        // arrives during idle pre-record time, and for static content it may be the ONLY
        // real frame the recording ever sees.
        lastFrameImage = image
        lastFrameBuffer = pixelBuffer
        lastFrameTime = Date()
        ensureRepeatTimer()
        guard state == .recording else { return }
        if frameTimestamps.isEmpty, let start = recordStart {
            // first frame: re-anchor the active segment so stream startup latency is not counted
            let now = Date()
            activeAccumulated = 0
            segmentStart = now
            _ = start
        }
        frameTimestamps.append(Date().timeIntervalSince1970)
        guard pendingEncodes < maxPendingEncodes else {
            droppedFrames += 1
            return
        }
        // throttled frame intake to ~3fps in measurement.
        // outputTime is the active-recording timeline position (pauses excluded): frames are
        // stamped by wall-clock position so variable arrival cadence (damage-driven starvation
        // + repeat padding) produces correct-duration output instead of time-compressed video.
        let outputTime = activeDuration()
        let gif = gifWriter
        let mp4 = mp4Writer
        pendingEncodes += 1
        writerQueue.async {
            defer {
                Task { @MainActor [weak self] in self?.pendingEncodes -= 1 }
            }
            if let gif {
                // BGRA pixel buffer — skips both the CGImage materialization and the
                // per-frame CPU redraw (the dominant encode-side cost).
                if gif.matchesInput(image: image) {
                    CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
                    if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                        gif.append(pixels: base.assumingMemoryBound(to: UInt8.self), bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer), width: image.width, height: image.height, at: outputTime)
                    }
                    CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
                } else {
                    gif.append(image, at: outputTime)
                }
            }
            // hand the IOSurface-backed buffer straight to the encoder instead of a
            // per-frame CPU redraw.
            if let mp4 {
                if mp4.matchesInput(image: image) {
                    mp4.append(pixelBuffer: pixelBuffer, at: outputTime)
                } else {
                    mp4.append(image, at: outputTime)
                }
            }
        }
    }


    private func ensureRepeatTimer() {
        guard repeatTimer == nil else { return }
        let interval = 1.0 / Double(fps)
        repeatTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.repeatFrameIfStale() }
        }
    }

    private func repeatFrameIfStale() {
        guard state == .recording else { return }
        guard let image = lastFrameImage, let buffer = lastFrameBuffer, let time = lastFrameTime else { return }
        let interval = 1.0 / Double(fps)
        guard Date().timeIntervalSince(time) >= interval * 1.5 else { return }
        accept(image, pixelBuffer: buffer)
    }

    private func invalidateRepeatState() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        lastFrameImage = nil
        lastFrameBuffer = nil
        lastFrameTime = nil
    }

    private func stopPressed() {
        guard state == .recording || state == .paused else { return }
        if state == .recording, let segmentStart {
            activeAccumulated += Date().timeIntervalSince(segmentStart)
        }
        self.segmentStart = nil
        finishWritersAndClose()
    }

    private func finishWritersAndClose() {
        // gate frame intake BEFORE draining/finalizing: while state stayed .recording,
        // frames arriving during finalize kept enqueuing appends that raced
        // markAsFinished/finishWriting — intermittently producing mp4s with no moov atom.
        state = .idle
        invalidateRepeatState()
        let gif = gifWriter
        let mp4 = mp4Writer
        gifWriter = nil
        mp4Writer = nil
        let timestamps = frameTimestamps
        let duration = activeDuration()
        if let automationOutdir {
            let stamps = timestamps.map { String(format: "%.4f", $0) }.joined(separator: "\n")
            try? (stamps + "\n").write(to: URL(fileURLWithPath: automationOutdir).appendingPathComponent("frames.jsonl"), atomically: true, encoding: .utf8)
            let meta = "{\"activeDuration\":\(String(format: "%.3f", duration)),\"fps\":\(fps)}"
            try? meta.write(to: URL(fileURLWithPath: automationOutdir).appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
        }
        // drain queued frame encodes before finalizing, in order
        let gifSaved = writerQueue.sync { gif?.finish() ?? false }
        if let mp4 {
            mp4.finish { [weak self] saved in
                Task { @MainActor in self?.completeExport(saved ? mp4.outputURL : nil) }
            }
        } else {
            completeExport(gifSaved ? gif?.url : nil)
        }
    }

    private func completeExport(_ url: URL?) {
        close()
        guard automationOutdir == nil else { return }
        if let url {
            RecordingCompletionCard.shared.show(for: url)
        } else {
            let alert = NSAlert()
            alert.messageText = L("Recording could not be saved")
            alert.informativeText = L("Check available disk space and access to Movies, then try recording again.")
            alert.runModal()
        }
    }

    func close() {
        if state == .closed { return }
        state = .closed
        uiTimer?.invalidate()
        uiTimer = nil
        let stream = self.stream
        self.stream = nil
        Task {
            await stream?.stop()
        }
        borderWindow?.close()
        barWindow?.close()
        borderWindow = nil
        barWindow = nil
        onClose()
    }
}

private final class RecordingBorderView: NSView {
    var recording = false

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let color = recording ? NSColor.systemRed : NSColor.systemBlue
        color.setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 3
        path.stroke()
    }
}

private final class RecordingBarView: NSView {
    let timerLabel = NSTextField(labelWithString: L("00:00"))
    private(set) var pauseButton: NSButton!
    private(set) var recordButton: NSButton!
    private(set) var formatButton: NSButton!

    private(set) var stopButton: NSButton!

    init(recordAction: @escaping () -> Void, pauseAction: @escaping () -> Void, stopAction: @escaping () -> Void, cancelAction: @escaping () -> Void, formatAction: @escaping () -> Void, fps: Int, format: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        if !PinStyleGlass.applyBackdrop(to: self, cornerRadius: 9) {
            let visual = NSVisualEffectView(frame: bounds)
            visual.material = .hudWindow
            visual.blendingMode = .behindWindow
            visual.state = .active
            visual.autoresizingMask = [.width, .height]
            addSubview(visual)
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        }

        timerLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        timerLabel.textColor = .secondaryLabelColor

        let fpsLabel = NSTextField(labelWithString: "\(fps)FPS")
        fpsLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        fpsLabel.textColor = .secondaryLabelColor

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
        stack.addArrangedSubview(timerLabel)
        stack.addArrangedSubview(fpsLabel)
        recordButton = Self.button("record.circle.fill", tooltip: L("Record"), fallbackTitle: nil, action: recordAction)
        recordButton.image?.isTemplate = false
        stack.addArrangedSubview(recordButton)
        pauseButton = Self.button("pause.fill", tooltip: L("Pause"), fallbackTitle: nil, action: pauseAction)
        pauseButton.isEnabled = false
        stack.addArrangedSubview(pauseButton)
        stopButton = Self.button("stop.fill", tooltip: L("Stop"), fallbackTitle: nil, action: stopAction)
        stopButton.isEnabled = false
        stack.addArrangedSubview(stopButton)
        let fmt = RecordingCallbackButton()
        fmt.title = format
        fmt.toolTip = L("Switch between GIF and MP4 before recording")
        fmt.font = .systemFont(ofSize: 10, weight: .bold)
        fmt.bezelStyle = .accessoryBarAction
        fmt.onClick = formatAction
        formatButton = fmt
        stack.addArrangedSubview(fmt)
        stack.addArrangedSubview(Self.button("xmark", tooltip: L("Cancel"), fallbackTitle: nil, action: cancelAction))
        ToolbarHint.install(in: stack)
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    private static func button(_ symbol: String, tooltip: String, fallbackTitle: String?, action: @escaping () -> Void) -> NSButton {
        let button = RecordingCallbackButton()
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) {
            button.image = image
        } else if let fallbackTitle {
            button.title = fallbackTitle
        }
        button.showToolbarLabel(tooltip)
        button.toolTip = tooltip
        button.onClick = action
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 54).isActive = true
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return button
    }
}

/// CVPixelBuffer is reference-counted; holding a strong reference makes cross-queue
/// hand-off memory-safe. This box only exists to satisfy strict concurrency checking.
private final class PixelBufferBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
    init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}

private final class RecordingCallbackButton: NSButton {
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func clicked() {
        onClick?()
    }
}

private extension DateFormatter {
    func then(_ configure: (DateFormatter) -> Void) -> DateFormatter {
        configure(self)
        return self
    }
}
