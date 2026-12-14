import AppKit

/// shown the instant the capture is confirmed — before any image processing or
/// pasteboard work completes. This is the optimistic-UI acknowledgment layer:
/// the user perceives the copy as done at keypress time, not at pasteboard-write time.
/// Non-blocking: the flash floats above everything and fades out in ~220ms while the
/// copy pipeline runs underneath.
@MainActor final class ImpactFlashController {
    static let shared = ImpactFlashController()
    private var windows: [NSWindow] = []

    /// Flash a bright pulse over the given cocoa rect (typically the captured selection).
    func flash(cocoaRect: CGRect) {
        guard cocoaRect.width >= 2, cocoaRect.height >= 2 else { return }
        let window = NSWindow(contentRect: cocoaRect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // isReleasedWhenClosed defaults to true for programmatic NSWindows; the animation
        // completion closes the window while AppKit's animation stack is still inside the
        // window's animator — the extra release raced into a use-after-free (zombie-verified:
        // -[NSWindow release] sent to a deallocated instance after copy+escape).
        window.isReleasedWhenClosed = false
        let view = ImpactFlashView(frame: CGRect(origin: .zero, size: cocoaRect.size))
        window.contentView = view
        window.alphaValue = 1
        window.orderFront(nil)
        windows.append(window)
        // flash: bright for one beat (~70ms hitstop), then fade over ~150ms
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            window.close()
            self?.windows.removeAll { $0 == window }
        })
    }
}

private final class ImpactFlashView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        // white fill pulse at low alpha + bright edge — reads as a camera shutter blink
        NSColor.white.withAlphaComponent(0.28).setFill()
        dirtyRect.fill()
        NSColor.white.withAlphaComponent(0.85).setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        path.lineWidth = 2
        path.stroke()
    }
}
