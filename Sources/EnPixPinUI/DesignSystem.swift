import AppKit

public enum PinStyle {
    public static let panelRadius: CGFloat = 12
    public static let compactRadius: CGFloat = 9
    public static let toolbarHeight: CGFloat = 42
    public static let hairline: CGFloat = 0.5
    public static let lightAccent = NSColor(calibratedRed: 0x1a / 255, green: 0x7c / 255, blue: 1, alpha: 1)
    public static let darkAccent = NSColor(calibratedRed: 0x3d / 255, green: 0x8b / 255, blue: 1, alpha: 1)
    public static let lightPanel = NSColor(calibratedWhite: 1, alpha: 0.78)
    public static let darkPanel = NSColor(calibratedRed: 0x24 / 255, green: 0x24 / 255, blue: 0x28 / 255, alpha: 0.78)

    @MainActor public static func isDark(_ view: NSView) -> Bool {
        view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    @MainActor public static func accent(for view: NSView) -> NSColor {
        isDark(view) ? darkAccent : lightAccent
    }

    @MainActor public static func panelFill(for view: NSView) -> NSColor {
        isDark(view) ? darkPanel : lightPanel
    }

    @MainActor public static func primaryText(for view: NSView) -> NSColor {
        isDark(view) ? .white : .labelColor
    }

    @MainActor public static func secondaryText(for view: NSView) -> NSColor {
        isDark(view) ? NSColor.white.withAlphaComponent(0.62) : .secondaryLabelColor
    }

    @MainActor public static func hairlineColor(for view: NSView) -> NSColor {
        isDark(view) ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.12)
    }
}

open class PinStylePanelView: NSVisualEffectView {
    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .underWindowBackground
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = PinStyle.panelRadius
        layer?.masksToBounds = false
        layer?.borderWidth = PinStyle.hairline
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.12
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        updateChrome()
    }

    required public init?(coder: NSCoder) { nil }

    open override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChrome()
    }

    private func updateChrome() {
        layer?.borderColor = PinStyle.hairlineColor(for: self).cgColor
    }
}

public final class CallbackButton: NSButton {
    public var onClick: (() -> Void)?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(clicked)
    }

    required public init?(coder: NSCoder) { nil }

    @objc private func clicked() { onClick?() }
}

extension PinStyleToolbarView {
    /// Accent color usable off-view (chrome that is not yet inside the hierarchy uses the light token;
    /// dark mode still reads correctly because the overlay pins a dark appearance when needed).
    public static var accentColorForChrome: NSColor {
        NSColor(name: NSColor.Name("PinStyleAccentChrome")) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? PinStyle.darkAccent : PinStyle.lightAccent
        }
    }
}

/// behind the receiver's content; on older systems leaves the existing vibrancy/flat
/// fill untouched. Returns true when glass was applied so callers can skip their own
/// background fill/border.
public enum PinStyleGlass {
    @MainActor public static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    /// Insert a glass backdrop filling `host`'s bounds, behind all current subviews.
    /// The host window must be non-opaque for the effect to sample screen content.
    @MainActor
    @discardableResult
    public static func applyBackdrop(to host: NSView, cornerRadius: CGFloat, clear: Bool = false) -> Bool {
        guard #available(macOS 26.0, *) else { return false }
        let glass = NSGlassEffectView(frame: host.bounds)
        glass.cornerRadius = cornerRadius
        if clear { glass.style = .clear }
        // A light or dark wash keeps glyphs legible even on saturated captures.
        if host is PinStyleToolbarView || host.identifier?.rawValue == "capture.modes" {
            glass.tintColor = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor.black.withAlphaComponent(0.35) : NSColor.white.withAlphaComponent(0.42)
            }
        }
        glass.autoresizingMask = [.width, .height]
        if let first = host.subviews.first {
            host.addSubview(glass, positioned: .below, relativeTo: first)
        } else {
            host.addSubview(glass)
        }
        return true
    }
}

