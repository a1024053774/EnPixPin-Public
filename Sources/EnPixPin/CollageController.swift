import AppKit
import ImageIO

// Vertical/horizontal/free layouts, spacing/margin/background adjustments, copy/save/edit,
// >29,000px save-only limit, JPG only when opaque and both sides <= 65,000px.

enum CollageLayout: String, Codable {
    case vertical
    case horizontal
    case free
}

enum CollageBackground: String, Codable {
    case transparent
    case white
    case black

    var isOpaque: Bool { self != .transparent }

    var color: CGColor? {
        switch self {
        case .transparent: return nil
        case .white: return CGColor(gray: 1, alpha: 1)
        case .black: return CGColor(gray: 0, alpha: 1)
        }
    }
}

struct CollageItem: Codable {
    let id: UUID
    var path: String
    /// Free-layout origin in output pixels (top-left origin); nil until positioned.
    var freeX: Double?
    var freeY: Double?
}

struct CollageState: Codable {
    var items: [CollageItem]
    var layout: CollageLayout
    var spacing: Double
    var margin: Double
    var background: CollageBackground
}

enum CollageComposer {
    static let saveOnlyLimit: Double = 29_000
    static let jpegLimit: Double = 65_000

    /// Computes the output canvas size in pixels for the ordered layout modes.
    static func canvasSize(sizes: [CGSize], layout: CollageLayout, spacing: Double, margin: Double, freePositions: [CGPoint] = []) -> CGSize {
        guard !sizes.isEmpty else { return .zero }
        switch layout {
        case .vertical:
            let width = sizes.map(\.width).max() ?? 0
            let height = sizes.map(\.height).reduce(0, +) + spacing * CGFloat(sizes.count - 1)
            return CGSize(width: width + margin * 2, height: height + margin * 2)
        case .horizontal:
            let width = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(sizes.count - 1)
            let height = sizes.map(\.height).max() ?? 0
            return CGSize(width: width + margin * 2, height: height + margin * 2)
        case .free:
            var maxX: CGFloat = 0
            var maxY: CGFloat = 0
            for (index, size) in sizes.enumerated() {
                let position = index < freePositions.count ? freePositions[index] : .zero
                maxX = max(maxX, position.x + size.width)
                maxY = max(maxY, position.y + size.height)
            }
            return CGSize(width: maxX + margin * 2, height: maxY + margin * 2)
        }
    }

    /// Item origins (top-left coordinates) within the canvas, margins applied.
    static func itemOrigins(sizes: [CGSize], layout: CollageLayout, spacing: Double, margin: Double, canvas: CGSize, freePositions: [CGPoint] = []) -> [CGPoint] {
        switch layout {
        case .vertical:
            var y = margin
            var origins: [CGPoint] = []
            for size in sizes {
                origins.append(CGPoint(x: margin, y: y))
                y += size.height + spacing
            }
            return origins
        case .horizontal:
            var x = margin
            var origins: [CGPoint] = []
            for size in sizes {
                origins.append(CGPoint(x: x, y: margin))
                x += size.width + spacing
            }
            return origins
        case .free:
            return sizes.enumerated().map { index, _ in
                let position = index < freePositions.count ? freePositions[index] : .zero
                return CGPoint(x: position.x + margin, y: position.y + margin)
            }
        }
    }

    static func saveOnly(canvas: CGSize) -> Bool {
        canvas.width > saveOnlyLimit || canvas.height > saveOnlyLimit
    }

    static func jpegAllowed(canvas: CGSize, background: CollageBackground) -> Bool {
        background.isOpaque && canvas.width <= jpegLimit && canvas.height <= jpegLimit
    }

