import AppKit
import UniformTypeIdentifiers

@MainActor
final class SaveImageWindowController: NSObject, NSTextFieldDelegate {
    private let image: CGImage
    private let scale: CGFloat
    private let settings: OutputSettings
    private let onFinish: (Bool) -> Void

    private var window: NSWindow?
    private let preview = NSImageView()
    private let locationField = NSTextField()
    private let nameField = NSTextField()
    private let formatPopup = NSPopUpButton()
    private let widthField = NSTextField()
    private let heightField = NSTextField()
    private let lockAspect = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let estimateLabel = NSTextField(labelWithString: "")
    private let noteLabel = NSTextField(labelWithString: "")
    private var aspectRatio: CGFloat
    private var editingSize = false

    init(image: CGImage, scale: CGFloat, onFinish: @escaping (Bool) -> Void) {
        self.image = image
        self.scale = scale
        self.settings = OutputSettings.stored()
        self.aspectRatio = CGFloat(image.width) / CGFloat(image.height)
        self.onFinish = onFinish
        super.init()
    }

    func show() {
        let content = NSVisualEffectView()
        content.material = .windowBackground
        content.blendingMode = .behindWindow
        content.state = .active

        let columnWidth: CGFloat = 640
        preview.image = NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.frame = NSRect(x: 16, y: 150, width: 260, height: 180)
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        preview.layer?.cornerRadius = 8
        content.addSubview(preview)

        let panel = NSView(frame: NSRect(x: 292, y: 16, width: columnWidth - 292, height: 330))
        var y: CGFloat = 296

        func label(_ text: String, _ yy: inout CGFloat) {
            let field = NSTextField(labelWithString: L(text))
            field.font = .systemFont(ofSize: 12, weight: .medium)
            field.frame = NSRect(x: 0, y: yy, width: 330, height: 16)
            panel.addSubview(field)
            yy -= 20
        }

        label("Save location", &y)
        locationField.stringValue = (settings.quickSaveTemplate as NSString).deletingLastPathComponent
        locationField.frame = NSRect(x: 0, y: y, width: 250, height: 24)
        locationField.setAccessibilityLabel("save.location")
        panel.addSubview(locationField)
        let browse = NSButton(title: "…", target: self, action: #selector(chooseFolder))
        browse.bezelStyle = .rounded
        browse.frame = NSRect(x: 256, y: y, width: 32, height: 24)
        panel.addSubview(browse)
        y -= 34

        label("File name", &y)
        let expanded = OutputService.expandTemplate(settings.filenameTemplate)
        nameField.stringValue = (expanded as NSString).deletingPathExtension
        nameField.frame = NSRect(x: 0, y: y, width: 214, height: 24)
        nameField.setAccessibilityLabel("save.filename")
        panel.addSubview(nameField)
        formatPopup.removeAllItems()
        formatPopup.addItems(withTitles: OutputFormat.allCases.map { "." + $0.fileExtension })
        let initial = settings.rememberExtension ? settings.lastExtension : "png"
        formatPopup.selectItem(withTitle: "." + (OutputFormat(rawValue: initial)?.fileExtension ?? "png"))
        formatPopup.frame = NSRect(x: 220, y: y - 2, width: 76, height: 26)
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)
        formatPopup.setAccessibilityLabel("save.format")
        panel.addSubview(formatPopup)
        y -= 28

        noteLabel.font = .systemFont(ofSize: 11)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.frame = NSRect(x: 0, y: y, width: 330, height: 14)
        panel.addSubview(noteLabel)
        y -= 26

        label("Resize", &y)
        widthField.stringValue = "\(image.width)"
        widthField.frame = NSRect(x: 0, y: y, width: 60, height: 22)
        widthField.delegate = self
        widthField.setAccessibilityLabel("save.width")
        panel.addSubview(widthField)
        let times = NSTextField(labelWithString: "×")
        times.frame = NSRect(x: 64, y: y, width: 14, height: 22)
        panel.addSubview(times)
        heightField.stringValue = "\(image.height)"
        heightField.frame = NSRect(x: 80, y: y, width: 60, height: 22)
        heightField.delegate = self
        heightField.setAccessibilityLabel("save.height")
        panel.addSubview(heightField)
        lockAspect.state = .on
        lockAspect.title = L("Lock")
        lockAspect.frame = NSRect(x: 148, y: y, width: 70, height: 22)
        panel.addSubview(lockAspect)
        y -= 30

        let original = NSTextField(labelWithString: L("Original size") + " \(image.width) × \(image.height) px")
        original.font = .systemFont(ofSize: 11)
        original.textColor = .secondaryLabelColor
        original.frame = NSRect(x: 0, y: y, width: 330, height: 14)
        panel.addSubview(original)
        y -= 24

        estimateLabel.font = .systemFont(ofSize: 11)
        estimateLabel.frame = NSRect(x: 0, y: y, width: 330, height: 14)
        panel.addSubview(estimateLabel)

        content.addSubview(panel)

        let systemButton = NSButton(title: L("Use system save dialog"), target: self, action: #selector(useSystemPanel))
        systemButton.bezelStyle = .inline
        systemButton.font = .systemFont(ofSize: 11)
        systemButton.frame = NSRect(x: 16, y: 18, width: 150, height: 20)
        content.addSubview(systemButton)

        let saveButton = NSButton(title: L("Save image"), target: self, action: #selector(save))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.frame = NSRect(x: columnWidth - 150, y: 14, width: 134, height: 32)
        saveButton.setAccessibilityLabel("save.confirm")
        content.addSubview(saveButton)

        let cancelButton = NSButton(title: L("Cancel"), target: self, action: #selector(cancelled))
        cancelButton.bezelStyle = .rounded
        cancelButton.frame = NSRect(x: columnWidth - 240, y: 14, width: 80, height: 32)
        content.addSubview(cancelButton)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: columnWidth, height: 350), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L("Save image")
        window.contentView = content
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        formatChanged()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private var selectedFormat: OutputFormat {
        formatPopup.indexOfSelectedItem < OutputFormat.allCases.count ? OutputFormat.allCases[formatPopup.indexOfSelectedItem] : .png
    }

    @objc private func formatChanged() {
        let format = selectedFormat
        if !format.encodableLocally {
            noteLabel.stringValue = ".\(format.fileExtension) " + L("cannot be encoded on this Mac")
        } else if format.supportsQuality {
            noteLabel.stringValue = L("Lossy compression, quality") + " \(settings.quality)"
        } else {
            noteLabel.stringValue = L("Lossless quality with transparency")
        }
        updateEstimate()
    }

    private func targetImage() -> CGImage {
        guard let w = Int(widthField.stringValue), let h = Int(heightField.stringValue), w > 0, h > 0, (w, h) != (image.width, image.height) else { return image }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep!)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)).draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return rep?.cgImage ?? image
    }