public final class PinStyleToolbarView: NSView {
    private let stack = NSStackView()
    private var primaryButtons: [NSButton] = []
    private var separators: [NSView] = []
    private var usesGlass = false

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.10
        layer?.shadowRadius = 5
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        usesGlass = PinStyleGlass.applyBackdrop(to: self, cornerRadius: 14)
        if !usesGlass {
            layer?.borderWidth = PinStyle.hairline
        }
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 7, bottom: 5, right: 7)
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: PinStyle.toolbarHeight)
        ])
        updateColors()
    }

    required public init?(coder: NSCoder) { nil }

    public override func draw(_ dirtyRect: NSRect) {
        updateColors()
        if !usesGlass {
            PinStyle.panelFill(for: self).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: PinStyle.compactRadius, yRadius: PinStyle.compactRadius).fill()
        }
        super.draw(dirtyRect)
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateColors()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.borderColor = PinStyle.hairlineColor(for: self).cgColor
        for button in primaryButtons {
            button.layer?.backgroundColor = PinStyle.accent(for: self).cgColor
        }
        for separator in separators {
            separator.layer?.backgroundColor = PinStyle.hairlineColor(for: self).cgColor
        }
    }

    @discardableResult
    public func addIconButton(_ symbol: String, tooltip: String, selected: Bool = false, action: @escaping () -> Void = {}) -> NSButton {
        let button = CallbackButton()
        let disclosure = symbol == "chevron.down"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(.init(pointSize: disclosure ? 9 : 15, weight: .medium))
        button.imagePosition = .imageOnly
        button.toolTip = tooltip
        button.onClick = action
        button.isBordered = false
        button.bezelStyle = .accessoryBarAction
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = selected ? .white : .labelColor
        if selected {
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            button.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
        let width = button.widthAnchor.constraint(equalToConstant: disclosure ? 17 : 31)
        width.priority = .init(999)
        width.isActive = true
        button.heightAnchor.constraint(equalToConstant: 31).isActive = true
        stack.addArrangedSubview(button)
        return button
    }

    public func addCustomView(_ view: NSView) {
        stack.addArrangedSubview(view)
    }

    public func addSeparator() {
        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = PinStyle.hairlineColor(for: self).cgColor
        separator.widthAnchor.constraint(equalToConstant: PinStyle.hairline).isActive = true
        separators.append(separator)
        separator.heightAnchor.constraint(equalToConstant: 17).isActive = true
        stack.addArrangedSubview(separator)
    }

    @discardableResult
    public func addPill(_ text: String) -> PinStylePillView {
        let pill = PinStylePillView(text: text, style: .toolbar)
        pill.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(pill)
        return pill
    }

    @discardableResult
    public func addPrimaryButton(_ title: String, action: @escaping () -> Void = {}) -> NSButton {
        let button = CallbackButton()
        button.title = title
        button.onClick = action
        button.font = .systemFont(ofSize: 13, weight: .semibold)
        button.toolTip = title + "  ↩"
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 8
        button.layer?.backgroundColor = PinStyle.accent(for: self).cgColor
        button.contentTintColor = .white
        button.widthAnchor.constraint(equalToConstant: max(70, ceil(title.size(withAttributes: [.font: button.font!]).width) + 26)).isActive = true
        button.heightAnchor.constraint(equalToConstant: 31).isActive = true
        primaryButtons.append(button)
        stack.addArrangedSubview(button)
        return button
    }
}

public enum PinStylePillStyle {
    case floating
    case toolbar
}

public final class PinStylePillView: NSView {
    public var text: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    private let style: PinStylePillStyle
    private var font: NSFont { .monospacedDigitSystemFont(ofSize: style == .toolbar ? 12 : 11, weight: .medium) }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(text.size(withAttributes: [.font: font]).width) + 18, height: 26)
    }

    public init(text: String, style: PinStylePillStyle = .floating) {
        self.text = text
        self.style = style
        super.init(frame: CGRect(x: 0, y: 0, width: 68, height: 20))
        wantsLayer = true
    }

    required public init?(coder: NSCoder) { nil }

    public override func draw(_ dirtyRect: NSRect) {
        let dark = PinStyle.isDark(self)
        let foreground: NSColor
        switch style {
        case .floating:
            if dark {
                NSColor.black.withAlphaComponent(0.55).setFill()
                foreground = .white
            } else {
                NSColor.white.withAlphaComponent(0.78).setFill()
                foreground = PinStyle.primaryText(for: self)
            }
        case .toolbar:
            (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.05)).setFill()
            foreground = PinStyle.primaryText(for: self)
        }
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: foreground
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }
}

public final class PinStyleTooltipView: NSView {
    public init(text: String) {
        super.init(frame: CGRect(x: 0, y: 0, width: 150, height: 26))
        wantsLayer = true
        layer?.cornerRadius = 6
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.frame = bounds
        addSubview(label)
    }