    /// Composes the collage into a bitmap image. Top-left-first drawing; alpha preserved when
    /// the background is transparent.
    static func compose(images: [CGImage], layout: CollageLayout, spacing: Double, margin: Double, background: CollageBackground, freePositions: [CGPoint] = []) -> CGImage? {
        guard !images.isEmpty else { return nil }
        let sizes = images.map { CGSize(width: $0.width, height: $0.height) }
        let canvas = canvasSize(sizes: sizes, layout: layout, spacing: spacing, margin: margin, freePositions: freePositions)
        guard canvas.width >= 1, canvas.height >= 1, canvas.width <= 100_000, canvas.height <= 100_000 else { return nil }
        let width = Int(canvas.width.rounded(.up))
        let height = Int(canvas.height.rounded(.up))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo) else { return nil }
        if let color = background.color {
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let origins = itemOrigins(sizes: sizes, layout: layout, spacing: spacing, margin: margin, canvas: canvas, freePositions: freePositions)
        for (index, image) in images.enumerated() {
            let origin = origins[index]
            // CGContext is bottom-left: flip the top-first origin.
            let drawY = CGFloat(height) - origin.y - sizes[index].height
            context.draw(image, in: CGRect(x: origin.x, y: drawY, width: sizes[index].width, height: sizes[index].height))
        }
        return context.makeImage()
    }
}

@MainActor
final class CollageController: NSObject {
    private var window: NSWindow?
    private(set) var state = CollageState(items: [], layout: .vertical, spacing: 24, margin: 0, background: .transparent)
    private var images: [UUID: CGImage] = [:]
    private var listView: NSStackView?
    private var previewContainer: NSView?
    private var canvasLabel: NSTextField?
    private var limitLabel: NSTextField?
    private var copyButton: NSButton?
    private var editButton: NSButton?
    /// Scale factor of the on-screen preview relative to output pixels.
    private var previewScale: CGFloat = 1
    private var draggedItem: UUID?

    static var stateURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("EnPixPin", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("collage-state.json")
    }()

    override init() {
        super.init()
        restore()
    }

    // MARK: - state persistence / recovery

