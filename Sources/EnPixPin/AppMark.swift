import AppKit

/// A crop frame and a diagonal pushpin. Coordinates are in a 1024 pt square.
enum AppMark {
    static var menuImage: NSImage {
        let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { rect in
            draw(in: rect, template: true)
            return true
        }
        image.accessibilityDescription = "EnPixPin"
        image.isTemplate = true
        return image
    }

    static func draw(in rect: CGRect, template: Bool = false) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let small = rect.width <= 32 || template
        let scale = rect.width / (template ? 638 : 1024)
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -512, y: -512)
        if !template {
            let tile = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 188, yRadius: 188)
            context.saveGState()
            context.setShadow(offset: .init(width: 0, height: -12), blur: 23, color: NSColor.black.withAlphaComponent(0.24).cgColor)
            NSColor.systemBlue.setFill()
            tile.fill()
            context.restoreGState()
            let colors = [NSColor(srgbRed: 0.12, green: 0.8, blue: 0.91, alpha: 1),
                          NSColor(srgbRed: 0.04, green: 0.45, blue: 0.96, alpha: 1),
                          NSColor(srgbRed: 0.22, green: 0.2, blue: 0.84, alpha: 1)]
            NSGradient(colors: colors)!.draw(in: tile, angle: -62)
            NSColor.white.withAlphaComponent(0.32).setStroke()
            tile.lineWidth = 3
            tile.stroke()
            context.setShadow(offset: .init(width: 0, height: -8), blur: 12, color: NSColor.black.withAlphaComponent(0.18).cgColor)
        }
        let ink: NSColor = template ? .black : .white
        ink.setStroke()
        ink.setFill()
        for _ in 0..<4 {
            let corner = NSBezierPath()
            corner.move(to: CGPoint(x: 244, y: 628))
            corner.line(to: CGPoint(x: 244, y: 688))
            corner.curve(to: CGPoint(x: 336, y: 780), controlPoint1: CGPoint(x: 244, y: 746), controlPoint2: CGPoint(x: 278, y: 780))
            corner.line(to: CGPoint(x: 396, y: 780))
            corner.lineWidth = small ? 64 : 54
            corner.lineCapStyle = .round
            corner.stroke()
            context.translateBy(x: 512, y: 512)
            context.rotate(by: .pi/2)
            context.translateBy(x: -512, y: -512)
        }
        context.translateBy(x: 512, y: 512)
        context.rotate(by: -.pi/4)
        let pin = NSBezierPath()
        pin.move(to: .init(x: -78, y: 144))
        pin.line(to: .init(x: 78, y: 144))
        pin.line(to: .init(x: 78, y: 52))
        pin.curve(to: .init(x: 152, y: -34), controlPoint1: .init(x: 78, y: 24), controlPoint2: .init(x: 143, y: 22))
        pin.curve(to: .init(x: 124, y: -62), controlPoint1: .init(x: 156, y: -52), controlPoint2: .init(x: 146, y: -62))
        pin.line(to: .init(x: 28, y: -62))
        pin.line(to: .init(x: 12, y: -217))
        pin.curve(to: .init(x: -12, y: -217), controlPoint1: .init(x: 9, y: -242), controlPoint2: .init(x: -9, y: -242))
        pin.line(to: .init(x: -28, y: -62))
        pin.line(to: .init(x: -124, y: -62))
        pin.curve(to: .init(x: -152, y: -34), controlPoint1: .init(x: -146, y: -62), controlPoint2: .init(x: -156, y: -52))
        pin.curve(to: .init(x: -78, y: 52), controlPoint1: .init(x: -143, y: 22), controlPoint2: .init(x: -78, y: 24))
        pin.close()
        pin.fill()
        NSBezierPath(roundedRect: .init(x: -116, y: 114, width: 232, height: 68), xRadius: 34, yRadius: 34).fill()
    }
}
