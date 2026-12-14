import AppKit
import EnPixPinUI

private enum ToolbarEditorDragPayload {
    case tool(AnnotationTool)
    case column(Int)
}

private struct ToolbarEditorDrag {
    let payload: ToolbarEditorDragPayload
    let ghost: NSView
}

private final class ToolbarEditorToolView: NSView {
    let tool: AnnotationTool
    weak var canvas: ToolbarEditorCanvasView?

    init(tool: AnnotationTool, frame: CGRect, canvas: ToolbarEditorCanvasView) {
        self.tool = tool
        self.canvas = canvas
        super.init(frame: frame)
        toolTip = tool.menuTitle
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.72).cgColor
        let imageView = NSImageView(frame: bounds.insetBy(dx: 6, dy: 6))
        imageView.image = NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.menuTitle)
        imageView.contentTintColor = .labelColor
        imageView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(imageView)
        setAccessibilityElement(true)
        setAccessibilityLabel("toolbarEditor.tool.\(tool.rawValue)")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func mouseDown(with event: NSEvent) {
        canvas?.beginToolDrag(tool, event: event)
    }

    override func mouseDragged(with event: NSEvent) {
        canvas?.updateDrag(event: event)
    }

    override func mouseUp(with event: NSEvent) {
        canvas?.finishDrag(event: event)
    }
}

