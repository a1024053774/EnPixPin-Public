import AppKit

enum PencilCursorType: String, CaseIterable, Hashable {
    case crossAndCircle
    case cross
    case circle

    var title: String {
        switch self {
        case .crossAndCircle: return L("Cross and circle")
        case .cross: return L("Cross")
        case .circle: return L("Circle")
        }
    }

    static func fromTitle(_ title: String?) -> PencilCursorType {
        allCases.first { $0.title == title } ?? .crossAndCircle
    }

    var cursor: NSCursor {
        switch self {
        case .cross:
            return .crosshair
        case .circle:
            return Self.makeCursor(drawCross: false, drawCircle: true)
        case .crossAndCircle:
            return Self.makeCursor(drawCross: true, drawCircle: true)
        }
    }

    private static func makeCursor(drawCross: Bool, drawCircle: Bool) -> NSCursor {
        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size)
        image.lockFocus()
        let center = NSPoint(x: 12, y: 12)
        NSColor.white.withAlphaComponent(0.85).setStroke()
        let haloWidth: CGFloat = 3.5
        if drawCircle {
            let halo = NSBezierPath(ovalIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
            halo.lineWidth = haloWidth
            halo.stroke()
        }
        if drawCross {
            let halo = NSBezierPath()
            halo.lineWidth = haloWidth
            halo.move(to: NSPoint(x: center.x - 9, y: center.y))
            halo.line(to: NSPoint(x: center.x + 9, y: center.y))
            halo.move(to: NSPoint(x: center.x, y: center.y - 9))
            halo.line(to: NSPoint(x: center.x, y: center.y + 9))
            halo.stroke()
        }
        NSColor.black.setStroke()
        if drawCircle {
            let circle = NSBezierPath(ovalIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
            circle.lineWidth = 1.5
            circle.stroke()
        }
        if drawCross {
            let cross = NSBezierPath()
            cross.lineWidth = 1.5
            cross.move(to: NSPoint(x: center.x - 9, y: center.y))
            cross.line(to: NSPoint(x: center.x + 9, y: center.y))
            cross.move(to: NSPoint(x: center.x, y: center.y - 9))
            cross.line(to: NSPoint(x: center.x, y: center.y + 9))
            cross.stroke()
        }
        image.unlockFocus()
        return NSCursor(image: image, hotSpot: center)
    }
}

enum PencilShiftMode: String, CaseIterable {
    case freeAngle
    case align45
    case align30
    case align15
    case align10
    case align5

    var title: String {
        switch self {
        case .freeAngle: return L("free angle straight line")
        case .align45: return L("Align to 45 degree straight line")
        case .align30: return L("Align to 30 degree straight line")
        case .align15: return L("Align to 15 degree straight line")
        case .align10: return L("Align to 10 degree straight line")
        case .align5: return L("Align to 5 degree straight line")
        }
    }

    var snapDegrees: Double? {
        switch self {
        case .freeAngle: return nil
        case .align45: return 45
        case .align30: return 30
        case .align15: return 15
        case .align10: return 10
        case .align5: return 5
        }
    }

    static func fromTitle(_ title: String?) -> PencilShiftMode {
        allCases.first { $0.title == title } ?? .freeAngle
    }
}

enum AnnotationTextWrapMode: String, CaseIterable, Codable {
    case noWrap
    case anywhereWrapping
    case wordBoundaryOrAnywhere

    var title: String {
        switch self {
        case .noWrap: return L("No Wrapping")
        case .anywhereWrapping: return L("Anywhere Wrapping")
        case .wordBoundaryOrAnywhere: return L("Word Boundary or Anywhere Wrapping")
        }
    }

    static func fromTitle(_ title: String?) -> AnnotationTextWrapMode {
        allCases.first { $0.title == title } ?? .wordBoundaryOrAnywhere
    }
}

struct AnnotationDrawingSettings {
    static let pencilCursorTypeKey = "annotation.pencil.cursorType"
    static let pencilMaximumWidthKey = "annotation.pencil.maximumWidth"
    static let pencilShiftModeKey = "annotation.pencil.shiftMode"
    static let pencilSmoothingKey = "annotation.pencil.smoothing"
    static let brokenLineJoinStyleKey = "annotation.brokenLine.joinStyle"
    static let brokenLineCapStyleKey = "annotation.brokenLine.capStyle"
    static let arrowDoubleClickDisablesCommentKey = "annotation.arrow.doubleClickDisablesComment"
    static let arrowHideCurveControlPointsKey = "annotation.arrow.hideCurveControlPoints"
    static let highlighterDefaultModeKey = "annotation.highlighter.defaultMode"
    static let textWrapModeKey = "annotation.text.wrapMode"