    required public init?(coder: NSCoder) { nil }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}

public final class PinStyleSegmentedRow: NSView {
    public init(items: [String], selected: Int = 0) {
        super.init(frame: CGRect(x: 0, y: 0, width: 210, height: 26))
        let control = NSSegmentedControl(labels: items, trackingMode: .selectOne, target: nil, action: nil)
        control.selectedSegment = selected
        control.frame = bounds.insetBy(dx: 2, dy: 1)
        addSubview(control)
    }

    required public init?(coder: NSCoder) { nil }
}

public final class PinStyleColorSwatchRow: NSView {
    private let colors: [NSColor]

    public init(colors: [NSColor]) {
        self.colors = colors
        super.init(frame: CGRect(x: 0, y: 0, width: CGFloat(colors.count) * 24 + 4, height: 24))
    }

    required public init?(coder: NSCoder) { nil }

    public override func draw(_ dirtyRect: NSRect) {
        for (index, color) in colors.enumerated() {
            let rect = CGRect(x: 4 + CGFloat(index) * 24, y: 4, width: 16, height: 16)
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            PinStyle.hairlineColor(for: self).setStroke()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
    }
}

public final class PinStyleStrokeWidthPicker: NSView {
    public override init(frame frameRect: NSRect) {
        super.init(frame: CGRect(origin: frameRect.origin, size: CGSize(width: 150, height: 28)))
    }

    required public init?(coder: NSCoder) { nil }

    public override func draw(_ dirtyRect: NSRect) {
        for (index, width) in [1.0, 2.0, 4.0, 7.0].enumerated() {
            let x = 12 + CGFloat(index) * 34
            let path = NSBezierPath()
            path.move(to: CGPoint(x: x, y: bounds.midY))
            path.line(to: CGPoint(x: x + 20, y: bounds.midY))
            path.lineWidth = CGFloat(width)
            path.lineCapStyle = .round
            PinStyle.primaryText(for: self).setStroke()
            path.stroke()
        }
    }
}

public final class PinStylePreviewCardView: NSView {
    public init(sizeText: String, thumbnail: NSImage?) {
        super.init(frame: CGRect(x: 0, y: 0, width: 232, height: 204))
        wantsLayer = true
        layer?.cornerRadius = PinStyle.panelRadius
        layer?.borderWidth = PinStyle.hairline

        let close = NSTextField(labelWithString: "×")
        close.font = .systemFont(ofSize: 15, weight: .regular)
        close.textColor = .tertiaryLabelColor
        close.frame = CGRect(x: 212, y: 177, width: 14, height: 20)
        addSubview(close)

        let dimensions = NSTextField(labelWithString: sizeText)
        dimensions.font = .systemFont(ofSize: 11, weight: .medium)
        dimensions.textColor = .secondaryLabelColor
        dimensions.frame = CGRect(x: 14, y: 178, width: 120, height: 16)
        addSubview(dimensions)

        let imageView = NSImageView(frame: CGRect(x: 14, y: 52, width: 204, height: 118))
        imageView.image = thumbnail
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        imageView.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.12).cgColor
        addSubview(imageView)

        let actions = NSStackView(frame: CGRect(x: 14, y: 12, width: 204, height: 28))
        actions.orientation = .horizontal
        actions.spacing = 24
        for (symbol, help) in [("doc.on.doc", "Copy"), ("pencil", "Edit"), ("square.and.arrow.down", "Save"), ("pin", "Pin"), ("textformat", "Text")] {
            let button = CallbackButton()
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
            button.isBordered = false
            button.contentTintColor = .secondaryLabelColor
            button.frame = NSRect(x: 0, y: 0, width: 24, height: 24)
            actions.addArrangedSubview(button)
        }
        addSubview(actions)
        updateChrome()
    }

    required public init?(coder: NSCoder) { nil }

    public override func draw(_ dirtyRect: NSRect) {
        PinStyle.panelFill(for: self).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: PinStyle.panelRadius, yRadius: PinStyle.panelRadius).fill()
        super.draw(dirtyRect)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChrome()
    }

    private func updateChrome() {
        layer?.borderColor = PinStyle.hairlineColor(for: self).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.12
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -2)
    }
}