private final class ToolbarEditorCanvasView: NSView {
    var columns: [AnnotationToolbarColumn] = []
    var hiddenTools: [AnnotationTool] = []
    var onMoveTool: ((AnnotationTool, AnnotationToolbarDropTarget) -> Void)?
    var onMoveColumn: ((Int, Int) -> Void)?
    private var drag: ToolbarEditorDrag?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func topRect(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: x, y: bounds.height - y - height, width: width, height: height)
    }

    var columnSpacing: CGFloat {
        min(66, (bounds.width - 20) / CGFloat(columns.count + 1))
    }

    private func columnFrame(_ index: Int) -> CGRect {
        topRect(x: 10 + CGFloat(index) * columnSpacing, y: 8, width: columnSpacing - 8, height: 170)
    }

    private var plusFrame: CGRect {
        topRect(x: 10 + CGFloat(columns.count) * columnSpacing, y: 8, width: columnSpacing - 8, height: 170)
    }

    private var hiddenFrame: CGRect {
        topRect(x: 10, y: 200, width: bounds.width - 20, height: 42)
    }

    private func toolFrame(columnIndex: Int, row: Int) -> CGRect {
        let column = columnFrame(columnIndex)
        let count = max(1, columns[columnIndex].tools.count)
        let step: CGFloat = count <= 4 ? 38 : 114 / CGFloat(count - 1)
        let centerYFromTop = 46 + CGFloat(row) * step
        let frame = topRect(x: column.midX - 16, y: centerYFromTop - 16, width: 32, height: 32)
        return frame
    }

    private func hiddenToolFrame(index: Int) -> CGRect {
        topRect(x: 12 + CGFloat(index) * 44, y: 205, width: 32, height: 32)
    }

    func configure(columns: [AnnotationToolbarColumn], hiddenTools: [AnnotationTool]) {
        self.columns = columns
        self.hiddenTools = hiddenTools
        subviews.compactMap { $0 as? ToolbarEditorToolView }.forEach { $0.removeFromSuperview() }
        for (columnIndex, column) in columns.enumerated() {
            for (row, tool) in column.tools.enumerated() {
                let view = ToolbarEditorToolView(tool: tool, frame: toolFrame(columnIndex: columnIndex, row: row), canvas: self)
                addSubview(view)
            }
        }
        for (index, tool) in hiddenTools.enumerated() {
            let view = ToolbarEditorToolView(tool: tool, frame: hiddenToolFrame(index: index), canvas: self)
            view.alphaValue = 0.72
            addSubview(view)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for (index, column) in columns.enumerated() {
            let frame = columnFrame(index)
            let path = NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10)
            NSColor.controlBackgroundColor.withAlphaComponent(0.52).setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(0.55).setStroke()
            path.lineWidth = 0.7
            path.stroke()
            let title = (column.sourceGroup == .geometry ? L("Shapes") : AnnotationToolbarSettings.columnTitle(column)) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.labelColor
            ]
            let label = title.size(withAttributes: attributes).width <= frame.width - 4 ? title : String(index + 1) as NSString
            label.draw(at: CGPoint(x: frame.midX - label.size(withAttributes: attributes).width/2, y: frame.maxY - 18),
                       withAttributes: attributes)
        }

        let plusPath = NSBezierPath(roundedRect: plusFrame, xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.withAlphaComponent(0.22).setFill()
        plusPath.fill()
        NSColor.tertiaryLabelColor.setStroke()
        plusPath.setLineDash([4, 3], count: 2, phase: 0)
        plusPath.lineWidth = 1
        plusPath.stroke()
        ("+" as NSString).draw(at: CGPoint(x: plusFrame.midX - 5, y: plusFrame.midY - 8), withAttributes: [
            .font: NSFont.systemFont(ofSize: 20, weight: .light),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])

        let instruction = L("Drag tools here to hide them") as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
        instruction.draw(at: CGPoint(x: bounds.midX - instruction.size(withAttributes: attrs).width/2, y: bounds.height - 196), withAttributes: attrs)

        let hiddenPath = NSBezierPath(roundedRect: hiddenFrame, xRadius: 8, yRadius: 8)
        NSColor.controlBackgroundColor.withAlphaComponent(0.36).setFill()
        hiddenPath.fill()
        NSColor.separatorColor.withAlphaComponent(0.4).setStroke()
        hiddenPath.lineWidth = 0.6
        hiddenPath.stroke()
    }

    private func canvasPoint(for event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func makeToolGhost(_ tool: AnnotationTool, center: CGPoint) -> NSView {
        let ghost = NSView(frame: CGRect(x: center.x - 17, y: center.y - 17, width: 34, height: 34))
        ghost.wantsLayer = true
        ghost.layer?.cornerRadius = 8
        ghost.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
        ghost.layer?.borderColor = NSColor.controlAccentColor.cgColor
        ghost.layer?.borderWidth = 1
        let imageView = NSImageView(frame: CGRect(x: 7, y: 7, width: 20, height: 20))
        imageView.image = NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.menuTitle)
        imageView.contentTintColor = .controlAccentColor
        ghost.addSubview(imageView)
        return ghost
    }

    private func makeColumnGhost(center: CGPoint) -> NSView {
        let ghost = NSView(frame: CGRect(x: center.x - 24, y: center.y - 54, width: 48, height: 108))
        ghost.wantsLayer = true
        ghost.layer?.cornerRadius = 9
        ghost.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
        ghost.layer?.borderColor = NSColor.controlAccentColor.cgColor
        ghost.layer?.borderWidth = 1
        return ghost
    }

    func beginToolDrag(_ tool: AnnotationTool, event: NSEvent) {
        let point = canvasPoint(for: event)
        let ghost = makeToolGhost(tool, center: point)
        addSubview(ghost)
        drag = ToolbarEditorDrag(payload: .tool(tool), ghost: ghost)
    }

    private func columnGrip(at point: CGPoint) -> Int? {
        for index in columns.indices {
            let frame = columnFrame(index)
            let grip = CGRect(x: frame.minX + 8, y: frame.maxY - 20, width: frame.width - 16, height: 15)
            if grip.contains(point) { return index }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = canvasPoint(for: event)
        guard let columnIndex = columnGrip(at: point) else { return }
        let ghost = makeColumnGhost(center: point)
        addSubview(ghost)
        drag = ToolbarEditorDrag(payload: .column(columnIndex), ghost: ghost)
    }

    override func mouseDragged(with event: NSEvent) {
        updateDrag(event: event)
    }

    override func mouseUp(with event: NSEvent) {
        finishDrag(event: event)
    }

    func updateDrag(event: NSEvent) {
        guard let drag else { return }
        let point = canvasPoint(for: event)
        drag.ghost.frame.origin = CGPoint(x: point.x - drag.ghost.bounds.midX, y: point.y - drag.ghost.bounds.midY)
    }

    private func insertionIndex(in columnIndex: Int, at point: CGPoint) -> Int {
        let count = columns[columnIndex].tools.count
        for row in 0..<count {
            if point.y > toolFrame(columnIndex: columnIndex, row: row).midY { return row }
        }
        return count
    }

    private func toolDropTarget(at point: CGPoint) -> AnnotationToolbarDropTarget? {
        if hiddenFrame.contains(point) { return .hidden }
        if plusFrame.contains(point) { return .newColumn }
        for index in columns.indices {
            if columnFrame(index).insetBy(dx: -4, dy: -4).contains(point) {
                return .column(index: index, insertion: insertionIndex(in: index, at: point))
            }
        }
        return nil
    }

    private func columnInsertion(at point: CGPoint) -> Int? {
        guard columns.isEmpty == false else { return 0 }
        let first = columnFrame(0)
        guard point.y >= first.minY - 8, point.y <= first.maxY + 8 else { return nil }
        for index in columns.indices {
            if point.x < columnFrame(index).midX { return index }
        }
        return columns.count
    }

    func finishDrag(event: NSEvent) {
        guard let activeDrag = drag else { return }
        drag = nil
        let point = canvasPoint(for: event)
        activeDrag.ghost.removeFromSuperview()
        switch activeDrag.payload {
        case .tool(let tool):
            if let target = toolDropTarget(at: point) {
                onMoveTool?(tool, target)
            }
        case .column(let index):
            if let insertion = columnInsertion(at: point) {
                onMoveColumn?(index, insertion)
            }
        }
    }
}