    var pencilCursorType: PencilCursorType
    var pencilMaximumWidth: Double
    var pencilShiftMode: PencilShiftMode
    var smoothHandwriting: Bool
    var brokenLineJoinStyle: AnnotationJoinStyle
    var brokenLineCapStyle: AnnotationCapStyle
    var doubleClickArrowDisablesComment: Bool
    var hideCurveControlPoints: Bool
    var highlighterDefaultMode: AnnotationHighlighterMode
    var textWrapMode: AnnotationTextWrapMode

    static func stored(defaults: UserDefaults = .standard) -> AnnotationDrawingSettings {
        let maximumWidth = defaults.object(forKey: pencilMaximumWidthKey) == nil ? 50.0 : defaults.double(forKey: pencilMaximumWidthKey)
        return AnnotationDrawingSettings(
            pencilCursorType: .fromTitle(defaults.string(forKey: pencilCursorTypeKey)),
            pencilMaximumWidth: max(1, min(200, maximumWidth)),
            pencilShiftMode: .fromTitle(defaults.string(forKey: pencilShiftModeKey)),
            smoothHandwriting: defaults.object(forKey: pencilSmoothingKey) == nil ? true : defaults.bool(forKey: pencilSmoothingKey),
            brokenLineJoinStyle: defaults.string(forKey: brokenLineJoinStyleKey) == "Sharp corner (Miter)" ? .miter : .round,
            brokenLineCapStyle: defaults.string(forKey: brokenLineCapStyleKey) == "Square cap" ? .square : .round,
            doubleClickArrowDisablesComment: defaults.bool(forKey: arrowDoubleClickDisablesCommentKey),
            hideCurveControlPoints: defaults.bool(forKey: arrowHideCurveControlPointsKey),
            highlighterDefaultMode: defaults.string(forKey: highlighterDefaultModeKey) == "Eight-direction mode" ? .eightDirection : .anyAngle,
            textWrapMode: .fromTitle(defaults.string(forKey: textWrapModeKey))
        )
    }
}

enum AnnotationToolbarGroup: String, CaseIterable, Codable {
    case geometry
    case pencil
    case arrow
    case text
    case serial
    case mosaic
    case eraser

    var title: String {
        switch self {
        case .geometry: return L("Geometry")
        case .pencil: return L("Pencil")
        case .arrow: return L("Arrow")
        case .text: return L("Text")
        case .serial: return L("Serial")
        case .mosaic: return L("Mosaic")
        case .eraser: return L("Eraser")
        }
    }

    var tools: [AnnotationTool] {
        switch self {
        case .geometry: return [.rectangle, .ellipse, .line, .spotlight]
        case .pencil: return [.pen, .marker]
        case .arrow: return [.arrow, .brokenLine, .magnifier]
        case .text: return [.text, .watermark]
        case .serial: return [.serial]
        case .mosaic: return [.mosaic]
        case .eraser: return [.eraser]
        }
    }
}

extension AnnotationTool {
    var buttonTitle: String {
        switch self {
        case .rectangle: return L("Rectangle")
        case .ellipse: return L("Ellipse")
        case .line: return L("Line")
        case .arrow: return L("Arrow")
        case .pen: return L("Pencil")
        case .marker: return L("Marker")
        case .text: return L("Text")
        case .serial: return L("Serial")
        case .mosaic: return L("Mosaic")
        case .eraser: return L("Eraser")
        case .spotlight: return L("Spotlight")
        case .brokenLine: return L("Broken line")
        case .magnifier: return L("Magnifier")
        case .watermark: return L("Watermark")
        }
    }

    var menuTitle: String {
        self == .marker ? L("Highlighter") : buttonTitle
    }

    var symbolName: String {
        switch self {
        case .rectangle: return L("rectangle")
        case .ellipse: return L("circle")
        case .line: return L("line.diagonal")
        case .arrow: return L("arrow.up.right")
        case .pen: return L("pencil")
        case .marker: return L("highlighter")
        case .text: return L("textformat")
        case .serial: return L("1.circle")
        case .mosaic: return L("square.grid.3x3")
        case .eraser: return L("eraser")
        case .spotlight: return L("lightbulb")
        case .brokenLine: return L("waveform.path")
        case .magnifier: return L("magnifyingglass")
        case .watermark: return L("drop")
        }
    }

