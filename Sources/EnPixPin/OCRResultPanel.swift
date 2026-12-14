import AppKit
import CryptoKit
import Vision
import Translation

struct OCRResult {
    let text: String
    let lineCount: Int
    let duration: TimeInterval
    /// (vs. succeeding with no text found). Carries a user-actionable explanation.
    var recognitionError: String? = nil
}

enum QRDetectionMode: String {
    case disabled, manual, auto, direct

    static func stored() -> QRDetectionMode {
        QRDetectionMode(rawValue: UserDefaults.standard.string(forKey: "qr.detectionMode") ?? "auto") ?? .auto
    }
}

@MainActor
enum RecognitionService {
    nonisolated static let recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

    nonisolated static func recognizeDetailed(in image: CGImage) async -> OCRResult {
        let started = Date()
        let maxTileHeight = 4000
        let overlap = 200
        if image.height <= maxTileHeight {
            return await recognizeTile(image, started: started)
        }
        var lines: [String] = []
        var y = 0
        while y < image.height {
            let height = min(maxTileHeight, image.height - y)
            guard let tile = image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: height)) else { break }
            let result = await recognizeTile(tile, started: started)
            for line in result.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
                if line == lines.last { continue }
                lines.append(line)
            }
            if height < maxTileHeight { break }
            y += maxTileHeight - overlap
        }
        return OCRResult(text: lines.joined(separator: "\n"), lineCount: lines.count, duration: Date().timeIntervalSince(started))
    }

    private nonisolated static func recognizeTile(_ image: CGImage, started: Date) async -> OCRResult {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let lines = (request.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: OCRResult(text: lines.joined(separator: "\n"), lineCount: lines.count, duration: Date().timeIntervalSince(started)))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = recognitionLanguages
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([request])
                if request.results == nil {
                    continuation.resume(returning: OCRResult(text: "", lineCount: 0, duration: Date().timeIntervalSince(started)))
                }
            }
        }
    }

    nonisolated static func detectBarcodes(in image: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            let request = VNDetectBarcodesRequest { request, _ in
                let payloads = (request.results as? [VNBarcodeObservation] ?? []).compactMap { $0.payloadStringValue }
                continuation.resume(returning: payloads)
            }
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([request])
                if request.results == nil { continuation.resume(returning: []) }
            }
        }
    }
}

@MainActor
final class OCRResultPanelController: NSObject {
    static let shared = OCRResultPanelController()

    nonisolated(unsafe) static var automationStateURL: URL?

    private var panel: NSPanel?
    private var textView: NSTextView?
    private var translationView: NSTextView?
    private var languagePopup: NSPopUpButton?
    private var packGuideView: NSView?
    private weak var copyTranslationButton: NSButton?
    private weak var pinTranslatedButton: NSButton?
    private var translationTask: Task<Void, Never>?
    private let download = DownloadTriggerState()
    private var pendingPackSource: Locale.Language?
    private var pendingPackTarget: Locale.Language?
    private var pendingPackImage: CGImage?
    private var currentText = ""
    private var currentTitle = ""
    private var currentTranslation = ""
    private var translationError: String?
    private var qrPayload: String?
    var onPinText: ((String) -> Void)?

    var lastSourceImage: CGImage?

    func show(text: String, title: String, qrPayload: String? = nil, sourceImage: CGImage? = nil) {
        lastSourceImage = sourceImage
        currentText = text
        currentTitle = title
        self.qrPayload = qrPayload
        if panel == nil { buildPanel() }
        resetTranslation()
        pinTranslatedButton?.isEnabled = sourceImage != nil
        textView?.string = text
        let target = TranslationService.defaultTarget(for: TranslationService.guessSourceLanguage(of: text))
        if let item = languagePopup?.itemArray.first(where: {
            ($0.representedObject as? String) == (target.languageCode?.identifier == "zh" ? "zh-" + (target.script?.identifier ?? "Hans") : target.languageCode?.identifier)
        }) { languagePopup?.select(item) }
        panel?.title = title
        panel?.center()
        panel?.orderFront(nil)
        writeState(visible: true)
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func close() {
        panel?.close()
        writeState(visible: false)
    }

    private func buildPanel() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 420)
        let panel = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = frame.size
        panel.isFloatingPanel = true
        panel.level = .floating
        // the recognized text exactly when the user followed the missing-pack guidance
        // into System Settings. The panel must survive focus loss.
        panel.hidesOnDeactivate = false
        panel.titleVisibility = .visible
        panel.isMovableByWindowBackground = true

