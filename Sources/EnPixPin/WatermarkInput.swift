import AppKit

struct WatermarkValues {
    var text = ""
    var layout: WatermarkLayout = .tile
    var opacity = 0.30
    var fontSize = 18.0
    var spacing = 20.0
    var fontName = "Helvetica Neue"
    var timeFormat = "ISO 24h"

    static func stored() -> WatermarkValues {
        let defaults = UserDefaults.standard
        var values = WatermarkValues()
        values.text = defaults.string(forKey: "watermark.text") ?? ""
        if let raw = defaults.string(forKey: "watermark.layout"), let layout = WatermarkLayout(rawValue: raw) { values.layout = layout }
        if defaults.object(forKey: "watermark.opacity") != nil { values.opacity = defaults.double(forKey: "watermark.opacity") }
        if defaults.object(forKey: "watermark.fontSize") != nil { values.fontSize = defaults.double(forKey: "watermark.fontSize") }
        if defaults.object(forKey: "watermark.spacing") != nil { values.spacing = defaults.double(forKey: "watermark.spacing") }
        values.fontName = defaults.string(forKey: "watermark.fontName") ?? values.fontName
        values.timeFormat = defaults.string(forKey: "watermark.timeFormat") ?? values.timeFormat
        return values
    }

    func persist() {
        let defaults = UserDefaults.standard
        defaults.set(text, forKey: "watermark.text")
        defaults.set(layout.rawValue, forKey: "watermark.layout")
        defaults.set(opacity, forKey: "watermark.opacity")
        defaults.set(fontSize, forKey: "watermark.fontSize")
        defaults.set(spacing, forKey: "watermark.spacing")
        defaults.set(fontName, forKey: "watermark.fontName")
        defaults.set(timeFormat, forKey: "watermark.timeFormat")
    }
}

final class WatermarkInputView: NSView, NSTextViewDelegate, NSTextFieldDelegate {
    var onChange: ((WatermarkValues) -> Void)?
    var onApply: ((WatermarkValues) -> Void)?
    var onCancel: (() -> Void)?

    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let layoutPopup = NSPopUpButton()
    private let opacitySlider = NSSlider()
    private let opacityLabel = NSTextField(labelWithString: L("Opacity"))
    private let sizeField = NSTextField()
    private let sizeLabel = NSTextField(labelWithString: L("Size"))
    private let spacingField = NSTextField()
    private let spacingLabel = NSTextField(labelWithString: L("Spacing"))
    private let fonts = ["Helvetica Neue", "Arial", "Menlo", "System"]
    private let times = ["ISO 24h", "Date", "Time"]
    private let fontPopup = NSPopUpButton()
    private let timePopup = NSPopUpButton()
    private let timeLabel = NSTextField(labelWithString: L("Time:"))
    private var loading = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        scrollView.frame = CGRect(x: 20, y: 102, width: 380, height: 88)
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .lineBorder
        textView.frame = scrollView.bounds
        textView.isRichText = false
        textView.font = NSFont(name: "Helvetica Neue", size: 13)
        textView.delegate = self
        textView.setAccessibilityLabel("watermark.input")
        scrollView.documentView = textView
        addSubview(scrollView)

        layoutPopup.frame = CGRect(x: 20, y: 66, width: 112, height: 24)
        layoutPopup.addItems(withTitles: [L("Tile"), L("BottomRight"), L("BottomLeft"), L("TopRight"), L("TopLeft"), L("TopCenter"), L("BottomCenter"), L("Center")])
        layoutPopup.setAccessibilityLabel("watermark.layout")
        layoutPopup.target = self
        layoutPopup.action = #selector(controlChanged)
        addSubview(layoutPopup)

        opacityLabel.frame = CGRect(x: 140, y: 69, width: 48, height: 16)
        styleLabel(opacityLabel)
        addSubview(opacityLabel)
        opacitySlider.frame = CGRect(x: 190, y: 66, width: 82, height: 24)
        opacitySlider.minValue = 10
        opacitySlider.maxValue = 100
        opacitySlider.doubleValue = 30
        opacitySlider.setAccessibilityLabel("watermark.opacity")
        opacitySlider.target = self
        opacitySlider.action = #selector(controlChanged)
        addSubview(opacitySlider)

