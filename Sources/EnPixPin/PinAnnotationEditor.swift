import AppKit
import EnPixPinUI

@MainActor
final class PinAnnotationEditorController: NSObject, NSWindowDelegate {
    static let shared = PinAnnotationEditorController()

    private var panel: NSPanel?
    private var completion: (([Annotation]?) -> Void)?

    func edit(image: CGImage, scale: CGFloat, completion: @escaping ([Annotation]?) -> Void) {
        panel?.close()
        self.completion = completion
        let pointSize = NSSize(width: CGFloat(image.width) / max(scale, 0.1), height: CGFloat(image.height) / max(scale, 0.1))
        let maxSize = NSSize(width: 1100, height: 750)
        var viewSize = pointSize
        if viewSize.width > maxSize.width || viewSize.height > maxSize.height {
            let factor = min(maxSize.width / viewSize.width, maxSize.height / viewSize.height)
            viewSize = NSSize(width: viewSize.width * factor, height: viewSize.height * factor)
        }
        let session = AnnotationSession()
        let toolbar = PinStyleToolbarView()
        let tools: [AnnotationTool] = [.rectangle, .ellipse, .arrow, .line, .pen, .mosaic]
        let remember = AnnotationInteractionSettings.stored().rememberToolInPin
        let remembered = remember ? AnnotationInteractionSettings.rememberedTool() : nil
        session.setTool(remembered.flatMap { tools.contains($0) ? $0 : nil } ?? .rectangle, remember: false)
        let toolButtons = tools.map { tool in
            let button = toolbar.addIconButton(tool.symbolName, tooltip: tool.help(inCapture: false)) { [weak session] in
                session?.setTool(tool, remember: remember)
            }
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            return button
        }
        toolbar.addSeparator()
        let undo = toolbar.addIconButton("arrow.uturn.backward", tooltip: L("Undo mark")) { [weak session] in session?.undo() }
        let redo = toolbar.addIconButton("arrow.uturn.forward", tooltip: L("Redo mark")) { [weak session] in session?.redo() }
        toolbar.addSeparator()
        toolbar.addIconButton("xmark", tooltip: L("Cancel")) { [weak self] in self?.panel?.close() }
        let done = toolbar.addPrimaryButton(L("Done")) { [weak self, weak session] in
            guard let self, let session else { return }
            let callback = self.completion
            self.completion = nil
            self.panel?.close()
            callback?(session.annotations)
        }
        done.keyEquivalent = "\r"
        ToolbarHint.install(in: toolbar)

        let width = ceil(toolbar.fittingSize.width)
        let contentWidth = max(width, viewSize.width) + 24
        let content = NSView(frame: CGRect(x: 0, y: 0, width: contentWidth, height: viewSize.height + PinStyle.toolbarHeight + 36))
        toolbar.frame = CGRect(x: (contentWidth - width) / 2, y: viewSize.height + 24, width: width, height: PinStyle.toolbarHeight)
        content.addSubview(toolbar)
        let canvas = PinAnnotationCanvas(
            image: image,
            session: session,
            frame: CGRect(x: (contentWidth - viewSize.width) / 2, y: 12, width: viewSize.width, height: viewSize.height),
            imagePointSize: pointSize
        )
        content.addSubview(canvas)
        session.onChange = { [weak canvas, weak session] in
            guard let session else { return }
            canvas?.needsDisplay = true
            undo.isEnabled = session.undoCount > 0
            redo.isEnabled = session.redoCount > 0
            for (tool, button) in zip(tools, toolButtons) {
                let selected = session.tool == tool
                button.contentTintColor = selected ? .white : .labelColor
                button.layer?.backgroundColor = selected ? NSColor.controlAccentColor.cgColor : nil
            }
        }
        session.onChange?()

        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: content.bounds.size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = L("Mark")
        panel.contentView = content
        panel.center()
        panel.level = .floating
        panel.delegate = self
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        panel = nil
        let callback = completion
        completion = nil
        callback?(nil)
    }
}

final class PinAnnotationCanvas: NSView {
    let image: CGImage
    let session: AnnotationSession
    let imagePointSize: NSSize

    init(image: CGImage, session: AnnotationSession, frame: NSRect, imagePointSize: NSSize) {
        self.image = image
        self.session = session
        self.imagePointSize = imagePointSize
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func imagePoint(for event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x * imagePointSize.width / bounds.width, y: local.y * imagePointSize.height / bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.interpolationQuality = .high
        // NSView and the annotation renderer both use a bottom-left origin.
        context.draw(image, in: bounds)
        context.restoreGState()
        AnnotationRenderer.drawAnnotations(
            session.annotations,
            draft: session.draft,
            selectedID: nil,
            transform: { point in
                CGPoint(x: point.x * self.bounds.width / self.imagePointSize.width, y: point.y * self.bounds.height / self.imagePointSize.height)
            },
            scale: 1,
            showSelection: false,
            canvasSize: bounds.size
        )
    }

    override func mouseDown(with event: NSEvent) {
        session.beginDraft(at: imagePoint(for: event))
    }

    override func mouseDragged(with event: NSEvent) {
        session.updateDraft(end: imagePoint(for: event), constrained: event.modifierFlags.contains(.shift))
    }

    override func mouseUp(with event: NSEvent) {
        session.updateDraft(end: imagePoint(for: event), constrained: false)
        session.commitDraft()
    }
}
