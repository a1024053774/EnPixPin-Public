import AppKit

enum ColorPickerFormat: Int, CaseIterable {
    case rgb = 0
    case hex = 1
    case hsl = 2

    static var storedIndex: Int {
        get { UserDefaults.standard.integer(forKey: "colorPicker.format") }
        set { UserDefaults.standard.set(newValue % 3, forKey: "colorPicker.format") }
    }

    static var stored: ColorPickerFormat {
        ColorPickerFormat(rawValue: ((storedIndex % 3) + 3) % 3) ?? .rgb
    }
}

struct PickedColor {
    let red: Int
    let green: Int
    let blue: Int

    init?(nsColor: NSColor) {
        red = Int((nsColor.redComponent * 255).rounded())
        green = Int((nsColor.greenComponent * 255).rounded())
        blue = Int((nsColor.blueComponent * 255).rounded())
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    var rgbString: String {
        "rgb(\(red), \(green), \(blue))"
    }

    var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    var hslString: String {
        let r = Double(red) / 255
        let g = Double(green) / 255
        let b = Double(blue) / 255
        let maximum = max(r, g, b)
        let minimum = min(r, g, b)
        let lightness = (maximum + minimum) / 2
        let delta = maximum - minimum
        var hue = 0.0
        var saturation = 0.0
        if delta != 0 {
            saturation = delta / (1 - abs(2 * lightness - 1))
            switch maximum {
            case r:
                hue = 60 * (((g - b) / delta).truncatingRemainder(dividingBy: 6))
            case g:
                hue = 60 * ((b - r) / delta + 2)
            default:
                hue = 60 * ((r - g) / delta + 4)
            }
            if hue < 0 { hue += 360 }
        }
        return "hsl(\(Int(hue.rounded())), \(Int((saturation * 100).rounded()))%, \(Int((lightness * 100).rounded()))%)"
    }

    func string(for format: ColorPickerFormat) -> String {
        switch format {
        case .rgb: rgbString
        case .hex: hexString
        case .hsl: hslString
        }
    }

    var allValues: String {
        [hexString, rgbString, hslString].joined(separator: "\n")
    }
}

enum ColorPinRenderer {
    static func image(for color: PickedColor) -> CGImage {
        let size = NSSize(width: 240, height: 120)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.clear.setFill()
        CGRect(origin: .zero, size: size).fill()

        NSColor.white.withAlphaComponent(0.96).setFill()
        NSBezierPath(roundedRect: CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2), xRadius: 10, yRadius: 10).fill()
        NSColor.black.withAlphaComponent(0.16).setStroke()
        NSBezierPath(roundedRect: CGRect(x: 1.5, y: 1.5, width: size.width - 3, height: size.height - 3), xRadius: 10, yRadius: 10).stroke()

        color.nsColor.setFill()
        NSBezierPath(roundedRect: CGRect(x: 15, y: 20, width: 74, height: 80), xRadius: 9, yRadius: 9).fill()
        NSColor.black.withAlphaComponent(0.22).setStroke()
        NSBezierPath(roundedRect: CGRect(x: 15.5, y: 20.5, width: 73, height: 79), xRadius: 9, yRadius: 9).stroke()

        let mono: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.black,
        ]
        let regular: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.black.withAlphaComponent(0.82),
        ]
        color.hexString.draw(at: CGPoint(x: 103, y: 78), withAttributes: mono)
        color.rgbString.draw(at: CGPoint(x: 103, y: 51), withAttributes: regular)
        color.hslString.draw(at: CGPoint(x: 103, y: 26), withAttributes: regular)
        image.unlockFocus()
        var rect = CGRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil) ?? color.nsColor.cgImageFallback(width: 240, height: 120)
    }
}

private extension NSColor {
    func cgImageFallback(width: Int, height: Int) -> CGImage {
        let bytesPerRow = width * 4
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        )!
        context.setFillColor(cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
}