        sizeLabel.frame = CGRect(x: 278, y: 69, width: 28, height: 16)
        styleLabel(sizeLabel)
        addSubview(sizeLabel)
        sizeField.frame = CGRect(x: 306, y: 66, width: 36, height: 22)
        sizeField.setAccessibilityLabel("watermark.fontSize")
        sizeField.delegate = self
        addSubview(sizeField)

        spacingLabel.frame = CGRect(x: 344, y: 69, width: 46, height: 16)
        styleLabel(spacingLabel)
        addSubview(spacingLabel)
        spacingField.frame = CGRect(x: 390, y: 66, width: 30, height: 22)
        spacingField.setAccessibilityLabel("watermark.spacing")
        spacingField.delegate = self
        addSubview(spacingField)

        fontPopup.frame = CGRect(x: 20, y: 28, width: 142, height: 24)
        fontPopup.addItems(withTitles: fonts.map(L))
        fontPopup.setAccessibilityLabel("watermark.font")
        fontPopup.target = self
        fontPopup.action = #selector(controlChanged)
        addSubview(fontPopup)

        timeLabel.frame = CGRect(x: 170, y: 32, width: 38, height: 16)
        styleLabel(timeLabel)
        addSubview(timeLabel)
        timePopup.frame = CGRect(x: 210, y: 28, width: 92, height: 24)
        timePopup.addItems(withTitles: times.map(L))
        timePopup.setAccessibilityLabel("watermark.time")
        timePopup.target = self
        timePopup.action = #selector(insertTimeToken)
        addSubview(timePopup)

        let apply = NSButton(frame: CGRect(x: 310, y: 25, width: 58, height: 28))
        apply.title = L("Apply")
        apply.bezelStyle = .rounded
        apply.keyEquivalent = "\r"
        apply.setAccessibilityLabel("watermark.apply")
        apply.target = self
        apply.action = #selector(applyPressed)
        addSubview(apply)
        let cancel = NSButton(frame: CGRect(x: 370, y: 25, width: 50, height: 28))
        cancel.title = L("Cancel")
        cancel.bezelStyle = .rounded
        cancel.setAccessibilityLabel("watermark.cancel")
        cancel.target = self
        cancel.action = #selector(cancelPressed)
        addSubview(cancel)
    }

    required init?(coder: NSCoder) { nil }

    var values: WatermarkValues {
        var values = WatermarkValues()
        values.text = textView.string
        values.layout = WatermarkLayout.allCases[safe: layoutPopup.indexOfSelectedItem] ?? .tile
        values.opacity = min(1, max(0.10, opacitySlider.doubleValue / 100))
        values.fontSize = min(80, max(8, Double(sizeField.stringValue) ?? 18))
        values.spacing = min(100, max(0, Double(spacingField.stringValue) ?? 20))
        values.fontName = fonts[safe: fontPopup.indexOfSelectedItem] ?? "Helvetica Neue"
        values.timeFormat = times[safe: timePopup.indexOfSelectedItem] ?? "ISO 24h"
        return values
    }

    func load(_ values: WatermarkValues) {
        loading = true
        textView.string = values.text
        let index = WatermarkLayout.allCases.firstIndex(of: values.layout) ?? 0
        layoutPopup.selectItem(at: index)
        opacitySlider.doubleValue = values.opacity * 100
        sizeField.stringValue = String(Int(values.fontSize))
        spacingField.stringValue = String(Int(values.spacing))
        fontPopup.selectItem(withTitle: L(values.fontName))
        timePopup.selectItem(withTitle: L(values.timeFormat))
        loading = false
    }

    func focusText() {
        window?.makeFirstResponder(textView)
    }

    private func styleLabel(_ label: NSTextField) {
        label.font = NSFont.systemFont(ofSize: 9, weight: .medium)
        label.textColor = .secondaryLabelColor
    }

    private func changed() {
        guard !loading else { return }
        onChange?(values)
    }

    func textDidChange(_ notification: Notification) { changed() }
    func controlTextDidChange(_ notification: Notification) { changed() }

    @objc private func controlChanged() {
        changed()
    }

    @objc private func insertTimeToken() {
        let token: String
        switch times[safe: timePopup.indexOfSelectedItem] {
        case "Date": token = "$yyyy-MM-dd$"
        case "Time": token = "$HH:mm:ss$"
        default: token = "$yyyy-MM-dd HH:mm:ss$"
        }
        textView.insertText(token, replacementRange: textView.selectedRange())
        changed()
    }

    @objc private func applyPressed() {
        onApply?(values)
    }

    @objc private func cancelPressed() {
        onCancel?()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