    var supportsQuickMark: Bool {
        [.rectangle, .ellipse, .spotlight, .mosaic].contains(self)
    }
}


enum AnnotationSecondaryEditingMode: String, CaseIterable, Codable {
    case disable = "Disable"
    case enable = "Enable"
    case completelyDisable = "Completely Disable"
    case onlyText = "Only Text Annotation Available"
}

enum RoundedControlDisplayMode: String, CaseIterable, Codable {
    case notShown = "not shown"
    case keepsShowing = "Keeps showing"
    case hover = "Displayed when mouse is hovered"
}

struct AnnotationInteractionSettings {
    static let quickMarkEnabledKey = "annotation.quickMark.enabled"
    static let quickMarkPaddingKey = "annotation.quickMark.padding"
    static let disableMouseWheelAdjustmentKey = "annotation.mouseWheel.disableAnnotationAdjustment"
    static let useSameColorKey = "annotation.useSameColor"
    static let secondaryEditingModeKey = "annotation.secondaryEditing.mode"
    static let rememberToolInPinKey = "annotation.rememberTool.pin"
    static let rememberToolInScreenshotsKey = "annotation.rememberTool.screenshots"
    static let lastUsedToolKey = "annotation.rememberTool.lastUsed"
    static let limitToSelectionKey = "annotation.limitToSelection"
    static let roundedControlDisplayKey = "annotation.roundedControl.display"
    static let eraserSecondaryEditingKey = "annotation.eraser.secondaryEditing"
    static let automaticPrivacyMosaicKey = "annotation.autoPrivacyMosaic.enabled"

    var quickMarkEnabled: Bool
    var quickMarkPadding: Int
    var disableMouseWheelAdjustment: Bool
    var useSameColor: Bool
    var secondaryEditingMode: AnnotationSecondaryEditingMode
    var rememberToolInPin: Bool
    var rememberToolInScreenshots: Bool
    var limitToSelection: Bool
    var roundedControlDisplay: RoundedControlDisplayMode
    var eraserSecondaryEditing: Bool
    var automaticPrivacyMosaic: Bool

    static func stored(defaults: UserDefaults = .standard) -> AnnotationInteractionSettings {
        let padding = defaults.object(forKey: quickMarkPaddingKey) == nil ? 0 : defaults.integer(forKey: quickMarkPaddingKey)
        let secondaryRaw = defaults.string(forKey: secondaryEditingModeKey) ?? AnnotationSecondaryEditingMode.enable.rawValue
        let roundedRaw = defaults.string(forKey: roundedControlDisplayKey) ?? RoundedControlDisplayMode.hover.rawValue
        return AnnotationInteractionSettings(
            quickMarkEnabled: defaults.string(forKey: quickMarkEnabledKey) != "Disable",
            quickMarkPadding: max(0, min(999, padding)),
            disableMouseWheelAdjustment: defaults.bool(forKey: disableMouseWheelAdjustmentKey),
            useSameColor: defaults.object(forKey: useSameColorKey) == nil ? true : defaults.bool(forKey: useSameColorKey),
            secondaryEditingMode: AnnotationSecondaryEditingMode(rawValue: secondaryRaw) ?? .enable,
            rememberToolInPin: defaults.bool(forKey: rememberToolInPinKey),
            rememberToolInScreenshots: defaults.bool(forKey: rememberToolInScreenshotsKey),
            limitToSelection: defaults.object(forKey: limitToSelectionKey) == nil ? true : defaults.bool(forKey: limitToSelectionKey),
            roundedControlDisplay: RoundedControlDisplayMode(rawValue: roundedRaw) ?? .hover,
            eraserSecondaryEditing: defaults.bool(forKey: eraserSecondaryEditingKey),
            automaticPrivacyMosaic: defaults.object(forKey: automaticPrivacyMosaicKey) == nil ? true : defaults.bool(forKey: automaticPrivacyMosaicKey)
        )
    }

    static func rememberLastUsedTool(_ tool: AnnotationTool, defaults: UserDefaults = .standard) {
        let settings = stored(defaults: defaults)
        guard tool != .watermark, settings.rememberToolInPin || settings.rememberToolInScreenshots else { return }
        defaults.set(tool.rawValue, forKey: lastUsedToolKey)
    }

    static func rememberedTool(defaults: UserDefaults = .standard) -> AnnotationTool? {
        guard let raw = defaults.string(forKey: lastUsedToolKey), let tool = AnnotationTool(rawValue: raw), tool != .watermark else { return nil }
        return tool
    }

