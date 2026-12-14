import AppKit
import CoreText

enum AnnotationTool: String, Codable, CaseIterable {
    case rectangle
    case ellipse
    case line
    case arrow
    case pen
    case marker
    case text
    case serial
    case mosaic
    case eraser
    case spotlight
    case brokenLine
    case magnifier
    case watermark
}

enum AnnotationEffect: String, Codable, CaseIterable {
    case mosaic
    case blur
}

enum AnnotationMosaicMode: String, Codable, CaseIterable {
    case area
    case brush
}

enum AnnotationLineStyle: String, Codable, CaseIterable {
    case solid
    case dash
    case dot
    case dashDot
    case dashDotDot
}

enum AnnotationArrowStyle: String, Codable, CaseIterable {
    case straight
    case straightTwoWay
    case line
    case lineTwoWay
    case solid
    case solidTwoWay
    case outline
    case fill
    case dimensionLine
    case dimensionArrow
}

enum AnnotationJoinStyle: String, Codable, CaseIterable {
    case round
    case bevel
    case miter
}

enum AnnotationCapStyle: String, Codable, CaseIterable {
    case round
    case butt
    case square
}

enum ArrowCommentDirection: String, Codable, CaseIterable {
    case follow
    case flat
}

enum AnnotationHighlighterMode: String, Codable, CaseIterable {
    case anyAngle
    case eightDirection
}

enum WatermarkLayout: String, Codable, CaseIterable {
    case tile
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft
    case topCenter
    case bottomCenter
    case center
}

func evaluatedWatermarkText(_ text: String, date: Date = Date()) -> String {
    guard text.contains("$") else { return text }
    var result = ""
    var index = text.startIndex
    while index < text.endIndex {
        guard text[index] == "$", let closing = text[text.index(after: index)...].firstIndex(of: "$") else {
            result.append(text[index])
            index = text.index(after: index)
            continue
        }
        let format = String(text[text.index(after: index)..<closing])
        if format.isEmpty {
            result.append(text[index])
            index = text.index(after: index)
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            result.append(formatter.string(from: date))
            index = text.index(after: closing)
        }
    }
    return result
}

struct AnnotationColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let red = AnnotationColor(red: 1, green: 0, blue: 0, alpha: 1)
    static let orange = AnnotationColor(red: 1, green: 0.55, blue: 0, alpha: 1)
    static let yellow = AnnotationColor(red: 1, green: 0.82, blue: 0, alpha: 1)
    static let highlighterYellow = AnnotationColor(red: 1, green: 1, blue: 0, alpha: 1)
    static let green = AnnotationColor(red: 0, green: 0.72, blue: 0.2, alpha: 1)
    static let blue = AnnotationColor(red: 0, green: 0, blue: 1, alpha: 1)
    static let black = AnnotationColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let white = AnnotationColor(red: 1, green: 1, blue: 1, alpha: 1)

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var cgColor: CGColor { nsColor.cgColor }

    var hex: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
}

enum SerialTextSize: String, CaseIterable {
    case large = "Large"
    case medium = "Medium"
    case small = "Small"

    var fontSize: Double {
        switch self {
        case .large: return 26
        case .medium: return 22
        case .small: return 18
        }
    }

    var circleRadius: Double {
        switch self {
        case .large: return 27
        case .medium: return 22.5
        case .small: return 18
        }
    }
}

enum SerialArrowSize: String, CaseIterable {
    case large = "Large"
    case medium = "Medium"
    case small = "Small"

    var strokeWidth: Double {
        switch self {
        case .large: return 7
        case .medium: return 5.5
        case .small: return 4
        }
    }

    var headLength: Double {
        switch self {
        case .large: return 30
        case .medium: return 24
        case .small: return 18
        }
    }
}

struct SerialAnnotationSettings {
    var startAtZero = false
    var globalNumbering = false
    var modifyOnDelete = true
    var useCustomColor = false
    var customColorHex = "#204D57"
    var textSize: SerialTextSize = .medium
    var arrowSize: SerialArrowSize = .medium

    static let defaultColorHex = "#204D57"

    static func stored() -> SerialAnnotationSettings {
        let defaults = UserDefaults.standard
        var settings = SerialAnnotationSettings()
        settings.startAtZero = defaults.bool(forKey: "annotation.serial.startAtZero")
        settings.globalNumbering = defaults.bool(forKey: "annotation.serial.globalNumbering")
        if defaults.object(forKey: "annotation.serial.modifyOnDelete") != nil {
            settings.modifyOnDelete = defaults.bool(forKey: "annotation.serial.modifyOnDelete")
        }
        settings.useCustomColor = defaults.bool(forKey: "annotation.serial.useCustomColor")
        settings.customColorHex = defaults.string(forKey: "annotation.serial.customColor") ?? settings.customColorHex
        if let raw = defaults.string(forKey: "annotation.serial.textSize"), let value = SerialTextSize(rawValue: raw) { settings.textSize = value }
        if let raw = defaults.string(forKey: "annotation.serial.arrowSize"), let value = SerialArrowSize(rawValue: raw) { settings.arrowSize = value }
        return settings
    }

    var color: AnnotationColor {
        Self.color(fromHex: useCustomColor ? customColorHex : Self.defaultColorHex)
    }

    static func color(fromHex hex: String) -> AnnotationColor {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let rgb = UInt32(value, radix: 16) else {
            return AnnotationColor(red: 32 / 255, green: 77 / 255, blue: 87 / 255, alpha: 1)
        }
        return AnnotationColor(red: Double((rgb >> 16) & 0xff) / 255, green: Double((rgb >> 8) & 0xff) / 255, blue: Double(rgb & 0xff) / 255, alpha: 1)
    }
}


enum GeometryResizeHandle: String, Codable, CaseIterable {
    case minXminY
    case midXminY
    case maxXminY
    case minXmidY
    case maxXmidY
    case minXmaxY
    case midXmaxY
    case maxXmaxY

    var xFactor: CGFloat {
        switch self {
        case .minXminY, .minXmidY, .minXmaxY: return 0
        case .midXminY, .midXmaxY: return 0.5
        case .maxXminY, .maxXmidY, .maxXmaxY: return 1
        }
    }

    var yFactor: CGFloat {
        switch self {
        case .minXminY, .midXminY, .maxXminY: return 0
        case .minXmidY, .maxXmidY: return 0.5
        case .minXmaxY, .midXmaxY, .maxXmaxY: return 1
        }
    }
}

enum EllipseControlKind: String, Codable, CaseIterable {
    case start
    case end
    case inner
}

func normalizedPositiveDegrees(_ value: Double) -> Double {
    let remainder = value.truncatingRemainder(dividingBy: 360)
    return remainder < 0 ? remainder + 360 : remainder
}

func rotatedVector(_ point: CGPoint, degrees: Double) -> CGPoint {
    let radians = degrees * .pi / 180
    let cosine = cos(radians)
    let sine = sin(radians)
    return CGPoint(x: point.x * cosine - point.y * sine, y: point.x * sine + point.y * cosine)
}

struct Annotation: Identifiable, Codable, Equatable {
    var id = UUID()
    var tool: AnnotationTool
    var color: AnnotationColor
    var strokeWidth: Double
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var text = ""
    var fontSize = 22.0
    var fill = false
    var effect: AnnotationEffect = .mosaic
    var serialNumber = 0
    var serialCircleRadius = 22.5
    var serialArrowHeadLength = 24.0
    var magnification = 1.5
    var watermarkLayout: WatermarkLayout = .tile
    var watermarkOpacity = 0.30
    var watermarkSpacing = 20.0
    var fontName = "Helvetica Neue"
    var lineStyle: AnnotationLineStyle = .solid
    var arrowStyle: AnnotationArrowStyle = .straight
    var joinStyle: AnnotationJoinStyle = .round
    var capStyle: AnnotationCapStyle = .round
    var cornerRadius = 0.0
    var rotationDegrees = 0.0
    var ellipseStartDegrees = 0.0
    var ellipseSweepDegrees = 360.0
    var ellipseInnerRadiusFraction = 0.0
    var curveControl: CGPoint?
    var commentText = ""
    var commentDirection: ArrowCommentDirection = .follow
    var highlighterMode: AnnotationHighlighterMode = .anyAngle
    var penSmoothed = true
    var textWrapMode: AnnotationTextWrapMode = .wordBoundaryOrAnywhere

    var curveHandle: CGPoint {
        curveControl ?? CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
    }

    var curveBezierControl: CGPoint {
        let handle = curveHandle
        return CGPoint(x: 2 * handle.x - (start.x + end.x) / 2, y: 2 * handle.y - (start.y + end.y) / 2)
    }

    func curvePoint(at t: CGFloat) -> CGPoint {
        let control = curveBezierControl
        let u = 1 - t
        return CGPoint(
            x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
            y: u * u * start.y + 2 * u * t * control.y + t * t * end.y
        )
    }

