import AppKit

enum DesktopMode: String {
    case floatingBall = "floatingBall"
    case toolbar = "toolbar"
    case disabled = "disabled"

    static func stored() -> DesktopMode {
        DesktopMode(rawValue: UserDefaults.standard.string(forKey: "desktop.mode") ?? floatingBall.rawValue) ?? floatingBall
    }
}

/// mode is the default, the ball stays above normal windows, can be dragged and snaps to the
/// nearest horizontal screen edge; clicks perform the same configurable actions as the
@MainActor
final class FloatingBallController: NSObject {
    var onFilesDropped: (([URL], CGPoint) -> Void)?
    static let ballSize: CGFloat = 52

    private var panel: NSPanel?
    private var mode: DesktopMode = .disabled
    private let clickHandler: (MenuClickAction) -> Void
    private var hidden = false

    init(clickHandler: @escaping (MenuClickAction) -> Void) {
        self.clickHandler = clickHandler
        super.init()
        apply(mode: DesktopMode.stored(), persist: false)
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged), name: UserDefaults.didChangeNotification, object: nil)
    }

    @objc private func defaultsChanged() {
        let mode = DesktopMode.stored()
        if mode != self.mode { apply(mode: mode, persist: false) }
    }

    func apply(mode: DesktopMode, persist: Bool = true) {
        self.mode = mode
        if persist {
            UserDefaults.standard.set(mode.rawValue, forKey: "desktop.mode")
        }
        rebuild()
    }

    /// Hidden while a capture/long-shot/recording session is active so the ball can never be
    /// captured or block overlays.
    func setSessionHidden(_ hidden: Bool) {
        self.hidden = hidden
        panel?.alphaValue = hidden ? 0 : 1
        panel?.ignoresMouseEvents = hidden
    }

    private func rebuild() {
        panel?.close()
        panel = nil
        guard mode != .disabled else { return }
        switch mode {
        case .floatingBall:
            makeBall()
        case .toolbar:
            makeToolbar()
        case .disabled:
            break
        }
    }

    private func storedOrigin(size: CGSize) -> CGPoint {
        let defaults = UserDefaults.standard
        if let x = defaults.object(forKey: "desktop.ball.x") as? Double, let y = defaults.object(forKey: "desktop.ball.y") as? Double {
            return CGPoint(x: x, y: y)
        }
        guard let screen = NSScreen.main else { return CGPoint(x: 100, y: 400) }
        return CGPoint(x: screen.frame.maxX - size.width - 12, y: screen.frame.midY - size.height / 2)
    }

    private func makePanel(size: CGSize) -> NSPanel {
        let panel = FloatingDropPanel(contentRect: CGRect(origin: storedOrigin(size: size), size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.onFilesDropped = { [weak self] urls, point in
            Task { @MainActor in self?.onFilesDropped?(urls, point) }
        }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        return panel
    }

    private func makeBall() {
        let size = CGSize(width: Self.ballSize, height: Self.ballSize)
        let panel = makePanel(size: size)
        let view = FloatingBallView(frame: CGRect(origin: .zero, size: size), compact: false)
        wire(view, in: panel)
        panel.contentView = view
        panel.orderFront(nil)
        self.panel = panel
    }

    private func makeToolbar() {
        let size = CGSize(width: 132, height: 44)
        let panel = makePanel(size: size)
        let view = FloatingBallView(frame: CGRect(origin: .zero, size: size), compact: true)
        wire(view, in: panel)
        panel.contentView = view
        panel.orderFront(nil)
        self.panel = panel
    }

    private func wire(_ view: FloatingBallView, in panel: NSPanel) {
        view.onClick = { [weak self] clickCount, button in
            guard let self else { return }
            let action: MenuClickAction
            switch (button, clickCount >= 2) {
            case (1, false): action = .stored("menuClick.single", defaultValue: .screenshot)
            case (1, true): action = .stored("menuClick.double", defaultValue: .none)
            default: action = .stored("menuClick.middle", defaultValue: .pin)
            }
            self.clickHandler(action)
        }
        view.onDrag = { [weak panel] translation in
            guard let panel else { return }
            var origin = panel.frame.origin
            origin.x += translation.x
            origin.y += translation.y
            panel.setFrameOrigin(origin)
        }
        view.onDragEnd = { [weak panel, weak self] in
            guard let panel, let self else { return }
            self.snapToEdge(panel)
            let origin = panel.frame.origin
            UserDefaults.standard.set(origin.x, forKey: "desktop.ball.x")
            UserDefaults.standard.set(origin.y, forKey: "desktop.ball.y")
        }
    }

    nonisolated private func snapToEdge(_ panel: NSPanel) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(panel.frame) }) ?? NSScreen.main else { return }
        var frame = panel.frame
        let margin: CGFloat = 8
        let leftDistance = abs(frame.minX - screen.frame.minX)
        let rightDistance = abs(frame.maxX - screen.frame.maxX)
        if leftDistance <= rightDistance {
            frame.origin.x = screen.frame.minX + margin
        } else {
            frame.origin.x = screen.frame.maxX - frame.width - margin
        }
        frame.origin.y = min(max(frame.origin.y, screen.frame.minY + margin), screen.frame.maxY - frame.height - margin)
        panel.setFrame(frame, display: true, animate: true)
    }
}