    static func restoreAnnotationPageDefaults(defaults: UserDefaults = .standard) {
        let keys = [
            quickMarkEnabledKey,
            quickMarkPaddingKey,
            disableMouseWheelAdjustmentKey,
            useSameColorKey,
            secondaryEditingModeKey,
            rememberToolInPinKey,
            rememberToolInScreenshotsKey,
            lastUsedToolKey,
            limitToSelectionKey,
            roundedControlDisplayKey,
            eraserSecondaryEditingKey,
            automaticPrivacyMosaicKey,
            AnnotationToolbarSettings.rememberSelectionsKey,
            AnnotationDrawingSettings.pencilCursorTypeKey,
            AnnotationDrawingSettings.pencilMaximumWidthKey,
            AnnotationDrawingSettings.pencilShiftModeKey,
            AnnotationDrawingSettings.pencilSmoothingKey,
            AnnotationDrawingSettings.brokenLineJoinStyleKey,
            AnnotationDrawingSettings.brokenLineCapStyleKey,
            AnnotationDrawingSettings.arrowDoubleClickDisablesCommentKey,
            AnnotationDrawingSettings.arrowHideCurveControlPointsKey,
            AnnotationDrawingSettings.highlighterDefaultModeKey,
            AnnotationDrawingSettings.textWrapModeKey,
            "annotation.autoWatermark",
            "annotation.serial.startAtZero",
            "annotation.serial.globalNumbering",
            "annotation.serial.modifyOnDelete",
            "annotation.serial.useCustomColor",
            "annotation.serial.customColor",
            "annotation.serial.textSize",
            "annotation.serial.arrowSize",
            "annotation.serial.globalNext",
            "watermark.text",
            "watermark.layout",
            "watermark.opacity",
            "watermark.fontSize",
            "watermark.spacing",
            "watermark.fontName",
            "watermark.timeFormat",
        ]
        for key in keys { defaults.removeObject(forKey: key) }
    }
}

enum AnnotationPaletteKind: String, Codable {
    case common
    case mark
}

enum AnnotationPaletteLayout: String, CaseIterable, Codable {
    case auto = "Auto"
    case singleLine = "Single Line"
    case doubleLine = "Double Line"
}

struct AnnotationPaletteSettings {
    static let commonColorsKey = "annotation.palette.commonColors"
    static let markColorsKey = "annotation.palette.markColors"
    static let layoutKey = "annotation.palette.layout"
    static let newColorHex = "#3388FF"

    static let defaultCommonHex = ["#D84A2F", "#E3C363", "#6AAC61", "#5E91E6", "#191919", "#FFFFFF"]
    static let defaultMarkHex = ["#FFFF00", "#55FF7F", "#FFAA00", "#55FFFF", "#AAAAFF", "#FFAAFF"]

    static func key(for kind: AnnotationPaletteKind) -> String {
        kind == .common ? commonColorsKey : markColorsKey
    }

    static func defaultHexColors(for kind: AnnotationPaletteKind) -> [String] {
        kind == .common ? defaultCommonHex : defaultMarkHex
    }

    static func hexColors(for kind: AnnotationPaletteKind, defaults: UserDefaults = .standard) -> [String] {
        guard let raw = defaults.string(forKey: key(for: kind)),
              let data = raw.data(using: .utf8),
              let values = try? JSONDecoder().decode([String].self, from: data) else { return defaultHexColors(for: kind) }
        return values.map { normalizeHex($0) }
    }

    static func colors(for kind: AnnotationPaletteKind, defaults: UserDefaults = .standard) -> [AnnotationColor] {
        hexColors(for: kind, defaults: defaults).map(SerialAnnotationSettings.color(fromHex:))
    }

    static func persistHexColors(_ colors: [String], for kind: AnnotationPaletteKind, defaults: UserDefaults = .standard) {
        let normalized = colors.map { normalizeHex($0) }
        guard let data = try? JSONEncoder().encode(normalized), let raw = String(data: data, encoding: .utf8) else { return }
        defaults.set(raw, forKey: key(for: kind))
    }

    static func layout(defaults: UserDefaults = .standard) -> AnnotationPaletteLayout {
        AnnotationPaletteLayout(rawValue: defaults.string(forKey: layoutKey) ?? AnnotationPaletteLayout.auto.rawValue) ?? .auto
    }

    static func persistLayout(_ layout: AnnotationPaletteLayout, defaults: UserDefaults = .standard) {
        defaults.set(layout.rawValue, forKey: layoutKey)
    }