    var unrotatedRect: CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    var geometryCenter: CGPoint {
        let rect = unrotatedRect
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    func rotatedGeometryPoint(_ point: CGPoint) -> CGPoint {
        let center = geometryCenter
        let delta = rotatedVector(CGPoint(x: point.x - center.x, y: point.y - center.y), degrees: rotationDegrees)
        return CGPoint(x: center.x + delta.x, y: center.y + delta.y)
    }

    func unrotatedGeometryPoint(_ point: CGPoint) -> CGPoint {
        let center = geometryCenter
        let delta = rotatedVector(CGPoint(x: point.x - center.x, y: point.y - center.y), degrees: -rotationDegrees)
        return CGPoint(x: center.x + delta.x, y: center.y + delta.y)
    }

    var rotatedBounds: CGRect {
        let rect = unrotatedRect
        guard rotationDegrees.truncatingRemainder(dividingBy: 360) != 0 else { return rect }
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
        ].map(rotatedGeometryPoint)
        guard let first = corners.first else { return rect }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for point in corners.dropFirst() {
            minX = min(minX, point.x); minY = min(minY, point.y)
            maxX = max(maxX, point.x); maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    func geometryResizeHandlePoints() -> [GeometryResizeHandle: CGPoint] {
        let rect = unrotatedRect
        var result: [GeometryResizeHandle: CGPoint] = [:]
        for handle in GeometryResizeHandle.allCases {
            let local = CGPoint(x: rect.minX + rect.width * handle.xFactor, y: rect.minY + rect.height * handle.yFactor)
            result[handle] = rotatedGeometryPoint(local)
        }
        return result
    }

    func roundedControlPoints() -> [CGPoint] {
        let rect = unrotatedRect
        let inset = cornerRadius + 12
        guard rect.width > inset * 2, rect.height > inset * 2 else { return [] }
        return [
            CGPoint(x: rect.minX + inset, y: rect.minY + inset),
            CGPoint(x: rect.maxX - inset, y: rect.minY + inset),
            CGPoint(x: rect.minX + inset, y: rect.maxY - inset),
            CGPoint(x: rect.maxX - inset, y: rect.maxY - inset),
        ].map(rotatedGeometryPoint)
    }

    func ellipsePoint(angleDegrees: Double, radiusFraction: Double = 1) -> CGPoint {
        let rect = unrotatedRect
        let radians = angleDegrees * .pi / 180
        return CGPoint(
            x: rect.midX + cos(radians) * rect.width / 2 * radiusFraction,
            y: rect.midY + sin(radians) * rect.height / 2 * radiusFraction
        )
    }

    func ellipseControlPoints() -> [EllipseControlKind: CGPoint] {
        let startAngle = ellipseStartDegrees
        let endAngle = ellipseStartDegrees - ellipseSweepDegrees
        let radialFraction = ellipseInnerRadiusFraction > 0 ? (1 + ellipseInnerRadiusFraction) / 2 : 0.58
        var result: [EllipseControlKind: CGPoint] = [
            .end: rotatedGeometryPoint(ellipsePoint(angleDegrees: endAngle, radiusFraction: ellipseSweepDegrees >= 359.5 && ellipseInnerRadiusFraction == 0 ? 1 : radialFraction))
        ]
        if ellipseSweepDegrees < 359.5 || ellipseInnerRadiusFraction > 0 {
            result[.start] = rotatedGeometryPoint(ellipsePoint(angleDegrees: startAngle, radiusFraction: radialFraction))
        }
        if ellipseInnerRadiusFraction > 0 {
            result[.inner] = rotatedGeometryPoint(ellipsePoint(angleDegrees: startAngle - ellipseSweepDegrees / 2, radiusFraction: ellipseInnerRadiusFraction))
        } else {
            result[.inner] = rotatedGeometryPoint(geometryCenter)
        }
        return result
    }

    func ellipseControlTargetPoints() -> [String: CGPoint] {
        [
            "endRight": rotatedGeometryPoint(ellipsePoint(angleDegrees: 0)),
            "endTop": rotatedGeometryPoint(ellipsePoint(angleDegrees: 90)),
        ]
    }

    var serialCircleBounds: CGRect {
        CGRect(x: start.x - serialCircleRadius, y: start.y - serialCircleRadius, width: serialCircleRadius * 2, height: serialCircleRadius * 2)
    }

    var bounds: CGRect {
        switch tool {
        case .pen, .marker, .brokenLine:
            guard let first = points.first else { return CGRect(origin: start, size: .zero) }
            var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
            for point in points.dropFirst() {
                minX = min(minX, point.x); minY = min(minY, point.y)
                maxX = max(maxX, point.x); maxY = max(maxY, point.y)
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        case .mosaic where !points.isEmpty:
            guard let first = points.first else { return CGRect(origin: start, size: .zero) }
            var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
            for point in points.dropFirst() {
                minX = min(minX, point.x); minY = min(minY, point.y)
                maxX = max(maxX, point.x); maxY = max(maxY, point.y)
            }
            let padding = strokeWidth / 2
            return CGRect(x: minX - padding, y: minY - padding, width: maxX - minX + strokeWidth, height: maxY - minY + strokeWidth)
        case .text:
            return CGRect(x: start.x, y: start.y - 90, width: 220, height: 90)
        case .serial:
            let circle = serialCircleBounds
            guard end != start else { return circle }
            let padding = max(serialArrowHeadLength * 0.5, strokeWidth)
            let arrowBounds = CGRect(
                x: min(start.x, end.x) - padding,
                y: min(start.y, end.y) - padding,
                width: abs(end.x - start.x) + padding * 2,
                height: abs(end.y - start.y) + padding * 2
            )
            return circle.union(arrowBounds)
        case .eraser:
            if !points.isEmpty {
                guard let first = points.first else { return CGRect(origin: start, size: .zero) }
                var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
                for point in points.dropFirst() {
                    minX = min(minX, point.x); minY = min(minY, point.y)
                    maxX = max(maxX, point.x); maxY = max(maxY, point.y)
                }
                let padding = strokeWidth / 2
                return CGRect(x: minX - padding, y: minY - padding, width: maxX - minX + strokeWidth, height: maxY - minY + strokeWidth)
            }
            return CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
        case .rectangle, .ellipse:
            return rotatedBounds
        default:
            return CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
        }
    }

    var magnifierLensBounds: CGRect {
        let source = bounds
        let width = source.width * magnification
        let height = source.height * magnification
        return CGRect(x: source.midX - width / 2, y: source.midY - height / 2, width: width, height: height)
    }

    mutating func move(by delta: CGPoint) {
        start.x += delta.x; start.y += delta.y
        end.x += delta.x; end.y += delta.y
        for index in points.indices {
            points[index].x += delta.x
            points[index].y += delta.y
        }
    }
}

@MainActor
final class AnnotationSession {
    private(set) var tool: AnnotationTool?
    private(set) var annotations: [Annotation] = []
    private(set) var selectedID: UUID?
    private(set) var editingTextID: UUID?
    var currentColor = AnnotationColor.red
    var currentStrokeWidth = 6.0
    var currentFill = false
    var currentMosaicEffect: AnnotationEffect = .mosaic
    var currentMosaicMode: AnnotationMosaicMode = .area
    var currentEraserMode: AnnotationMosaicMode = .brush
    var currentLineStyle: AnnotationLineStyle = .solid
    var currentArrowStyle: AnnotationArrowStyle = .straight
    var currentJoinStyle: AnnotationJoinStyle = AnnotationDrawingSettings.stored().brokenLineJoinStyle
    var currentCapStyle: AnnotationCapStyle = AnnotationDrawingSettings.stored().brokenLineCapStyle
    var currentHighlighterMode: AnnotationHighlighterMode = AnnotationDrawingSettings.stored().highlighterDefaultMode
    private var toolColors: [AnnotationTool: AnnotationColor] = [:]
    private var sharedAnnotationColor = AnnotationColor.red
    var reoperateEnabled = true
    var draft: Annotation?
    var onChange: (() -> Void)?

    private var undoSnapshots: [[Annotation]] = []
    private var redoSnapshots: [[Annotation]] = []
    private var moveUndoCaptured = false

    var undoCount: Int { undoSnapshots.count }
    var redoCount: Int { redoSnapshots.count }

    var selectedAnnotation: Annotation? {
        guard let selectedID else { return nil }
        return annotations.first { $0.id == selectedID }
    }

    func clearTool() {
        tool = nil
        notify()
    }

    func setTool(_ tool: AnnotationTool, remember: Bool = true) {
        if let previous = self.tool {
            storeColor(currentColor, for: previous)
        }
        self.tool = tool
        if AnnotationInteractionSettings.stored().useSameColor, tool != .marker {
            currentColor = sharedAnnotationColor
        } else {
            currentColor = toolColors[tool] ?? (tool == .marker ? .highlighterYellow : .red)
        }
        if remember { AnnotationInteractionSettings.rememberLastUsedTool(tool) }
        notify()
    }

    private func storeColor(_ color: AnnotationColor, for tool: AnnotationTool) {
        if tool == .marker {
            toolColors[tool] = color
        } else if AnnotationInteractionSettings.stored().useSameColor {
            sharedAnnotationColor = color
        } else {
            toolColors[tool] = color
        }
    }

    func setColor(_ color: AnnotationColor) {
        currentColor = color
        if let tool {
            storeColor(color, for: tool)
        }
        if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].color != color {
            pushUndo()
            annotations[index].color = color
        }
        notify()
    }

    func setStrokeWidth(_ width: Double) {
        let effectiveWidth = tool == .pen ? min(width, AnnotationDrawingSettings.stored().pencilMaximumWidth) : width
        currentStrokeWidth = effectiveWidth
        if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].strokeWidth != effectiveWidth {
            pushUndo()
            annotations[index].strokeWidth = effectiveWidth
        }
        notify()
    }

    func toggleFill() {
        currentFill.toggle()
        if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), [.rectangle, .ellipse].contains(annotations[index].tool) {
            pushUndo()
            annotations[index].fill.toggle()
        }
        notify()
    }

    func setMosaicEffect(_ effect: AnnotationEffect) {
        currentMosaicEffect = effect
        notify()
    }

    func setMosaicMode(_ mode: AnnotationMosaicMode) {
        if tool == .eraser {
            currentEraserMode = mode
        } else {
            currentMosaicMode = mode
        }
        notify()
    }

