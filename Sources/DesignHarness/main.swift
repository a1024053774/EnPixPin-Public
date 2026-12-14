import AppKit
import EnPixPinUI

@MainActor func caption(_ text: String, width: CGFloat = 190) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: 10, weight: .medium)
    label.textColor = .secondaryLabelColor
    label.frame = CGRect(x: 0, y: 0, width: width, height: 14)
    return label
}

@MainActor func add(_ view: NSView, at point: CGPoint, to root: NSView) {
    view.frame.origin = point
    root.addSubview(view)
}

@MainActor func makeGallery(dark: Bool) -> NSView {
    let root = NSView(frame: CGRect(x: 0, y: 0, width: 760, height: 980))
    root.wantsLayer = true
    root.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    root.layer?.backgroundColor = (dark ? NSColor(calibratedWhite: 0.07, alpha: 1) : NSColor(calibratedWhite: 0.93, alpha: 1)).cgColor

    let title = NSTextField(labelWithString: "EnPixPin design system — \(dark ? "dark" : "light")")
    title.font = .systemFont(ofSize: 20, weight: .bold)
    title.frame = CGRect(x: 24, y: 936, width: 520, height: 28)
    root.addSubview(title)
    let values = NSTextField(labelWithString: "panel r12 · compact r9 · toolbar h26 · hairline .5 · accent light #1a7cff / dark #3d8bff")
    values.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    values.textColor = .secondaryLabelColor
    values.frame = CGRect(x: 24, y: 912, width: 650, height: 16)
    root.addSubview(values)

    add(caption("Translucent panel"), at: CGPoint(x: 24, y: 878), to: root)
    let panel = PinStylePanelView(frame: CGRect(x: 0, y: 0, width: 250, height: 72))
    let panelText = NSTextField(labelWithString: "blur + saturation · hairline · soft shadow")
    panelText.font = .systemFont(ofSize: 12)
    panelText.frame = CGRect(x: 16, y: 28, width: 220, height: 18)
    panel.addSubview(panelText)
    add(panel, at: CGPoint(x: 24, y: 794), to: root)

    add(caption("Compact toolbar + separators"), at: CGPoint(x: 310, y: 878), to: root)
    let toolbar = PinStyleToolbarView()
    toolbar.addIconButton("xmark", tooltip: "Close")
    toolbar.addIconButton("rectangle.dashed", tooltip: "Capture", selected: true)
    toolbar.addIconButton("scroll", tooltip: "Scrolling capture")
    toolbar.addIconButton("pin", tooltip: "Pin")
    toolbar.addSeparator()
    _ = toolbar.addPill("703 × 532")
    toolbar.addPrimaryButton("Screenshot")
    toolbar.frame = CGRect(x: 0, y: 0, width: 286, height: 26)
    add(toolbar, at: CGPoint(x: 310, y: 836), to: root)

    add(caption("Tooltip"), at: CGPoint(x: 24, y: 752), to: root)
    add(PinStyleTooltipView(text: "Pin to screen"), at: CGPoint(x: 24, y: 714), to: root)

    add(caption("Pill / badge"), at: CGPoint(x: 220, y: 752), to: root)
    add(PinStylePillView(text: "703 × 532"), at: CGPoint(x: 220, y: 716), to: root)

    add(caption("Segmented control"), at: CGPoint(x: 350, y: 752), to: root)
    add(PinStyleSegmentedRow(items: ["Freeform", "Rectangle", "Window"]), at: CGPoint(x: 350, y: 714), to: root)

    add(caption("Color swatch row"), at: CGPoint(x: 24, y: 672), to: root)
    add(PinStyleColorSwatchRow(colors: [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple]), at: CGPoint(x: 24, y: 636), to: root)

    add(caption("Stroke-width picker"), at: CGPoint(x: 220, y: 672), to: root)
    add(PinStyleStrokeWidthPicker(), at: CGPoint(x: 220, y: 636), to: root)

    add(caption("Preview card"), at: CGPoint(x: 510, y: 672), to: root)
    add(PinStylePreviewCardView(sizeText: "703 × 531", thumbnail: pinGalleryThumbnailMain()), at: CGPoint(x: 510, y: 456), to: root)

    add(caption("Settings window layout"), at: CGPoint(x: 24, y: 594), to: root)
    add(PinStyleSettingsLayoutView(), at: CGPoint(x: 24, y: 252), to: root)

    add(caption("Toast"), at: CGPoint(x: 560, y: 240), to: root)
    add(PinStyleToastView(text: "Copied to clipboard"), at: CGPoint(x: 530, y: 202), to: root)
    return root
}

@MainActor func pngData(for view: NSView) throws -> Data {
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        throw NSError(domain: "DesignHarness", code: 1, userInfo: [NSLocalizedDescriptionKey: "bitmap allocation failed"])
    }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "DesignHarness", code: 2, userInfo: [NSLocalizedDescriptionKey: "png encoding failed"])
    }
    return data
}

@MainActor func writeComponentPNG(_ view: NSView, path: String, dark: Bool) throws {
    let host = NSView(frame: CGRect(origin: .zero, size: CGSize(width: view.bounds.width + 12, height: view.bounds.height + 12)))
    host.wantsLayer = true
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    host.layer?.backgroundColor = (dark ? NSColor(calibratedWhite: 0.07, alpha: 1) : NSColor(calibratedWhite: 0.93, alpha: 1)).cgColor
    view.frame.origin = CGPoint(x: 6, y: 6)
    host.addSubview(view)
    try pngData(for: host).write(to: URL(fileURLWithPath: path))
}

@MainActor func pinGalleryThumbnailMain() -> NSImage { pinGalleryThumbnail() }

try MainActor.assumeIsolated {
    let args = CommandLine.arguments
    guard args.count >= 3 else {
        FileHandle.standardError.write("usage: DesignHarness light.png dark.png [component-dir]\n".data(using: .utf8)!)
        exit(2)
    }
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)

    for (index, dark) in [(1, false), (2, true)] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let gallery = makeGallery(dark: dark)
        try pngData(for: gallery).write(to: URL(fileURLWithPath: args[index]))
    }

    if args.count >= 4 {
        let dir = args[3]
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let suffix = dark ? "dark" : "light"
            let toolbar = PinStyleToolbarView()
            toolbar.addIconButton("xmark", tooltip: "Close")
            toolbar.addIconButton("rectangle.dashed", tooltip: "Capture", selected: true)
            toolbar.addIconButton("scroll", tooltip: "Scrolling capture")
            toolbar.addIconButton("pin", tooltip: "Pin")
            toolbar.addSeparator()
            _ = toolbar.addPill("703 × 532")
            toolbar.addPrimaryButton("Screenshot")
            toolbar.frame = CGRect(x: 0, y: 0, width: 286, height: 26)
            try writeComponentPNG(toolbar, path: "\(dir)/toolbar-\(suffix).png", dark: dark)
            try writeComponentPNG(PinStylePillView(text: "703 × 532"), path: "\(dir)/pill-\(suffix).png", dark: dark)
            try writeComponentPNG(PinStylePreviewCardView(sizeText: "703 × 531", thumbnail: pinGalleryThumbnailMain()), path: "\(dir)/preview-\(suffix).png", dark: dark)
        }
    }
    print("DESIGN HARNESS PASS")


}