    static func appendColor(_ hex: String = newColorHex, to kind: AnnotationPaletteKind, defaults: UserDefaults = .standard) -> Int {
        var colors = hexColors(for: kind, defaults: defaults)
        colors.append(normalizeHex(hex))
        persistHexColors(colors, for: kind, defaults: defaults)
        return colors.count - 1
    }

    static func updateColor(at index: Int, in kind: AnnotationPaletteKind, hex: String, defaults: UserDefaults = .standard) {
        var colors = hexColors(for: kind, defaults: defaults)
        guard colors.indices.contains(index) else { return }
        colors[index] = normalizeHex(hex)
        persistHexColors(colors, for: kind, defaults: defaults)
    }

    static func swapColor(at first: Int, with second: Int, in kind: AnnotationPaletteKind, defaults: UserDefaults = .standard) {
        var colors = hexColors(for: kind, defaults: defaults)
        guard colors.indices.contains(first), colors.indices.contains(second), first != second else { return }
        colors.swapAt(first, second)
        persistHexColors(colors, for: kind, defaults: defaults)
    }

    static func deleteColor(at index: Int, in kind: AnnotationPaletteKind, defaults: UserDefaults = .standard) {
        var colors = hexColors(for: kind, defaults: defaults)
        guard colors.indices.contains(index) else { return }
        colors.remove(at: index)
        persistHexColors(colors, for: kind, defaults: defaults)
    }

    static func restoreDefaults(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: commonColorsKey)
        defaults.removeObject(forKey: markColorsKey)
        defaults.removeObject(forKey: layoutKey)
    }

    static func normalizeHex(_ hex: String) -> String {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, UInt32(value, radix: 16) != nil else { return newColorHex }
        return "#" + value.uppercased()
    }

    static func accessibilityColorName(hex: String, index: Int) -> String {
        switch normalizeHex(hex) {
        case "#FF0000": return "red"
        case "#D84A2F": return "commonRed"
        case "#E3C363": return "yellow"
        case "#6AAC61": return "green"
        case "#5E91E6": return "blue"
        case "#191919": return "black"
        case "#FFFFFF": return "white"
        default: return "custom\(index)"
        }
    }
}

struct AnnotationToolbarColumn: Codable, Equatable {
    var id: String
    var sourceGroup: AnnotationToolbarGroup?
    var tools: [AnnotationTool]
    var primaryTool: AnnotationTool?
}

enum AnnotationToolbarDropTarget {
    case column(index: Int, insertion: Int)
    case hidden
    case newColumn
}

struct AnnotationToolbarSettings {
    static let groupOrderKey = "annotation.toolbar.groupOrder"
    static let hiddenGroupsKey = "annotation.toolbar.hiddenGroups"
    static let hiddenToolsKey = "annotation.toolbar.hiddenTools"
    static let rememberSelectionsKey = "annotation.toolbar.rememberSelections"
    static let columnsKey = "annotation.toolbar.columns"

    static func orderedGroups(defaults: UserDefaults = .standard) -> [AnnotationToolbarGroup] {
        var result: [AnnotationToolbarGroup] = []
        for raw in defaults.stringArray(forKey: groupOrderKey) ?? [] {
            guard let group = AnnotationToolbarGroup(rawValue: raw), !result.contains(group) else { continue }
            result.append(group)
        }
        for group in AnnotationToolbarGroup.allCases where !result.contains(group) {
            result.append(group)
        }
        return result
    }

    static func hiddenGroups(defaults: UserDefaults = .standard) -> Set<AnnotationToolbarGroup> {
        if hasExplicitColumns(defaults: defaults) {
            let visibleTools = Set(toolbarColumns(defaults: defaults).flatMap(\.tools))
            return Set(AnnotationToolbarGroup.allCases.filter { group in
                group.tools.allSatisfy { !visibleTools.contains($0) }
            })
        }
        return Set((defaults.stringArray(forKey: hiddenGroupsKey) ?? []).compactMap(AnnotationToolbarGroup.init(rawValue:)))
    }

    static func hiddenTools(defaults: UserDefaults = .standard) -> Set<AnnotationTool> {
        if hasExplicitColumns(defaults: defaults) {
            let visibleTools = Set(toolbarColumns(defaults: defaults).flatMap(\.tools))
            return Set(AnnotationTool.allCases.filter { !visibleTools.contains($0) })
        }
        return Set((defaults.stringArray(forKey: hiddenToolsKey) ?? []).compactMap(AnnotationTool.init(rawValue:)))
    }

