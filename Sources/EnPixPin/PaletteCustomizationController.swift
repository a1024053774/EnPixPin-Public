import AppKit

private final class PaletteSwatchView: NSView {
    let index: Int
    let color: AnnotationColor
    weak var row: PaletteRowView?

    init(index: Int, color: AnnotationColor, frame: CGRect, row: PaletteRowView) {
        self.index = index
        self.color = color
        self.row = row
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = min(7, frame.width / 3)
        layer?.backgroundColor = color.cgColor
        layer?.borderWidth = 0.8
        layer?.borderColor = NSColor.black.withAlphaComponent(0.28).cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("palette.\(row.kind.rawValue).swatch.\(index)")
        toolTip = L("Edit color") + " " + color.hex
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func mouseDown(with event: NSEvent) { row?.beginDrag(at: index, event: event) }
    override func mouseDragged(with event: NSEvent) { row?.updateDrag(event: event) }
    override func mouseUp(with event: NSEvent) { row?.finishDrag(event: event) }

    override func accessibilityPerformPress() -> Bool {
        row?.performClick(at: index)
        return true
    }
}

private final class PaletteRowView: NSView {
    let kind: AnnotationPaletteKind
    var colors: [AnnotationColor] = []
    var layout: AnnotationPaletteLayout = .auto
    var onEdit: ((Int) -> Void)?
    var onSwap: ((Int, Int) -> Void)?
    var onDelete: ((Int) -> Void)?
    weak var trashButton: NSButton?
    weak var plusButton: NSButton?
    private(set) var firstRowEndX: CGFloat = 8
    private var dragIndex: Int?
    private var dragStart: CGPoint?
    private var dragging = false
    private var ghost: NSView?

    init(kind: AnnotationPaletteKind, frame: CGRect) {
        self.kind = kind
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityLabel("palette.\(kind.rawValue).row")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(colors: [AnnotationColor], layout: AnnotationPaletteLayout) {
        self.colors = colors
        self.layout = layout
        subviews.compactMap { $0 as? PaletteSwatchView }.forEach { $0.removeFromSuperview() }
        let metrics = self.metrics(count: colors.count, layout: layout)
        firstRowEndX = 8 + CGFloat(metrics.firstRowCount) * (metrics.size + metrics.spacing)
        for (index, color) in colors.enumerated() {
            let frame = swatchFrame(index: index, metrics: metrics)
            addSubview(PaletteSwatchView(index: index, color: color, frame: frame, row: self))
        }
        needsDisplay = true
    }

    private func metrics(count: Int, layout: AnnotationPaletteLayout) -> (size: CGFloat, spacing: CGFloat, firstRowCount: Int, rows: Int) {
        guard count > 0 else { return (22, 6, 0, 1) }
        let available = max(160, bounds.width - 92)
        let twoRows = layout == .doubleLine || (layout == .auto && count > 7)
        if !twoRows {
            let spacing: CGFloat = count > 10 ? 4 : 6
            let size = min(22, (available - CGFloat(count - 1) * spacing) / CGFloat(count))
            return (max(12, size), spacing, count, 1)
        }
        let firstRowCount = Int(ceil(Double(count) / 2))
        let spacing: CGFloat = layout == .auto ? 3 : 5
        let preferred: CGFloat = layout == .auto ? 16 : 20
        let size = min(preferred, (available - CGFloat(firstRowCount - 1) * spacing) / CGFloat(firstRowCount))
        return (max(11, size), spacing, firstRowCount, 2)
    }

    private func swatchFrame(index: Int, metrics: (size: CGFloat, spacing: CGFloat, firstRowCount: Int, rows: Int)) -> CGRect {
        let rowIndex = metrics.rows == 1 ? 0 : index / metrics.firstRowCount
        let column = metrics.rows == 1 ? index : index % metrics.firstRowCount
        let step = metrics.size + metrics.spacing
        let topY = rowIndex == 0 ? bounds.height - metrics.size - 5 : 6
        return CGRect(x: 8 + CGFloat(column) * step, y: topY, width: metrics.size, height: metrics.size)
    }

    private func swatchIndex(at point: CGPoint) -> Int? {
        for case let swatch as PaletteSwatchView in subviews where swatch.frame.contains(point) { return swatch.index }
        return nil
    }

    private func point(for event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    func performClick(at index: Int) {
        guard colors.indices.contains(index) else { return }
        onEdit?(index)
    }

    func beginDrag(at index: Int, event: NSEvent) {
        dragIndex = index
        dragStart = point(for: event)
        dragging = false
    }

    func updateDrag(event: NSEvent) {
        guard let index = dragIndex, let start = dragStart, colors.indices.contains(index) else { return }
        let current = point(for: event)
        if !dragging && hypot(current.x - start.x, current.y - start.y) > 4 {
            dragging = true
            let ghost = NSView(frame: CGRect(x: current.x - 12, y: current.y - 12, width: 24, height: 24))
            ghost.wantsLayer = true
            ghost.layer?.cornerRadius = 12
            ghost.layer?.backgroundColor = colors[index].nsColor.withAlphaComponent(0.72).cgColor
            ghost.layer?.borderColor = NSColor.white.cgColor
            ghost.layer?.borderWidth = 1.5
            addSubview(ghost)
            self.ghost = ghost
        }
        ghost?.frame.origin = CGPoint(x: current.x - 12, y: current.y - 12)
    }

    func finishDrag(event: NSEvent) {
        guard let source = dragIndex else { return }
        let end = point(for: event)
        let wasDragging = dragging
        dragIndex = nil
        dragStart = nil
        dragging = false
        ghost?.removeFromSuperview()
        ghost = nil
        guard colors.indices.contains(source) else { return }
        if !wasDragging {
            onEdit?(source)
            return
        }
        if let trashButton {
            let trashFrame = convert(trashButton.bounds, from: trashButton)
            if trashFrame.contains(end) {
                onDelete?(source)
                return
            }
        }
        if let target = swatchIndex(at: end), target != source {
            onSwap?(source, target)
        }
    }
}

@MainActor
final class AnnotationPaletteCustomizationController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var layoutPopup: NSPopUpButton?
    private var commonRow: PaletteRowView?
    private var markRow: PaletteRowView?
    private var editingKind: AnnotationPaletteKind?
    private var editingIndex = 0
    private var editingIsAddition = false
    private var editingPendingHex = AnnotationPaletteSettings.newColorHex
    private var finishingColorPanel = false

    func show() {
        if let window {
            reload()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 430, height: 318), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L("Palette Configuration")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 430, height: 318))
        window.contentView = content