    func setLineStyle(_ style: AnnotationLineStyle) {
        currentLineStyle = style
        if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].lineStyle != style {
            pushUndo()
            annotations[index].lineStyle = style
        }
        notify()
    }

    func setArrowStyle(_ style: AnnotationArrowStyle) {
        currentArrowStyle = style
        if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .arrow, annotations[index].arrowStyle != style {
            pushUndo()
            annotations[index].arrowStyle = style
        }
        notify()
    }

    func setJoinStyle(_ style: AnnotationJoinStyle) {
        currentJoinStyle = style
        if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .brokenLine, annotations[index].joinStyle != style {
            pushUndo()
            annotations[index].joinStyle = style
        }
        notify()
    }

    func setCapStyle(_ style: AnnotationCapStyle) {
        currentCapStyle = style
        if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .brokenLine, annotations[index].capStyle != style {
            pushUndo()
            annotations[index].capStyle = style
        }
        notify()
    }

    func setHighlighterMode(_ mode: AnnotationHighlighterMode) {
        currentHighlighterMode = mode
        if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .marker, annotations[index].highlighterMode != mode {
            pushUndo()
            annotations[index].highlighterMode = mode
        }
        notify()
    }

    func beginDraft(at point: CGPoint) {
        guard let tool, tool != .text, tool != .brokenLine else { return }
        let effectiveStrokeWidth = tool == .pen ? min(currentStrokeWidth, AnnotationDrawingSettings.stored().pencilMaximumWidth) : currentStrokeWidth
        var annotation = Annotation(tool: tool, color: currentColor, strokeWidth: effectiveStrokeWidth, start: point, end: point)
        annotation.fill = tool == .rectangle || tool == .ellipse ? currentFill : false
        annotation.effect = currentMosaicEffect
        annotation.lineStyle = currentLineStyle
        annotation.arrowStyle = currentArrowStyle
        annotation.joinStyle = currentJoinStyle
        annotation.capStyle = currentCapStyle
        annotation.highlighterMode = currentHighlighterMode
        if tool == .pen { annotation.penSmoothed = AnnotationDrawingSettings.stored().smoothHandwriting }
        if tool == .magnifier { annotation.strokeWidth = 2 }
        if tool == .serial {
            configureSerial(&annotation)
            annotation.serialNumber = peekSerialNumber()
        }
        if tool == .pen || tool == .marker || (tool == .mosaic && currentMosaicMode == .brush) || (tool == .eraser && currentEraserMode == .brush) { annotation.points = [point] }
        draft = annotation
        notify()
    }

    private func selectNewAnnotation(_ id: UUID) {
        selectedID = AnnotationInteractionSettings.stored().secondaryEditingMode == .completelyDisable ? nil : id
    }

    func addQuickAnnotation(in rect: CGRect) -> Bool {
        guard let tool, tool.supportsQuickMark, rect.width >= 2, rect.height >= 2 else { return false }
        pushUndo()
        let effectiveStrokeWidth = tool == .pen ? min(currentStrokeWidth, AnnotationDrawingSettings.stored().pencilMaximumWidth) : currentStrokeWidth
        var annotation = Annotation(
            tool: tool,
            color: currentColor,
            strokeWidth: effectiveStrokeWidth,
            start: rect.origin,
            end: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        annotation.fill = tool == .rectangle || tool == .ellipse ? currentFill : false
        annotation.effect = currentMosaicEffect
        annotation.lineStyle = currentLineStyle
        annotations.append(annotation)
        selectNewAnnotation(annotation.id)
        notify()
        return true
    }

    func adjustAnnotationParameters(by steps: Double, opacity: Bool = false) -> Bool {
        guard let tool, steps != 0 else { return false }
        if opacity, [.rectangle, .ellipse, .line, .arrow, .pen, .marker, .brokenLine, .mosaic, .spotlight, .text].contains(tool) {
            var adjustedColor = currentColor
            adjustedColor.alpha = min(1, max(0.05, adjustedColor.alpha + steps * 0.1))
            currentColor = adjustedColor
            storeColor(adjustedColor, for: tool)
            if let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }) {
                pushUndo()
                annotations[index].color.alpha = adjustedColor.alpha
            }
            notify()
            return true
        }
        if [.rectangle, .ellipse, .line, .arrow, .pen, .marker, .brokenLine, .mosaic, .eraser, .spotlight].contains(tool) {
            let maximum = tool == .pen ? AnnotationDrawingSettings.stored().pencilMaximumWidth : 200.0
            let adjusted = min(maximum, max(1, currentStrokeWidth + steps))
            guard adjusted != currentStrokeWidth else { return true }
            setStrokeWidth(adjusted)
            return true
        }
        if tool == .text, let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .text {
            pushUndo()
            annotations[index].fontSize = min(200, max(6, annotations[index].fontSize + steps))
            notify()
            return true
        }
        if tool == .watermark, let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .watermark {
            pushUndo()
            annotations[index].watermarkOpacity = min(1, max(0.05, annotations[index].watermarkOpacity + steps * 0.05))
            notify()
            return true
        }
        if tool == .magnifier, let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .magnifier {
            pushUndo()
            annotations[index].magnification = min(8, max(1.2, annotations[index].magnification + steps * 0.2))
            notify()
            return true
        }
        return false
    }

    func addSerial(at point: CGPoint) {
        pushUndo()
        var annotation = Annotation(tool: .serial, color: currentColor, strokeWidth: currentStrokeWidth, start: point, end: point, serialNumber: nextSerialNumber())
        configureSerial(&annotation)
        annotations.append(annotation)
        selectNewAnnotation(annotation.id)
        notify()
    }

    func addMosaicRegions(_ rects: [CGRect]) {
        guard !rects.isEmpty else { return }
        pushUndo()
        var lastID: UUID?
        for rect in rects {
            var annotation = Annotation(tool: .mosaic, color: currentColor, strokeWidth: currentStrokeWidth, start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY))
            annotation.effect = .mosaic
            annotations.append(annotation)
            lastID = annotation.id
        }
        if let lastID { selectNewAnnotation(lastID) }
        notify()
    }

    func erase(at point: CGPoint) -> Bool {
        guard let hit = hitTest(at: point), let index = annotations.firstIndex(where: { $0.id == hit.id }) else { return false }
        pushUndo()
        annotations.remove(at: index)
        if selectedID == hit.id { selectedID = nil }
        if hit.tool == .serial { renumberSerials() }
        notify()
        return true
    }

    func updateDraft(end point: CGPoint, constrained: Bool) {
        guard var annotation = draft else { return }
        switch annotation.tool {
        case .rectangle, .ellipse, .spotlight, .magnifier:
            annotation.end = constrained ? squareEnd(from: annotation.start, to: point) : point
        case .line, .arrow:
            annotation.end = constrained ? snappedEnd(from: annotation.start, to: point, degrees: 45) : point
        case .pen:
            if constrained {
                let shiftMode = AnnotationDrawingSettings.stored().pencilShiftMode
                let endPoint = shiftMode.snapDegrees.map { snappedEnd(from: annotation.start, to: point, degrees: $0) } ?? point
                annotation.points = [annotation.start, endPoint]
                annotation.end = endPoint
            } else {
                if let last = annotation.points.last, hypot(point.x - last.x, point.y - last.y) >= 1.2 {
                    annotation.points.append(point)
                }
                annotation.end = point
            }
        case .marker:
            annotation.end = annotation.highlighterMode == .eightDirection ? snappedEnd(from: annotation.start, to: point, degrees: 45) : point
            annotation.points = [annotation.start, annotation.end]
        case .mosaic, .eraser:
            if annotation.points.isEmpty {
                annotation.end = constrained ? squareEnd(from: annotation.start, to: point) : point
            } else {
                if let last = annotation.points.last, hypot(point.x - last.x, point.y - last.y) >= 1.2 {
                    annotation.points.append(point)
                }
                annotation.end = point
            }
        case .serial:
            annotation.end = point
        case .text, .brokenLine, .watermark:
            break
        }
        draft = annotation
        notify()
    }

    func commitDraft() {
        guard var annotation = draft else { return }
        draft = nil
        let minimumSize = max(annotation.bounds.width, annotation.bounds.height)
        guard annotation.tool == .pen || annotation.tool == .marker || annotation.tool == .brokenLine || annotation.tool == .serial || (annotation.tool == .mosaic && !annotation.points.isEmpty) || (annotation.tool == .eraser && !annotation.points.isEmpty) || minimumSize >= 2 else {
            notify()
            return
        }
        if annotation.tool == .pen || annotation.tool == .brokenLine || annotation.tool == .marker || (annotation.tool == .mosaic && !annotation.points.isEmpty) || (annotation.tool == .eraser && !annotation.points.isEmpty), annotation.points.count < 2 {
            notify()
            return
        }
        if annotation.tool == .serial { annotation.serialNumber = nextSerialNumber() }
        pushUndo()
        annotations.append(annotation)
        selectNewAnnotation(annotation.id)
        notify()
    }

    func appendBrokenLineVertex(at point: CGPoint) {
        if var annotation = draft, annotation.tool == .brokenLine {
            if let last = annotation.points.last, hypot(point.x - last.x, point.y - last.y) >= 2 {
                annotation.points.append(point)
            }
            annotation.end = point
            draft = annotation
        } else {
            var annotation = Annotation(tool: .brokenLine, color: currentColor, strokeWidth: 12, start: point, end: point)
            annotation.lineStyle = currentLineStyle
            annotation.joinStyle = currentJoinStyle
            annotation.capStyle = currentCapStyle
            annotation.points = [point]
            draft = annotation
        }
        notify()
    }

    func updateBrokenLinePreview(at point: CGPoint) {
        guard var annotation = draft, annotation.tool == .brokenLine else { return }
        annotation.end = point
        draft = annotation
        notify()
    }

    func finishBrokenLine(at point: CGPoint) {
        guard var annotation = draft, annotation.tool == .brokenLine else { return }
        if let last = annotation.points.last, hypot(point.x - last.x, point.y - last.y) >= 2 {
            annotation.points.append(point)
        }
        annotation.end = annotation.points.last ?? point
        draft = nil
        guard annotation.points.count >= 2 else {
            notify()
            return
        }
        pushUndo()
        annotations.append(annotation)
        selectNewAnnotation(annotation.id)
        notify()
    }

    func cancelBrokenLineDraft() {
        guard draft?.tool == .brokenLine else { return }
        draft = nil
        notify()
    }

    func moveSelectedVertex(_ vertexIndex: Int, to point: CGPoint) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].points.indices.contains(vertexIndex) else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        annotations[index].points[vertexIndex] = point
        notify()
    }

    func moveSelectedArrowEndpoint(startEndpoint: Bool, to point: CGPoint) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .arrow else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        if startEndpoint { annotations[index].start = point } else { annotations[index].end = point }
        notify()
    }

    func moveSelectedCurveControl(to point: CGPoint) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .arrow else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        annotations[index].curveControl = point
        notify()
    }

    func moveSelectedMarkerEndpoint(startEndpoint: Bool, to point: CGPoint, constrained: Bool) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .marker else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        let fixed = startEndpoint ? annotations[index].end : annotations[index].start
        let moved = annotations[index].highlighterMode == .eightDirection ? snappedEnd(from: fixed, to: point, degrees: 45) : point
        if startEndpoint {
            annotations[index].start = moved
        } else {
            annotations[index].end = moved
        }
        annotations[index].points = [annotations[index].start, annotations[index].end]
        notify()
    }

    func updateSelectedCornerRadius(corner: CGPoint, point: CGPoint) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .rectangle else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        let annotation = annotations[index]
        let local = annotation.unrotatedGeometryPoint(point)
        let rect = annotation.unrotatedRect
        let inset = (abs(local.x - corner.x) + abs(local.y - corner.y)) / 2 - 12
        let maximum = min(rect.width, rect.height) / 2
        annotations[index].cornerRadius = min(maximum, max(0, inset))
        notify()
    }

    func resizeSelectedGeometry(handle: GeometryResizeHandle, to point: CGPoint, constrained: Bool, initial: Annotation) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].id == initial.id else { return }
        guard initial.tool == .rectangle || initial.tool == .ellipse else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        let rect = initial.unrotatedRect
        let center = initial.geometryCenter
        let rotation = initial.rotationDegrees
        let localPoint = initial.unrotatedGeometryPoint(point)
        let anchorLocal = CGPoint(
            x: rect.minX + rect.width * (1 - handle.xFactor),
            y: rect.minY + rect.height * (1 - handle.yFactor)
        )
        let anchorCanvasDelta = rotatedVector(CGPoint(x: anchorLocal.x - center.x, y: anchorLocal.y - center.y), degrees: rotation)
        let anchorCanvas = CGPoint(x: center.x + anchorCanvasDelta.x, y: center.y + anchorCanvasDelta.y)
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        let minimumSize = 4.0
        if handle.xFactor == 0 {
            minX = min(localPoint.x, maxX - minimumSize)
        } else if handle.xFactor == 1 {
            maxX = max(localPoint.x, minX + minimumSize)
        }
        if handle.yFactor == 0 {
            minY = min(localPoint.y, maxY - minimumSize)
        } else if handle.yFactor == 1 {
            maxY = max(localPoint.y, minY + minimumSize)
        }
        var width = maxX - minX
        var height = maxY - minY
        if constrained, handle.xFactor != 0.5, handle.yFactor != 0.5 {
            let side = max(width, height)
            if handle.xFactor == 0 { minX = maxX - side } else { maxX = minX + side }
            if handle.yFactor == 0 { minY = maxY - side } else { maxY = minY + side }
            width = side
            height = side
        }
        let newCenterLocal = CGPoint(
            x: handle.xFactor == 0.5 ? center.x : (minX + maxX) / 2,
            y: handle.yFactor == 0.5 ? center.y : (minY + maxY) / 2
        )
        let centerOffset = rotatedVector(CGPoint(x: newCenterLocal.x - anchorLocal.x, y: newCenterLocal.y - anchorLocal.y), degrees: rotation)
        let newCenter = CGPoint(x: anchorCanvas.x + centerOffset.x, y: anchorCanvas.y + centerOffset.y)
        let newRect = CGRect(x: newCenter.x - width / 2, y: newCenter.y - height / 2, width: width, height: height)
        annotations[index].start = newRect.origin
        annotations[index].end = CGPoint(x: newRect.maxX, y: newRect.maxY)
        notify()
    }

    func rotateSelectedGeometry(to point: CGPoint, snapped: Bool, initial: Annotation, initialPoint: CGPoint) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].id == initial.id else { return }
        guard initial.tool == .rectangle || initial.tool == .ellipse else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        let center = initial.geometryCenter
        let startAngle = atan2(initialPoint.y - center.y, initialPoint.x - center.x) * 180 / .pi
        let currentAngle = atan2(point.y - center.y, point.x - center.x) * 180 / .pi
        var rotation = initial.rotationDegrees + (currentAngle - startAngle)
        if snapped {
            rotation = (rotation / 15).rounded() * 15
        }
        annotations[index].rotationDegrees = normalizedPositiveDegrees(rotation)
        notify()
    }

    func updateSelectedEllipseControl(_ kind: EllipseControlKind, to point: CGPoint, initial: Annotation) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].id == initial.id, initial.tool == .ellipse else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        let rect = initial.unrotatedRect
        guard rect.width > 1, rect.height > 1 else { return }
        let local = initial.unrotatedGeometryPoint(point)
        let normalizedX = (local.x - rect.midX) / max(rect.width / 2, 1)
        let normalizedY = (local.y - rect.midY) / max(rect.height / 2, 1)
        let angle = normalizedPositiveDegrees(atan2(normalizedY, normalizedX) * 180 / .pi)
        switch kind {
        case .inner:
            let fraction = min(0.9, max(0, hypot(normalizedX, normalizedY)))
            annotations[index].ellipseInnerRadiusFraction = fraction
        case .end:
            let sweep = normalizedPositiveDegrees(initial.ellipseStartDegrees - angle)
            annotations[index].ellipseSweepDegrees = sweep < 1 || sweep >= 359 ? 360 : sweep
        case .start:
            let endAngle = initial.ellipseStartDegrees - initial.ellipseSweepDegrees
            let sweep = normalizedPositiveDegrees(angle - endAngle)
            annotations[index].ellipseStartDegrees = angle
            annotations[index].ellipseSweepDegrees = sweep < 1 || sweep >= 359 ? 360 : sweep
        }
        notify()
    }

    func setArrowComment(_ text: String, direction: ArrowCommentDirection) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .arrow else { return }
        pushUndo()
        annotations[index].commentText = text
        annotations[index].commentDirection = direction
        notify()
    }

    func updateWatermarkDraft(in rect: CGRect, text: String, layout: WatermarkLayout, opacity: Double, fontSize: Double, spacing: Double, fontName: String) {
        var annotation = draft?.tool == .watermark ? draft! : Annotation(tool: .watermark, color: .black, strokeWidth: 1, start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY))
        annotation.start = rect.origin
        annotation.end = CGPoint(x: rect.maxX, y: rect.maxY)
        annotation.text = text
        annotation.fontSize = fontSize
        annotation.watermarkLayout = layout
        annotation.watermarkOpacity = opacity
        annotation.watermarkSpacing = spacing
        annotation.fontName = fontName
        draft = annotation
        notify()
    }

    func commitWatermarkDraft() {
        guard let annotation = draft, annotation.tool == .watermark, !annotation.text.isEmpty else { return }
        draft = nil
        pushUndo()
        annotations.removeAll { $0.tool == .watermark }
        annotations.append(annotation)
        selectNewAnnotation(annotation.id)
        notify()
    }

    func cancelWatermarkDraft() {
        guard draft?.tool == .watermark else { return }
        draft = nil
        notify()
    }

    func applyAutomaticWatermark(in rect: CGRect, values: WatermarkValues) {
        guard !values.text.isEmpty else { return }
        if draft?.tool == .watermark { draft = nil }
        pushUndo()
        annotations.removeAll { $0.tool == .watermark }
        var annotation = Annotation(tool: .watermark, color: .black, strokeWidth: 1, start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY))
        annotation.text = values.text
        annotation.fontSize = values.fontSize
        annotation.watermarkLayout = values.layout
        annotation.watermarkOpacity = values.opacity
        annotation.watermarkSpacing = values.spacing
        annotation.fontName = values.fontName
        annotations.append(annotation)
        selectNewAnnotation(annotation.id)
        notify()
    }

    func addText(at point: CGPoint) -> Annotation {
        var annotation = Annotation(tool: .text, color: currentColor, strokeWidth: currentStrokeWidth, start: point, end: point)
        annotation.textWrapMode = AnnotationDrawingSettings.stored().textWrapMode
        pushUndo()
        annotations.append(annotation)
        selectedID = annotation.id
        editingTextID = annotation.id
        notify()
        return annotation
    }

    func beginEditingText(id: UUID) {
        guard annotations.contains(where: { $0.id == id }) else { return }
        pushUndo()
        selectedID = id
        editingTextID = id
        notify()
    }

    func commitEditingText(_ text: String) {
        guard let editingTextID, let index = annotations.firstIndex(where: { $0.id == editingTextID }) else { return }
        annotations[index].text = text
        self.editingTextID = nil
        if AnnotationInteractionSettings.stored().secondaryEditingMode == .completelyDisable {
            selectedID = nil
        }
        notify()
    }

    func select(id: UUID?) {
        selectedID = id
        notify()
    }

    func hitTest(at point: CGPoint) -> Annotation? {
        for annotation in annotations.reversed() where hit(annotation, at: point) {
            return annotation
        }
        return nil
    }

    func resizeSelectedEraser(horizontalOriginIsMin: Bool, verticalOriginIsMin: Bool, to point: CGPoint) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }), annotations[index].tool == .eraser, annotations[index].points.isEmpty else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        let bounds = annotations[index].bounds
        var minX = bounds.minX, minY = bounds.minY, maxX = bounds.maxX, maxY = bounds.maxY
        if horizontalOriginIsMin { minX = point.x } else { maxX = point.x }
        if verticalOriginIsMin { minY = point.y } else { maxY = point.y }
        let normalized = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
        annotations[index].start = normalized.origin
        annotations[index].end = CGPoint(x: normalized.maxX, y: normalized.maxY)
        notify()
    }

    func moveSelected(by delta: CGPoint) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        if !moveUndoCaptured {
            pushUndo()
            moveUndoCaptured = true
        }
        annotations[index].move(by: delta)
        notify()
    }

    func endMove() {
        moveUndoCaptured = false
    }

    func deleteSelected() {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        pushUndo()
        let removedTool = annotations[index].tool
        annotations.remove(at: index)
        self.selectedID = nil
        if removedTool == .serial { renumberSerials() }
        notify()
    }

    func undo() {
        guard let snapshot = undoSnapshots.popLast() else { return }
        redoSnapshots.append(annotations)
        annotations = snapshot
        renumberSerials()
        sanitizeSelection()
        notify()
    }

    func redo() {
        guard let snapshot = redoSnapshots.popLast() else { return }
        undoSnapshots.append(annotations)
        annotations = snapshot
        renumberSerials()
        sanitizeSelection()
        notify()
    }

    func clearAll() {
        guard !annotations.isEmpty else { return }
        pushUndo()
        annotations.removeAll()
        selectedID = nil
        editingTextID = nil
        notify()
    }

    func stateDictionary() -> [String: Any] {
        let selected = selectedAnnotation
        return [
            "tool": tool?.rawValue ?? "none",
            "count": annotations.count,
            "undoCount": undoCount,
            "redoCount": redoCount,
            "selectedID": selectedID?.uuidString ?? "",
            "selectedTool": selected?.tool.rawValue ?? "",
            "selectedColor": selected?.color.hex ?? "",
            "selectedStrokeWidth": selected?.strokeWidth ?? 0,
            "selectedSerialNumber": selected?.serialNumber ?? 0,
            "currentColor": currentColor.hex,
            "currentColorAlpha": currentColor.alpha,
            "currentStrokeWidth": currentStrokeWidth,
            "currentFill": currentFill,
            "currentMosaicEffect": currentMosaicEffect.rawValue,
            "currentMosaicMode": currentMosaicMode.rawValue,
            "currentEraserMode": currentEraserMode.rawValue,
            "currentLineStyle": currentLineStyle.rawValue,
            "currentArrowStyle": currentArrowStyle.rawValue,
            "currentJoinStyle": currentJoinStyle.rawValue,
            "currentCapStyle": currentCapStyle.rawValue,
            "currentHighlighterMode": currentHighlighterMode.rawValue,
            "pencilCursorType": AnnotationDrawingSettings.stored().pencilCursorType.title,
            "editingText": editingTextID != nil,
            "draftTool": draft?.tool.rawValue ?? "",
            "draftBounds": draft.map { rectDictionary($0.bounds) } as Any,
            "reoperateEnabled": reoperateEnabled,
            "annotations": annotations.map(stateDictionary),
        ]
    }

    private func stateDictionary(for annotation: Annotation) -> [String: Any] {
        var object: [String: Any] = [
            "id": annotation.id.uuidString,
            "tool": annotation.tool.rawValue,
            "color": annotation.color.hex,
            "colorAlpha": annotation.color.alpha,
            "strokeWidth": annotation.strokeWidth,
            "start": pointDictionary(annotation.start),
            "end": pointDictionary(annotation.end),
            "bounds": rectDictionary(annotation.bounds),
            "text": annotation.text,
            "fontSize": annotation.fontSize,
            "fill": annotation.fill,
            "effect": annotation.effect.rawValue,
            "serialNumber": annotation.serialNumber,
            "serialCircleRadius": annotation.serialCircleRadius,
            "serialArrowHeadLength": annotation.serialArrowHeadLength,
            "magnification": annotation.magnification,
            "layout": annotation.watermarkLayout.rawValue,
            "opacity": annotation.watermarkOpacity,
            "spacing": annotation.watermarkSpacing,
            "fontName": annotation.fontName,
            "displayText": evaluatedWatermarkText(annotation.text),
            "lineStyle": annotation.lineStyle.rawValue,
            "arrowStyle": annotation.arrowStyle.rawValue,
            "joinStyle": annotation.joinStyle.rawValue,
            "capStyle": annotation.capStyle.rawValue,
            "cornerRadius": annotation.cornerRadius,
            "rotationDegrees": annotation.rotationDegrees,
            "ellipseStartDegrees": annotation.ellipseStartDegrees,
            "ellipseSweepDegrees": annotation.ellipseSweepDegrees,
            "ellipseInnerRadiusFraction": annotation.ellipseInnerRadiusFraction,
            "unrotatedRect": rectDictionary(annotation.unrotatedRect),
            "geometryCenter": pointDictionary(annotation.geometryCenter),
            "commentText": annotation.commentText,
            "commentDirection": annotation.commentDirection.rawValue,
            "highlighterMode": annotation.highlighterMode.rawValue,
            "penSmoothed": annotation.penSmoothed,
            "textWrapMode": annotation.textWrapMode.rawValue,
        ]
        if annotation.tool == .arrow {
            object["curveHandle"] = pointDictionary(annotation.curveHandle)
            if let control = annotation.curveControl { object["curveControl"] = pointDictionary(control) }
        }
        if annotation.tool == .rectangle || annotation.tool == .ellipse {
            object["resizeHandles"] = Dictionary(uniqueKeysWithValues: annotation.geometryResizeHandlePoints().map { ($0.key.rawValue, pointDictionary($0.value)) })
        }
        if annotation.tool == .rectangle {
            object["roundedHandles"] = annotation.roundedControlPoints().map(pointDictionary)
        }
        if annotation.tool == .ellipse {
            object["ellipseControls"] = Dictionary(uniqueKeysWithValues: annotation.ellipseControlPoints().map { ($0.key.rawValue, pointDictionary($0.value)) })
            object["ellipseControlTargets"] = annotation.ellipseControlTargetPoints().mapValues(pointDictionary)
        }
        if !annotation.points.isEmpty {
            object["points"] = annotation.points.map(pointDictionary)
        }
        return object
    }

    private func pointDictionary(_ point: CGPoint) -> [String: Any] {
        ["x": point.x, "y": point.y]
    }

    private func roundedHandles(for annotation: Annotation) -> [CGPoint] {
        let rect = annotation.bounds
        let inset = annotation.cornerRadius + 12
        guard rect.width > inset * 2, rect.height > inset * 2 else { return [] }
        return [
            CGPoint(x: rect.minX + inset, y: rect.minY + inset),
            CGPoint(x: rect.maxX - inset, y: rect.minY + inset),
            CGPoint(x: rect.minX + inset, y: rect.maxY - inset),
            CGPoint(x: rect.maxX - inset, y: rect.maxY - inset),
        ]
    }

    private func rectDictionary(_ rect: CGRect) -> [String: Any] {
        ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]
    }

    private func sanitizeSelection() {
        if let selectedID, !annotations.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
        if let editingTextID, !annotations.contains(where: { $0.id == editingTextID }) {
            self.editingTextID = nil
        }
    }

    private func configureSerial(_ annotation: inout Annotation) {
        let settings = SerialAnnotationSettings.stored()
        annotation.color = settings.color
        annotation.fontSize = settings.textSize.fontSize
        annotation.serialCircleRadius = settings.textSize.circleRadius
        annotation.strokeWidth = settings.arrowSize.strokeWidth
        annotation.serialArrowHeadLength = settings.arrowSize.headLength
    }

    private func peekSerialNumber() -> Int {
        let settings = SerialAnnotationSettings.stored()
        if settings.globalNumbering {
            let defaults = UserDefaults.standard
            let key = "annotation.serial.globalNext"
            return defaults.object(forKey: key) != nil ? defaults.integer(forKey: key) : (settings.startAtZero ? 0 : 1)
        }
        let existing = annotations.filter { $0.tool == .serial }.map { $0.serialNumber }
        guard let maximum = existing.max() else { return settings.startAtZero ? 0 : 1 }
        return maximum + 1
    }

    private func nextSerialNumber() -> Int {
        let settings = SerialAnnotationSettings.stored()
        let next = peekSerialNumber()
        if settings.globalNumbering {
            UserDefaults.standard.set(next + 1, forKey: "annotation.serial.globalNext")
        }
        return next
    }

    private func renumberSerials() {
        let settings = SerialAnnotationSettings.stored()
        guard settings.modifyOnDelete else { return }
        var next: Int?
        for index in annotations.indices where annotations[index].tool == .serial {
            if next == nil {
                next = settings.globalNumbering ? annotations[index].serialNumber : (settings.startAtZero ? 0 : 1)
            }
            annotations[index].serialNumber = next ?? 0
            next = (next ?? 0) + 1
        }
    }

    private func pushUndo() {
        undoSnapshots.append(annotations)
        if undoSnapshots.count > 100 { undoSnapshots.removeFirst() }
        redoSnapshots.removeAll()
    }

    private func notify() {
        onChange?()
    }

    private func hit(_ annotation: Annotation, at point: CGPoint) -> Bool {
        let tolerance = max(8, annotation.strokeWidth / 2 + 5)
        switch annotation.tool {
        case .watermark:
            return false
        case .magnifier:
            return annotation.magnifierLensBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .rectangle, .ellipse:
            let local = annotation.unrotatedGeometryPoint(point)
            return annotation.unrotatedRect.insetBy(dx: -tolerance, dy: -tolerance).contains(local)
        case .text, .spotlight:
            return annotation.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .serial:
            if annotation.serialCircleBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) { return true }
            guard annotation.end != annotation.start else { return false }
            return distance(point, toSegmentFrom: annotation.start, to: annotation.end) <= tolerance + annotation.strokeWidth / 2
        case .mosaic:
            guard annotation.points.isEmpty else { return false }
            return annotation.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .eraser:
            guard annotation.points.isEmpty else { return false }
            return annotation.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .line:
            return distance(point, toSegmentFrom: annotation.start, to: annotation.end) <= tolerance
        case .arrow:
            var previous = annotation.start
            for step in 1...20 {
                let current = annotation.curvePoint(at: CGFloat(step) / 20)
                if distance(point, toSegmentFrom: previous, to: current) <= tolerance { return true }
                previous = current
            }
            return false
        case .pen:
            return false
        case .marker, .brokenLine:
            guard annotation.points.count > 1 else { return false }
            for index in 0..<(annotation.points.count - 1) {
                if distance(point, toSegmentFrom: annotation.points[index], to: annotation.points[index + 1]) <= tolerance { return true }
            }
            return false
        }
    }

    private func distance(_ point: CGPoint, toSegmentFrom start: CGPoint, to end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let t = max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        let projected = CGPoint(x: start.x + t * dx, y: start.y + t * dy)
        return hypot(point.x - projected.x, point.y - projected.y)
    }
}