    static func visibleGroups(defaults: UserDefaults = .standard) -> [AnnotationToolbarGroup] {
        let hidden = hiddenGroups(defaults: defaults)
        return orderedGroups(defaults: defaults).filter { group in
            !hidden.contains(group) && visibleTools(in: group, defaults: defaults).isEmpty == false
        }
    }

    static func visibleTools(in group: AnnotationToolbarGroup, defaults: UserDefaults = .standard) -> [AnnotationTool] {
        if hasExplicitColumns(defaults: defaults) {
            return toolbarColumns(defaults: defaults).first { $0.sourceGroup == group }?.tools ?? []
        }
        let hidden = hiddenTools(defaults: defaults)
        return group.tools.filter { !hidden.contains($0) }
    }

    static func primaryTool(in group: AnnotationToolbarGroup, defaults: UserDefaults = .standard) -> AnnotationTool {
        let visible = visibleTools(in: group, defaults: defaults)
        let key = primaryKey(for: group)
        if let raw = defaults.string(forKey: key), let tool = AnnotationTool(rawValue: raw), visible.contains(tool) {
            return tool
        }
        return visible.first ?? group.tools[0]
    }

    static func primaryTool(in column: AnnotationToolbarColumn, defaults: UserDefaults = .standard) -> AnnotationTool {
        if let group = column.sourceGroup,
           let raw = defaults.string(forKey: primaryKey(for: group)),
           let tool = AnnotationTool(rawValue: raw),
           column.tools.contains(tool) {
            return tool
        }
        if let primary = column.primaryTool, column.tools.contains(primary) {
            return primary
        }
        return column.tools[0]
    }