public final class PinStyleSettingsLayoutView: NSView {
    public override init(frame frameRect: NSRect) {
        super.init(frame: CGRect(origin: frameRect.origin, size: CGSize(width: 460, height: 330)))
        wantsLayer = true
        let sidebar = NSView(frame: CGRect(x: 0, y: 0, width: 150, height: bounds.height))
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.08).cgColor
        addSubview(sidebar)
        for (index, title) in ["General", "Devices", "Services", "Permissions", "Data", "About"].enumerated() {
            let row = NSTextField(labelWithString: title)
            row.font = .systemFont(ofSize: 12, weight: index == 0 ? .semibold : .regular)
            row.textColor = index == 0 ? PinStyle.accent(for: self) : .secondaryLabelColor
            row.frame = CGRect(x: 18, y: bounds.height - 42 - CGFloat(index) * 30, width: 110, height: 18)
            sidebar.addSubview(row)
        }
        let content = NSTextField(labelWithString: "Settings content")
        content.font = .systemFont(ofSize: 18, weight: .semibold)
        content.frame = CGRect(x: 178, y: bounds.height - 48, width: 260, height: 24)
        addSubview(content)
    }

    required public init?(coder: NSCoder) { nil }

    public override func draw(_ dirtyRect: NSRect) {
        PinStyle.panelFill(for: self).setFill()
        bounds.fill()
    }
}

public final class PinStyleToastView: NSView {
    public init(text: String) {
        super.init(frame: CGRect(x: 0, y: 0, width: 220, height: 34))
        wantsLayer = true
        layer?.cornerRadius = 17
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.alignment = .center
        label.frame = bounds
        addSubview(label)
    }

    required public init?(coder: NSCoder) { nil }

    public override func draw(_ dirtyRect: NSRect) {
        PinStyle.panelFill(for: self).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}

public func pinGalleryThumbnail() -> NSImage {
    let size = NSSize(width: 204, height: 118)
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor(calibratedRed: 0.12, green: 0.58, blue: 0.72, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    NSColor(calibratedRed: 0.35, green: 0.76, blue: 0.83, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: size.width, height: 58).fill()
    NSColor(calibratedWhite: 0.32, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: 76, y: 42, width: 80, height: 58)).fill()
    NSColor(calibratedWhite: 0.92, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: 20, y: 12, width: 50, height: 24)).fill()
    image.unlockFocus()
    return image
}

/// A numbered capture mode, drawn as a single native button so mouse-up outside cancels.
public final class ModeButton: NSButton {
    private let number: Int
    private let label: String
    public var onClick: () -> Void = {}

    public init(number: Int, label: String) {
        self.number = number
        self.label = label
        super.init(frame: .zero)
        isBordered = false
        target = self
        action = #selector(choose)
        setButtonType(.momentaryChange)
        setAccessibilityLabel(label)
    }

    required public init?(coder: NSCoder) { nil }
    @objc private func choose() { onClick() }
    public override var intrinsicContentSize: NSSize { NSSize(width: 86, height: 56) }

    public override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on
        let accent = NSColor.controlAccentColor
        let foreground: NSColor = selected ? .white : .labelColor
        if selected || isHighlighted || bounds.contains(convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)) {
            (selected ? accent : NSColor.labelColor.withAlphaComponent(0.11)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        }
        let badge = CGRect(x: bounds.midX - 21, y: 30, width: 17, height: 17)
        foreground.withAlphaComponent(selected ? 0.24 : 0.10).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
        func drawText(_ string: String, _ font: NSFont, _ x: CGFloat, _ y: CGFloat) {
            let attrs: [NSAttributedString.Key: Any] = [.font:font, .foregroundColor:foreground]
            string.draw(at: CGPoint(x: round(x - string.size(withAttributes: attrs).width / 2), y:y), withAttributes:attrs)
        }
        drawText(String(number), .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), badge.midX, 32)
        if let symbol = image?.withSymbolConfiguration(.init(paletteColors: [foreground])) {
            let size = symbol.size
            symbol.draw(in: CGRect(x: bounds.midX + 9 - size.width/2, y: 39 - size.height/2, width: size.width, height: size.height))
        }
        drawText(label, .systemFont(ofSize: 12, weight: selected ? .semibold : .medium), bounds.midX, 7)
    }

    public override var isFlipped: Bool { false }
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways,.inVisibleRect,.mouseEnteredAndExited], owner:self))
    }
    public override func mouseEntered(with event: NSEvent) { needsDisplay = true }
    public override func mouseExited(with event: NSEvent) { needsDisplay = true }
}
