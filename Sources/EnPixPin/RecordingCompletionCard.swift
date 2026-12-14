import AppKit
import EnPixPinUI

/// to ~/Movies with zero visible feedback — the user could not tell anything happened.
/// Shows a small floating card with the file icon and name, Reveal/Copy actions,
/// auto-dismissing after 15 seconds.
@MainActor
final class RecordingCompletionCard {
    static let shared = RecordingCompletionCard()

    private var window: NSWindow?
    private var timer: Timer?
    private var dismissWorkItem: DispatchWorkItem?

    func show(for fileURL: URL) {
        dismiss()
        let size = NSSize(width: 300, height: 74)
        let frame = CGRect(x: 20, y: 20, width: size.width, height: size.height)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false  // same use-after-free hardening as ImpactFlash
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let visual: NSView
        if PinStyleGlass.isAvailable {
            let host = NSView(frame: CGRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.cornerRadius = 12
            host.layer?.masksToBounds = true
            PinStyleGlass.applyBackdrop(to: host, cornerRadius: 12)
            visual = host
        } else {
            let legacy = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
            legacy.material = .hudWindow
            legacy.blendingMode = .behindWindow
            legacy.state = .active
            legacy.wantsLayer = true
            legacy.layer?.cornerRadius = 12
            legacy.layer?.masksToBounds = true
            visual = legacy
        }
        window.contentView = visual

        let icon = NSImageView(frame: CGRect(x: 12, y: 20, width: 36, height: 36))
        icon.image = NSWorkspace.shared.icon(forFile: fileURL.path)
        visual.addSubview(icon)

        let name = NSTextField(labelWithString: fileURL.lastPathComponent)
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.frame = CGRect(x: 56, y: 44, width: 180, height: 16)
        name.lineBreakMode = .byTruncatingMiddle
        visual.addSubview(name)

        let state = NSTextField(labelWithString: L("Recording saved"))
        state.font = .systemFont(ofSize: 10)
        state.textColor = .secondaryLabelColor
        state.frame = CGRect(x: 56, y: 28, width: 120, height: 14)
        visual.addSubview(state)

        let close = NSButton(frame: CGRect(x: size.width - 26, y: size.height - 26, width: 20, height: 20))
        close.title = "✕"
        close.isBordered = false
        close.font = .systemFont(ofSize: 10)
        close.target = self
        close.action = #selector(closePressed)
        visual.addSubview(close)

        let copy = NSButton(title: L("Copy File"), target: self, action: #selector(copyPressed))
        copy.frame = CGRect(x: 56, y: 4, width: 76, height: 20)
        copy.bezelStyle = .accessoryBarAction
        copy.font = .systemFont(ofSize: 10)
        visual.addSubview(copy)

        let reveal = NSButton(title: L("Reveal in Finder"), target: self, action: #selector(revealPressed))
        reveal.frame = CGRect(x: 138, y: 4, width: 118, height: 20)
        reveal.bezelStyle = .accessoryBarAction
        reveal.font = .systemFont(ofSize: 10)
        visual.addSubview(reveal)

        self.window = window
        self.fileURL = fileURL
        positionBottomLeft(window)
        window.orderFront(nil)

        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private var fileURL: URL?

    private func positionBottomLeft(_ window: NSWindow) {
        guard let screen = NSScreen.main else { return }
        var frame = window.frame
        frame.origin.x = screen.visibleFrame.minX + 20
        frame.origin.y = screen.visibleFrame.minY + 20
        window.setFrame(frame, display: true)
    }

    @objc private func closePressed() { dismiss() }

    @objc private func revealPressed() {
        if let fileURL {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        }
        dismiss()
    }

    @objc private func copyPressed() {
        if let fileURL {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([fileURL as NSURL])
        }
        dismiss()
    }

    func dismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        window?.close()
        window = nil
    }
}