    static func rememberSelections(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: rememberSelectionsKey)
    }

    static func setPrimaryTool(_ tool: AnnotationTool, in group: AnnotationToolbarGroup, defaults: UserDefaults = .standard) {
        guard group.tools.contains(tool) else { return }
        defaults.set(tool.rawValue, forKey: primaryKey(for: group))
    }

    static func setPrimaryTool(_ tool: AnnotationTool, inColumnID columnID: String, defaults: UserDefaults = .standard) {
        var columns = toolbarColumns(defaults: defaults)
        guard let index = columns.firstIndex(where: { $0.id == columnID }), columns[index].tools.contains(tool) else { return }
        if let group = columns[index].sourceGroup, group.tools.contains(tool) {
            defaults.set(tool.rawValue, forKey: primaryKey(for: group))
        }
        if columns[index].sourceGroup == nil || hasExplicitColumns(defaults: defaults) {
            columns[index].primaryTool = tool
            persistColumns(columns, defaults: defaults)
        }
    }

    static func hasExplicitColumns(defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: columnsKey) != nil
    }

    static func defaultColumns() -> [AnnotationToolbarColumn] {
        AnnotationToolbarGroup.allCases.map { group in
            AnnotationToolbarColumn(id: group.rawValue, sourceGroup: group, tools: group.tools, primaryTool: nil)
        }
    }

    static func toolbarColumns(defaults: UserDefaults = .standard) -> [AnnotationToolbarColumn] {
        if let raw = defaults.string(forKey: columnsKey),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([AnnotationToolbarColumn].self, from: data) {
            return normalizedColumns(decoded)
        }
        let hiddenGroupSet = Set((defaults.stringArray(forKey: hiddenGroupsKey) ?? []).compactMap(AnnotationToolbarGroup.init(rawValue:)))
        let hiddenToolSet = Set((defaults.stringArray(forKey: hiddenToolsKey) ?? []).compactMap(AnnotationTool.init(rawValue:)))
        var columns: [AnnotationToolbarColumn] = []
        for group in orderedGroups(defaults: defaults) where !hiddenGroupSet.contains(group) {
            let tools = group.tools.filter { !hiddenToolSet.contains($0) }
            if !tools.isEmpty {
                columns.append(AnnotationToolbarColumn(id: group.rawValue, sourceGroup: group, tools: tools, primaryTool: nil))
            }
        }
        return columns
    }

    private static func normalizedColumns(_ columns: [AnnotationToolbarColumn]) -> [AnnotationToolbarColumn] {
        var result: [AnnotationToolbarColumn] = []
        var usedTools: Set<AnnotationTool> = []
        var usedIDs: Set<String> = []
        for original in columns {
            var column = original
            if column.id.isEmpty || usedIDs.contains(column.id) {
                column.id = nextCustomColumnID(usedIDs: usedIDs)
            }
            usedIDs.insert(column.id)
            column.tools = column.tools.filter { tool in
                guard !usedTools.contains(tool) else { return false }
                usedTools.insert(tool)
                return true
            }
            if let primary = column.primaryTool, !column.tools.contains(primary) {
                column.primaryTool = nil
            }
            if !column.tools.isEmpty {
                result.append(column)
            }
        }
        return result
    }

    private static func nextCustomColumnID(usedIDs: Set<String>) -> String {
        var index = 1
        while usedIDs.contains("custom-\(index)") { index += 1 }
        return "custom-\(index)"
    }

    static func persistColumns(_ columns: [AnnotationToolbarColumn], defaults: UserDefaults = .standard) {
        let normalized = normalizedColumns(columns)
        if let data = try? JSONEncoder().encode(normalized), let raw = String(data: data, encoding: .utf8) {
            defaults.set(raw, forKey: columnsKey)
        }
        syncLegacyMetadata(with: normalized, defaults: defaults)
    }

    private static func syncLegacyMetadata(with columns: [AnnotationToolbarColumn], defaults: UserDefaults) {
        let visibleTools = Set(columns.flatMap(\.tools))
        let hiddenTools = AnnotationTool.allCases.filter { !visibleTools.contains($0) }
        defaults.set(hiddenTools.map(\.rawValue).sorted(), forKey: hiddenToolsKey)
        let hiddenGroups = AnnotationToolbarGroup.allCases.filter { group in
            group.tools.allSatisfy { !visibleTools.contains($0) }
        }
        defaults.set(hiddenGroups.map(\.rawValue).sorted(), forKey: hiddenGroupsKey)
        var groupOrder: [AnnotationToolbarGroup] = []
        for column in columns {
            if let group = column.sourceGroup, !groupOrder.contains(group) {
                groupOrder.append(group)
            }
        }
        for group in AnnotationToolbarGroup.allCases where !groupOrder.contains(group) {
            groupOrder.append(group)
        }
        defaults.set(groupOrder.map(\.rawValue), forKey: groupOrderKey)
    }

    static func persist(order: [AnnotationToolbarGroup], hiddenGroups: Set<AnnotationToolbarGroup>, hiddenTools: Set<AnnotationTool>, defaults: UserDefaults = .standard) {
        var columns: [AnnotationToolbarColumn] = []
        for group in order where !hiddenGroups.contains(group) {
            let tools = group.tools.filter { !hiddenTools.contains($0) }
            if !tools.isEmpty {
                columns.append(AnnotationToolbarColumn(id: group.rawValue, sourceGroup: group, tools: tools, primaryTool: nil))
            }
        }
        persistColumns(columns, defaults: defaults)
    }

    static func moveTool(_ tool: AnnotationTool, to target: AnnotationToolbarDropTarget, defaults: UserDefaults = .standard) {
        var columns = toolbarColumns(defaults: defaults)
        let originalColumnIndex = columns.firstIndex(where: { $0.tools.contains(tool) })
        let originalToolIndex = originalColumnIndex.flatMap { columns[$0].tools.firstIndex(of: tool) }
        for index in columns.indices {
            columns[index].tools.removeAll { $0 == tool }
            if columns[index].primaryTool == tool { columns[index].primaryTool = nil }
        }
        switch target {
        case .hidden:
            break
        case .newColumn:
            let id = nextCustomColumnID(usedIDs: Set(columns.map(\.id)))
            columns.append(AnnotationToolbarColumn(id: id, sourceGroup: nil, tools: [tool], primaryTool: tool))
        case .column(let columnIndex, let insertion):
            guard columns.indices.contains(columnIndex) else { return }
            var adjustedInsertion = insertion
            if originalColumnIndex == columnIndex, let originalToolIndex, originalToolIndex < insertion {
                adjustedInsertion -= 1
            }
            let insertionIndex = min(max(0, adjustedInsertion), columns[columnIndex].tools.count)
            columns[columnIndex].tools.insert(tool, at: insertionIndex)
        }
        columns.removeAll { $0.tools.isEmpty }
        persistColumns(columns, defaults: defaults)
    }

    static func moveColumn(from sourceIndex: Int, toInsertion insertionIndex: Int, defaults: UserDefaults = .standard) {
        var columns = toolbarColumns(defaults: defaults)
        guard columns.indices.contains(sourceIndex) else { return }
        let column = columns.remove(at: sourceIndex)
        var target = insertionIndex
        if target > sourceIndex { target -= 1 }
        target = min(max(0, target), columns.count)
        columns.insert(column, at: target)
        persistColumns(columns, defaults: defaults)
    }

    static func moveColumn(from sourceIndex: Int, by delta: Int, defaults: UserDefaults = .standard) {
        var columns = toolbarColumns(defaults: defaults)
        guard columns.indices.contains(sourceIndex) else { return }
        let target = min(max(0, sourceIndex + delta), columns.count - 1)
        guard target != sourceIndex else { return }
        let column = columns.remove(at: sourceIndex)
        columns.insert(column, at: target)
        persistColumns(columns, defaults: defaults)
    }

    static func moveToolWithinColumn(_ tool: AnnotationTool, by delta: Int, defaults: UserDefaults = .standard) {
        var columns = toolbarColumns(defaults: defaults)
        guard let columnIndex = columns.firstIndex(where: { $0.tools.contains(tool) }),
              let toolIndex = columns[columnIndex].tools.firstIndex(of: tool) else { return }
        let target = min(max(0, toolIndex + delta), columns[columnIndex].tools.count - 1)
        guard target != toolIndex else { return }
        columns[columnIndex].tools.remove(at: toolIndex)
        columns[columnIndex].tools.insert(tool, at: target)
        persistColumns(columns, defaults: defaults)
    }

    static func moveToolToColumnEnd(_ tool: AnnotationTool, columnID: String, defaults: UserDefaults = .standard) {
        let columns = toolbarColumns(defaults: defaults)
        guard let index = columns.firstIndex(where: { $0.id == columnID }) else { return }
        moveTool(tool, to: .column(index: index, insertion: columns[index].tools.count), defaults: defaults)
    }

    static func setGroup(_ group: AnnotationToolbarGroup, visible: Bool, defaults: UserDefaults = .standard) {
        if visible {
            var columns = toolbarColumns(defaults: defaults)
            let present = Set(columns.flatMap(\.tools))
            let missing = group.tools.filter { !present.contains($0) }
            guard !missing.isEmpty else { return }
            if let index = columns.firstIndex(where: { $0.sourceGroup == group }) {
                columns[index].tools.append(contentsOf: missing)
            } else {
                let column = AnnotationToolbarColumn(id: group.rawValue, sourceGroup: group, tools: missing, primaryTool: nil)
                var insertion = columns.count
                if let desired = AnnotationToolbarGroup.allCases.firstIndex(of: group) {
                    for (index, existing) in columns.enumerated() {
                        if let existingGroup = existing.sourceGroup,
                           let existingIndex = AnnotationToolbarGroup.allCases.firstIndex(of: existingGroup),
                           existingIndex > desired {
                            insertion = index
                            break
                        }
                    }
                }
                columns.insert(column, at: insertion)
            }
            persistColumns(columns, defaults: defaults)
        } else {
            let groupTools = Set(group.tools)
            var columns = toolbarColumns(defaults: defaults)
            for index in columns.indices {
                columns[index].tools.removeAll { groupTools.contains($0) }
                if let primary = columns[index].primaryTool, groupTools.contains(primary) {
                    columns[index].primaryTool = nil
                }
            }
            columns.removeAll { $0.tools.isEmpty }
            persistColumns(columns, defaults: defaults)
        }
    }

    static func setTool(_ tool: AnnotationTool, visible: Bool, defaults: UserDefaults = .standard) {
        if visible {
            guard !toolbarColumns(defaults: defaults).contains(where: { $0.tools.contains(tool) }) else { return }
            guard let group = AnnotationToolbarGroup.allCases.first(where: { $0.tools.contains(tool) }) else { return }
            var columns = toolbarColumns(defaults: defaults)
            if let index = columns.firstIndex(where: { $0.sourceGroup == group }) {
                columns[index].tools.append(tool)
            } else {
                columns.append(AnnotationToolbarColumn(id: group.rawValue, sourceGroup: group, tools: [tool], primaryTool: nil))
            }
            persistColumns(columns, defaults: defaults)
        } else {
            moveTool(tool, to: .hidden, defaults: defaults)
        }
    }

    static func columnTitle(_ column: AnnotationToolbarColumn) -> String {
        column.sourceGroup?.title ?? L("Custom")
    }

    static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: columnsKey)
        defaults.removeObject(forKey: groupOrderKey)
        defaults.removeObject(forKey: hiddenGroupsKey)
        defaults.removeObject(forKey: hiddenToolsKey)
        for group in AnnotationToolbarGroup.allCases {
            defaults.removeObject(forKey: primaryKey(for: group))
        }
    }

    static func primaryKey(for group: AnnotationToolbarGroup) -> String {
        "annotation.toolbar.primary.\(group.rawValue)"
    }
}