    func persist() {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: CollageController.stateURL, options: .atomic)
        }
    }

    private func restore() {
        guard let data = try? Data(contentsOf: CollageController.stateURL),
              let stored = try? JSONDecoder().decode(CollageState.self, from: data) else { return }
        var valid: [CollageItem] = []
        for item in stored.items where FileManager.default.fileExists(atPath: item.path) {
            valid.append(item)
            if let image = CollageController.loadImage(path: item.path) {
                images[item.id] = image
            }
        }
        if !valid.isEmpty {
            state = stored
            state.items = valid
        }
    }

    static func loadImage(path: String) -> CGImage? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    func addImage(path: String) {
        guard let image = CollageController.loadImage(path: path) else { return }
        let item = CollageItem(id: UUID(), path: path)
        state.items.append(item)
        images[item.id] = image
        persist()
        rebuild()
    }

    // MARK: - composition

    private func orderedImages() -> [CGImage] {
        state.items.compactMap { images[$0.id] }
    }

    private func freePositions() -> [CGPoint] {
        state.items.enumerated().map { index, item in
            if let x = item.freeX, let y = item.freeY { return CGPoint(x: x, y: y) }
            // default cascade for never-positioned items
            return CGPoint(x: Double(index) * 30, y: Double(index) * 30)
        }
    }

    func composedImage() -> CGImage? {
        CollageComposer.compose(
            images: orderedImages(),
            layout: state.layout,
            spacing: state.spacing,
            margin: state.margin,
            background: state.background,
            freePositions: state.layout == .free ? freePositions() : []
        )
    }

    func copyToClipboard() {
        guard let image = composedImage() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: .zero) as NSPasteboardWriting])
        if let tiff = NSImage(cgImage: image, size: .zero).tiffRepresentation {
            NSPasteboard.general.setData(tiff, forType: .tiff)
        }
    }

    @discardableResult
    func save(to url: URL, format: String) -> Bool {
        guard let image = composedImage() else { return false }
        let type = (format == "jpg" ? "public.jpeg" : "public.png") as CFString
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }

    // MARK: - window

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 620), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L("EnPixPin Collage")
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        window.delegate = self

        let content = NSView(frame: CGRect(x: 0, y: 0, width: 900, height: 620))
        window.contentView = content

        // left: item list
        let listScroll = NSScrollView(frame: CGRect(x: 0, y: 60, width: 160, height: 560))
        let list = NSStackView()
        list.orientation = .vertical
        list.spacing = 6
        list.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        listScroll.documentView = list
        content.addSubview(listScroll)
        listView = list

        let addButton = NSButton(title: L("拖入、粘贴或添加图片"), target: self, action: #selector(addImageClicked))
        addButton.frame = CGRect(x: 8, y: 16, width: 150, height: 30)
        addButton.bezelStyle = .rounded
        addButton.identifier = NSUserInterfaceItemIdentifier("collage.add")
        addButton.setAccessibilityLabel("collage.add")
        content.addSubview(addButton)

        // center: preview
        let preview = NSView(frame: CGRect(x: 170, y: 60, width: 560, height: 550))
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor.underPageBackgroundColor.cgColor
        content.addSubview(preview)
        previewContainer = preview

        // right: settings column
        let layoutControl = NSSegmentedControl(labels: [L("纵向"), L("横向"), L("自由")], trackingMode: .selectOne, target: self, action: #selector(layoutChanged(_:)))
        layoutControl.frame = CGRect(x: 740, y: 570, width: 150, height: 26)
        layoutControl.identifier = NSUserInterfaceItemIdentifier("collage.layout")
        layoutControl.setAccessibilityLabel("collage.layout")
        content.addSubview(layoutControl)

        let canvasLabelView = NSTextField(labelWithString: "")
        canvasLabelView.frame = CGRect(x: 740, y: 540, width: 160, height: 18)
        canvasLabelView.font = .systemFont(ofSize: 11)
        content.addSubview(canvasLabelView)
        canvasLabel = canvasLabelView

        let limitLabelView = NSTextField(labelWithString: "")
        limitLabelView.frame = CGRect(x: 740, y: 520, width: 160, height: 32)
        limitLabelView.font = .systemFont(ofSize: 10)
        limitLabelView.textColor = .systemOrange
        limitLabelView.cell?.wraps = true
        content.addSubview(limitLabelView)
        limitLabel = limitLabelView

        let spacingLabel = NSTextField(labelWithString: L("间距"))
        spacingLabel.frame = CGRect(x: 740, y: 492, width: 60, height: 18)
        content.addSubview(spacingLabel)
        let spacingField = NSTextField(frame: CGRect(x: 800, y: 490, width: 90, height: 22))
        spacingField.identifier = NSUserInterfaceItemIdentifier("collage.spacing")
        spacingField.setAccessibilityLabel("collage.spacing")
        spacingField.target = self
        spacingField.action = #selector(spacingChanged(_:))
        content.addSubview(spacingField)
        spacingField.tag = 991

        let marginLabel = NSTextField(labelWithString: L("外边距"))
        marginLabel.frame = CGRect(x: 740, y: 462, width: 60, height: 18)
        content.addSubview(marginLabel)
        let marginField = NSTextField(frame: CGRect(x: 800, y: 460, width: 90, height: 22))
        marginField.identifier = NSUserInterfaceItemIdentifier("collage.margin")
        marginField.setAccessibilityLabel("collage.margin")
        marginField.target = self
        marginField.action = #selector(spacingChanged(_:))
        content.addSubview(marginField)
        marginField.tag = 992

        let backgroundLabel = NSTextField(labelWithString: L("背景"))
        backgroundLabel.frame = CGRect(x: 740, y: 432, width: 60, height: 18)
        content.addSubview(backgroundLabel)
        let backgroundPopup = NSPopUpButton(frame: CGRect(x: 800, y: 428, width: 100, height: 24), pullsDown: false)
        backgroundPopup.addItems(withTitles: [L("透明"), L("白色"), L("黑色")])
        backgroundPopup.identifier = NSUserInterfaceItemIdentifier("collage.background")
        backgroundPopup.setAccessibilityLabel("collage.background")
        backgroundPopup.target = self
        backgroundPopup.action = #selector(backgroundChanged(_:))
        content.addSubview(backgroundPopup)

        let saveButton = NSButton(title: L("保存…"), target: self, action: #selector(saveClicked))
        saveButton.frame = CGRect(x: 740, y: 80, width: 150, height: 30)
        saveButton.identifier = NSUserInterfaceItemIdentifier("collage.save")
        saveButton.setAccessibilityLabel("collage.save")
        content.addSubview(saveButton)

        let copy = NSButton(title: L("复制拼图"), target: self, action: #selector(copyClicked))
        copy.frame = CGRect(x: 740, y: 40, width: 150, height: 30)
        copy.identifier = NSUserInterfaceItemIdentifier("collage.copy")
        copy.setAccessibilityLabel("collage.copy")
        content.addSubview(copy)
        copyButton = copy

        rebuild()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func rebuild() {
        guard let listView, let previewContainer, let window else { return }
        // list thumbnails
        for view in listView.arrangedSubviews { listView.removeArrangedSubview(view); view.removeFromSuperview() }
        for item in state.items {
            let row = NSTextField(labelWithString: URL(fileURLWithPath: item.path).lastPathComponent)
            row.font = .systemFont(ofSize: 10)
            row.lineBreakMode = .byTruncatingMiddle
            listView.addArrangedSubview(row)
        }
        // preview
        for subview in previewContainer.subviews { subview.removeFromSuperview() }
        guard let composed = composedImage() else {
            canvasLabel?.stringValue = ""
            return
        }
        let maxW = previewContainer.bounds.width - 20
        let maxH = previewContainer.bounds.height - 20
        let scale = min(maxW / CGFloat(composed.width), maxH / CGFloat(composed.height), 1)
        previewScale = scale
        let sizes = orderedImages().map { CGSize(width: $0.width, height: $0.height) }
        let canvas = CollageComposer.canvasSize(sizes: sizes, layout: state.layout, spacing: state.spacing, margin: state.margin, freePositions: state.layout == .free ? freePositions() : [])
        let origins = CollageComposer.itemOrigins(sizes: sizes, layout: state.layout, spacing: state.spacing, margin: state.margin, canvas: canvas, freePositions: state.layout == .free ? freePositions() : [])
        let canvasViewW = canvas.width * scale
        let canvasViewH = canvas.height * scale
        let originX = (previewContainer.bounds.width - canvasViewW) / 2
        let originY = (previewContainer.bounds.height - canvasViewH) / 2

        let backgroundView = NSView(frame: CGRect(x: originX, y: originY, width: canvasViewW, height: canvasViewH))
        backgroundView.wantsLayer = true
        switch state.background {
        case .transparent: backgroundView.layer?.backgroundColor = NSColor.clear.cgColor
        case .white: backgroundView.layer?.backgroundColor = NSColor.white.cgColor
        case .black: backgroundView.layer?.backgroundColor = NSColor.black.cgColor
        }
        previewContainer.addSubview(backgroundView)

        for (index, item) in state.items.enumerated() {
            guard index < origins.count, let image = images[item.id] else { continue }
            let origin = origins[index]
            let viewWidth = sizes[index].width * scale
            let viewHeight = sizes[index].height * scale
            // preview is bottom-left origin like all AppKit views; item origins are top-first
            let x = originX + origin.x * scale
            let y = originY + canvasViewH - origin.y * scale - viewHeight
            let imageView = CollageItemView(frame: CGRect(x: x, y: y, width: viewWidth, height: viewHeight))
            imageView.image = NSImage(cgImage: image, size: NSSize(width: viewWidth, height: viewHeight))
            imageView.itemID = item.id
            imageView.controller = self
            backgroundView.superview?.addSubview(imageView)
        }

        let width = Int(canvas.width.rounded(.up))
        let height = Int(canvas.height.rounded(.up))
        canvasLabel?.stringValue = "画布尺寸 \(width) × \(height)"
        let saveOnly = CollageComposer.saveOnly(canvas: canvas)
        copyButton?.isEnabled = !saveOnly
        limitLabel?.stringValue = saveOnly ? "画布超过 29,000 像素：仅支持保存" : ""
        window.contentView?.needsDisplay = true
    }

    /// Free-layout drag: moves the item by a view-space delta converted back to output pixels.
    func itemDragged(_ id: UUID, dx: CGFloat, dy: CGFloat) {
        guard state.layout == .free, previewScale > 0, let index = state.items.firstIndex(where: { $0.id == id }) else { return }
        var item = state.items[index]
        item.freeX = (item.freeX ?? Double(index) * 30) + Double(dx / previewScale)
        item.freeY = (item.freeY ?? Double(index) * 30) + Double(dy / previewScale)
        state.items[index] = item
        persist()
        rebuild()
    }

    // MARK: - controls

    @objc private func addImageClicked() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .bmp, .gif]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let self else { return }
            for url in panel.urls { self.addImage(path: url.path) }
        }
    }

    @objc private func layoutChanged(_ sender: NSSegmentedControl) {
        state.layout = [CollageLayout.vertical, .horizontal, .free][max(0, min(2, sender.selectedSegment))]
        persist()
        rebuild()
    }

    @objc private func spacingChanged(_ sender: NSTextField) {
        let value = Double(sender.stringValue) ?? 0
        if sender.tag == 991 { state.spacing = max(0, value) }
        if sender.tag == 992 { state.margin = max(0, value) }
        persist()
        rebuild()
    }

    @objc private func backgroundChanged(_ sender: NSPopUpButton) {
        state.background = [CollageBackground.transparent, .white, .black][max(0, min(2, sender.indexOfSelectedItem))]
        persist()
        rebuild()
    }

    @objc private func copyClicked() {
        copyToClipboard()
    }

    @objc private func saveClicked() {
        guard let window else { return }
        let canvas = CollageComposer.canvasSize(
            sizes: orderedImages().map { CGSize(width: $0.width, height: $0.height) },
            layout: state.layout, spacing: state.spacing, margin: state.margin,
            freePositions: state.layout == .free ? freePositions() : [])
        let panel = NSSavePanel()
        panel.allowedContentTypes = CollageComposer.jpegAllowed(canvas: canvas, background: state.background) ? [.png, .jpeg] : [.png]
        panel.nameFieldStringValue = "EnPixPin-collage.png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let format = url.pathExtension.lowercased() == "jpg" || url.pathExtension.lowercased() == "jpeg" ? "jpg" : "png"
            _ = self.save(to: url, format: format)
        }
    }

    // MARK: - automation support

    /// Sets the whole state at once (test automation / recovery) and rebuilds if visible.
    func applyState(_ newState: CollageState) {
        state = newState
        images.removeAll()
        for item in state.items {
            if let image = CollageController.loadImage(path: item.path) {
                images[item.id] = image
            }
        }
        persist()
        rebuild()
    }
}

private final class CollageItemView: NSImageView {
    var itemID: UUID?
    weak var controller: CollageController?
    private var dragStart: NSPoint?

    override func mouseDown(with event: NSEvent) {
        dragStart = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, let itemID, let controller else { return }
        let now = event.locationInWindow
        controller.itemDragged(itemID, dx: now.x - dragStart.x, dy: -(now.y - dragStart.y))
        self.dragStart = now
    }
}

extension CollageController: NSWindowDelegate {}
