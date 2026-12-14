import AppKit

/// transparent drag-capture surface is activated while any left-mouse drag is in progress
/// (detected via global event monitors). The surface only accepts drags whose pasteboard carries
/// image file URLs; for anything else it disables hit-testing so the drag passes through to the
/// windows/desktop underneath. When no drag is active the surface does not exist, so normal
/// clicking is unaffected.
@MainActor
final class DesktopDropController: NSObject {
    var onFilesDropped: (([URL], CGPoint) -> Void)?

    private var panels: [DesktopDropPanel] = []
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var active = false

    func start() {
        guard tap == nil else { return }
        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDragged.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<DesktopDropController>.fromOpaque(refcon).takeUnretainedValue()
                if type == .leftMouseDragged {
                    MainActor.assumeIsolated { controller.dragActivity() }
                } else if type == .leftMouseUp {
                    MainActor.assumeIsolated { controller.dragEnded() }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            FileHandle.standardError.write("DesktopDropController: event tap creation failed (accessibility permission required)\n".data(using: .utf8)!)
            return
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func dragActivity() {
        guard !active else { return }
        active = true
        for screen in NSScreen.screens {
            let panel = DesktopDropPanel(contentRect: screen.frame)
            panel.onFilesDropped = { [weak self] urls, point in
                Task { @MainActor in self?.onFilesDropped?(urls, point) }
            }
            panel.onDragContentInspected = { [weak self, weak panel] accepts in
                Task { @MainActor in
                    // non-image content: become transparent to the drag so the real target underneath gets it
                    if !accepts { panel?.ignoresMouseEvents = true }
                }
            }
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }

    func dragEnded() {
        guard active else { return }
        active = false
        for panel in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
    }
}

private final class DesktopDropPanel: NSWindow {
    var onFilesDropped: (([URL], CGPoint) -> Void)?
    var onDragContentInspected: ((Bool) -> Void)?
    fileprivate var inspected = false

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = NSColor.black.withAlphaComponent(0.02)
        level = NSWindow.Level(rawValue: -1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        let view = DesktopDropView(frame: CGRect(origin: .zero, size: contentRect.size))
        view.panel = self
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    fileprivate static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "gif", "bmp", "tiff", "tif", "heic", "webp", "avif"]

    fileprivate func acceptsImages(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        return urls.contains { Self.imageTypes.contains($0.pathExtension.lowercased()) }
    }
}

private final class DesktopDropView: NSView {
    weak var panel: DesktopDropPanel?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let panel else { return [] }
        let accepts = panel.acceptsImages(sender)
        if !panel.inspected {
            panel.inspected = true
            panel.onDragContentInspected?(accepts)
        }
        return accepts ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let panel, panel.acceptsImages(sender) else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        panel?.onFilesDropped?(urls, NSEvent.mouseLocation)
        return true
    }
}
