import AppKit

/// Route panel events even when AppKit dispatches directly to a non-key window.
class CaptureToolPanel: NSPanel {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .mouseMoved { ToolbarHint.move(in: self, point: event.locationInWindow) }
        super.sendEvent(event)
    }
}

extension NSButton {
    func showToolbarLabel(_ text: String) {
        title = text
        font = .systemFont(ofSize: 12, weight: .medium)
        imagePosition = .imageLeading
        imageHugsTitle = true
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }
}

/// The capture panels live above AppKit's standard tooltip windows. Keep a single
/// non-key, click-through hint attached to the button's window, even over a full-screen capture.
@MainActor
final class ToolbarHint: NSView {
    private static weak var active: ToolbarHint?
    private var pending: DispatchWorkItem?
    private var bubble: NSPanel?
    private static var monitor: Any?
    private static let attached = NSHashTable<ToolbarHint>.weakObjects()
    private let help: String

    static func install(in root: NSView) {
        if let button = root as? NSButton, let title = button.toolTip, !title.isEmpty {
            let text = instruction(for: title)
            button.toolTip = nil
            button.setAccessibilityHelp(text)
            button.subviews.compactMap { $0 as? ToolbarHint }.forEach { $0.dismiss(); $0.removeFromSuperview() }
            button.addSubview(ToolbarHint(text, frame: button.bounds))
        } else {
            root.subviews.forEach { install(in: $0) }
        }
    }

    private static func instruction(for title: String) -> String {
        if title == L("Auto scroll") { return title + " · " + L("Start or stop scrolling the selected area automatically") }
        if title == L("Vertical / horizontal") { return title + " · " + L("Switch direction and restart stitching") }
        if title == L("Extract Text") { return title + " · " + L("Recognize text in this image for copying or translation") }
        if title == L("Edit") { return title + " · " + L("Open the image in the annotation editor") }
        if title == L("Pin") { return title + " · " + L("Keep this image above other windows") }
        if title == L("Copy") { return title + " · " + L("Copy this image to the clipboard") }
        if title == L("Save") { return title + " · " + L("Choose where to save the image") }
        if title == L("Record") { return title + " · " + L("Start recording the selected area") }
        if title == L("Pause") { return title + " · " + L("Pause the recording and keep the existing footage") }
        if title == L("Resume") { return title + " · " + L("Continue recording in the same file") }
        if title == L("Cancel") { return title + " · " + L("Discard this operation and return to the screen") }
        if title == L("Close") { return title + " · " + L("Close this toolbar without saving") }
        if title == L("Stop") { return title + " · " + L("End the recording and prepare the video") }
        if title == L("Rounded screenshot") { return title + " · " + L("Round the corners of the captured image") }
        if title == L("Lock aspect ratio") { return title + " · " + L("Keep the current proportions while resizing") }
        if title == L("Shadow/border effects") { return title + " · " + L("Adjust the border and shadow of the screenshot") }
        if title == L("Refresh screenshot") { return title + " · " + L("Capture the current screen again without leaving selection") }
        return title
    }