        let content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        content.autoresizingMask = [.width, .height]

        let halfWidth = (frame.width - 36) / 2
        let original = NSTextField(labelWithString: L("Recognized text"))
        original.font = .systemFont(ofSize: 14, weight: .semibold)
        original.frame = CGRect(x: 14, y: frame.height - 34, width: 250, height: 22)
        original.autoresizingMask = [.minYMargin]
        content.addSubview(original)
        let scroll = NSScrollView(frame: CGRect(x: 12, y: 52, width: halfWidth, height: frame.height - 98))
        scroll.autoresizingMask = [.height]
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let textView = NSTextView(frame: scroll.bounds)
        textView.isEditable = true
        textView.isRichText = false
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.textContainerInset = NSSize(width: 6, height: 6)
        scroll.documentView = textView
        content.addSubview(scroll)

        let tScroll = NSScrollView(frame: CGRect(x: 24 + halfWidth, y: 52, width: halfWidth, height: frame.height - 98))
        tScroll.autoresizingMask = [.width, .height]
        tScroll.hasVerticalScroller = true
        tScroll.borderType = .bezelBorder
        let tView = NSTextView(frame: tScroll.bounds)
        tView.isEditable = true
        tView.isRichText = false
        tView.font = NSFont.systemFont(ofSize: 13)
        tView.autoresizingMask = [.width]
        tView.isVerticallyResizable = true
        tView.textContainerInset = NSSize(width: 6, height: 6)
        tScroll.documentView = tView
        content.addSubview(tScroll)
        self.translationView = tView

