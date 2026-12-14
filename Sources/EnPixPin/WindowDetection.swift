import AppKit
import ApplicationServices

enum CaptureDetection: String, CaseIterable {
    case window, elements, none
    static var stored: Self {
        UserDefaults.standard.string(forKey: "capture.detection").flatMap(Self.init(rawValue:)) ?? .elements
    }
}

// AX queries can wait on another app. Serialize them off the main actor, dropping
// queued requests that lost their pointer or were superseded by a click.
actor ElementQuery {
    enum Action { case hit, parent, child }
    private var application: (pid: pid_t, element: AXUIElement)?

    private func appElement(_ pid: pid_t) -> AXUIElement {
        if let application, application.pid == pid { return application.element }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        application = (pid, app)
        return app
    }

    func prepare(_ pid: pid_t) {
        // Activate the front app's accessibility provider while the overlay
        // captures its first frame. Never walk the desktop or its control tree.
        var role: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(appElement(pid), kAXRoleAttribute as CFString, &role)
    }

    private var current: AXUIElement?
    private var currentFrame: CGRect?
    private struct Control {
        let pid: pid_t
        let bounds: CGRect
        let target: HoverTarget
        let element: AXUIElement
    }
    // This query is owned by a single frozen overlay. Reuse only known
    // controls, never a container that might hide a more specific child.
    private var controls = [Control]()

    func resolve(_ action: Action, pid: pid_t, at point: CGPoint, primaryHeight: CGFloat, inside bounds: CGRect) -> HoverTarget? {
        guard !Task.isCancelled else { return nil }
        func target(_ element: AXUIElement) -> HoverTarget? {
            guard !Task.isCancelled, let (frame, role) = geometry(of: element, primaryHeight: primaryHeight),
                  frame.contains(point) else { return nil }
            let clipped = frame.intersection(bounds)
            guard clipped.width >= 2, clipped.height >= 2 else { return nil }
            guard !Task.isCancelled else { return nil }
            current = element
            currentFrame = clipped
            if case .hit = action, ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXTextField"].contains(role) {
                if controls.count == 32 { controls.removeFirst() }
                controls.append(Control(pid: pid, bounds: bounds, target: HoverTarget(frame: clipped, role: role), element: element))
            }
            return HoverTarget(frame: clipped, role: role)
        }

        var value: CFTypeRef?
        switch action {
        case .hit:
            if let hit = controls.last(where: { $0.pid == pid && $0.bounds == bounds && $0.target.frame.contains(point) }) {
                current = hit.element
                currentFrame = hit.target.frame
                return hit.target
            }
            current = nil
            let app = appElement(pid)
            var element: AXUIElement?
            guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(primaryHeight-point.y), &element) == .success,
                  let element else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.08)
            return target(element)
        case .parent:
            // Explicit hierarchy navigation can change which child wins a hit.
            controls.removeAll(keepingCapacity: true)
            guard let element = current, currentFrame?.contains(point) == true else { return nil }
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return target(value as! AXUIElement)
        case .child:
            guard let element = current, currentFrame?.contains(point) == true else { return nil }
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
                  let children = value as? [AXUIElement] else { return nil }
            for child in children {
                if Task.isCancelled { return nil }
                if let match = target(child) { return match }
            }
            return nil
        }
    }

    private func geometry(of element: AXUIElement, primaryHeight: CGFloat) -> (CGRect, String)? {
        var attributes: CFArray?
        let keys = [kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, keys, [], &attributes) == .success,
              let values = attributes as? [AnyObject], values.count == 3,
              CFGetTypeID(values[0]) == AXValueGetTypeID(),
              CFGetTypeID(values[1]) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(values[0] as! AXValue, .cgPoint, &position),
              AXValueGetValue(values[1] as! AXValue, .cgSize, &size),
              position.x.isFinite, position.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        let rect = CGRect(x: position.x, y: primaryHeight-position.y-size.height, width: size.width, height: size.height)
        return (rect, values[2] as? String ?? "AXUnknown")
    }

}

@MainActor
enum ElementHitTester {
    struct SnapshotWindow {
        let pid: pid_t
        let frame: CGRect  // cocoa global coordinates
    }

    private(set) static var snapshotWindows: [SnapshotWindow] = []
    static var lastRefreshDuration: TimeInterval = 0