    private init(_ text: String, frame: CGRect) {
        help = text
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        setAccessibilityElement(false)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self))
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.acceptsMouseMovedEvents = true
        Self.attached.add(self)
        NotificationCenter.default.addObserver(self, selector: #selector(detach), name: NSWindow.willCloseNotification, object: window)
        // Nonactivating panels and borderless buttons do not reliably deliver
        // tracking-area transitions to a click-through child. Route local moves too.
        guard Self.monitor == nil else { return }
        Self.monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { event in
            if event.type == .mouseMoved, let window = event.window {
                let point = event.locationInWindow
                if !(window is CaptureToolPanel) { Self.move(in: window, point: point) }
            } else {
                Self.active?.dismiss()
            }
            return event
        }
    }

    static func move(in window: NSWindow, point: CGPoint) {
        let next = Self.attached.allObjects.first { hint in
            guard hint.window === window, let owner = hint.superview, !owner.isHiddenOrHasHiddenAncestor else { return false }
            let local = owner.convert(point, from: nil)
            return owner.bounds.contains(local) && owner.visibleRect.contains(local)
        }
        if Self.active !== next {
            Self.active?.dismiss()
            next?.schedule()
        }
    }

    @objc private func detach() {
        dismiss()
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        Self.attached.remove(self)
        if Self.attached.allObjects.isEmpty, let monitor = Self.monitor {
            NSEvent.removeMonitor(monitor)
            Self.monitor = nil
        }
    }

    override func mouseEntered(with event: NSEvent) { schedule() }
    override func mouseMoved(with event: NSEvent) {
        if let window { Self.move(in: window, point: event.locationInWindow) }
    }

    private func schedule() {
        guard Self.active !== self else { return }
        Self.active?.dismiss()
        Self.active = self
        // Start the dwell deadline in the mouse event itself. A queued task may
        // otherwise start its sleep only after a busy capture has finished processing.
        let item = DispatchWorkItem { [weak self] in
            guard let self, Self.active === self else { return }
            self.show()
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(210), execute: item)
    }

    override func mouseExited(with event: NSEvent) { dismiss() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        detach()
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func dismiss() {
        pending?.cancel()
        pending = nil
        if Self.active === self { Self.active = nil }
        if let bubble {
            bubble.parent?.removeChildWindow(bubble)
            bubble.orderOut(nil)
            self.bubble = nil
        }
    }

    private func show() {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor,
              let screen = window.screen, !visibleRect.isEmpty else { return }
        guard let button = superview else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds.intersection(button.visibleRect), to: nil))
        let safe = screen.frame.insetBy(dx: 8, dy: 8)
        let label = NSTextField(wrappingLabelWithString: help)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        let width = min(safe.width - 24, 340, ceil(label.fittingSize.width) + 12)
        let height = ceil(label.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 500)).height)
        label.frame = CGRect(x: 12, y: 7, width: width, height: height)
        var frame = CGRect(x: anchor.midX - (width + 24)/2, y: anchor.minY - height - 25, width: width + 24, height: height + 14)
        frame.origin.x = min(max(frame.minX, safe.minX), safe.maxX - frame.width)
        // Annotation styles occupy a second floating row. Keep both rows readable.
        let rows = NSApp.windows.filter {
            $0 !== window && $0.isVisible && $0.level == window.level && $0.frame.height < 100 &&
            $0.frame.maxY <= anchor.minY && $0.frame.intersects(frame)
        }
        if let bottom = rows.map(\.frame.minY).min() { frame.origin.y = bottom - frame.height - 6 }
        if frame.minY < safe.minY { frame.origin.y = anchor.maxY + 11 }
        let panel = NSPanel(contentRect: frame.integral, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.identifier = .init("toolbar.hint")
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .init(rawValue: window.level.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = effectiveAppearance
        let surface = NSVisualEffectView(frame: CGRect(origin: .zero, size: frame.size))
        surface.material = .popover
        surface.state = .active
        surface.blendingMode = .behindWindow
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 10
        surface.layer?.masksToBounds = true
        surface.addSubview(label)
        panel.contentView = surface
        bubble = panel
        window.addChildWindow(panel, ordered: .above)
        panel.orderFrontRegardless()

    }
}

extension BuiltinShortcuts {
    static func hint(_ text: String, _ name: String, scope: Scope = .capture) -> String {
        guard let action = actions.first(where: { $0.scope == scope && $0.name == name }) else { return text }
        return text + "   " + action.displayBinding
    }
}

extension AnnotationTool {
    func help(inCapture: Bool) -> String {
        let (instruction, key): (String, String?) = switch self {
        case .rectangle: ("Drag to outline a rectangular area", "geometry")
        case .ellipse: ("Drag to circle an area", nil)
        case .line: ("Drag between two points to draw a line", nil)
        case .arrow: ("Drag toward the detail you want to point out", "arrow")
        case .pen: ("Drag to draw freehand", "pencil")
        case .marker: ("Drag over text to highlight it", "highlighter")
        case .text: ("Click on the image to type a note", "text")
        case .serial: ("Click to place the next number", "serialNumber")
        case .mosaic: ("Drag over private information to obscure it", "mosaic")
        case .eraser: ("Drag over marks to remove them", "eraser")
        case .spotlight: ("Drag to highlight an area and dim the rest", "spotlight")
        case .brokenLine: ("Connect points with straight segments", "brokenLine")
        case .magnifier: ("Drag to enlarge a detail", "magnifier")
        case .watermark: ("Add a watermark to the selection", "watermark")
        }
        let text = menuTitle + " · " + L(instruction)
        return inCapture ? key.map { BuiltinShortcuts.hint(text, $0, scope: .annotation) } ?? text : text
    }
}