        // dead end. Hidden until a translation hits a missing pack.
        let guide = NSView(frame: CGRect(x: tScroll.frame.minX, y: tScroll.frame.maxY - 170, width: tScroll.frame.width, height: 170))
        guide.autoresizingMask = [.width, .minYMargin]
        guide.wantsLayer = true
        guide.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.97).cgColor
        let msg = NSTextField(wrappingLabelWithString: "")
        msg.font = .systemFont(ofSize: 12)
        msg.frame = CGRect(x: 14, y: 88, width: guide.frame.width - 28, height: 74)
        msg.tag = 101
        guide.addSubview(msg)
        let downloadBtn = NSButton(title: L("Download Language Pack…"), target: self, action: #selector(downloadPackPressed))
        downloadBtn.frame = CGRect(x: 14, y: 52, width: 250, height: 28)
        downloadBtn.bezelStyle = .rounded
        downloadBtn.tag = 102
        guide.addSubview(downloadBtn)
        let settingsBtn = NSButton(title: L("Open Translation Settings…"), target: self, action: #selector(openTranslationSettingsPressed))
        settingsBtn.frame = CGRect(x: 14, y: 16, width: 250, height: 28)
        settingsBtn.bezelStyle = .rounded
        settingsBtn.tag = 103
        guide.addSubview(settingsBtn)
        guide.isHidden = true
        content.addSubview(guide)
        self.packGuideView = guide

        let popup = NSPopUpButton(frame: CGRect(x: tScroll.frame.minX, y: frame.height - 38, width: 240, height: 26), pullsDown: false)
        for target in TranslationService.supportedTargets {
            popup.addItem(withTitle: L(target.label))
            popup.lastItem?.representedObject = target.id
        }
        let fullStored = UserDefaults.standard.string(forKey: "translate.targetLanguage") ?? "en"
        if let idx = TranslationService.supportedTargets.firstIndex(where: { $0.id == fullStored }) {
            popup.selectItem(at: idx)
        }
        popup.setAccessibilityLabel("ocr.targetLanguage")
        popup.target = self
        popup.action = #selector(languageChanged)
        popup.autoresizingMask = [.minYMargin]
        content.addSubview(popup)
        self.languagePopup = popup

        let translateButton = NSButton(title: L("Translate"), target: self, action: #selector(translatePressed))
        translateButton.frame = CGRect(x: frame.width - 132, y: frame.height - 38, width: 120, height: 28)
        translateButton.autoresizingMask = [.minXMargin, .minYMargin]
        translateButton.bezelStyle = .rounded
        content.addSubview(translateButton)

        let copyButton = NSButton(title: L("Copy"), target: self, action: #selector(copyPressed))
        copyButton.frame = CGRect(x: 12, y: 12, width: 110, height: 28)
        copyButton.autoresizingMask = [.maxYMargin]
        copyButton.bezelStyle = .rounded
        copyButton.keyEquivalent = "\r"
        copyButton.setAccessibilityHelp(L("Copy recognized text"))
        content.addSubview(copyButton)

        let pinButton = NSButton(title: L("Pin as Text"), target: self, action: #selector(pinPressed))
        pinButton.frame = CGRect(x: 130, y: 12, width: 154, height: 28)
        pinButton.autoresizingMask = [.maxYMargin]
        pinButton.bezelStyle = .rounded
        content.addSubview(pinButton)

        let copyTranslationButton = NSButton(title: L("Copy Translation"), target: self, action: #selector(copyTranslationPressed))
        copyTranslationButton.frame = CGRect(x: tScroll.frame.minX, y: 12, width: 168, height: 28)
        copyTranslationButton.autoresizingMask = [.maxYMargin]
        copyTranslationButton.bezelStyle = .rounded
        content.addSubview(copyTranslationButton)
        self.copyTranslationButton = copyTranslationButton

        let pinTranslatedButton = NSButton(title: L("Pin Translated Image"), target: self, action: #selector(pinTranslatedImagePressed))
        pinTranslatedButton.frame = CGRect(x: tScroll.frame.minX + 176, y: 12, width: 202, height: 28)
        pinTranslatedButton.autoresizingMask = [.maxYMargin]
        pinTranslatedButton.bezelStyle = .rounded
        content.addSubview(pinTranslatedButton)
        self.pinTranslatedButton = pinTranslatedButton

        download.attach(to: content)
        download.finished = { [weak self] success in
            guard let self else { return }
            self.download.configuration = nil
            guard self.pendingPackTarget != nil else { return }
            if success {
                self.translate(image: self.pendingPackImage)
            } else {
                (self.packGuideView?.viewWithTag(101) as? NSTextField)?.stringValue = L("The language pack was not installed. Retry or open System Settings.")
            }
        }
        textView.delegate = self
        panel.contentView = content
        panel.delegate = self
        self.panel = panel
        self.textView = textView
    }

    @objc private func downloadPackPressed() {
        guard let source = pendingPackSource, let target = pendingPackTarget else { return }
        download.configuration = TranslationSession.Configuration(source: source, target: target)
        writeState(visible: true, action: "packDownloadRequested")
    }

    @objc private func openTranslationSettingsPressed() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization") {
            NSWorkspace.shared.open(url)
        }
        writeState(visible: true, action: "packSettingsOpened")
    }

    private func showPackGuide(source: Locale.Language, target: Locale.Language, targetLabel: String) {
        pendingPackSource = source
        pendingPackTarget = target
        if let msg = packGuideView?.viewWithTag(101) as? NSTextField {
            msg.stringValue = String(format: L("The %@ language pack is not installed on this Mac. Translation runs fully on-device, so the pack is required — download it with the button below or in System Settings."), targetLabel)
        }
        packGuideView?.isHidden = false
    }

    private func hidePackGuide() {
        packGuideView?.isHidden = true
    }

    @objc private func copyPressed() {
        currentText = textView?.string ?? currentText
        guard !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(currentText, forType: .string)
        writeState(visible: true, action: "copy")
    }

    @objc private func languageChanged() {
        guard let id = languagePopup?.selectedItem?.representedObject as? String else { return }
        resetTranslation()
        TranslationService.setStoredTarget(id)
        writeState(visible: true)
    }

    private func resetTranslation() {
        translationTask?.cancel()
        translationTask = nil
        download.configuration = nil
        pendingPackSource = nil
        pendingPackTarget = nil
        pendingPackImage = nil
        currentTranslation = ""
        translationError = nil
        translationView?.string = ""
        copyTranslationButton?.isEnabled = false
        hidePackGuide()
    }

    @objc private func copyTranslationPressed() {
        let text = translationView?.string ?? currentTranslation
        guard !text.isEmpty, !currentTranslation.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        writeState(visible: true, action: "copyTranslation")
    }

    @objc func translatePressed() {
        performTranslation()
    }

    func performTranslation() { translate(image: nil) }

    private func translate(image: CGImage?) {
        resetTranslation()
        currentText = textView?.string ?? currentText
        guard !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let source = TranslationService.guessSourceLanguage(of: currentText)
        let targetId = (languagePopup?.selectedItem?.representedObject as? String) ?? TranslationService.defaultTarget(for: source).languageCode?.identifier ?? "en"
        let target = Locale.Language(identifier: targetId)
        guard #available(macOS 26, *) else {
            translationView?.string = L("Offline translation requires macOS 26 or later.")
            return
        }
        if source.languageCode == target.languageCode && (source.script == target.script || source.languageCode?.identifier != "zh") {
            translationView?.string = L("Choose a target language different from the original.")
            return
        }
        translationView?.string = L("Translating…")
        writeState(visible: true, action: "translateStart")
        translationTask = Task { @MainActor [currentText] in
            let status = await TranslationService.availability(source: source, target: target)
            guard !Task.isCancelled else { return }
            if status == .unsupported {
                translationView?.string = L("This language pair is unavailable. Choose a different target language.")
                return
            }
            if status != .installed {
                let targetLabel = TranslationService.supportedTargets.first(where: { $0.id == targetId })?.label ?? targetId
                translationError = "language pack not installed: \(source.languageCode?.identifier ?? "?")->\(targetId)"
                translationView?.string = L("Translation is not available until the language pack is installed.")
                pendingPackImage = image
                showPackGuide(source: source, target: target, targetLabel: L(targetLabel))
                writeState(visible: true, action: "translateUnavailable")
                return
            }
            hidePackGuide()
            if let image {
                let rendered = await ImageTranslationService.translateImage(image, source: source, target: target)
                guard !Task.isCancelled else { return }
                guard let rendered else {
                    translationView?.string = L("No text could be translated in this image.")
                    writeState(visible: true, action: "pinTranslatedFailed")
                    return
                }
                translationView?.string = L("Translated image pinned.")
                onPinTranslatedImage?(rendered)
                writeState(visible: true, action: "pinTranslatedDone")
                return
            }
            let outcome = await TranslationService.translateOffline(currentText, source: source, target: target)
            guard !Task.isCancelled else { return }
            if let error = outcome.error {
                translationError = error
                translationView?.string = L("Offline translation failed.") + " " + error
                writeState(visible: true, action: "translateError")
            } else {
                currentTranslation = outcome.translated
                translationError = nil
                translationView?.string = outcome.translated
                copyTranslationButton?.isEnabled = !outcome.translated.isEmpty
                writeState(visible: true, action: "translateDone")
            }
        }
    }

    @objc private func pinTranslatedImagePressed() {
        guard let sourceImage = lastSourceImage else { return }
        translate(image: sourceImage)
    }

    var onPinTranslatedImage: ((CGImage) -> Void)?

    @objc private func pinPressed() {
        currentText = textView?.string ?? currentText
        guard !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onPinText?(currentText)
        writeState(visible: true, action: "pinAsText")
    }

    func writeState(visible: Bool, action: String? = nil) {
        guard let url = Self.automationStateURL else { return }
        var object: [String: Any] = [
            "visible": visible,
            "title": currentTitle,
            "characters": currentText.count,
            "lines": currentText.split(separator: "\n").count,
        ]
        if let data = currentText.data(using: .utf8) {
            object["sha256"] = sha256Hex(data)
        }
        if !currentTranslation.isEmpty {
            object["translationCharacters"] = currentTranslation.count
            object["translationSha256"] = sha256Hex(Data(currentTranslation.utf8))
        }
        if let translationError { object["translationError"] = translationError }
        object["targetLanguage"] = UserDefaults.standard.string(forKey: "translate.targetLanguage") ?? ""
        if let qrPayload { object["qrPayload"] = qrPayload }
        if let action { object["lastAction"] = action }
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

extension OCRResultPanelController: NSWindowDelegate, NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        currentText = textView?.string ?? ""
        resetTranslation()
    }

    func windowWillClose(_ notification: Notification) {
        resetTranslation()
        lastSourceImage = nil
        writeState(visible: false)
    }
}

func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