    private func updateEstimate() {
        let format = selectedFormat
        guard format.encodableLocally, let data = try? format.encode(targetImage(), quality: settings.quality, writeEXIF: settings.writeEXIF) else {
            estimateLabel.stringValue = ""
            return
        }
        estimateLabel.stringValue = String(format: L("Estimated file size %.2f KB"), Double(data.count) / 1024.0)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard !editingSize, lockAspect.state == .on else { updateEstimate(); return }
        editingSize = true
        if let field = obj.object as? NSTextField {
            if field == widthField, let w = Int(widthField.stringValue), w > 0 {
                heightField.stringValue = "\(Int((CGFloat(w) / aspectRatio).rounded()))"
            } else if field == heightField, let h = Int(heightField.stringValue), h > 0 {
                widthField.stringValue = "\(Int((CGFloat(h) * aspectRatio).rounded()))"
            }
        }
        editingSize = false
        updateEstimate()
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: locationField.stringValue)
        if panel.runModal() == .OK, let url = panel.url {
            locationField.stringValue = url.path
        }
    }

    @objc private func useSystemPanel() {
        let format = selectedFormat
        let panel = NSSavePanel()
        panel.allowedContentTypes = OutputFormat.allCases.filter(\.encodableLocally).compactMap { UTType(filenameExtension: $0.fileExtension) }
        panel.nameFieldStringValue = nameField.stringValue + "." + format.fileExtension
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let ext = OutputFormat(rawValue: url.pathExtension.lowercased()) else { throw CaptureFailure.imageEncodingFailed }
            let output = targetImage()
            let data = try ext.encode(output, quality: settings.quality, writeEXIF: settings.writeEXIF)
            try data.write(to: url, options: .atomic)
            if settings.rememberExtension { OutputSettings.persistLastExtension(ext.rawValue) }
            OutputService.logAutomation(action: "saveSystemPanel", image: output, extra: ["path": url.path, "format": ext.rawValue])
            OutputService.performAfterSave(url: url, action: settings.afterSave)
            finish(saved: true)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func save() {
        let format = selectedFormat
        guard format.encodableLocally else { return }
        let url = URL(fileURLWithPath: locationField.stringValue).appendingPathComponent(nameField.stringValue + "." + format.fileExtension)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let output = targetImage()
            let data = try format.encode(output, quality: settings.quality, writeEXIF: settings.writeEXIF)
            try data.write(to: url, options: .atomic)
            if settings.rememberExtension { OutputSettings.persistLastExtension(format.rawValue) }
            OutputService.logAutomation(action: "saveWindow", image: output, extra: ["path": url.path, "format": format.rawValue])
            OutputService.performAfterSave(url: url, action: settings.afterSave)
            finish(saved: true)
        } catch {
            let alert = NSAlert()
            alert.messageText = L("Save failed")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func cancelled() { finish(saved: false) }

    private func finish(saved: Bool) {
        // Closing the window synchronously inside its own control action (or an AX press)
        // tears down the view hierarchy mid-event and crashes; defer the close.
        guard let closing = window else { return }
        closing.delegate = nil
        window = nil
        DispatchQueue.main.async { closing.close() }
        onFinish(saved)
    }
}

extension SaveImageWindowController: NSWindowDelegate {
    @MainActor
    func windowWillClose(_ notification: Notification) {
        window = nil
        onFinish(false)
    }
}