private extension NSBezierPath {
    func appendDot(at center: CGPoint, radius: CGFloat) {
        appendOval(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

@MainActor
final class AnnotationToolbarCustomizationController: NSObject {
    private var window: NSWindow?
    private var canvas: ToolbarEditorCanvasView?
    private var toolPopup: NSPopUpButton?
    private var targetPopup: NSPopUpButton?

    func show() {
        if let window {
            rebuild()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 760, height: 640),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("Edit Annotation Toolbar Configuration")
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        rebuild()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func rebuild() {
        guard let window, let content = window.contentView else { return }
        content.subviews.forEach { $0.removeFromSuperview() }
        let columns = AnnotationToolbarSettings.toolbarColumns()
        let hiddenGroups = AnnotationToolbarSettings.hiddenGroups()
        let hiddenTools = AnnotationToolbarSettings.hiddenTools()

        let heading = NSTextField(labelWithString: L("Drag annotation tools within columns, into the hidden area or into the plus area"))
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.frame = CGRect(x: 24, y: 604, width: 690, height: 20)
        content.addSubview(heading)

        let canvas = ToolbarEditorCanvasView(frame: CGRect(x: 24, y: 330, width: 712, height: 250))
        canvas.setAccessibilityElement(true)
        canvas.setAccessibilityLabel("toolbarEditor.canvas")
        canvas.onMoveTool = { [weak self] tool, target in
            AnnotationToolbarSettings.moveTool(tool, to: target)
            self?.rebuild()
        }
        canvas.onMoveColumn = { [weak self] source, insertion in
            AnnotationToolbarSettings.moveColumn(from: source, toInsertion: insertion)
            self?.rebuild()
        }
        canvas.configure(columns: columns, hiddenTools: AnnotationTool.allCases.filter { hiddenTools.contains($0) })
        content.addSubview(canvas)
        self.canvas = canvas


        for (index, column) in columns.enumerated() {
            let center = canvas.frame.minX + 10 + (CGFloat(index) + 0.5) * canvas.columnSpacing - 4
            let title = AnnotationToolbarSettings.columnTitle(column)
            let buttonWidth = min(28, canvas.columnSpacing / 2)
            let up = CallbackButton(frame: CGRect(x: center - buttonWidth, y: 299, width: buttonWidth, height: 24))
            up.title = "←"
            up.toolTip = String(format: L("Move %@ left"), title)
            up.font = .systemFont(ofSize: 14, weight: .medium)
            up.isBordered = false
            up.setAccessibilityLabel("Move \(title) up")
            up.isEnabled = index > 0
            let sourceIndex = index
            up.onClick = { [weak self] in
                AnnotationToolbarSettings.moveColumn(from: sourceIndex, by: -1)
                self?.rebuild()
            }
            content.addSubview(up)

            let down = CallbackButton(frame: CGRect(x: center, y: 299, width: buttonWidth, height: 24))
            down.title = "→"
            down.toolTip = String(format: L("Move %@ right"), title)
            down.font = .systemFont(ofSize: 14, weight: .medium)
            down.isBordered = false
            down.setAccessibilityLabel("Move \(title) down")
            down.isEnabled = index < columns.count - 1
            down.onClick = { [weak self] in
                AnnotationToolbarSettings.moveColumn(from: sourceIndex, by: 1)
                self?.rebuild()
            }
            content.addSubview(down)
        }

        let groupsHeading = NSTextField(labelWithString: L("Toolbar visibility"))
        groupsHeading.font = .systemFont(ofSize: 13, weight: .semibold)
        groupsHeading.frame = CGRect(x: 24, y: 272, width: 170, height: 18)
        content.addSubview(groupsHeading)
        for (row, group) in AnnotationToolbarGroup.allCases.enumerated() {
            let y = 248 - CGFloat(row) * 21
            let box = NSButton(checkboxWithTitle: group.title, target: self, action: #selector(visibilityChanged(_:)))
            box.frame = CGRect(x: 24, y: y, width: 168, height: 19)
            box.font = .systemFont(ofSize: 12)
            box.setAccessibilityLabel(String(format: L("Show %@ buttons"), group.title))
            box.identifier = NSUserInterfaceItemIdentifier("group.\(group.rawValue)")
            box.state = hiddenGroups.contains(group) ? .off : .on
            content.addSubview(box)
        }

        let toolsHeading = NSTextField(labelWithString: L("Tool visibility"))
        toolsHeading.font = .systemFont(ofSize: 13, weight: .semibold)
        toolsHeading.frame = CGRect(x: 230, y: 272, width: 150, height: 18)
        content.addSubview(toolsHeading)
        for (index, tool) in AnnotationTool.allCases.enumerated() {
            let x = 230 + CGFloat(index % 2) * 178
            let y = 248 - CGFloat(index / 2) * 20
            let box = NSButton(checkboxWithTitle: tool.buttonTitle, target: self, action: #selector(visibilityChanged(_:)))
            box.frame = CGRect(x: x, y: y, width: 172, height: 18)
            box.font = .systemFont(ofSize: 12)
            box.setAccessibilityLabel(String(format: L("Show %@"), tool.buttonTitle))
            box.identifier = NSUserInterfaceItemIdentifier("tool.\(tool.rawValue)")
            box.state = hiddenTools.contains(tool) ? .off : .on
            content.addSubview(box)
        }

        let accessibleHeading = NSTextField(labelWithString: L("Accessible tool move"))
        accessibleHeading.font = .systemFont(ofSize: 13, weight: .semibold)
        accessibleHeading.frame = CGRect(x: 24, y: 82, width: 180, height: 18)
        content.addSubview(accessibleHeading)

        let toolPopup = NSPopUpButton(frame: CGRect(x: 24, y: 52, width: 150, height: 24), pullsDown: false)
        toolPopup.setAccessibilityLabel("toolbarEditor.accessible.tool")
        toolPopup.removeAllItems()
        for tool in AnnotationTool.allCases {
            toolPopup.addItem(withTitle: tool.menuTitle)
            toolPopup.itemArray.last?.representedObject = tool.rawValue
        }
        content.addSubview(toolPopup)
        self.toolPopup = toolPopup

        let targetPopup = NSPopUpButton(frame: CGRect(x: 184, y: 52, width: 218, height: 24), pullsDown: false)
        targetPopup.setAccessibilityLabel("toolbarEditor.accessible.target")
        targetPopup.removeAllItems()
        for (index, column) in columns.enumerated() {
            targetPopup.addItem(withTitle: "\(index + 1). \(AnnotationToolbarSettings.columnTitle(column))")
            targetPopup.itemArray.last?.representedObject = "column:\(column.id)"
        }
        targetPopup.addItem(withTitle: L("Hidden area"))
        targetPopup.itemArray.last?.representedObject = "hidden"
        targetPopup.addItem(withTitle: L("New independent column"))
        targetPopup.itemArray.last?.representedObject = "new"
        content.addSubview(targetPopup)
        self.targetPopup = targetPopup

        let move = CallbackButton(frame: CGRect(x: 412, y: 51, width: 142, height: 25))
        move.title = L("Move selected tool")
        move.setAccessibilityLabel("Move selected tool")
        move.onClick = { [weak self] in self?.moveSelectedToolToTarget() }
        content.addSubview(move)

        let earlier = CallbackButton(frame: CGRect(x: 564, y: 51, width: 70, height: 25))
        earlier.title = L("Earlier")
        earlier.setAccessibilityLabel("Move selected tool earlier")
        earlier.onClick = { [weak self] in self?.moveSelectedToolWithinColumn(by: -1) }
        content.addSubview(earlier)

        let later = CallbackButton(frame: CGRect(x: 640, y: 51, width: 70, height: 25))
        later.title = L("Later")
        later.setAccessibilityLabel("Move selected tool later")
        later.onClick = { [weak self] in self?.moveSelectedToolWithinColumn(by: 1) }
        content.addSubview(later)

        let remember = NSButton(checkboxWithTitle: L("Remember last-used tool in each toolbar column"), target: self, action: #selector(rememberSelectionsChanged(_:)))
        remember.frame = CGRect(x: 24, y: 17, width: 510, height: 22)
        remember.font = .systemFont(ofSize: 12)
        remember.state = AnnotationToolbarSettings.rememberSelections() ? .on : .off
        remember.setAccessibilityLabel("Remember last-used tool")
        content.addSubview(remember)

        let restore = NSButton(title: L("Restore Defaults"), target: self, action: #selector(restoreDefaults))
        restore.frame = CGRect(x: 600, y: 12, width: 132, height: 26)
        restore.bezelStyle = .rounded
        content.addSubview(restore)
    }

    @objc private func visibilityChanged(_ sender: NSButton) {
        guard let identifier = sender.identifier?.rawValue else { return }
        if identifier.hasPrefix("group."), let group = AnnotationToolbarGroup(rawValue: String(identifier.dropFirst(6))) {
            AnnotationToolbarSettings.setGroup(group, visible: sender.state == .on)
        }
        if identifier.hasPrefix("tool."), let tool = AnnotationTool(rawValue: String(identifier.dropFirst(5))) {
            AnnotationToolbarSettings.setTool(tool, visible: sender.state == .on)
        }
        rebuild()
    }

    @objc private func rememberSelectionsChanged(_ sender: NSButton) {
        UserDefaults.standard.set(sender.state == .on, forKey: AnnotationToolbarSettings.rememberSelectionsKey)
    }

    private func selectedPopupTool() -> AnnotationTool? {
        guard let raw = toolPopup?.selectedItem?.representedObject as? String else { return nil }
        return AnnotationTool(rawValue: raw)
    }

    private func moveSelectedToolToTarget() {
        guard let tool = selectedPopupTool(), let target = targetPopup?.selectedItem?.representedObject as? String else { return }
        if target == "hidden" {
            AnnotationToolbarSettings.moveTool(tool, to: .hidden)
        } else if target == "new" {
            AnnotationToolbarSettings.moveTool(tool, to: .newColumn)
        } else if target.hasPrefix("column:") {
            AnnotationToolbarSettings.moveToolToColumnEnd(tool, columnID: String(target.dropFirst(7)))
        }
        rebuild()
    }

    private func moveSelectedToolWithinColumn(by delta: Int) {
        guard let tool = selectedPopupTool() else { return }
        AnnotationToolbarSettings.moveToolWithinColumn(tool, by: delta)
        rebuild()
    }

    @objc private func restoreDefaults() {
        AnnotationToolbarSettings.reset()
        rebuild()
    }
}