private final class FloatingBallView: NSView {
    var onClick: ((Int, Int) -> Void)?
    var onDrag: ((CGPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    private let compact: Bool
    private var dragStart: CGPoint?
    private var dragOrigin: CGPoint?
    private var moved = false
    private var pendingSingle: DispatchWorkItem?

    init(frame: NSRect, compact: Bool) {
        self.compact = compact
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = 3
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let path = NSBezierPath(roundedRect: rect, xRadius: compact ? 12 : rect.width / 2, yRadius: compact ? 12 : rect.height / 2)
        NSColor.windowBackgroundColor.withAlphaComponent(0.85).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.35).setStroke()
        path.lineWidth = 1
        path.stroke()
        NSColor.labelColor.setStroke()
        let glyph = rect.insetBy(dx: rect.width * 0.32, dy: rect.height * 0.32)
        let arm = glyph.width * 0.34
        let glyphPath = NSBezierPath()
        glyphPath.lineWidth = 1.6
        glyphPath.lineCapStyle = .round
        for (cornerX, cornerY, dx, dy) in [
            (glyph.minX, glyph.minY, CGFloat(1), CGFloat(1)),
            (glyph.maxX, glyph.minY, CGFloat(-1), CGFloat(1)),
            (glyph.minX, glyph.maxY, CGFloat(1), CGFloat(-1)),
            (glyph.maxX, glyph.maxY, CGFloat(-1), CGFloat(-1)),
        ] {
            glyphPath.move(to: CGPoint(x: cornerX, y: cornerY + dy * arm))
            glyphPath.line(to: CGPoint(x: cornerX, y: cornerY))
            glyphPath.line(to: CGPoint(x: cornerX + dx * arm, y: cornerY))
        }
        glyphPath.stroke()
        if compact {
            // compact toolbar mode: two extra action dots hinting at multiple actions
            NSColor.secondaryLabelColor.setFill()
            for dx: CGFloat in [rect.midX - 13, rect.midX + 13] {
                let dot = NSBezierPath(ovalIn: CGRect(x: dx - 2, y: rect.minY + 5, width: 4, height: 4))
                dot.fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        dragOrigin = NSEvent.mouseLocation
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, let dragOrigin else { return }
        let now = NSEvent.mouseLocation
        let translation = CGPoint(x: now.x - dragStart.x, y: now.y - dragStart.y)
        if abs(now.x - dragOrigin.x) + abs(now.y - dragOrigin.y) > 3 { moved = true }
        onDrag?(translation)
        self.dragStart = now
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragStart = nil
            dragOrigin = nil
        }
        guard !moved else {
            onDragEnd?()
            return
        }
        if event.clickCount >= 2 {
            // A second click cancels the pending single-click action; only the double action fires.
            pendingSingle?.cancel()
            pendingSingle = nil
            onClick?(2, 1)
        } else {
            // Delay the single action past the double-click threshold so a double click can cancel it.
            pendingSingle?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.onClick?(1, 1)
            }
            pendingSingle = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2, !moved {
            onClick?(1, 2)
        }
    }

    override var acceptsFirstResponder: Bool { true }
}


private final class FloatingDropPanel: NSPanel {
    var onFilesDropped: (([URL], CGPoint) -> Void)?

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        registerForDraggedTypes([.fileURL])
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        onFilesDropped?(urls, NSEvent.mouseLocation)
        return true
    }
}