func squareEnd(from start: CGPoint, to end: CGPoint) -> CGPoint {
    let side = max(abs(end.x - start.x), abs(end.y - start.y))
    return CGPoint(
        x: start.x + (end.x >= start.x ? side : -side),
        y: start.y + (end.y >= start.y ? side : -side)
    )
}

func snappedEnd(from start: CGPoint, to end: CGPoint, degrees: Double) -> CGPoint {
    let dx = end.x - start.x
    let dy = end.y - start.y
    let length = hypot(dx, dy)
    guard length > 0 else { return end }
    let step = degrees * .pi / 180
    let angle = (atan2(dy, dx) / step).rounded() * step
    return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
}

enum AnnotationRenderer {
    static func drawAnnotations(
        _ annotations: [Annotation],
        draft: Annotation?,
        selectedID: UUID?,
        transform: (CGPoint) -> CGPoint,
        scale: CGFloat,
        showSelection: Bool,
        magnifierImageProvider: ((CGRect) -> CGImage?)? = nil,
        canvasSize: CGSize? = nil,
        showRoundedHandles: Bool = true
    ) {
        func drawInk() {
            for annotation in annotations {
                if annotation.tool == .watermark, draft?.tool == .watermark { continue }
                if annotation.tool == .eraser {
                    drawEraser(annotation, transform: transform, scale: scale)
                } else {
                    draw(annotation, transform: transform, scale: scale, magnifierImageProvider: magnifierImageProvider)
                }
            }
            if let draft {
                if draft.tool == .eraser {
                    drawEraser(draft, transform: transform, scale: scale)
                } else {
                    draw(draft, transform: transform, scale: scale, magnifierImageProvider: magnifierImageProvider)
                }
            }
        }
        let hasEraser = annotations.contains { $0.tool == .eraser } || draft?.tool == .eraser
        if hasEraser,
           let canvasSize,
           let currentContext = NSGraphicsContext.current?.cgContext,
           let layer = CGLayer(currentContext, size: CGSize(width: max(1, canvasSize.width), height: max(1, canvasSize.height)), auxiliaryInfo: nil) {
            if let layerContext = layer.context {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: layerContext, flipped: false)
                drawInk()
                NSGraphicsContext.restoreGraphicsState()
                currentContext.draw(layer, in: CGRect(origin: .zero, size: canvasSize))
            } else {
                drawInk()
            }
        } else {
            drawInk()
        }
        if showSelection, let selectedID, let selected = annotations.first(where: { $0.id == selectedID }) {
            let controlBlue = NSColor(calibratedRed: 0, green: 0.48, blue: 1, alpha: 0.95)
            if selected.tool == .rectangle || selected.tool == .ellipse {
                let source = selected.unrotatedRect
                let corners = [
                    CGPoint(x: source.minX, y: source.minY),
                    CGPoint(x: source.maxX, y: source.minY),
                    CGPoint(x: source.maxX, y: source.maxY),
                    CGPoint(x: source.minX, y: source.maxY),
                ].map { transform(selected.rotatedGeometryPoint($0)) }
                let outline = NSBezierPath()
                if let first = corners.first {
                    outline.move(to: first)
                    for point in corners.dropFirst() { outline.line(to: point) }
                    outline.close()
                }
                controlBlue.setStroke()
                outline.lineWidth = max(1, scale)
                var outlineLengths: [CGFloat] = [4 * scale, 3 * scale]
                outline.setLineDash(&outlineLengths, count: outlineLengths.count, phase: 0)
                outline.stroke()
                NSColor.white.setFill()
                controlBlue.setStroke()
                for point in selected.geometryResizeHandlePoints().values {
                    let center = transform(point)
                    let handle = CGRect(x: center.x - 3.5 * scale, y: center.y - 3.5 * scale, width: 7 * scale, height: 7 * scale)
                    let handlePath = NSBezierPath(rect: handle)
                    handlePath.lineWidth = max(1, scale)
                    handlePath.fill()
                    handlePath.stroke()
                }
                if showRoundedHandles {
                    NSColor.white.setFill()
                    controlBlue.setStroke()
                    let circularPoints: [CGPoint]
                    if selected.tool == .rectangle {
                        circularPoints = selected.roundedControlPoints()
                    } else {
                        circularPoints = Array(selected.ellipseControlPoints().values)
                    }
                    for point in circularPoints {
                        let center = transform(point)
                        let handle = CGRect(x: center.x - 4 * scale, y: center.y - 4 * scale, width: 8 * scale, height: 8 * scale)
                        let handlePath = NSBezierPath(ovalIn: handle)
                        handlePath.lineWidth = max(1, scale)
                        handlePath.fill()
                        handlePath.stroke()
                    }
                }
            } else {
                let bounds = selected.bounds
                let origin = transform(bounds.origin)
                let rect = CGRect(x: origin.x, y: origin.y, width: bounds.width * scale, height: bounds.height * scale).insetBy(dx: -3, dy: -3)
                controlBlue.setStroke()
                let path = NSBezierPath(rect: rect)
                path.lineWidth = max(1, scale)
                var lengths: [CGFloat] = [4 * scale, 3 * scale]
                path.setLineDash(&lengths, count: lengths.count, phase: 0)
                path.stroke()
            }
            if selected.tool == .brokenLine {
                NSColor.white.setFill()
                NSColor(calibratedRed: 0, green: 0.48, blue: 1, alpha: 0.95).setStroke()
                for point in selected.points {
                    let center = transform(point)
                    let handle = CGRect(x: center.x - 4 * scale, y: center.y - 4 * scale, width: 8 * scale, height: 8 * scale)
                    let handlePath = NSBezierPath(rect: handle)
                    handlePath.lineWidth = max(1, scale)
                    handlePath.fill()
                    handlePath.stroke()
                }
            }
            if selected.tool == .arrow {
                NSColor.white.setFill()
                NSColor.black.withAlphaComponent(0.65).setStroke()
                for point in [selected.start, selected.end] {
                    let center = transform(point)
                    let handle = CGRect(x: center.x - 4 * scale, y: center.y - 4 * scale, width: 8 * scale, height: 8 * scale)
                    let path = NSBezierPath(rect: handle)
                    path.lineWidth = max(1, scale)
                    path.fill()
                    path.stroke()
                }
                if !AnnotationDrawingSettings.stored().hideCurveControlPoints {
                    let center = transform(selected.curveHandle)
                    let handle = CGRect(x: center.x - 5 * scale, y: center.y - 5 * scale, width: 10 * scale, height: 10 * scale)
                    let path = NSBezierPath(ovalIn: handle)
                    path.lineWidth = max(1, scale)
                    path.fill()
                    path.stroke()
                }
            }
            if selected.tool == .marker {
                NSColor.white.setFill()
                NSColor.black.withAlphaComponent(0.65).setStroke()
                for point in [selected.start, selected.end] {
                    let center = transform(point)
                    let handle = CGRect(x: center.x - 4 * scale, y: center.y - 4 * scale, width: 8 * scale, height: 8 * scale)
                    let path = NSBezierPath(rect: handle)
                    path.lineWidth = max(1, scale)
                    path.fill()
                    path.stroke()
                }
            }
            if selected.tool == .eraser, selected.points.isEmpty {
                let rect = selected.bounds
                NSColor.white.setFill()
                NSColor(calibratedRed: 0, green: 0.48, blue: 1, alpha: 0.95).setStroke()
                for point in [
                    CGPoint(x: rect.minX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.minY),
                    CGPoint(x: rect.minX, y: rect.maxY),
                    CGPoint(x: rect.maxX, y: rect.maxY),
                ] {
                    let center = transform(point)
                    let handle = CGRect(x: center.x - 4 * scale, y: center.y - 4 * scale, width: 8 * scale, height: 8 * scale)
                    let path = NSBezierPath(rect: handle)
                    path.lineWidth = max(1, scale)
                    path.fill()
                    path.stroke()
                }
            }
        }
    }

    static func flattenedImage(base: CGImage, annotations: [Annotation], selectionRect: CGRect) -> CGImage {
        guard !annotations.isEmpty else { return base }
        let scale = CGFloat(base.width) / max(selectionRect.width, 1)
        guard let context = CGContext(
            data: nil,
            width: base.width,
            height: base.height,
            bitsPerComponent: 8,
            bytesPerRow: base.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        ) else { return base }
        let privacyAnnotations = annotations.filter { $0.tool == .mosaic }
        let renderedBase = privacyAnnotations.isEmpty ? base : applyingPrivacyEffects(base: base, annotations: privacyAnnotations, selectionRect: selectionRect, scale: scale)
        context.draw(renderedBase, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        drawAnnotations(annotations.filter { $0.tool != .mosaic }, draft: nil, selectedID: nil, transform: { point in
            CGPoint(x: (point.x - selectionRect.minX) * scale, y: (point.y - selectionRect.minY) * scale)
        }, scale: scale, showSelection: false, magnifierImageProvider: { sourceRect in
            cropFromBase(base, sourceRect: sourceRect, selectionRect: selectionRect, scale: scale)
        }, canvasSize: CGSize(width: base.width, height: base.height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage() ?? base
    }

    private static func drawEraser(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setBlendMode(.clear)
        if annotation.points.isEmpty {
            context.fill(transformedRect(annotation.bounds, transform: transform, scale: scale))
        } else if annotation.points.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = max(1, annotation.strokeWidth * scale)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            let points = annotation.points.map(transform)
            path.move(to: points[0])
            for point in points.dropFirst() { path.line(to: point) }
            path.stroke()
        }
        context.restoreGState()
    }

    private static func rotatePathAroundCenter(_ path: NSBezierPath, annotation: Annotation, transform: (CGPoint) -> CGPoint) {
        guard annotation.rotationDegrees.truncatingRemainder(dividingBy: 360) != 0 else { return }
        let center = transform(annotation.geometryCenter)
        var affine = AffineTransform()
        affine.translate(x: center.x, y: center.y)
        affine.rotate(byDegrees: annotation.rotationDegrees)
        affine.translate(x: -center.x, y: -center.y)
        path.transform(using: affine)
    }

    private static func ellipseSamplePoint(_ annotation: Annotation, angleDegrees: Double, radiusFraction: Double = 1) -> CGPoint {
        annotation.rotatedGeometryPoint(annotation.ellipsePoint(angleDegrees: angleDegrees, radiusFraction: radiusFraction))
    }

    private static func appendEllipseArc(_ path: NSBezierPath, annotation: Annotation, from startDegrees: Double, sweepDegrees: Double, radiusFraction: Double, reverse: Bool, transform: (CGPoint) -> CGPoint, moveToFirst: Bool) {
        let steps = max(24, Int((abs(sweepDegrees) / 360) * 160))
        for step in 0...steps {
            let fraction = Double(step) / Double(steps)
            let angle = startDegrees + sweepDegrees * (reverse ? 1 - fraction : fraction)
            let point = transform(ellipseSamplePoint(annotation, angleDegrees: angle, radiusFraction: radiusFraction))
            if step == 0, moveToFirst { path.move(to: point) } else { path.line(to: point) }
        }
    }

    private static func ellipseVectorPath(_ annotation: Annotation, transform: (CGPoint) -> CGPoint) -> NSBezierPath {
        let path = NSBezierPath()
        let sweep = min(360, max(0, annotation.ellipseSweepDegrees))
        let inner = min(0.9, max(0, annotation.ellipseInnerRadiusFraction))
        if sweep >= 359.5 {
            appendEllipseArc(path, annotation: annotation, from: annotation.ellipseStartDegrees, sweepDegrees: 360, radiusFraction: 1, reverse: false, transform: transform, moveToFirst: true)
            path.close()
            if inner > 0.01 {
                appendEllipseArc(path, annotation: annotation, from: annotation.ellipseStartDegrees, sweepDegrees: 360, radiusFraction: inner, reverse: true, transform: transform, moveToFirst: true)
                path.close()
                path.windingRule = .evenOdd
            }
            return path
        }
        if inner > 0.01 {
            appendEllipseArc(path, annotation: annotation, from: annotation.ellipseStartDegrees, sweepDegrees: -sweep, radiusFraction: 1, reverse: false, transform: transform, moveToFirst: true)
            appendEllipseArc(path, annotation: annotation, from: annotation.ellipseStartDegrees, sweepDegrees: -sweep, radiusFraction: inner, reverse: true, transform: transform, moveToFirst: false)
            path.close()
        } else {
            let center = transform(annotation.geometryCenter)
            path.move(to: center)
            appendEllipseArc(path, annotation: annotation, from: annotation.ellipseStartDegrees, sweepDegrees: -sweep, radiusFraction: 1, reverse: false, transform: transform, moveToFirst: false)
            path.close()
        }
        return path
    }

    private static func draw(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat, magnifierImageProvider: ((CGRect) -> CGImage?)?) {
        let color = annotation.color.nsColor
        let strokeWidth = max(1, annotation.strokeWidth * scale)
        switch annotation.tool {
        case .rectangle:
            let rect = transformedRect(annotation.unrotatedRect, transform: transform, scale: scale)
            let radius = min(annotation.cornerRadius * scale, min(rect.width, rect.height) / 2)
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            rotatePathAroundCenter(path, annotation: annotation, transform: transform)
            if annotation.fill {
                color.withAlphaComponent(color.alphaComponent * 0.25).setFill()
                path.fill()
            }
            color.setStroke()
            path.lineWidth = strokeWidth
            applyLineStyle(annotation.lineStyle, to: path, width: strokeWidth)
            path.stroke()
        case .ellipse:
            let path = ellipseVectorPath(annotation, transform: transform)
            if annotation.fill {
                color.withAlphaComponent(color.alphaComponent * 0.25).setFill()
                path.fill()
            }
            color.setStroke()
            path.lineWidth = strokeWidth
            applyLineStyle(annotation.lineStyle, to: path, width: strokeWidth)
            path.stroke()
        case .spotlight:
            drawSpotlight(annotation, transform: transform, scale: scale)
        case .brokenLine:
            drawBrokenLine(annotation, transform: transform, scale: scale)
        case .magnifier:
            drawMagnifier(annotation, transform: transform, scale: scale, imageProvider: magnifierImageProvider)
        case .watermark:
            drawWatermark(annotation, transform: transform, scale: scale)
        case .line:
            color.setStroke()
            strokeStyledLine(from: transform(annotation.start), to: transform(annotation.end), width: strokeWidth, style: annotation.lineStyle)
        case .arrow:
            drawArrow(annotation, transform: transform, scale: scale)
        case .pen:
            guard annotation.points.count > 1 else { return }
            color.setStroke()
            let path = NSBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = strokeWidth
            applyLineStyle(annotation.lineStyle, to: path, width: path.lineWidth)
            let points = annotation.points.map(transform)
            path.move(to: points[0])
            if points.count == 2 {
                path.line(to: points[1])
            } else if !annotation.penSmoothed {
                for point in points.dropFirst() {
                    path.line(to: point)
                }
            } else {
                for index in 1..<(points.count - 1) {
                    let midpoint = CGPoint(x: (points[index].x + points[index + 1].x) / 2, y: (points[index].y + points[index + 1].y) / 2)
                    path.curve(to: midpoint, controlPoint1: points[index], controlPoint2: points[index])
                }
                if let last = points.last { path.line(to: last) }
            }
            path.stroke()
        case .marker:
            guard annotation.points.count > 1 else { return }
            let context = NSGraphicsContext.current?.cgContext
            context?.saveGState()
            context?.setBlendMode(.multiply)
            color.setStroke()
            let path = NSBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = max(strokeWidth, 12 * scale)
            let points = annotation.points.map(transform)
            path.move(to: points[0])
            path.line(to: points[1])
            path.stroke()
            context?.restoreGState()
        case .serial:
            drawSerial(annotation, transform: transform, scale: scale)
        case .mosaic:
            drawMosaicPreview(annotation, transform: transform, scale: scale)
        case .eraser:
            break
        case .text:
            drawText(annotation, transform: transform, scale: scale)
        }
    }

    private static func nsCapStyle(_ style: AnnotationCapStyle) -> NSBezierPath.LineCapStyle {
        switch style {
        case .round: return .round
        case .butt: return .butt
        case .square: return .square
        }
    }

    private static func nsJoinStyle(_ style: AnnotationJoinStyle) -> NSBezierPath.LineJoinStyle {
        switch style {
        case .round: return .round
        case .bevel: return .bevel
        case .miter: return .miter
        }
    }

    private static func applyLineStyle(_ style: AnnotationLineStyle, to path: NSBezierPath, width: CGFloat) {
        let unit = max(2, width)
        var lengths: [CGFloat]
        switch style {
        case .solid:
            return
        case .dash:
            lengths = [unit * 2.2, unit * 1.1]
        case .dot:
            lengths = [0.8, unit * 1.15]
        case .dashDot:
            lengths = [unit * 2.2, unit * 0.8, 0.8, unit * 0.8]
        case .dashDotDot:
            lengths = [unit * 2.2, unit * 0.8, 0.8, unit * 0.8, 0.8, unit * 0.8]
        }
        path.setLineDash(&lengths, count: lengths.count, phase: 0)
    }

    private static func strokeStyledLine(from start: CGPoint, to end: CGPoint, width: CGFloat, style: AnnotationLineStyle) {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineWidth = width
        applyLineStyle(style, to: path, width: width)
        path.move(to: start)
        path.line(to: end)
        path.stroke()
    }

    private static func arrowCurvePath(_ annotation: Annotation, transform: (CGPoint) -> CGPoint) -> NSBezierPath {
        let start = transform(annotation.start)
        let end = transform(annotation.end)
        let control = transform(annotation.curveBezierControl)
        let firstControl = CGPoint(x: start.x + (control.x - start.x) * 2 / 3, y: start.y + (control.y - start.y) * 2 / 3)
        let secondControl = CGPoint(x: end.x + (control.x - end.x) * 2 / 3, y: end.y + (control.y - end.y) * 2 / 3)
        let path = NSBezierPath()
        path.move(to: start)
        path.curve(to: end, controlPoint1: firstControl, controlPoint2: secondControl)
        return path
    }

    private static func drawArrow(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        let color = annotation.color.nsColor
        let strokeWidth = max(1, annotation.strokeWidth * scale)
        let start = transform(annotation.start)
        let end = transform(annotation.end)
        let control = transform(annotation.curveBezierControl)
        color.setStroke()
        if [.outline, .fill].contains(annotation.arrowStyle) {
            drawWideArrow(annotation, start: start, end: end, width: strokeWidth, filled: annotation.arrowStyle == .fill)
        } else {
            let shaft = arrowCurvePath(annotation, transform: transform)
            shaft.lineWidth = annotation.arrowStyle == .dimensionLine || annotation.arrowStyle == .dimensionArrow ? max(1, strokeWidth * 0.55) : strokeWidth
            shaft.lineCapStyle = .round
            shaft.lineJoinStyle = .round
            applyLineStyle(annotation.lineStyle, to: shaft, width: shaft.lineWidth)
            shaft.stroke()
            if annotation.arrowStyle == .dimensionLine || annotation.arrowStyle == .dimensionArrow {
                drawDimensionBar(at: start, tangent: CGPoint(x: control.x - start.x, y: control.y - start.y), width: strokeWidth)
                drawDimensionBar(at: end, tangent: CGPoint(x: end.x - control.x, y: end.y - control.y), width: strokeWidth)
            }
        }
        switch annotation.arrowStyle {
        case .straight, .straightTwoWay, .line, .lineTwoWay, .dimensionArrow:
            drawOpenArrowhead(tip: end, tangent: CGPoint(x: end.x - control.x, y: end.y - control.y), width: strokeWidth)
            if annotation.arrowStyle == .straightTwoWay || annotation.arrowStyle == .lineTwoWay {
                drawOpenArrowhead(tip: start, tangent: CGPoint(x: start.x - control.x, y: start.y - control.y), width: strokeWidth)
            }
        case .solid, .solidTwoWay:
            drawSolidArrowhead(tip: end, tangent: CGPoint(x: end.x - control.x, y: end.y - control.y), width: strokeWidth)
            if annotation.arrowStyle == .solidTwoWay {
                drawSolidArrowhead(tip: start, tangent: CGPoint(x: start.x - control.x, y: start.y - control.y), width: strokeWidth)
            }
        case .outline, .fill, .dimensionLine:
            break
        }
        drawArrowComment(annotation, transform: transform, scale: scale)
    }

    private static func unitVector(_ vector: CGPoint) -> CGPoint {
        let length = hypot(vector.x, vector.y)
        guard length > 0 else { return CGPoint(x: 1, y: 0) }
        return CGPoint(x: vector.x / length, y: vector.y / length)
    }

    private static func drawOpenArrowhead(tip: CGPoint, tangent: CGPoint, width: CGFloat) {
        let unit = unitVector(tangent)
        let normal = CGPoint(x: -unit.y, y: unit.x)
        let length = max(10, width * 2.1)
        let spread = width * 0.85
        let base = CGPoint(x: tip.x - unit.x * length, y: tip.y - unit.y * length)
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: CGPoint(x: base.x + normal.x * spread, y: base.y + normal.y * spread))
        path.line(to: tip)
        path.line(to: CGPoint(x: base.x - normal.x * spread, y: base.y - normal.y * spread))
        path.stroke()
    }

    private static func drawSolidArrowhead(tip: CGPoint, tangent: CGPoint, width: CGFloat) {
        let unit = unitVector(tangent)
        let normal = CGPoint(x: -unit.y, y: unit.x)
        let length = max(12, width * 2.5)
        let spread = width * 1.1
        let base = CGPoint(x: tip.x - unit.x * length, y: tip.y - unit.y * length)
        let path = NSBezierPath()
        path.move(to: tip)
        path.line(to: CGPoint(x: base.x + normal.x * spread, y: base.y + normal.y * spread))
        path.line(to: CGPoint(x: base.x - normal.x * spread, y: base.y - normal.y * spread))
        path.close()
        path.fill()
    }

    private static func drawDimensionBar(at point: CGPoint, tangent: CGPoint, width: CGFloat) {
        let unit = unitVector(tangent)
        let normal = CGPoint(x: -unit.y, y: unit.x)
        let half = max(7, width * 1.3)
        let path = NSBezierPath()
        path.lineWidth = max(1, width * 0.55)
        path.move(to: CGPoint(x: point.x + normal.x * half, y: point.y + normal.y * half))
        path.line(to: CGPoint(x: point.x - normal.x * half, y: point.y - normal.y * half))
        path.stroke()
    }

    private static func drawWideArrow(_ annotation: Annotation, start: CGPoint, end: CGPoint, width: CGFloat, filled: Bool) {
        let unit = unitVector(CGPoint(x: end.x - start.x, y: end.y - start.y))
        let normal = CGPoint(x: -unit.y, y: unit.x)
        let shaftEnd = CGPoint(x: end.x - unit.x * width * 2.5, y: end.y - unit.y * width * 2.5)
        let tailHalf = width * 0.45
        let neckHalf = width * 0.95
        let headHalf = width * 1.9
        let path = NSBezierPath()
        path.move(to: CGPoint(x: start.x + normal.x * tailHalf, y: start.y + normal.y * tailHalf))
        path.line(to: CGPoint(x: shaftEnd.x + normal.x * neckHalf, y: shaftEnd.y + normal.y * neckHalf))
        path.line(to: CGPoint(x: shaftEnd.x + normal.x * headHalf, y: shaftEnd.y + normal.y * headHalf))
        path.line(to: end)
        path.line(to: CGPoint(x: shaftEnd.x - normal.x * headHalf, y: shaftEnd.y - normal.y * headHalf))
        path.line(to: CGPoint(x: shaftEnd.x - normal.x * neckHalf, y: shaftEnd.y - normal.y * neckHalf))
        path.line(to: CGPoint(x: start.x - normal.x * tailHalf, y: start.y - normal.y * tailHalf))
        path.close()
        if filled {
            annotation.color.nsColor.setFill()
            path.fill()
        } else {
            path.lineWidth = max(1, width * 0.45)
            applyLineStyle(annotation.lineStyle, to: path, width: path.lineWidth)
            path.stroke()
        }
    }

    private static func drawArrowComment(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        guard !annotation.commentText.isEmpty else { return }
        let logicalPoint = annotation.curvePoint(at: 0.5)
        let point = transform(logicalPoint)
        let font = NSFont.systemFont(ofSize: max(12, annotation.fontSize * 0.65) * scale, weight: .semibold)
        let text = NSAttributedString(string: annotation.commentText, attributes: [
            .font: font,
            .foregroundColor: NSColor.black,
            .backgroundColor: NSColor.white.withAlphaComponent(0.82),
        ])
        let size = text.size()
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.translateBy(x: point.x, y: point.y)
        if annotation.commentDirection == .follow {
            let control = annotation.curveBezierControl
            let tangent = CGPoint(x: annotation.end.x - control.x + (control.x - annotation.start.x), y: annotation.end.y - control.y + (control.y - annotation.start.y))
            context?.rotate(by: atan2(tangent.y, tangent.x))
        }
        text.draw(at: CGPoint(x: -size.width / 2, y: 6 * scale))
        context?.restoreGState()
    }

    private static func drawWatermark(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        let rect = transformedRect(annotation.bounds, transform: transform, scale: scale)
        guard rect.width > 1, rect.height > 1, !annotation.text.isEmpty else { return }
        let font = NSFont(name: annotation.fontName, size: annotation.fontSize * scale) ?? NSFont.systemFont(ofSize: annotation.fontSize * scale)
        let color = annotation.color.nsColor.withAlphaComponent(annotation.color.nsColor.alphaComponent * annotation.watermarkOpacity)
        let text = NSAttributedString(string: evaluatedWatermarkText(annotation.text), attributes: [
            .font: font,
            .foregroundColor: color,
        ])
        let textSize = text.size()
        guard textSize.width > 1, textSize.height > 1 else { return }
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        NSBezierPath(rect: rect).addClip()
        if annotation.watermarkLayout == .tile {
            let spacing = annotation.watermarkSpacing * scale
            let xStep = max(34 * scale, textSize.width + spacing * 2)
            let yStep = max(28 * scale, textSize.height + spacing * 2)
            var row = 0
            var y = rect.minY - textSize.height * 2
            while y < rect.maxY + textSize.height * 2 {
                let offset = row % 2 == 0 ? 0.0 : xStep / 2
                var x = rect.minX - textSize.width - offset
                while x < rect.maxX + textSize.width {
                    context?.saveGState()
                    context?.translateBy(x: x, y: y)
                    context?.rotate(by: CGFloat.pi / 6)
                    text.draw(at: .zero)
                    context?.restoreGState()
                    x += xStep
                }
                y += yStep
                row += 1
            }
        } else {
            let margin = 18 * scale
            let origin: CGPoint
            switch annotation.watermarkLayout {
            case .bottomRight:
                origin = CGPoint(x: rect.maxX - textSize.width - margin, y: rect.minY + margin)
            case .bottomLeft:
                origin = CGPoint(x: rect.minX + margin, y: rect.minY + margin)
            case .topRight:
                origin = CGPoint(x: rect.maxX - textSize.width - margin, y: rect.maxY - textSize.height - margin)
            case .topLeft:
                origin = CGPoint(x: rect.minX + margin, y: rect.maxY - textSize.height - margin)
            case .topCenter:
                origin = CGPoint(x: rect.midX - textSize.width / 2, y: rect.maxY - textSize.height - margin)
            case .bottomCenter:
                origin = CGPoint(x: rect.midX - textSize.width / 2, y: rect.minY + margin)
            case .center:
                origin = CGPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2)
            case .tile:
                origin = .zero
            }
            text.draw(at: origin)
        }
        context?.restoreGState()
    }

    private static func cropFromBase(_ base: CGImage, sourceRect: CGRect, selectionRect: CGRect, scale: CGFloat) -> CGImage? {
        let crop = CGRect(
            x: (sourceRect.minX - selectionRect.minX) * scale,
            y: (selectionRect.maxY - sourceRect.maxY) * scale,
            width: sourceRect.width * scale,
            height: sourceRect.height * scale
        ).integral
        guard crop.width >= 1, crop.height >= 1, crop.minX >= 0, crop.minY >= 0, crop.maxX <= CGFloat(base.width), crop.maxY <= CGFloat(base.height) else { return nil }
        return base.cropping(to: crop)
    }

    private static func drawMagnifier(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat, imageProvider: ((CGRect) -> CGImage?)?) {
        let sourceRect = transformedRect(annotation.bounds, transform: transform, scale: scale)
        let lensRect = transformedRect(annotation.magnifierLensBounds, transform: transform, scale: scale)
        if let image = imageProvider?(annotation.bounds) {
            let context = NSGraphicsContext.current?.cgContext
            context?.saveGState()
            NSBezierPath(ovalIn: lensRect).addClip()
            context?.interpolationQuality = .high
            NSImage(cgImage: image, size: annotation.bounds.size).draw(in: lensRect)
            context?.restoreGState()
        }
        annotation.color.nsColor.setStroke()
        let outer = NSBezierPath(ovalIn: lensRect)
        outer.lineWidth = max(1, annotation.strokeWidth * scale)
        outer.stroke()
        NSColor.black.withAlphaComponent(0.9).setStroke()
        let inner = NSBezierPath(ovalIn: sourceRect)
        inner.lineWidth = max(1, scale)
        var lengths: [CGFloat] = [5 * scale, 4 * scale]
        inner.setLineDash(&lengths, count: lengths.count, phase: 0)
        inner.stroke()
    }

    private static func drawSpotlight(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        let rect = transformedRect(annotation.bounds, transform: transform, scale: scale)
        let outer = CGRect(x: rect.minX - 10000, y: rect.minY - 10000, width: rect.width + 20000, height: rect.height + 20000)
        let path = NSBezierPath(rect: outer)
        path.append(NSBezierPath(rect: rect))
        path.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.70).setFill()
        path.fill()
        annotation.color.nsColor.setStroke()
        let stroke = NSBezierPath(rect: rect)
        stroke.lineWidth = max(1, annotation.strokeWidth * scale * 0.35)
        stroke.stroke()
    }

    private static func drawBrokenLine(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        var points = annotation.points.map(transform)
        if points.count == 1, annotation.end != annotation.points[0] {
            points.append(transform(annotation.end))
        }
        guard points.count > 1 else { return }
        annotation.color.nsColor.setStroke()
        let path = NSBezierPath()
        path.lineWidth = max(1, annotation.strokeWidth * scale)
        path.lineCapStyle = nsCapStyle(annotation.capStyle)
        path.lineJoinStyle = nsJoinStyle(annotation.joinStyle)
        applyLineStyle(annotation.lineStyle, to: path, width: path.lineWidth)
        path.move(to: points[0])
        for point in points.dropFirst() { path.line(to: point) }
        path.stroke()
    }

    private static func drawSerial(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        let color = annotation.color.nsColor
        let center = transform(annotation.start)
        let tip = transform(annotation.end)
        let radius = annotation.serialCircleRadius * scale
        let dx = tip.x - center.x
        let dy = tip.y - center.y
        let length = hypot(dx, dy)
        if length > radius + 6 * scale {
            let ux = dx / length
            let uy = dy / length
            let headLength = annotation.serialArrowHeadLength * scale
            let headWidth = headLength * 0.9
            let shaftStart = CGPoint(x: center.x + ux * (radius + 2 * scale), y: center.y + uy * (radius + 2 * scale))
            let shaftEnd = CGPoint(x: tip.x - ux * headLength * 0.72, y: tip.y - uy * headLength * 0.72)
            if hypot(shaftEnd.x - shaftStart.x, shaftEnd.y - shaftStart.y) > annotation.strokeWidth * scale {
                color.setStroke()
                let shaft = NSBezierPath()
                shaft.lineWidth = max(1, annotation.strokeWidth * scale)
                shaft.lineCapStyle = .round
                shaft.move(to: shaftStart)
                shaft.line(to: shaftEnd)
                shaft.stroke()
            }
            let baseCenter = CGPoint(x: tip.x - ux * headLength, y: tip.y - uy * headLength)
            let perpendicular = CGPoint(x: -uy, y: ux)
            let head = NSBezierPath()
            head.move(to: tip)
            head.line(to: CGPoint(x: baseCenter.x + perpendicular.x * headWidth / 2, y: baseCenter.y + perpendicular.y * headWidth / 2))
            head.line(to: CGPoint(x: baseCenter.x - perpendicular.x * headWidth / 2, y: baseCenter.y - perpendicular.y * headWidth / 2))
            head.close()
            color.setFill()
            head.fill()
        }

        let rect = transformedRect(annotation.serialCircleBounds, transform: transform, scale: scale)
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        let font = NSFont.systemFont(ofSize: annotation.fontSize * scale, weight: .medium)
        let text = NSAttributedString(string: "\(annotation.serialNumber)", attributes: [
            .font: font,
            .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    private static func drawMosaicPreview(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        let fill = NSColor.black.withAlphaComponent(0.28)
        let stroke = NSColor.white.withAlphaComponent(0.72)
        if annotation.points.isEmpty {
            let rect = transformedRect(annotation.bounds, transform: transform, scale: scale)
            fill.setFill()
            rect.fill()
            stroke.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = max(1, scale)
            path.stroke()
            let step = max(6, 8 * scale)
            var x = rect.minX + step
            while x < rect.maxX {
                let line = NSBezierPath()
                line.move(to: CGPoint(x: x, y: rect.minY))
                line.line(to: CGPoint(x: x, y: rect.maxY))
                line.lineWidth = 0.5 * scale
                line.stroke()
                x += step
            }
        } else if annotation.points.count > 1 {
            stroke.setStroke()
            let path = NSBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = max(strokeWidth(for: annotation, scale: scale), 10 * scale)
            let points = annotation.points.map(transform)
            path.move(to: points[0])
            for point in points.dropFirst() { path.line(to: point) }
            path.stroke()
        }
    }

    private static func strokeWidth(for annotation: Annotation, scale: CGFloat) -> CGFloat {
        max(1, annotation.strokeWidth * scale)
    }

    private static func applyingPrivacyEffects(base: CGImage, annotations: [Annotation], selectionRect: CGRect, scale: CGFloat) -> CGImage {
        let width = base.width
        let height = base.height
        let bytesPerRow = width * 4
        let count = bytesPerRow * height
        guard let memory = malloc(count) else { return base }
        defer { free(memory) }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        guard let context = CGContext(
            data: memory,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: space,
            bitmapInfo: bitmapInfo
        ) else { return base }
        context.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
        for annotation in annotations {
            let outputRect = privacyPixelRect(for: annotation, selectionRect: selectionRect, scale: scale, width: width, height: height)
            guard outputRect.width > 0, outputRect.height > 0 else { continue }
            let mask = privacyBrushMask(for: annotation, selectionRect: selectionRect, scale: scale, width: width, height: height)
            defer { mask?.deallocate() }
            switch annotation.effect {
            case .mosaic:
                pixelate(memory: memory, bytesPerRow: bytesPerRow, width: width, height: height, rect: outputRect, blockSize: max(4, Int((5 * scale).rounded())), mask: mask)
            case .blur:
                boxBlur(memory: memory, bytesPerRow: bytesPerRow, width: width, height: height, rect: outputRect, radius: max(8, Int((8 * scale).rounded())), mask: mask)
            }
        }
        guard let data = CFDataCreate(nil, memory.assumingMemoryBound(to: UInt8.self), count),
              let provider = CGDataProvider(data: data),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: space,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else { return base }
        return image
    }

    private static func privacyPixelRect(for annotation: Annotation, selectionRect: CGRect, scale: CGFloat, width: Int, height: Int) -> CGRect {
        let bounds = annotation.bounds
        let x = (bounds.minX - selectionRect.minX) * scale
        let y = (selectionRect.maxY - bounds.maxY) * scale
        let maxX = (bounds.maxX - selectionRect.minX) * scale
        let maxY = (selectionRect.maxY - bounds.minY) * scale
        let left = max(0, Int(floor(min(x, maxX))))
        let top = max(0, Int(floor(min(y, maxY))))
        let right = min(width, Int(ceil(max(x, maxX))))
        let bottom = min(height, Int(ceil(max(y, maxY))))
        return CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
    }

    private static func privacyBrushMask(for annotation: Annotation, selectionRect: CGRect, scale: CGFloat, width: Int, height: Int) -> UnsafeMutablePointer<UInt8>? {
        guard annotation.points.count > 1 else { return nil }
        guard let mask = calloc(width * height, MemoryLayout<UInt8>.size)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let radius = max(1, annotation.strokeWidth * scale / 2)
        let outputPoints = annotation.points.map { point in
            CGPoint(x: (point.x - selectionRect.minX) * scale, y: (selectionRect.maxY - point.y) * scale)
        }
        var minX = CGFloat(width), minY = CGFloat(height), maxX: CGFloat = 0, maxY: CGFloat = 0
        for point in outputPoints {
            minX = min(minX, point.x - radius); minY = min(minY, point.y - radius)
            maxX = max(maxX, point.x + radius); maxY = max(maxY, point.y + radius)
        }
        let left = max(0, Int(floor(minX))), top = max(0, Int(floor(minY)))
        let right = min(width - 1, Int(ceil(maxX))), bottom = min(height - 1, Int(ceil(maxY)))
        guard left <= right, top <= bottom else { return mask }
        for y in top...bottom {
            for x in left...right {
                let point = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                var inside = false
                for index in 0..<(outputPoints.count - 1) {
                    if privacyDistance(point, toSegmentFrom: outputPoints[index], to: outputPoints[index + 1]) <= radius {
                        inside = true
                        break
                    }
                }
                if inside { mask[y * width + x] = 255 }
            }
        }
        return mask
    }

    private static func privacyDistance(_ point: CGPoint, toSegmentFrom start: CGPoint, to end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let t = max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        return hypot(point.x - (start.x + t * dx), point.y - (start.y + t * dy))
    }

    private static func pixelate(memory: UnsafeMutableRawPointer, bytesPerRow: Int, width: Int, height: Int, rect: CGRect, blockSize: Int, mask: UnsafePointer<UInt8>?) {
        let minX = max(0, Int(rect.minX)), minY = max(0, Int(rect.minY))
        let maxX = min(width, Int(rect.maxX)), maxY = min(height, Int(rect.maxY))
        guard minX < maxX, minY < maxY else { return }
        var blockY = minY
        while blockY < maxY {
            var blockX = minX
            while blockX < maxX {
                let endY = min(maxY, blockY + blockSize)
                let endX = min(maxX, blockX + blockSize)
                var sum0 = 0, sum1 = 0, sum2 = 0, sum3 = 0, count = 0
                for sampleY in blockY..<endY {
                    for sampleX in blockX..<endX {
                        if mask == nil || mask?[sampleY * width + sampleX] != 0 {
                            let sample = memory.advanced(by: sampleY * bytesPerRow + sampleX * 4).assumingMemoryBound(to: UInt8.self)
                            sum0 += Int(sample[0]); sum1 += Int(sample[1]); sum2 += Int(sample[2]); sum3 += Int(sample[3])
                            count += 1
                        }
                    }
                }
                guard count > 0 else {
                    blockX += blockSize
                    continue
                }
                let sampleBytes = (UInt8(sum0 / count), UInt8(sum1 / count), UInt8(sum2 / count), UInt8(sum3 / count))
                for y in blockY..<endY {
                    for x in blockX..<endX {
                        if mask == nil || mask?[y * width + x] != 0 {
                            let dest = memory.advanced(by: y * bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
                            dest[0] = sampleBytes.0; dest[1] = sampleBytes.1; dest[2] = sampleBytes.2; dest[3] = sampleBytes.3
                        }
                    }
                }
                blockX += blockSize
            }
            blockY += blockSize
        }
    }

    private static func boxBlur(memory: UnsafeMutableRawPointer, bytesPerRow: Int, width: Int, height: Int, rect: CGRect, radius: Int, mask: UnsafePointer<UInt8>?) {
        let minX = max(0, Int(rect.minX)), minY = max(0, Int(rect.minY))
        let maxX = min(width, Int(rect.maxX)), maxY = min(height, Int(rect.maxY))
        guard minX < maxX, minY < maxY else { return }
        let count = bytesPerRow * height
        guard let temp = malloc(count) else { return }
        defer { free(temp) }
        for _ in 0..<2 {
            memcpy(temp, memory, count)
            for y in minY..<maxY {
                var sum0 = 0, sum1 = 0, sum2 = 0, sum3 = 0
                var previousLeft = minX
                var previousRight = min(maxX - 1, minX + radius)
                for sx in previousLeft...previousRight {
                    let source = temp.advanced(by: y * bytesPerRow + sx * 4).assumingMemoryBound(to: UInt8.self)
                    sum0 += Int(source[0]); sum1 += Int(source[1]); sum2 += Int(source[2]); sum3 += Int(source[3])
                }
                for x in minX..<maxX {
                    let left = max(minX, x - radius)
                    let right = min(maxX - 1, x + radius)
                    while previousLeft < left {
                        let source = temp.advanced(by: y * bytesPerRow + previousLeft * 4).assumingMemoryBound(to: UInt8.self)
                        sum0 -= Int(source[0]); sum1 -= Int(source[1]); sum2 -= Int(source[2]); sum3 -= Int(source[3])
                        previousLeft += 1
                    }
                    while previousRight < right {
                        previousRight += 1
                        let source = temp.advanced(by: y * bytesPerRow + previousRight * 4).assumingMemoryBound(to: UInt8.self)
                        sum0 += Int(source[0]); sum1 += Int(source[1]); sum2 += Int(source[2]); sum3 += Int(source[3])
                    }
                    let divisor = right - left + 1
                    if mask == nil || mask?[y * width + x] != 0 {
                        let dest = memory.advanced(by: y * bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
                        dest[0] = UInt8(sum0 / divisor); dest[1] = UInt8(sum1 / divisor); dest[2] = UInt8(sum2 / divisor); dest[3] = UInt8(sum3 / divisor)
                    }
                }
            }
            memcpy(temp, memory, count)
            for x in minX..<maxX {
                var sum0 = 0, sum1 = 0, sum2 = 0, sum3 = 0
                var previousTop = minY
                var previousBottom = min(maxY - 1, minY + radius)
                for sy in previousTop...previousBottom {
                    let source = temp.advanced(by: sy * bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
                    sum0 += Int(source[0]); sum1 += Int(source[1]); sum2 += Int(source[2]); sum3 += Int(source[3])
                }
                for y in minY..<maxY {
                    let top = max(minY, y - radius)
                    let bottom = min(maxY - 1, y + radius)
                    while previousTop < top {
                        let source = temp.advanced(by: previousTop * bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
                        sum0 -= Int(source[0]); sum1 -= Int(source[1]); sum2 -= Int(source[2]); sum3 -= Int(source[3])
                        previousTop += 1
                    }
                    while previousBottom < bottom {
                        previousBottom += 1
                        let source = temp.advanced(by: previousBottom * bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
                        sum0 += Int(source[0]); sum1 += Int(source[1]); sum2 += Int(source[2]); sum3 += Int(source[3])
                    }
                    let divisor = bottom - top + 1
                    if mask == nil || mask?[y * width + x] != 0 {
                        let dest = memory.advanced(by: y * bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
                        dest[0] = UInt8(sum0 / divisor); dest[1] = UInt8(sum1 / divisor); dest[2] = UInt8(sum2 / divisor); dest[3] = UInt8(sum3 / divisor)
                    }
                }
            }
        }
    }


    private static func transformedRect(_ rect: CGRect, transform: (CGPoint) -> CGPoint, scale: CGFloat) -> CGRect {
        let origin = transform(rect.origin)
        return CGRect(x: origin.x, y: origin.y, width: rect.width * scale, height: rect.height * scale)
    }

    private static func strokeLine(from start: CGPoint, to end: CGPoint, width: CGFloat) {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineWidth = width
        path.move(to: start)
        path.line(to: end)
        path.stroke()
    }

    private static func drawArrowhead(from start: CGPoint, to end: CGPoint, width: CGFloat) {
        let angle = atan2(end.y - start.y, end.x - start.x)
        let length = max(10 * width / 6, width * 2.2)
        let spread = CGFloat.pi / 7
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = width
        path.move(to: end)
        path.line(to: CGPoint(x: end.x - cos(angle - spread) * length, y: end.y - sin(angle - spread) * length))
        path.move(to: end)
        path.line(to: CGPoint(x: end.x - cos(angle + spread) * length, y: end.y - sin(angle + spread) * length))
        path.stroke()
    }

    private static func drawText(_ annotation: Annotation, transform: (CGPoint) -> CGPoint, scale: CGFloat) {
        guard !annotation.text.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let origin = transform(annotation.start)
        let height = 90 * scale
        let font = NSFont.systemFont(ofSize: annotation.fontSize * scale, weight: .semibold)
        let measurementWidth: CGFloat = annotation.textWrapMode == .noWrap ? 10000 : 220 * scale
        let measurementAttributes: [NSAttributedString.Key: Any] = [.font: font]
        let singleLineWidth = (annotation.text as NSString).size(withAttributes: measurementAttributes).width + 8 * scale
        let width = annotation.textWrapMode == .noWrap ? max(220 * scale, min(measurementWidth, singleLineWidth)) : 220 * scale
        let rect = CGRect(x: origin.x, y: origin.y - height, width: width, height: height)
        let paragraph = NSMutableParagraphStyle()
        switch annotation.textWrapMode {
        case .noWrap:
            paragraph.lineBreakMode = .byClipping
        case .anywhereWrapping:
            paragraph.lineBreakMode = .byCharWrapping
        case .wordBoundaryOrAnywhere:
            paragraph.lineBreakMode = .byWordWrapping
        }
        let attributed = NSAttributedString(string: annotation.text, attributes: [
            .font: font,
            .foregroundColor: annotation.color.nsColor,
            .paragraphStyle: paragraph,
        ])
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: attributed.length), path, nil)
        context.saveGState()
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}

final class AnnotationTextEditor: NSTextView {
    var onCommit: (() -> Void)?

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        let resolvedContainer = container ?? NSTextContainer(containerSize: NSSize(width: frameRect.width, height: CGFloat.greatestFiniteMagnitude))
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        if resolvedContainer.layoutManager == nil {
            storage.addLayoutManager(layoutManager)
            layoutManager.addTextContainer(resolvedContainer)
        }
        super.init(frame: frameRect, textContainer: resolvedContainer)
        withExtendedLifetime((storage, layoutManager)) {}
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isEditable = true
        isSelectable = true
        isRichText = false
        importsGraphics = false
        usesFindPanel = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        backgroundColor = .clear
        drawsBackground = false
        insertionPointColor = .white
        setAccessibilityLabel("annotation.textEditor")
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "v" {
            if let clipboard = NSPasteboard.general.string(forType: .string) {
                insertText(clipboard, replacementRange: selectedRange())
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }
}