        let layoutLabel = NSTextField(labelWithString: L("Layout:"))
        layoutLabel.frame = CGRect(x: 20, y: 268, width: 150, height: 22)
        layoutLabel.font = .systemFont(ofSize: 12)
        content.addSubview(layoutLabel)
        let popup = NSPopUpButton(frame: CGRect(x: 230, y: 264, width: 160, height: 28), pullsDown: false)
        popup.addItems(withTitles: AnnotationPaletteLayout.allCases.map { L($0.rawValue) })
        popup.selectItem(withTitle: L(AnnotationPaletteSettings.layout().rawValue))
        popup.target = self
        popup.action = #selector(layoutChanged(_:))
        popup.setAccessibilityLabel("palette.layout")
        content.addSubview(popup)
        layoutPopup = popup

        func addSection(title: String, labelY: CGFloat, rowY: CGFloat, kind: AnnotationPaletteKind) -> PaletteRowView {
            let label = NSTextField(labelWithString: title)
            label.frame = CGRect(x: 20, y: labelY, width: 200, height: 20)
            label.font = .systemFont(ofSize: 12, weight: .medium)
            content.addSubview(label)
            let row = PaletteRowView(kind: kind, frame: CGRect(x: 20, y: rowY, width: 330, height: 62))
            row.onEdit = { [weak self] index in self?.editColor(in: kind, at: index) }
            row.onSwap = { [weak self] first, second in
                AnnotationPaletteSettings.swapColor(at: first, with: second, in: kind)
                self?.reload()
            }
            row.onDelete = { [weak self] index in
                AnnotationPaletteSettings.deleteColor(at: index, in: kind)
                self?.reload()
            }
            content.addSubview(row)

            let plus = NSButton(title: "+", target: self, action: kind == .common ? #selector(addCommonColor) : #selector(addMarkColor))
            plus.bezelStyle = .rounded
            plus.font = .systemFont(ofSize: 15, weight: .regular)
            plus.toolTip = L("Add color")
            plus.setAccessibilityLabel("palette.\(kind.rawValue).add")
            content.addSubview(plus)
            let trash = NSButton(title: "", target: self, action: #selector(deleteLastColor(_:)))
            trash.bezelStyle = .rounded
            trash.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete color")
            trash.imagePosition = .imageOnly
            trash.contentTintColor = .systemRed
            trash.toolTip = L("Delete last color")
            trash.setAccessibilityLabel("palette.\(kind.rawValue).trash")
            trash.tag = kind == .common ? 0 : 1
            content.addSubview(trash)
            row.trashButton = trash
            row.plusButton = plus
            return row
        }

        commonRow = addSection(title: L("Common Palette:"), labelY: 220, rowY: 154, kind: .common)
        markRow = addSection(title: L("Mark Palette:"), labelY: 132, rowY: 66, kind: .mark)

        let restore = NSButton(title: L("Restore Default"), target: self, action: #selector(restoreDefaults))
        restore.frame = CGRect(x: 264, y: 18, width: 132, height: 29)
        restore.bezelStyle = .rounded
        restore.contentTintColor = .white
        restore.wantsLayer = true
        restore.layer?.backgroundColor = NSColor.systemOrange.cgColor
        restore.layer?.cornerRadius = 5
        content.addSubview(restore)

        self.window = window
        reload()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func positionButtons(for row: PaletteRowView?) {
        guard let row,
              let plus = row.plusButton,
              let trash = row.trashButton else { return }
        let rowOrigin = row.frame.origin
        let x = min(350, rowOrigin.x + row.firstRowEndX + 8)
        let y = rowOrigin.y + row.frame.height - 34
        plus.frame = CGRect(x: x, y: y, width: 27, height: 27)
        trash.frame = CGRect(x: x + 30, y: y, width: 27, height: 27)
        plus.superview?.addSubview(plus)
        trash.superview?.addSubview(trash)
    }

    private func reload() {
        layoutPopup?.selectItem(withTitle: L(AnnotationPaletteSettings.layout().rawValue))
        let layout = AnnotationPaletteSettings.layout()
        commonRow?.configure(colors: AnnotationPaletteSettings.colors(for: .common), layout: layout)
        markRow?.configure(colors: AnnotationPaletteSettings.colors(for: .mark), layout: layout)
        positionButtons(for: commonRow)
        positionButtons(for: markRow)
    }

    private func editColor(in kind: AnnotationPaletteKind, at index: Int) {
        let colors = AnnotationPaletteSettings.colors(for: kind)
        guard colors.indices.contains(index) else { return }
        editingKind = kind
        editingIndex = index
        editingIsAddition = false
        editingPendingHex = colors[index].hex
        showColorPanel(color: colors[index].nsColor)
    }

    private func showColorPanel(color: NSColor) {
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.accessoryView = makeColorPanelAccessory()
        panel.delegate = self
        panel.color = color
        panel.orderFront(nil)
    }

    private func makeColorPanelAccessory() -> NSView {
        let accessory = NSView(frame: CGRect(x: 0, y: 0, width: 250, height: 31))
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancelColorPanel))
        cancel.frame = CGRect(x: 86, y: 4, width: 66, height: 23)
        cancel.bezelStyle = .rounded
        accessory.addSubview(cancel)
        let ok = NSButton(title: L("OK"), target: self, action: #selector(confirmColorPanel))
        ok.frame = CGRect(x: 164, y: 4, width: 66, height: 23)
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        accessory.addSubview(ok)
        return accessory
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        guard let color = sender.color.usingColorSpace(.sRGB) else { return }
        let annotationColor = AnnotationColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alphaComponent)
        editingPendingHex = annotationColor.hex
    }

    @objc private func confirmColorPanel() {
        finishColorPanel(commit: true)
    }

    @objc private func cancelColorPanel() {
        finishColorPanel(commit: false)
    }

    private func finishColorPanel(commit: Bool, alreadyClosing: Bool = false) {
        guard !finishingColorPanel else { return }
        finishingColorPanel = true
        if commit, let kind = editingKind {
            if editingIsAddition {
                _ = AnnotationPaletteSettings.appendColor(editingPendingHex, to: kind)
            } else {
                AnnotationPaletteSettings.updateColor(at: editingIndex, in: kind, hex: editingPendingHex)
            }
        }
        editingKind = nil
        editingIsAddition = false
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.accessoryView = nil
        if !alreadyClosing { panel.close() }
        reload()
        finishingColorPanel = false
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSColorPanel === NSColorPanel.shared else { return }
        finishColorPanel(commit: false, alreadyClosing: true)
    }

    @objc private func addCommonColor() { addColor(to: .common) }
    @objc private func addMarkColor() { addColor(to: .mark) }

    private func addColor(to kind: AnnotationPaletteKind) {
        editingKind = kind
        editingIndex = -1
        editingIsAddition = true
        editingPendingHex = AnnotationPaletteSettings.newColorHex
        let color = SerialAnnotationSettings.color(fromHex: AnnotationPaletteSettings.newColorHex)
        showColorPanel(color: color.nsColor)
    }

    @objc private func deleteLastColor(_ sender: NSButton) {
        let kind: AnnotationPaletteKind = sender.tag == 0 ? .common : .mark
        AnnotationPaletteSettings.deleteColor(at: AnnotationPaletteSettings.hexColors(for: kind).count - 1, in: kind)
        reload()
    }

    @objc private func restoreDefaults() {
        AnnotationPaletteSettings.restoreDefaults()
        NSColorPanel.shared.close()
        reload()
    }

    @objc private func layoutChanged(_ sender: NSPopUpButton) {
        guard AnnotationPaletteLayout.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        let layout = AnnotationPaletteLayout.allCases[sender.indexOfSelectedItem]
        AnnotationPaletteSettings.persistLayout(layout)
        reload()
    }
}
