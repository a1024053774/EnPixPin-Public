import AppKit

enum CaptureShapeMode: String, CaseIterable {
    case rectangle
    case freeform
    case polygon
    case multiWindow

    func advanced(by offset: Int) -> CaptureShapeMode {
        let all = CaptureShapeMode.allCases
        guard let index = all.firstIndex(of: self) else { return .rectangle }
        return all[(index + offset + all.count) % all.count]
    }
}

struct CaptureShape {
    var mode: CaptureShapeMode
    var bounds: CGRect
    var points: [CGPoint] = []
    var windowRects: [CGRect] = []

    static func rectangle(_ rect: CGRect) -> CaptureShape {
        CaptureShape(mode: .rectangle, bounds: rect)
    }

    static func freeform(points: [CGPoint]) -> CaptureShape? {
        guard let bounds = boundsFor(points: points) else { return nil }
        return CaptureShape(mode: .freeform, bounds: bounds, points: points)
    }

    static func polygon(points: [CGPoint]) -> CaptureShape? {
        guard points.count >= 3, let bounds = boundsFor(points: points) else { return nil }
        return CaptureShape(mode: .polygon, bounds: bounds, points: points)
    }

    static func multiWindow(bounds: CGRect, windowRects: [CGRect]) -> CaptureShape {
        CaptureShape(mode: .multiWindow, bounds: bounds, windowRects: windowRects)
    }

    private static func boundsFor(points: [CGPoint]) -> CGRect? {
        guard let first = points.first, points.count >= 3 else { return nil }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        return rect.width >= 8 && rect.height >= 8 ? rect : nil
    }
}

enum WindowShapeDetector {
    static func windowRects(intersecting cocoaRect: CGRect) -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var rects: [CGRect] = []
        for window in list {
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  width >= 8, height >= 8 else { continue }
            let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            let ownerPID = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? -1
            guard layer == 0, alpha > 0.05, ownerPID != ownPID else { continue }
            let cocoaWindow = CGRect(x: x, y: primaryHeight - y - height, width: width, height: height)
            let clipped = cocoaWindow.intersection(cocoaRect)
            guard !clipped.isNull, clipped.width >= 2, clipped.height >= 2 else { continue }
            rects.append(clipped)
        }
        return rects
    }
}

enum CaptureShapeMask {
    static func applying(_ shape: CaptureShape, to image: CGImage) -> CGImage {
        guard shape.mode != .rectangle else { return image }
        let scale = CGFloat(image.width) / max(shape.bounds.width, 1)
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        ) else { return image }
        context.clear(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.saveGState()
        switch shape.mode {
        case .rectangle:
            break
        case .freeform, .polygon:
            let path = CGMutablePath()
            let transformed = shape.points.map { point in
                CGPoint(x: (point.x - shape.bounds.minX) * scale, y: (point.y - shape.bounds.minY) * scale)
            }
            if let first = transformed.first {
                path.move(to: first)
                for point in transformed.dropFirst() {
                    path.addLine(to: point)
                }
                path.closeSubpath()
            }
            context.addPath(path)
        case .multiWindow:
            for rect in shape.windowRects {
                let local = CGRect(
                    x: (rect.minX - shape.bounds.minX) * scale,
                    y: (rect.minY - shape.bounds.minY) * scale,
                    width: rect.width * scale,
                    height: rect.height * scale
                )
                context.addRect(local)
            }
        }
        context.clip()
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.restoreGState()
        return context.makeImage() ?? image
    }
}
