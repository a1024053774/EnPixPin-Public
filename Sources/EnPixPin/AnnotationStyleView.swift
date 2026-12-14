import AppKit
import EnPixPinUI

@MainActor final class CallbackPopUpButton: NSPopUpButton {
    var onSelect: (@MainActor () -> Void)?

    override init(frame frameRect: NSRect, pullsDown flag: Bool) {
        super.init(frame: frameRect, pullsDown: flag)
        target = self
        action = #selector(selected)
        font = NSFont.systemFont(ofSize: 12)
    }

    override convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, pullsDown: false)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func selected() {
        menu?.cancelTracking()
        onSelect?()
    }
}

final class AnnotationStyleView: NSView {
    var requiredWidth: CGFloat

    init(
        tool: AnnotationTool,
        session: AnnotationSession,
        onArrowStyle: @escaping (AnnotationArrowStyle) -> Void,
        onLineStyle: @escaping (AnnotationLineStyle) -> Void,
        onJoinStyle: @escaping (AnnotationJoinStyle) -> Void,
        onCapStyle: @escaping (AnnotationCapStyle) -> Void,
        onHighlighterMode: @escaping (AnnotationHighlighterMode) -> Void
    ) {
        var x: CGFloat = 6
        requiredWidth = 10
        super.init(frame: CGRect(x: 0, y: 0, width: 10, height: PinStyle.toolbarHeight))
        wantsLayer = true
        layer?.cornerRadius = PinStyle.compactRadius
        if !PinStyleGlass.applyBackdrop(to: self, cornerRadius: PinStyle.compactRadius) {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }

        @MainActor func addPopup(_ label: String, _ help: String, _ titles: [String], _ selected: Int, _ width: CGFloat, _ onSelect: @escaping @MainActor (Int) -> Void) {
            let popup = CallbackPopUpButton(frame: CGRect(x: x, y: (PinStyle.toolbarHeight - 26)/2, width: width, height: 26))
            popup.addItems(withTitles: titles.map { L($0) })
            popup.frame.size.width = max(width, popup.fittingSize.width + 8)
            popup.toolTip = help
            ToolbarHint.install(in: popup)
            popup.selectItem(at: selected)
            popup.setAccessibilityLabel(label)
            popup.onSelect = { [weak popup] in if let popup { onSelect(popup.indexOfSelectedItem) } }
            addSubview(popup)
            x += popup.frame.width + 6
        }

        if tool == .arrow {
            let arrowTitles = ["Straight", "Straight Two-Way", "Line", "Line Two-Way", "Solid", "Solid Two-Way", "Arrow Outline", "Arrow Fill", "Dimension Line", "Dimension Arrow"]
            addPopup("annotation.arrowShape", L("Arrow shape"), arrowTitles, AnnotationArrowStyle.allCases.firstIndex(of: session.currentArrowStyle) ?? 0, 112) { index in
                onArrowStyle(AnnotationArrowStyle.allCases[index])
            }
        }
        if tool == .marker {
            let modeTitles = ["Any-angle", "Eight-direction"]
            addPopup("annotation.highlighterMode", L("Highlighter direction"), modeTitles, AnnotationHighlighterMode.allCases.firstIndex(of: session.currentHighlighterMode) ?? 0, 104) { index in
                onHighlighterMode(AnnotationHighlighterMode.allCases[index])
            }
        }
        if tool == .brokenLine {
            let joinTitles = ["Round", "Bevel", "Miter"]
            addPopup("annotation.joinStyle", L("Line join"), joinTitles, AnnotationJoinStyle.allCases.firstIndex(of: session.currentJoinStyle) ?? 0, 70) { index in
                onJoinStyle(AnnotationJoinStyle.allCases[index])
            }
            let capTitles = ["Round", "Butt", "Square"]
            addPopup("annotation.capStyle", L("Line cap"), capTitles, AnnotationCapStyle.allCases.firstIndex(of: session.currentCapStyle) ?? 0, 70) { index in
                onCapStyle(AnnotationCapStyle.allCases[index])
            }
        }
        if [.arrow, .brokenLine, .rectangle, .ellipse, .line, .pen, .marker].contains(tool) {
            let lineTitles = ["Solid", "Dash", "Dot", "Dash Dot", "Dash Dot Dot"]
            addPopup("annotation.lineStyle", L("Line style"), lineTitles, AnnotationLineStyle.allCases.firstIndex(of: session.currentLineStyle) ?? 0, 86) { index in
                onLineStyle(AnnotationLineStyle.allCases[index])
            }
        }
        requiredWidth = x + 2
        frame.size.width = requiredWidth
    }

    required init?(coder: NSCoder) { nil }

    static func supports(_ tool: AnnotationTool?) -> Bool {
        guard let tool else { return false }
        return [.arrow, .brokenLine, .rectangle, .ellipse, .line, .pen, .marker].contains(tool)
    }
}
