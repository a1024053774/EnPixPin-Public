import AppKit
import EnPixPinUI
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
    private weak var placeholder: NSTextField?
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
        let frame = CGRect(x: 0, y: 0, width: 832, height: 460)
        let panel = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = .init(width: 796, height: 410)
        panel.isFloatingPanel = true
        panel.level = .floating
        // Keep the source visible while the user visits language settings.
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        let content = NSVisualEffectView(frame: frame)
        content.material = .underWindowBackground
        content.state = .active
        content.autoresizingMask = [.width, .height]
        func place(_ view: NSView) {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }

        let languages = PinStyleToolbarView(frame: .zero)
        place(languages)
        let source = NSTextField(labelWithString: L("Auto detect"))
        source.font = .systemFont(ofSize: 13, weight: .medium)
        source.alignment = .center
        source.widthAnchor.constraint(equalToConstant: 104).isActive = true
        languages.addCustomView(source)
        let arrow = NSImageView(image: NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil)!)
        arrow.contentTintColor = .secondaryLabelColor
        languages.addCustomView(arrow)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for target in TranslationService.supportedTargets {
            popup.addItem(withTitle: L(target.label))
            popup.lastItem?.representedObject = target.id
        }
        popup.setAccessibilityLabel("ocr.targetLanguage")
        popup.isBordered = false
        popup.widthAnchor.constraint(equalToConstant: 168).isActive = true
        popup.target = self
        popup.action = #selector(languageChanged)
        languages.addCustomView(popup)
        self.languagePopup = popup
        languages.addSeparator()
        let translateButton = languages.addPrimaryButton(L("Translate")) { [weak self] in self?.translatePressed() }
        translateButton.toolTip = L("Translate the text on the left into the selected language")
        ToolbarHint.install(in: translateButton)

        func action(_ name: String, _ icon: String, _ help: String, _ selector: Selector) -> NSButton {
            let b = NSButton(title: L(name), target: self, action: selector)
            b.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            b.showToolbarLabel(L(name))
            b.isBordered = false
            b.bezelStyle = .accessoryBarAction
            b.toolTip = L(help)
            b.widthAnchor.constraint(greaterThanOrEqualToConstant: ceil(b.intrinsicContentSize.width) + 12).isActive = true
            b.heightAnchor.constraint(equalToConstant: 30).isActive = true
            ToolbarHint.install(in: b)
            return b
        }
        func column(_ title: String, _ symbol: String, _ copy: NSButton, _ pin: NSButton) -> (NSScrollView,NSTextView) {
            let label = NSTextField(labelWithString: L(title))
            label.font = .systemFont(ofSize: 14, weight: .semibold)
            let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
            icon.contentTintColor = .secondaryLabelColor
            let heading = NSStackView(views: [icon, label])
            heading.spacing = 7
            place(heading)

            let card = NSBox()
            card.boxType = .custom
            card.cornerRadius = 16
            card.borderWidth = 0.75
            card.borderColor = .separatorColor
            card.fillColor = .textBackgroundColor.withAlphaComponent(0.84)
            place(card)
            let scroll = NSScrollView()
            scroll.autohidesScrollers = true
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            place(scroll)
            let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 360, height: 180))
            text.drawsBackground = false
            text.isRichText = false
            text.font = .systemFont(ofSize: 16)
            text.textContainerInset = NSSize(width: 12, height: 15)
            text.autoresizingMask = [.width]
            text.isVerticallyResizable = true
            text.isHorizontallyResizable = false
            text.textContainer?.widthTracksTextView = true
            text.setAccessibilityLabel(L(title))
            scroll.documentView = text

            let bar = PinStyleToolbarView(frame: .zero)
            bar.addCustomView(copy)
            bar.addSeparator()
            bar.addCustomView(pin)
            place(bar)
            NSLayoutConstraint.activate([
                card.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
                card.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
                card.topAnchor.constraint(equalTo: scroll.topAnchor, constant: -3),
                card.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 3),
                heading.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 4),
                heading.bottomAnchor.constraint(equalTo: scroll.topAnchor, constant: -10),
                scroll.topAnchor.constraint(equalTo: languages.bottomAnchor, constant: 40),
                scroll.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -14),
                bar.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
                bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
            ])
            return (scroll,text)
        }
        let copy = action("Copy", "doc.on.doc", "Copy recognized text", #selector(copyPressed))
        copy.keyEquivalent = "\r"
        let pin = action("Pin as Text", "pin", "Pin the edited text on the desktop", #selector(pinPressed))
        let (scroll,textView) = column("Recognized text", "text.viewfinder", copy, pin)
        let copyResult = action("Copy Translation", "doc.on.doc", "Copy the translated text to the clipboard", #selector(copyTranslationPressed))
        let pinImage = action("Pin Translated Image", "photo", "Translate the original image and pin it", #selector(pinTranslatedImagePressed))
        let (tScroll,tView) = column("Translation", "character.bubble", copyResult, pinImage)
        let empty = NSTextField(labelWithString: L("Your translation will appear here"))
        empty.font = .systemFont(ofSize: 15)
        empty.textColor = .secondaryLabelColor
        place(empty)
        self.placeholder = empty
        self.translationView = tView
        self.copyTranslationButton = copyResult
        self.pinTranslatedButton = pinImage
        NSLayoutConstraint.activate([
            empty.centerXAnchor.constraint(equalTo: tScroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: tScroll.centerYAnchor),
            languages.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            languages.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            scroll.widthAnchor.constraint(equalTo: tScroll.widthAnchor),
            tScroll.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 14),
            tScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18)
        ])

        let guide = NSView()
        place(guide)
        let msg = NSTextField(wrappingLabelWithString: "")
        msg.font = .systemFont(ofSize: 14)
        msg.alignment = .center
        msg.tag = 101
        let downloadBtn = NSButton(title: L("Download Language Pack…"), target: self, action: #selector(downloadPackPressed))
        downloadBtn.tag = 102
        downloadBtn.bezelColor = .controlAccentColor
        let settingsBtn = NSButton(title: L("Open Translation Settings…"), target: self, action: #selector(openTranslationSettingsPressed))
        settingsBtn.tag = 103
        for control in [msg,downloadBtn,settingsBtn] as [NSView] {
            control.translatesAutoresizingMaskIntoConstraints = false
            guide.addSubview(control)
            control.centerXAnchor.constraint(equalTo: guide.centerXAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            guide.centerXAnchor.constraint(equalTo: tScroll.centerXAnchor),
            guide.centerYAnchor.constraint(equalTo: tScroll.centerYAnchor),
            guide.widthAnchor.constraint(equalToConstant: 342),
            msg.widthAnchor.constraint(equalToConstant: 322),
            msg.topAnchor.constraint(equalTo: guide.topAnchor, constant: 6),
            downloadBtn.topAnchor.constraint(equalTo: msg.bottomAnchor, constant: 18),
            settingsBtn.topAnchor.constraint(equalTo: downloadBtn.bottomAnchor, constant: 12),
            settingsBtn.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8)
        ])
        guide.isHidden = true
        self.packGuideView = guide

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
        translationView?.isHidden = true
        packGuideView?.isHidden = false
    }

    private func hidePackGuide() {
        translationView?.isHidden = false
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
        placeholder?.isHidden = false
        translationView?.isEditable = false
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
        placeholder?.isHidden = true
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
                translationView?.string = L("Offline translation failed.")
                writeState(visible: true, action: "translateError")
            } else {
                currentTranslation = outcome.translated
                translationError = nil
                translationView?.isEditable = true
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