    static func refreshSnapshot() {
        let started = CFAbsoluteTimeGetCurrent()
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        var windows: [SnapshotWindow] = []
        for window in list {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ownPID,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0.01,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let x = bounds["X"] as? Double ?? (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = bounds["Y"] as? Double ?? (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = bounds["Width"] as? Double ?? (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = bounds["Height"] as? Double ?? (bounds["Height"] as? NSNumber)?.doubleValue,
                  width >= 2, height >= 2 else { continue }
            let quartzFrame = CGRect(x: x, y: y, width: width, height: height)
            let cocoa = CGRect(x: quartzFrame.minX, y: primaryHeight - quartzFrame.maxY, width: quartzFrame.width, height: quartzFrame.height)
            windows.append(SnapshotWindow(pid: pid, frame: cocoa))
        }
        snapshotWindows = windows
        vertical.removeAll(keepingCapacity: true)
        horizontal.removeAll(keepingCapacity: true)
        for screen in NSScreen.screens {
            addEdges(screen.frame, in: screen.frame, coveredBy: [])
            var foreground: [CGRect] = []
            for window in windows where window.frame.intersects(screen.frame) {
                addEdges(window.frame, in: screen.frame, coveredBy: foreground)
                foreground.append(window.frame)
            }
        }
        vertical.sort { $0.position < $1.position }
        horizontal.sort { $0.position < $1.position }
        lastRefreshDuration = CFAbsoluteTimeGetCurrent() - started
    }

    /// Snap a coordinate value toward the nearest edge within threshold; binary search in sorted edges.
    static func snappedValue(_ value: CGFloat, edges: [CGFloat], threshold: CGFloat) -> CGFloat {
        guard !edges.isEmpty else { return value }
        var lo = 0, hi = edges.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if edges[mid] < value { lo = mid + 1 } else { hi = mid }
        }
        var best = value
        var bestDelta = threshold
        for index in [lo - 1, lo] where index >= 0 && index < edges.count {
            let delta = abs(edges[index] - value)
            if delta <= bestDelta {
                bestDelta = delta
                best = edges[index]
            }
        }
        return best
    }

    private struct Edge {
        let position: CGFloat
        let span: ClosedRange<CGFloat>
    }
    private static var vertical: [Edge] = []
    private static var horizontal: [Edge] = []

    // Cut away foreground coverage once per frozen desktop. Do not project a
    // window edge across an unrelated display or through another window.
    private static func addEdges(_ frame: CGRect, in screen: CGRect, coveredBy foreground: [CGRect]) {
        let rect = frame.intersection(screen)
        func append(_ position: CGFloat, vertical axis: Bool, into edges: inout [Edge]) {
            var spans = [axis ? rect.minY...rect.maxY : rect.minX...rect.maxX]
            for other in foreground {
                let across = axis ? other.minX...other.maxX : other.minY...other.maxY
                guard across.contains(position) else { continue }
                let cut = axis ? other.minY...other.maxY : other.minX...other.maxX
                var next: [ClosedRange<CGFloat>] = []
                for span in spans {
                    if !cut.overlaps(span) { next.append(span); continue }
                    if span.lowerBound < cut.lowerBound { next.append(span.lowerBound...cut.lowerBound) }
                    if span.upperBound > cut.upperBound { next.append(cut.upperBound...span.upperBound) }
                }
                spans = next
                if spans.isEmpty { return }
            }
            for span in spans { edges.append(Edge(position: position, span: span)) }
        }
        append(rect.minX, vertical: true, into: &vertical)
        append(rect.maxX, vertical: true, into: &vertical)
        append(rect.minY, vertical: false, into: &horizontal)
        append(rect.maxY, vertical: false, into: &horizontal)
    }

    // nil means no match. An exact match of zero must win over the opposite edge.
    static func offset(_ position: CGFloat, vertical axis: Bool, span: ClosedRange<CGFloat>, threshold: CGFloat) -> CGFloat? {
        let edges = axis ? vertical : horizontal
        var lo = 0, hi = edges.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if edges[mid].position < position-threshold { lo = mid+1 } else { hi = mid }
        }
        var best: CGFloat?
        for edge in edges[lo...] {
            let delta = edge.position-position
            if delta > threshold { break }
            if abs(delta) < abs(best ?? .infinity), span.overlaps(edge.span) { best = delta }
        }
        return best
    }

    static func snappedPoint(_ point: CGPoint, threshold t: CGFloat, along rect: CGRect? = nil) -> CGPoint {
        let edge = rect ?? CGRect(origin: point, size: .zero)
        let dx = offset(point.x, vertical: true, span: edge.minY...edge.maxY, threshold: t)
        let dy = offset(point.y, vertical: false, span: edge.minX...edge.maxX, threshold: t)
        return CGPoint(x: point.x+(dx ?? 0), y: point.y+(dy ?? 0))
    }
}
