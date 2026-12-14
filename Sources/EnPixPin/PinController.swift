import AppKit
import UniformTypeIdentifiers
import VisionKit
import ScreenCaptureKit

struct PinFrames {
    let count: Int
    let load: (Int) -> (image: CGImage, delay: TimeInterval)?
}

@MainActor
final class PinStore {
    nonisolated(unsafe) static var automationStateURL: URL?

    private(set) var pins: [PinWindowController] = []
    private let defaults = UserDefaults.standard

    static let defaultGroupName = "Default"

    private(set) lazy var groups: [String] = {
        let stored = defaults.stringArray(forKey: "pinGroups.list") ?? []
        return stored.isEmpty ? [Self.defaultGroupName] : stored
    }()

    private(set) lazy var currentGroup: String = {
        let stored = defaults.string(forKey: "pinGroups.current") ?? Self.defaultGroupName
        return groups.contains(stored) ? stored : groups[0]
    }()

    static func displayName(_ name: String) -> String {
        name == defaultGroupName ? L("Default Group") : name
    }

    private func availableName(_ name: String) -> Bool {
        !name.isEmpty && !groups.contains { Self.displayName($0) == Self.displayName(name) || $0 == name }
    }

    @discardableResult
    func createGroup(_ name: String, switchTo: Bool = true) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard availableName(trimmed) else { return false }
        updateMetadata(for: trimmed, replacingWith: nil)
        groups.append(trimmed)
        defaults.set(groups, forKey: "pinGroups.list")
        if switchTo { switchGroup(trimmed) }
        writeAutomationState()
        return true
    }

    func switchGroup(_ name: String) {
        guard groups.contains(name) else { return }
        currentGroup = name
        defaults.set(name, forKey: "pinGroups.current")
        for pin in pins {
            pin.setHidden(pin.groupName != name)
        }
        writeAutomationState()
    }

    func cycleGroup() {
        guard groups.count > 1, let index = groups.firstIndex(of: currentGroup) else { return }
        switchGroup(groups[(index + 1) % groups.count])
    }

    /// Closes all pins in a group; locked pins survive (lock prevents close until unlocked).
    func closeGroup(_ name: String) {
        for pin in pins where pin.groupName == name && !pin.isLocked {
            pin.close()
        }
        writeAutomationState()
    }

    func setThumbnails(_ enabled: Bool) {
        for pin in pins where pin.groupName == currentGroup && pin.thumbnailMode != enabled {
            pin.toggleThumbnailMode()
        }
    }

    func groupCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for name in groups { counts[name] = pins.filter { $0.groupName == name }.count }
        return counts
    }

    func writeAutomationState() {
        guard let url = Self.automationStateURL else { return }
        let liveText = pins.first.map { pin -> [String: Any] in
            [
                "enabled": pin.liveTextEnabled,
                "analysisReady": pin.analysisReady,
                "characters": pin.recognizedCharacters,
                "hasActiveTextSelection": pin.hasActiveTextSelection,
            ]
        }
        var object: [String: Any] = ["count": pins.count]
        object["groups"] = [
            "current": currentGroup,
            "all": groups,
            "counts": groupCounts(),
            "visibleCount": pins.filter { !$0.isHidden }.count,
            "records": groupRecordCounts(),
        ] as [String: Any]
        if let pin = pins.first {
            object["pinFrame"] = pin.frameDescription
            object["pinLocked"] = pin.isLocked
            object["pinGroup"] = pin.groupName
            if let title = pin.pinTitle { object["pinTitle"] = title }
            object["thumbnail"] = [
                "mode": pin.thumbnailMode,
                "region": pin.thumbnailRegion.map { ["x": $0.origin.x, "y": $0.origin.y, "width": $0.width, "height": $0.height] },
            ]
            object["transparentLayerMode"] = pin.transparentLayerMode.rawValue
            object["pinShadow"] = pin.hasShadowOn
            if let values = pin.colorValues { object["pinColorValues"] = values }
            object["showingTranslated"] = pin.showingTranslated
            object["translatingImage"] = pin.translatingImage
            object["processing"] = pin.processingState
            object["clickThrough"] = pin.clickThroughActive
        }
        if let pin = pins.first, pin.dynamicFrames != nil {
            object["dynamic"] = [
                "frames": pin.dynamicFrames?.count ?? 0,
                "frameIndex": pin.frameIndex,
                "playing": pin.playing,
                "speed": pin.playbackSpeed,
            ]
        }
        if let pin = pins.first, pin.trackedWindowID != nil || pin.windowPinLive {
            object["windowPin"] = ["live": pin.windowPinLive, "centerColor": pin.centerColorComponents ?? []]
        } else if let pin = pins.first, let color = pin.centerColorComponents, pin.dynamicFrames == nil {
            object["pinCenterColor"] = color
        }
        if let liveText { object["liveText"] = liveText }
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private var stateTimer: Timer?

    func pin(_ image: CGImage, scale: CGFloat = 1, at point: CGPoint? = nil, colorValues: String? = nil) {
        if stateTimer == nil, Self.automationStateURL != nil {
            stateTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.writeAutomationState() }
            }
        }
        let pin = PinWindowController(image: image, scale: scale, at: point, owner: self, colorValues: colorValues)
        pin.groupName = currentGroup
        pins.append(pin)
        pin.show()
        writeAutomationState()
    }

    func pinAnimatedFile(_ url: URL, at point: CGPoint? = nil) -> Bool {
        guard url.pathExtension.lowercased() == "gif",
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return pinAnimatedImage(source, at: point)
    }

    private func pinAnimatedImage(_ source: CGImageSource, at point: CGPoint? = nil) -> Bool {
        let count = CGImageSourceGetCount(source)
        guard count > 1, count <= 10_000, CGImageSourceGetType(source) as String? == UTType.gif.identifier else { return false }
        // Do not expand every frame of a long recording on the main thread.
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let frames = PinFrames(count: count) { index in
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, options),
                  frame.width * frame.height <= 32_000_000 else { return nil }
            let metadata = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            let gif = metadata?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double
                ?? gif?[kCGImagePropertyGIFDelayTime as String] as? Double ?? 0.1
            return (frame, delay > 0 ? delay : 0.1)
        }
        return pinDynamic(frames, scale: 1, at: point)
    }

    func pinDynamic(frames: [CGImage], durations: [TimeInterval], scale: CGFloat = 1, at point: CGPoint? = nil) {
        let animation = PinFrames(count: frames.count) { index in
            (frames[index], durations.indices.contains(index) ? durations[index] : 0.1)
        }
        _ = pinDynamic(animation, scale: scale, at: point)
    }

    private func pinDynamic(_ frames: PinFrames, scale: CGFloat, at point: CGPoint?) -> Bool {
        guard frames.count > 0, let first = frames.load(0) else { return false }
        if stateTimer == nil, Self.automationStateURL != nil {
            stateTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.writeAutomationState() }
            }
        }
        let pin = PinWindowController(image: first.image, scale: scale, at: point, owner: self)
        pin.groupName = currentGroup
        pin.dynamicFrames = frames
        pin.frameDelay = first.delay
        pins.append(pin)
        pin.show()
        pin.startDynamicPlayback()
        writeAutomationState()
        return true
    }

    func pinWindow(_ windowID: CGWindowID, initial: CGImage, scale: CGFloat = 1, at point: CGPoint? = nil) {
        if stateTimer == nil, Self.automationStateURL != nil {
            stateTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.writeAutomationState() }
            }
        }
        let pin = PinWindowController(image: initial, scale: scale, at: point, owner: self)
        pin.groupName = currentGroup
        pin.trackedWindowID = windowID
        pins.append(pin)
        pin.show()
        pin.startWindowPinTracking()
        writeAutomationState()
    }

    func setFirstPinLocked(_ locked: Bool) {
        guard let pin = pins.first, pin.isLocked != locked else { return }
        pin.toggleLockForAutomation()
        writeAutomationState()
    }

    func setFirstPinTitle(_ title: String) {
        pins.first?.pinTitle = title.isEmpty ? nil : title
        writeAutomationState()
    }

    func closeFirstPinUnforced() {
        pins.first?.close()
        writeAutomationState()
    }

    func moveFirstPinToGroup(_ name: String) {
        guard let pin = pins.first, groups.contains(name) else { return }
        pin.groupName = name
        if name != currentGroup { pin.setHidden(true) }
        writeAutomationState()
    }

    func setFirstPinLayerMode(_ raw: String) {
        guard let pin = pins.first, let mode = PinWindowController.TransparentLayerMode(rawValue: raw) else { return }
        pin.transparentLayerMode = mode
        writeAutomationState()
    }

    func cropFirstPin() {
        pins.first?.cropToThumbnailRegion()
        writeAutomationState()
    }

    func toggleFirstPinThumbnail() {
        pins.first?.toggleThumbnailMode()
        writeAutomationState()
    }

    func destroyFirstPin() {
        pins.first?.destroy()
        writeAutomationState()
    }

    func hideOthersForFirstPin() {
        if let first = pins.first { hideOtherPins(except: first) }
    }

    func toggleFirstPinShade() {
        pins.first?.menuToggleShadeForAutomation()
    }

    /// Test support: dispatch a key equivalent directly to the first pin's key handler.
    func dispatchKeyForAutomation(keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) {
        guard let pin = pins.first else { return }
        pin.dispatchKeyForAutomation(keyCode: keyCode, modifiers: modifiers)
    }

    func pinColor(_ color: PickedColor) {
        let image = ColorPinRenderer.image(for: color)
        pin(image, scale: CGFloat(image.width) / 240, at: NSEvent.mouseLocation, colorValues: color.allValues)
    }

    func pinFiles(_ urls: [URL], at point: CGPoint? = nil) {
        guard !urls.isEmpty else { return }
        if urls.count == 1, pinAnimatedFile(urls[0], at: point) { return }
        pin(FilePinRenderer.image(for: urls), scale: 1, at: point)
    }

    func pinClipboard() {
        let pasteboard = NSPasteboard.general
        let fileURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !fileURLs.isEmpty {
            pinFiles(fileURLs, at: NSEvent.mouseLocation)
            return
        }
        if let data = pasteboard.data(forType: .init(UTType.gif.identifier)),
           let source = CGImageSourceCreateWithData(data as CFData, nil), pinAnimatedImage(source) { return }
        if let nsImage = NSImage(pasteboard: pasteboard) {
            var rect = CGRect(origin: .zero, size: nsImage.size)
            if let image = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                let scale = CGFloat(image.width) / max(1, nsImage.size.width)
                pin(image, scale: scale)
                return
            }
        }
        if let text = pasteboard.string(forType: .string), !text.isEmpty {
            if let color = Self.parseHexColor(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                pin(ColorPinRenderer.image(for: color), scale: 1, at: NSEvent.mouseLocation, colorValues: color.allValues)
                return
            }
            if LatexRenderer.looksLikeLatex(text) {
                pin(LatexRenderer.renderPin(text), scale: 1)
            } else {
                pin(Self.renderText(text), scale: 1)
            }
        }
    }

    static func parseHexColor(_ text: String) -> PickedColor? {
        guard text.hasPrefix("#"), text.count == 7 || text.count == 4 || text.count == 9 else { return nil }
        guard let value = UInt64(text.dropFirst(), radix: 16) else { return nil }
        let r, g, b: Int
        if text.count == 7 {
            r = Int((value >> 16) & 0xff); g = Int((value >> 8) & 0xff); b = Int(value & 0xff)
        } else if text.count == 9 {
            r = Int((value >> 24) & 0xff); g = Int((value >> 16) & 0xff); b = Int((value >> 8) & 0xff)
        } else {
            r = Int((value >> 8) & 0xf) * 17; g = Int((value >> 4) & 0xf) * 17; b = Int(value & 0xf) * 17
        }
        return PickedColor(nsColor: NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1))
    }

    func closeAllPins() {
        for pin in pins { pin.close(force: true) }
    }

    func toggleAllPins() {
        let current = pins.filter { $0.groupName == currentGroup }
        let shouldHide = current.contains { !$0.isHidden }
        for pin in current { pin.setHidden(shouldHide) }
        writeAutomationState()
    }

    func restoreLastClosed() {
        guard let path = defaults.string(forKey: "lastClosedPinPath") else { return }
        let url = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: url), let image = Self.cgImage(from: data) else { return }
        if let name = defaults.string(forKey: "lastClosedPinGroup"), groups.contains(name) {
            switchGroup(name)
            let key = "pinGroups.closedCount.\(name)"
            defaults.set(max(0, defaults.integer(forKey: key) - 1), forKey: key)
        }
        let scale = defaults.double(forKey: "lastClosedPinScale")
        pin(image, scale: scale > 0 ? CGFloat(scale) : 1)
        for key in ["lastClosedPinGroup", "lastClosedPinPath", "lastClosedPinScale"] {
            defaults.removeObject(forKey: key)
        }
        guard let restored = pins.last else { return }
        let stateURL = url.deletingLastPathComponent().appendingPathComponent("last-closed-state.json")
        if let stateData = try? Data(contentsOf: stateURL),
           let state = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any] {
            restored.restoreState(
                rotation: (state["rotation"] as? Int ?? 0) / 90,
                flipH: state["flipH"] as? Bool ?? false,
                flipV: state["flipV"] as? Bool ?? false,
                grayscale: state["grayscale"] as? Bool ?? false,
                reverse: state["reverseColor"] as? Bool ?? false,
                brightnessSteps: state["brightnessSteps"] as? Int ?? 0,
                opacity: CGFloat(state["opacity"] as? Double ?? 1),
                scaleFactor: CGFloat(state["scaleFactor"] as? Double ?? 1)
            )
            if let x = state["x"] as? Double, let y = state["y"] as? Double {
                restored.setFrameOrigin(CGPoint(x: x, y: y))
            }
        }
        writeAutomationState()
    }

    func pinDidClose(_ pin: PinWindowController) {
        if pin.skipArchive {
            let key = "pinGroups.destroyedCount.\(pin.groupName)"
            defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
        } else {
            if archive(pin) {
                let key = "pinGroups.closedCount.\(pin.groupName)"
                defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
            }
        }
        pins.removeAll { $0 === pin }
    }

    func hideOtherPins(except survivor: PinWindowController) {
        for pin in pins where pin !== survivor {
            pin.setHidden(true)
        }
        writeAutomationState()
    }

    func destroyAllInGroup(_ name: String) {
        for pin in pins where pin.groupName == name {
            pin.destroy()
        }
        writeAutomationState()
    }

    @discardableResult
    func saveAllInGroup(_ name: String, to folder: URL) -> Int {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return 0 }
        var written = 0
        for (index, pin) in pins.filter({ $0.groupName == name }).enumerated() {
            if let data = try? ImageIO.pngData(pin.displayImage) {
                let base = "pin-\(index + 1)"
                var file = folder.appendingPathComponent(base + ".png")
                var suffix = 2
                while FileManager.default.fileExists(atPath: file.path) {
                    file = folder.appendingPathComponent("\(base)-\(suffix).png")
                    suffix += 1
                }
                do {
                    try data.write(to: file, options: .withoutOverwriting)
                    written += 1
                } catch { continue }
            }
        }
        return written
    }

    func groupColor(_ name: String) -> String? {
        defaults.string(forKey: "pinGroups.color.\(name)")
    }

    func setGroupColor(_ name: String, color: String?) {
        if let color {
            defaults.set(color, forKey: "pinGroups.color.\(name)")
        } else {
            defaults.removeObject(forKey: "pinGroups.color.\(name)")
        }
        writeAutomationState()
    }

    @discardableResult
    func renameGroup(_ old: String, to new: String) -> Bool {
        let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard groups.contains(old), availableName(trimmed) else { return false }
        updateMetadata(for: old, replacingWith: trimmed)
        groups = groups.map { $0 == old ? trimmed : $0 }
        defaults.set(groups, forKey: "pinGroups.list")
        for pin in pins where pin.groupName == old { pin.groupName = trimmed }
        if currentGroup == old {
            currentGroup = trimmed
            defaults.set(trimmed, forKey: "pinGroups.current")
        }
        writeAutomationState()
        return true
    }

    @discardableResult
    func deleteGroup(_ name: String) -> Bool {
        guard groups.count > 1, groups.contains(name) else { return false }
        for pin in pins where pin.groupName == name {
            pin.destroy()
        }
        updateMetadata(for: name, replacingWith: nil)
        groups.removeAll { $0 == name }
        defaults.set(groups, forKey: "pinGroups.list")
        if currentGroup == name {
            switchGroup(groups[0])
        }
        writeAutomationState()
        return true
    }

    private func updateMetadata(for name: String, replacingWith replacement: String?) {
        for field in ["color", "closedCount", "destroyedCount"] {
            let key = "pinGroups.\(field).\(name)"
            if let replacement {
                defaults.set(defaults.object(forKey: key), forKey: "pinGroups.\(field).\(replacement)")
            }
            defaults.removeObject(forKey: key)
        }
        if defaults.string(forKey: "lastClosedPinGroup") == name {
            defaults.set(replacement, forKey: "lastClosedPinGroup")
            if replacement == nil {
                defaults.removeObject(forKey: "lastClosedPinPath")
                defaults.removeObject(forKey: "lastClosedPinScale")
            }
        }
    }

    func groupRecordCounts() -> [String: [String: Int]] {
        var result: [String: [String: Int]] = [:]
        for name in groups {
            let unclosed = pins.filter { $0.groupName == name }.count
            let closed = defaults.integer(forKey: "pinGroups.closedCount.\(name)")
            result[name] = ["unclosed": unclosed, "total": unclosed + closed]
        }
        return result
    }

    private func archive(_ pin: PinWindowController) -> Bool {
        let image = pin.currentBaseImage
        guard let data = try? ImageIO.pngData(image) else { return false }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EnPixPin/Pins", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("last-closed.png")
        do { try data.write(to: url, options: .atomic) } catch { return false }
        defaults.set(pin.groupName, forKey: "lastClosedPinGroup")
        defaults.set(url.path, forKey: "lastClosedPinPath")
        defaults.set(Double(pin.sourceScale), forKey: "lastClosedPinScale")
        if let stateData = try? JSONSerialization.data(withJSONObject: pin.processingState, options: [.sortedKeys]) {
            try? stateData.write(to: folder.appendingPathComponent("last-closed-state.json"), options: .atomic)
        }
        return true
    }

    private static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func renderTextForPin(_ text: String) -> CGImage { renderText(text) }

    private static func renderText(_ text: String) -> CGImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.labelColor
        ]
        let maxSize = NSSize(width: 560, height: 420)
        let bounds = text.boundingRect(with: maxSize, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
        let size = NSSize(width: max(80, ceil(bounds.width) + 24), height: max(44, ceil(bounds.height) + 20))
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect: CGRect(origin: .zero, size: size), xRadius: 8, yRadius: 8).fill()
        text.draw(in: CGRect(x: 12, y: 10, width: size.width - 24, height: size.height - 20), withAttributes: attributes)
        image.unlockFocus()
        var rect = CGRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil) ?? CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data([255, 255, 255, 255]) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

private final class PinPanel: NSPanel {
    var onFilesDropped: (([URL], CGPoint) -> Void)?

    override var canBecomeKey: Bool { true }

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        registerForDraggedTypes([.fileURL])
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        onFilesDropped?(urls, NSEvent.mouseLocation)
        return true
    }
}


@MainActor
final class PinWindowController: NSObject, NSWindowDelegate {
    var windowNumber: Int { panel.windowNumber }
    var image: CGImage
    let sourceScale: CGFloat
    private var baseSize: CGSize
    private weak var owner: PinStore?
    private let panel: NSPanel
    private var scaleFactor: CGFloat = 1
    var scaleFactorValue: CGFloat { scaleFactor }
    private var pinnedOpacity: CGFloat = 1
    var opacityValue: CGFloat { pinnedOpacity }
    // R or menu toggles; right-drag picks the region; shift+drag pans; crop merges).
    var thumbnailMode = false
    var thumbnailRegion: CGRect?  // in displayed-image pixel coordinates
    private var rightDragStart: CGPoint?
    private var panStart: CGPoint?
    private var panOriginRegion: CGRect?

    // accept mouse, ignore mouse passes clicks through transparent parts).
    enum TransparentLayerMode: String {
        case checkerboard
        case acceptMouse
        case ignoreMouse

        static var storedDefault: TransparentLayerMode {
            TransparentLayerMode(rawValue: UserDefaults.standard.string(forKey: "pin.transparentLayerDefault") ?? "checkerboard") ?? .checkerboard
        }
    }
    lazy var transparentLayerMode: TransparentLayerMode = TransparentLayerMode.storedDefault

    private var locked = false
    var isLocked: Bool { locked }
    var groupName: String = PinStore.defaultGroupName
    var pinTitle: String?
    private var rotationTurns = 0 // clockwise quarter turns 0-3
    var rotationTurnsValue: Int { rotationTurns }
    private var flipH = false
    private var flipV = false
    private var grayscaleOn = false
    private var reverseOn = false
    private var brightnessSteps = 0 // each step 10%
    private var pinAnnotations: [Annotation] = []
    var adjustmentsDescription: [String: Any] {
        [
            "rotation": rotationTurns * 90,
            "flipH": flipH,
            "flipV": flipV,
            "grayscale": grayscaleOn,
            "reverseColor": reverseOn,
            "brightnessSteps": brightnessSteps,
            "annotated": !pinAnnotations.isEmpty,
        ]
    }
    private var clickThroughPanel: NSPanel?
    private var dragStart: CGPoint?
    private var windowStart: CGPoint?
    let colorValues: String?
    private var liveTextOverlay: ImageAnalysisOverlayView?
    private var analysisTask: Task<Void, Never>?
    private(set) var liveTextEnabled = false
    private(set) var analysisReady = false
    private(set) var recognizedCharacters = 0
    private var liveTextAnalysis: VisionKit.ImageAnalysis?
    private var translatedImage: CGImage?
    private(set) var showingTranslated = false
    var translatingImage = false

    var dynamicFrames: PinFrames?
    var frameDelay: TimeInterval = 0.1
    private var playbackFrame: CGImage?
    private(set) var frameIndex = 0
    private(set) var playing = true
    private(set) var playbackSpeed: Double = 1
    private var playbackTimer: Timer?
    private var playbackAccumulated: TimeInterval = 0
    /// Set for live window pins: the tracked CGWindowID, refreshed periodically.
    var trackedWindowID: CGWindowID?
    private(set) var windowPinLive = false
    private var windowRefreshTimer: Timer?
    private var refreshTask: Task<Void, Never>?
    /// mutable base for live/dynamic content; static pins keep using `image`.
    private var liveBaseImage: CGImage?

    var currentImage: CGImage {
        if showingTranslated, let translatedImage { return translatedImage }
        return displayImage
    }

    /// The unprocessed frame currently shown: static image, dynamic frame or live window capture.
    var currentBaseImage: CGImage {
        if let liveBaseImage { return liveBaseImage }
        if let playbackFrame { return playbackFrame }
        return image
    }

    /// Image with rotation/flip/filters/annotations applied — what the pin displays and copies.
    var displayImage: CGImage {
        var result = currentBaseImage
        if grayscaleOn || reverseOn || brightnessSteps != 0 {
            result = Self.applyFilters(result, grayscale: grayscaleOn, reverse: reverseOn, brightnessSteps: brightnessSteps)
        }
        if rotationTurns != 0 || flipH || flipV {
            result = Self.applyTransform(result, turns: rotationTurns, flipH: flipH, flipV: flipV)
        }
        if !pinAnnotations.isEmpty {
            let scale = max(sourceScale, 0.1)
            let rect = CGRect(x: 0, y: 0, width: CGFloat(result.width) / scale, height: CGFloat(result.height) / scale)
            result = AnnotationRenderer.flattenedImage(base: result, annotations: pinAnnotations, selectionRect: rect)
        }
        return result
    }

    static func applyFilters(_ image: CGImage, grayscale: Bool, reverse: Bool, brightnessSteps: Int) -> CGImage {
        var ciImage = CIImage(cgImage: image)
        if grayscale {
            if let filter = CIFilter(name: "CIColorControls") {
                filter.setValue(ciImage, forKey: kCIInputImageKey)
                filter.setValue(0.0, forKey: kCIInputSaturationKey)
                if let out = filter.outputImage { ciImage = out }
            }
        }
        if reverse {
            if let filter = CIFilter(name: "CIColorInvert") {
                filter.setValue(ciImage, forKey: kCIInputImageKey)
                if let out = filter.outputImage { ciImage = out }
            }
        }
        if brightnessSteps != 0 {
            if let filter = CIFilter(name: "CIColorControls") {
                filter.setValue(ciImage, forKey: kCIInputImageKey)
                filter.setValue(Double(brightnessSteps) * 0.05, forKey: kCIInputBrightnessKey)
                if let out = filter.outputImage { ciImage = out }
            }
        }
        let context = CIContext()
        guard let output = context.createCGImage(ciImage, from: CGRect(x: 0, y: 0, width: image.width, height: image.height)) else { return image }
        return output
    }

    static func applyTransform(_ image: CGImage, turns: Int, flipH: Bool, flipV: Bool) -> CGImage {
        let normalizedTurns = ((turns % 4) + 4) % 4
        if normalizedTurns == 0 && !flipH && !flipV { return image }
        let swap = normalizedTurns == 1 || normalizedTurns == 3
        let outW = swap ? image.height : image.width
        let outH = swap ? image.width : image.height
        guard let context = CGContext(
            data: nil, width: outW, height: outH,
            bitsPerComponent: 8, bytesPerRow: outW * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        ) else { return image }
        context.translateBy(x: CGFloat(outW) / 2, y: CGFloat(outH) / 2)
        context.scaleBy(x: flipH ? -1 : 1, y: flipV ? -1 : 1)
        context.rotate(by: -CGFloat(normalizedTurns) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2, width: CGFloat(image.width), height: CGFloat(image.height)))
        return context.makeImage() ?? image
    }

    var hasActiveTextSelection: Bool {
        liveTextOverlay?.hasActiveTextSelection ?? false
    }

    init(image: CGImage, scale: CGFloat, at point: CGPoint?, owner: PinStore, colorValues: String? = nil) {
        self.image = image
        self.sourceScale = scale
        self.owner = owner
        self.colorValues = colorValues
        self.baseSize = CGSize(width: max(1, CGFloat(image.width) / max(scale, 0.1)), height: max(1, CGFloat(image.height) / max(scale, 0.1)))
        let center = point ?? NSEvent.mouseLocation
        let frame = CGRect(
            x: center.x - baseSize.width / 2,
            y: center.y - baseSize.height / 2,
            width: baseSize.width,
            height: baseSize.height
        )
        let pinPanel = PinPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        pinPanel.onFilesDropped = { [weak owner] urls, point in
            Task { @MainActor in owner?.pinFiles(urls, at: point) }
        }
        panel = pinPanel
        super.init()
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        panel.contentView = PinImageView(controller: self, frame: CGRect(origin: .zero, size: frame.size))
    }

    func setFrameOrigin(_ point: CGPoint) {
        panel.setFrameOrigin(point)
    }

    var frameDescription: [String: Double] {
        let f = panel.frame
        return ["x": Double(f.origin.x), "y": Double(f.origin.y), "width": Double(f.width), "height": Double(f.height)]
    }

    func show() {
        panel.orderFront(nil)
        setupLiveTextIfNeeded()
        showFirstPinHintIfNeeded()
    }

    /// shown exactly once across all pins.
    private func showFirstPinHintIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: "pinHint.shown") else { return }
        UserDefaults.standard.set(true, forKey: "pinHint.shown")
        guard let content = panel.contentView else { return }
        let text = dynamicFrames != nil ? L("Space play/pause · ←/→ step · ↑/↓ speed")
            : trackedWindowID != nil ? L("P freezes the window · Esc closes the pin")
            : L("Pin keys: Space annotate · 1/2 rotate · T toggle topmost · Esc close")
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let padding: CGFloat = 10
        let width = min(label.frame.width + padding * 2, content.bounds.width - 8)
        let height: CGFloat = 24
        let hint = NSView(frame: CGRect(x: (content.bounds.width - width) / 2, y: 6, width: width, height: height))
        hint.wantsLayer = true
        hint.layer?.cornerRadius = 7
        hint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        label.frame = CGRect(x: padding, y: 4, width: width - padding * 2, height: 16)
        label.lineBreakMode = .byTruncatingTail
        hint.addSubview(label)
        hint.alphaValue = 0
        content.addSubview(hint)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            hint.animator().alphaValue = 1
        }
        // one-shot removal — no repeating timer left behind
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak hint] in
            guard let hint else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.4
                hint.animator().alphaValue = 0
            }, completionHandler: {
                hint.removeFromSuperview()
            })
        }
    }

    private func setupLiveTextIfNeeded() {
        guard analysisTask == nil, ImageAnalyzer.isSupported else { return }
        // Analyze in the background, but only allocate VisionKit's selection UI on E.
        // A cropped screen image can retain its entire display backing store.
        analysisTask = Task { @MainActor [weak self] in
            guard let cgImage = self?.image else { return }
            let config = ImageAnalyzer.Configuration([.text, .machineReadableCode])
            guard let analysis = try? await ImageAnalyzer().analyze(cgImage, orientation: .up, configuration: config),
                  !Task.isCancelled, let self else { return }
            self.liveTextAnalysis = analysis
            self.liveTextOverlay?.analysis = analysis
            self.analysisReady = true
            self.recognizedCharacters = analysis.transcript.count
            self.owner?.writeAutomationState()
        }
    }

    fileprivate func toggleTextSelectable() {
        guard ImageAnalyzer.isSupported else { return }
        if !liveTextEnabled && thumbnailMode && !UserDefaults.standard.bool(forKey: "pin.thumbnail.text") { return }
        liveTextEnabled.toggle()
        if liveTextEnabled, liveTextOverlay == nil, let content = panel.contentView {
            let overlay = ImageAnalysisOverlayView(frame: content.bounds)
            overlay.autoresizingMask = [.width, .height]
            overlay.preferredInteractionTypes = .textSelection
            overlay.analysis = liveTextAnalysis
            liveTextOverlay = overlay
        }
        guard let overlay = liveTextOverlay, let content = panel.contentView else {
            owner?.writeAutomationState()
            return
        }
        if liveTextEnabled {
            if overlay.superview == nil { content.addSubview(overlay) }
            overlay.isHidden = false
        } else {
            overlay.removeFromSuperview()
        }
        owner?.writeAutomationState()
    }

    fileprivate func copySelectedLiveText() -> Bool {
        guard let overlay = liveTextOverlay, overlay.hasActiveTextSelection else { return false }
        let text = overlay.selectedText
        guard !text.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        owner?.writeAutomationState()
        return true
    }

    @objc private func rotateRight() { adjustRotation(1) }
    @objc private func rotateLeft() { adjustRotation(-1) }

    private func adjustRotation(_ delta: Int) {
        rotationTurns = ((rotationTurns + delta) % 4 + 4) % 4
        refreshAfterProcessingChange(resizeForRotation: true)
    }

    @objc private func flipHorizontal() { flipH.toggle(); refreshAfterProcessingChange(resizeForRotation: false) }
    @objc private func flipVertical() { flipV.toggle(); refreshAfterProcessingChange(resizeForRotation: false) }
    @objc private func toggleGrayscale() { grayscaleOn.toggle(); refreshAfterProcessingChange(resizeForRotation: false) }
    @objc private func toggleReverseColor() { reverseOn.toggle(); refreshAfterProcessingChange(resizeForRotation: false) }
    @objc private func brightnessUp() { brightnessSteps = min(10, brightnessSteps + 1); refreshAfterProcessingChange(resizeForRotation: false) }
    @objc private func brightnessDown() { brightnessSteps = max(-10, brightnessSteps - 1); refreshAfterProcessingChange(resizeForRotation: false) }

    @objc private func resetAllProcessing() {
        rotationTurns = 0; flipH = false; flipV = false
        grayscaleOn = false; reverseOn = false; brightnessSteps = 0
        pinAnnotations = []
        refreshAfterProcessingChange(resizeForRotation: true)
    }

    private func refreshAfterProcessingChange(resizeForRotation: Bool) {
        if resizeForRotation {
            let processed = displayImage
            let scale = max(sourceScale, 0.1)
            let newBase = CGSize(width: max(1, CGFloat(processed.width) / scale), height: max(1, CGFloat(processed.height) / scale))
            baseSize = newBase
            var frame = panel.frame
            let maxY = frame.maxY
            frame.size = CGSize(width: newBase.width * scaleFactor, height: newBase.height * scaleFactor)
            frame.origin.y = maxY - frame.height
            panel.setFrame(frame, display: true, animate: false)
        }
        panel.contentView?.needsDisplay = true
        owner?.writeAutomationState()
    }

    @objc private func opacityUp() { setPinnedOpacity(min(1, pinnedOpacity + 0.1)) }
    @objc private func opacityDown() { setPinnedOpacity(max(0.1, pinnedOpacity - 0.1)) }
    @objc private func opacityReset() { setPinnedOpacity(1) }

    private func setPinnedOpacity(_ value: CGFloat) {
        pinnedOpacity = (value * 10).rounded() / 10
        panel.alphaValue = pinnedOpacity
        owner?.writeAutomationState()
    }

    @objc private func annotatePin() {
        PinAnnotationEditorController.shared.edit(image: displayImage, scale: sourceScale) { [weak self] annotations in
            guard let self, let annotations else { return }
            self.pinAnnotations = annotations
            self.refreshAfterProcessingChange(resizeForRotation: false)
        }
    }


    func startDynamicPlayback() {
        guard let dynamicFrames, dynamicFrames.count > 1 else { return }
        playing = true
        playbackTimer?.invalidate()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.advancePlayback() }
        }
    }

    private func advancePlayback() {
        guard playing, let dynamicFrames, dynamicFrames.count > 1 else { return }
        playbackAccumulated = min(playbackAccumulated + 0.05 * playbackSpeed, max(frameDelay, 0.02) + 0.05)
        let duration = max(frameDelay, 0.02)
        if playbackAccumulated >= duration {
            playbackAccumulated -= duration
            displayFrame((frameIndex + 1) % dynamicFrames.count)
        }
    }

    private func displayFrame(_ index: Int) {
        guard let frame = dynamicFrames?.load(index) else {
            playing = false
            return
        }
        frameIndex = index
        playbackFrame = frame.image
        frameDelay = frame.delay
        panel.contentView?.needsDisplay = true
        owner?.writeAutomationState()
    }

    @objc func togglePlayPause() {
        playing.toggle()
        owner?.writeAutomationState()
    }

    @objc private func previousFrame() { stepFrame(-1) }
    @objc private func nextFrame() { stepFrame(1) }

    @objc func stepFrame(_ delta: Int) {
        guard let dynamicFrames, dynamicFrames.count > 0 else { return }
        playing = false
        playbackAccumulated = 0
        displayFrame((frameIndex + delta + dynamicFrames.count) % dynamicFrames.count)
    }

    @objc func adjustSpeed(_ factor: Double) {
        playbackSpeed = min(8, max(0.25, playbackSpeed * factor))
        owner?.writeAutomationState()
    }

    @objc func resetSpeed() {
        playbackSpeed = 1
        owner?.writeAutomationState()
    }


    func startWindowPinTracking() {
        guard trackedWindowID != nil else { return }
        windowPinLive = true
        windowRefreshTimer?.invalidate()
        windowRefreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshWindowCapture() }
        }
    }

    private func refreshWindowCapture() {
        guard windowPinLive, let windowID = trackedWindowID, refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            defer { self?.refreshTask = nil }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                guard !Task.isCancelled else { return }
                guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                    self?.convertToImagePin()
                    return
                }
                let image = try await StillFrameGrabber.grab(window: window)
                guard !Task.isCancelled, let self, self.windowPinLive, self.trackedWindowID == windowID else { return }
                self.liveBaseImage = image
                self.panel.contentView?.needsDisplay = true
            } catch {
                if !Task.isCancelled { self?.convertToImagePin() }
            }
        }
    }

    /// Center pixel of the current base image — automation evidence for live window updates.
    var centerColorComponents: [Int]? {
        let image = currentBaseImage
        guard image.width > 2, image.height > 2 else { return nil }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let base = context.data else { return nil }
        let offset = (image.height / 2) * context.bytesPerRow + (image.width / 2) * 4
        let px = base.load(fromByteOffset: offset, as: UInt32.self)
        return [Int((px >> 16) & 0xff), Int((px >> 8) & 0xff), Int(px & 0xff)]
    }

    @objc func convertToImagePin() {
        windowPinLive = false
        refreshTask?.cancel()
        windowRefreshTimer?.invalidate()
        windowRefreshTimer = nil
        trackedWindowID = nil
        owner?.writeAutomationState()
    }

    func dispatchKeyForAutomation(keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode) else { return }
        key(event)
    }

    func restoreState(rotation: Int, flipH: Bool, flipV: Bool, grayscale: Bool, reverse: Bool, brightnessSteps: Int, opacity: CGFloat, scaleFactor restoredScale: CGFloat) {
        rotationTurns = rotation; self.flipH = flipH; self.flipV = flipV
        grayscaleOn = grayscale; reverseOn = reverse; self.brightnessSteps = brightnessSteps
        scaleFactor = restoredScale
        setPinnedOpacity(opacity)
        refreshAfterProcessingChange(resizeForRotation: true)
    }

    var processingState: [String: Any] {
        [
            "rotation": rotationTurns * 90,
            "flipH": flipH,
            "flipV": flipV,
            "grayscale": grayscaleOn,
            "reverseColor": reverseOn,
            "brightnessSteps": brightnessSteps,
            "opacity": Double(pinnedOpacity),
            "scaleFactor": Double(scaleFactor),
            "x": Double(panel.frame.origin.x),
            "y": Double(panel.frame.origin.y),
        ]
    }

    @objc private func copyOriginalImage() {
        copyToPasteboard(image, action: "pinCopyOriginalImage")
    }

    private func copyToPasteboard(_ cgImage: CGImage, action: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)) as NSPasteboardWriting])
        OutputService.logAutomation(action: action, image: cgImage, extra: [:])
    }

    @objc private func copyAllText() {
        Task { @MainActor in
            var text = liveTextAnalysis?.transcript ?? ""
            if text.isEmpty {
                text = await RecognitionService.recognizeDetailed(in: image).text
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            OutputService.logAutomation(action: "pinCopyAllText", image: image, extra: ["characters": "\(text.count)"])
        }
    }

    @objc private func documentRecognition() {
        Task { @MainActor in
            let result = await RecognitionService.recognizeDetailed(in: image)
            OCRResultPanelController.shared.show(text: result.text, title: L("Document Recognition"))
            OutputService.logAutomation(action: "pinDocumentRecognition", image: image, extra: ["characters": "\(result.text.count)"])
        }
    }

    @objc private func translatePin() {
        Task { @MainActor in
            let result = await RecognitionService.recognizeDetailed(in: image)
            OCRResultPanelController.shared.show(text: result.text, title: L("Translate"), sourceImage: image)
            OCRResultPanelController.shared.performTranslation()
            OutputService.logAutomation(action: "pinTranslate", image: image, extra: ["characters": "\(result.text.count)"])
        }
    }

    @objc private func toggleImageTranslation() {
        if showingTranslated {
            showingTranslated = false
            panel.contentView?.needsDisplay = true
            owner?.writeAutomationState()
            return
        }
        if translatedImage != nil {
            showingTranslated = true
            panel.contentView?.needsDisplay = true
            owner?.writeAutomationState()
            return
        }
        guard !translatingImage else { return }
        translatingImage = true
        let source = image
        Task { @MainActor in
            defer {
                self.translatingImage = false
                self.owner?.writeAutomationState()
            }
            let probe = await RecognitionService.recognizeDetailed(in: source)
            let sourceLang = TranslationService.guessSourceLanguage(of: probe.text)
            let target = Locale.Language(identifier: UserDefaults.standard.string(forKey: "translate.targetLanguage") ?? TranslationService.defaultTarget(for: sourceLang).languageCode?.identifier ?? "en")
            let status = await TranslationService.availability(source: sourceLang, target: target)
            guard status == .installed else {
                OCRResultPanelController.shared.show(text: probe.text, title: L("Translate Image"))
                self.owner?.writeAutomationState()
                return
            }
            guard let rendered = await ImageTranslationService.translateImage(source, source: sourceLang, target: target) else {
                self.owner?.writeAutomationState()
                return
            }
            self.translatedImage = rendered
            self.showingTranslated = true
            self.panel.contentView?.needsDisplay = true
            OutputService.logAutomation(action: "pinImageTranslation", image: rendered, extra: [:])
        }
    }

    @objc private func qrRecognition() {
        Task { @MainActor in
            let payloads = await RecognitionService.detectBarcodes(in: image)
            let text = payloads.joined(separator: "\n")
            OCRResultPanelController.shared.show(text: text.isEmpty ? "" : text, title: L("QR Code Recognition"), qrPayload: payloads.first)
            OutputService.logAutomation(action: "pinQRRecognition", image: image, extra: ["payloads": "\(payloads.count)"])
        }
    }


    private(set) var isHidden = false

    func setHidden(_ hidden: Bool) {
        isHidden = hidden
        if hidden { panel.orderOut(nil) } else { panel.orderFront(nil) }
    }


    var skipArchive = false

    func destroy() {
        skipArchive = true
        close(force: true)
    }

    var hasShadowOn: Bool { panel.hasShadow }

    /// accidental close until unlocked).
    func close(force: Bool = false) {
        guard force || !locked else { return }
        clickThroughPanel?.close()
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        playbackTimer?.invalidate()
        playbackTimer = nil
        if windowPinLive { convertToImagePin() }
        analysisTask?.cancel()
        analysisTask = nil
        liveTextOverlay?.analysis = nil
        liveTextOverlay?.removeFromSuperview()
        liveTextOverlay = nil
        liveTextAnalysis = nil
        owner?.pinDidClose(self)
    }

    fileprivate func doubleClick() { close() }  // close() itself enforces the lock

    fileprivate func beginDrag(at screenPoint: CGPoint) {
        guard !locked else { return }
        dragStart = screenPoint
        windowStart = panel.frame.origin
    }

    fileprivate func drag(to screenPoint: CGPoint) {
        guard !locked, let dragStart, let windowStart else { return }
        panel.setFrameOrigin(CGPoint(x: windowStart.x + screenPoint.x - dragStart.x, y: windowStart.y + screenPoint.y - dragStart.y))
    }

    fileprivate func endDrag() {
        dragStart = nil
        windowStart = nil
    }

    fileprivate func scroll(deltaY: CGFloat, fine: Bool, opacityMode: Bool) {
        guard !locked else { return }
        if opacityMode {
            let step: CGFloat = 0.05
            pinnedOpacity = min(1, max(0.1, pinnedOpacity + (deltaY > 0 ? step : -step)))
            panel.alphaValue = pinnedOpacity
            return
        }
        if thumbnailMode && UserDefaults.standard.object(forKey: "pin.thumbnail.wheel") as? Bool == false { return }
        let step: CGFloat = fine ? 0.01 : 0.10
        if thumbnailMode, UserDefaults.standard.bool(forKey: "pin.thumbnail.contentOnly"), let region = thumbnailRegion {
            let image = displayImage
            let factor = deltaY > 0 ? 1 / (1 + step) : 1 + step
            let width = min(CGFloat(image.width), max(1, region.width * factor))
            let height = min(CGFloat(image.height), max(1, region.height * factor))
            thumbnailRegion = CGRect(
                x: max(0, min(CGFloat(image.width) - width, region.midX - width / 2)),
                y: max(0, min(CGFloat(image.height) - height, region.midY - height / 2)),
                width: width, height: height)
            panel.contentView?.needsDisplay = true
            owner?.writeAutomationState()
            return
        }
        scaleFactor = min(20, max(0.05, scaleFactor + (deltaY > 0 ? step : -step)))
        resizeAroundTopLeft()
    }

    fileprivate func resetZoom() {
        guard !locked else { return }
        scaleFactor = 1
        resizeAroundTopLeft()
        owner?.writeAutomationState()
    }

    private func resizeAroundTopLeft() {
        var frame = panel.frame
        let maxY = frame.maxY
        frame.size = CGSize(width: baseSize.width * scaleFactor, height: baseSize.height * scaleFactor)
        frame.origin.y = maxY - frame.height
        panel.setFrame(frame, display: true, animate: false)
    }

    fileprivate func key(_ originalEvent: NSEvent) {
        let event = BuiltinShortcuts.remap(originalEvent, scope: .pin)
        let plain = event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty
        if plain && event.keyCode == 37 {
            locked.toggle()
            owner?.writeAutomationState()
            return
        }
        if event.keyCode == 53 {
            if event.modifierFlags.contains(.shift) {
                destroy()
            } else {
                close()
            }
            return
        }
        if event.keyCode == 2, event.modifierFlags.contains(.command) {
            destroy()
            return
        }
        guard !locked else { return }
        let hasCommand = event.modifierFlags.contains(.command)
        let hasShift = event.modifierFlags.contains(.shift)
        if event.keyCode == 8 {
            if hasCommand {
                if copySelectedLiveText() { return }
                copyImage()
                return
            }
            if hasShift {
                copyAllText()
                return
            }
        }
        if event.keyCode == 14 {
            if hasShift {
                documentRecognition()
                return
            }
            if !hasCommand && !event.modifierFlags.contains(.option) {
                toggleTextSelectable()
                return
            }
        }
        if event.keyCode == 2, hasShift {
            qrRecognition()
            return
        }
        if event.keyCode == 0, hasCommand {
            liveTextOverlay?.selectAll(nil)
            owner?.writeAutomationState()
            return
        }
        if event.keyCode == 17, hasShift {
            toggleImageTranslation()
            return
        }
        if !hasCommand && !event.modifierFlags.contains(.option) {
            if dynamicFrames != nil {
                switch event.keyCode {
                case 49: togglePlayPause(); return   // space = Play/Pause
                case 124: stepFrame(1); return       // right arrow = Next Frame
                case 123: stepFrame(-1); return      // left arrow = Previous Frame
                case 126: adjustSpeed(2); return     // up arrow = Speed Up
                case 125: adjustSpeed(0.5); return   // down arrow = Speed Down
                case 15: resetSpeed(); return        // R = Reset Speed
                default: break
                }
            }
            if event.keyCode == 35, trackedWindowID != nil {
                convertToImagePin()                  // P = Convert to Image Pin
                return
            }
            if event.keyCode == 15 {
                toggleThumbnailMode()
                return
            }
            switch event.keyCode {
            case 18: rotateRight(); return       // 1
            case 19: rotateLeft(); return        // 2
            case 20: flipHorizontal(); return    // 3
            case 21: flipVertical(); return      // 4
            case 23: toggleGrayscale(); return   // 5
            case 22: toggleReverseColor(); return // 6
            case 29: resetAllProcessing(); return // 0
            case 30: opacityUp(); return         // ]
            case 33: opacityDown(); return       // [
            case 49: annotatePin(); return       // space = Mark
            default: break
            }
        }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var origin = panel.frame.origin
        switch event.keyCode {
        case 123: origin.x -= step
        case 124: origin.x += step
        case 125: origin.y -= step
        case 126: origin.y += step
        case 17 where plain:
            panel.level = panel.level == .floating ? .statusBar : .floating
            return
        case 16 where plain:
            panel.hasShadow.toggle()
            owner?.writeAutomationState()
            return
        case 9 where plain:
            owner?.hideOtherPins(except: self)
            return
        default: return
        }
        panel.setFrameOrigin(origin)
    }

    fileprivate func showMenu(at point: CGPoint) {
        let menu = NSMenu()
        if let pinTitle, !pinTitle.isEmpty {
            let header = NSMenuItem(title: pinTitle, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(.separator())
        }
        if dynamicFrames != nil {
            addItem(menu, playing ? "Pause (Space)" : "Play (Space)", #selector(togglePlayPause))
            addItem(menu, "Previous Frame (←)", #selector(previousFrame))
            addItem(menu, "Next Frame (→)", #selector(nextFrame))
            menu.addItem(.separator())
        }
        if windowPinLive {
            addItem(menu, "Freeze Window (P)", #selector(convertToImagePin))
            menu.addItem(.separator())
        }
        addItem(menu, liveTextEnabled ? "Text Selectable ✓" : "Text Selectable", #selector(menuToggleTextSelectable))

        let recognition = NSMenu()
        addItem(recognition, "Copy All Text", #selector(copyAllText))
        addItem(recognition, "Document Recognition", #selector(documentRecognition))
        addItem(recognition, "QR Code Recognition", #selector(qrRecognition))
        addItem(recognition, "Translate", #selector(translatePin))
        addItem(recognition, showingTranslated ? "Show Original Image" : "Translate Image", #selector(toggleImageTranslation))
        let recognitionItem = NSMenuItem(title: L("Recognition"), action: nil, keyEquivalent: "")
        menu.addItem(recognitionItem)
        menu.setSubmenu(recognition, for: recognitionItem)

        let processing = NSMenu()
        addItem(processing, "Rotate to the Right", #selector(rotateRight))
        addItem(processing, "Rotate to the left", #selector(rotateLeft))
        addItem(processing, "Horizontal Flip", #selector(flipHorizontal))
        addItem(processing, "Vertical Flip", #selector(flipVertical))
        addItem(processing, grayscaleOn ? "Grayscale ✓" : "Grayscale", #selector(toggleGrayscale))
        addItem(processing, reverseOn ? "Reverse Color ✓" : "Reverse Color", #selector(toggleReverseColor))
        let opacityMenu = NSMenu()
        addItem(opacityMenu, "Increased by 10%", #selector(opacityUp))
        addItem(opacityMenu, "Reduced by 10%", #selector(opacityDown))
        addItem(opacityMenu, "Reset Opacity", #selector(opacityReset))
        let opacityItem = NSMenuItem(title: L("Opacity"), action: nil, keyEquivalent: "")
        processing.addItem(opacityItem)
        processing.setSubmenu(opacityMenu, for: opacityItem)
        let brightnessMenu = NSMenu()
        addItem(brightnessMenu, "Increased by 10%", #selector(brightnessUp))
        addItem(brightnessMenu, "Reduced by 10%", #selector(brightnessDown))
        let brightnessItem = NSMenuItem(title: L("Adjust Brightness"), action: nil, keyEquivalent: "")
        processing.addItem(brightnessItem)
        processing.setSubmenu(brightnessMenu, for: brightnessItem)
        addItem(processing, "Reset All Processing", #selector(resetAllProcessing))
        let processingItem = NSMenuItem(title: L("Image Processing"), action: nil, keyEquivalent: "")
        menu.addItem(processingItem)
        menu.setSubmenu(processing, for: processingItem)

        addItem(menu, "Copy Image", #selector(copyImage))
        addItem(menu, "Copy Original Image", #selector(copyOriginalImage))
        if colorValues != nil {
            addItem(menu, "Copy Color Values", #selector(copyColorValues))
        }
        addItem(menu, "Save Image As…", #selector(saveImage))
        menu.addItem(.separator())
        addItem(menu, pinAnnotations.isEmpty ? "Mark" : "Mark ✓", #selector(annotatePin))
        addItem(menu, clickThroughPanel == nil ? "Mouse Penetration" : "Exit Mouse Penetration", #selector(toggleClickThrough))
        menu.addItem(.separator())
        addItem(menu, panel.level == .floating ? "Window on top ✓" : "Window on top", #selector(toggleTop))
        addItem(menu, locked ? "Unlock" : "Lock", #selector(toggleLock))
        addItem(menu, thumbnailMode ? "Exit Thumbnail Mode" : "Thumbnail Mode", #selector(menuToggleThumbnail))
        if thumbnailMode {
            addItem(menu, "Crop to Selection", #selector(menuCrop))
        }
        let layerMenu = NSMenu()
        for (title, mode) in [("Checkerboard", TransparentLayerMode.checkerboard), ("Accept Mouse", TransparentLayerMode.acceptMouse), ("Ignore Mouse", TransparentLayerMode.ignoreMouse)] as [(String, TransparentLayerMode)] {
            let item = NSMenuItem(title: L(title), action: #selector(menuSetLayerMode(_:)), keyEquivalent: "")
            item.target = self
            item.state = mode == transparentLayerMode ? .on : .off
            item.representedObject = mode.rawValue
            layerMenu.addItem(item)
        }
        let layerItem = NSMenuItem(title: L("Transparent Layer"), action: nil, keyEquivalent: "")
        menu.addItem(layerItem)
        menu.setSubmenu(layerMenu, for: layerItem)
        addItem(menu, "Set Title…", #selector(setTitlePrompt))
        let groupMenu = NSMenu()
        if let owner {
            for name in owner.groups {
                let prefix = owner.groupColor(name).map { $0 + " " } ?? ""
                let item = NSMenuItem(title: prefix + PinStore.displayName(name), action: #selector(moveToGroup(_:)), keyEquivalent: "")
                item.state = name == groupName ? .on : .off
                item.target = self
                item.representedObject = name
                groupMenu.addItem(item)
            }
        }
        let groupItem = NSMenuItem(title: L("Move to Group"), action: nil, keyEquivalent: "")
        menu.addItem(groupItem)
        menu.setSubmenu(groupMenu, for: groupItem)
        addItem(menu, panel.hasShadow ? "Window Shade ✓" : "Window Shade", #selector(menuToggleShade))
        addItem(menu, "Hide Other Pins", #selector(menuHideOthers))
        menu.addItem(.separator())
        if !locked {
            addItem(menu, "Close", #selector(closeFromMenu))
            addItem(menu, "Destroy", #selector(menuDestroy))
        }
        menu.popUp(positioning: nil, at: point, in: panel.contentView)
    }

    private func addItem(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let checked = title.hasSuffix(" ✓")
        let item = NSMenuItem(title: L(checked ? String(title.dropLast(2)) : title), action: action, keyEquivalent: "")
        if checked { item.state = .on }
        item.target = self
        menu.addItem(item)
    }

    @objc private func copyImage() {
        try? ImageIO.copyToPasteboard(currentImage, scale: sourceScale)
    }

    @objc private func copyColorValues() {
        guard let colorValues else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(colorValues, forType: .string)
    }

    @objc private func saveImage() {
        try? ImageIO.saveWithPanel(currentImage, suggestedName: "Pinned Image")
    }

    @objc private func menuToggleTextSelectable() {
        toggleTextSelectable()
    }

    @objc private func toggleTop() {
        panel.level = panel.level == .floating ? .statusBar : .floating
    }

    @objc private func toggleLock() {
        locked.toggle()
    }


    func toggleThumbnailMode() {
        thumbnailMode.toggle()
        if thumbnailMode && liveTextEnabled && !UserDefaults.standard.bool(forKey: "pin.thumbnail.text") {
            toggleTextSelectable()
        }
        if thumbnailMode, thumbnailRegion == nil {
            let img = displayImage
            let w = CGFloat(img.width) / 2, h = CGFloat(img.height) / 2
            thumbnailRegion = CGRect(x: w / 2, y: h / 2, width: w, height: h)
        }
        applyThumbnailLayout()
        owner?.writeAutomationState()
    }

    /// Applies the thumbnail region: the window shows only the region (manual: 只显示贴图的一部分).
    private func applyThumbnailLayout() {
        if thumbnailMode, let region = thumbnailRegion {
            let scale = max(sourceScale, 0.1)
            baseSize = CGSize(width: max(1, region.width / scale), height: max(1, region.height / scale))
        } else {
            baseSize = CGSize(width: max(1, CGFloat(image.width) / max(sourceScale, 0.1)), height: max(1, CGFloat(image.height) / max(sourceScale, 0.1)))
        }
        resizeAroundTopLeft()
        panel.contentView?.needsDisplay = true
    }

    /// Crops the pin permanently to the thumbnail region (manual: 裁剪 — annotations merge into the image).
    func cropToThumbnailRegion() {
        guard thumbnailMode, let region = thumbnailRegion else { return }
        let flattened = displayImage
        let intRegion = region.integral.intersection(CGRect(x: 0, y: 0, width: flattened.width, height: flattened.height))
        guard intRegion.width > 1, intRegion.height > 1, let cropped = flattened.cropping(to: intRegion) else { return }
        image = cropped
        pinAnnotations = []
        rotationTurns = 0
        flipH = false
        flipV = false
        thumbnailMode = false
        thumbnailRegion = nil
        baseSize = CGSize(width: CGFloat(cropped.width) / max(sourceScale, 0.1), height: CGFloat(cropped.height) / max(sourceScale, 0.1))
        resizeAroundTopLeft()
        panel.contentView?.needsDisplay = true
        owner?.writeAutomationState()
    }

    func thumbnailRightDragStart(at viewPoint: CGPoint) {
        rightDragStart = viewPoint
    }

    func thumbnailRightDragEnd(at viewPoint: CGPoint) {
        defer { rightDragStart = nil }
        guard thumbnailMode, let start = rightDragStart, let content = panel.contentView, !content.bounds.isEmpty else { return }
        // AppKit keeps delivering drag events outside the panel. Limit the selection
        // to the pixels the user could actually see at the start of this edit.
        let visible = visibleCropRect
        let bounds = content.bounds
        let drag = CGRect(x: min(start.x, viewPoint.x), y: min(start.y, viewPoint.y),
                          width: abs(viewPoint.x - start.x), height: abs(viewPoint.y - start.y)).intersection(bounds)
        guard !drag.isEmpty else { return }
        let sx = visible.width / bounds.width, sy = visible.height / bounds.height
        let region = CGRect(x: visible.minX + (drag.minX - bounds.minX) * sx,
                            y: visible.minY + (bounds.maxY - drag.maxY) * sy,
                            width: drag.width * sx, height: drag.height * sy).integral.intersection(visible)
        guard region.width > 4, region.height > 4 else { return }
        thumbnailRegion = region
        applyThumbnailLayout()
        owner?.writeAutomationState()
    }

    func thumbnailPanStart() {
        panOriginRegion = thumbnailRegion
        panStart = NSEvent.mouseLocation
    }

    func thumbnailPan() {
        guard thumbnailMode, let start = panStart, var region = panOriginRegion, let content = panel.contentView else { return }
        let now = NSEvent.mouseLocation
        let img = displayImage
        region.origin.x -= (now.x - start.x) / max(1, content.bounds.width) * region.width
        region.origin.y += (now.y - start.y) / max(1, content.bounds.height) * region.height
        region.origin.x = min(max(0, region.origin.x), max(0, CGFloat(img.width) - region.width))
        region.origin.y = min(max(0, region.origin.y), max(0, CGFloat(img.height) - region.height))
        thumbnailRegion = region
        panel.contentView?.needsDisplay = true
    }

    func thumbnailPanEnd() {
        panStart = nil
        panOriginRegion = nil
    }

    /// Samples the alpha of the base image at a view point (0...1), for transparent-layer hit-testing.
    func alphaAtViewPoint(_ point: CGPoint, viewSize: CGSize) -> CGFloat {
        let img = displayImage
        guard viewSize.width > 0, viewSize.height > 0 else { return 1 }
        let crop = visibleCropRect
        let x = crop.origin.x + point.x / viewSize.width * crop.width
        let y = crop.origin.y + (viewSize.height - point.y) / viewSize.height * crop.height
        guard x >= 0, y >= 0, x < CGFloat(img.width), y < CGFloat(img.height) else { return 1 }
        guard let provider = img.dataProvider, let data = provider.data else { return 1 }
        guard let bytes = CFDataGetBytePtr(data) else { return 1 }
        let bytesPerRow = img.bytesPerRow
        let px = Int(x), py = Int(y)
        let offset = py * bytesPerRow + px * max(1, img.bitsPerPixel / 8)
        guard offset < CFDataGetLength(data) else { return 1 }
        let alphaByte: UInt8
        if img.bitmapInfo.contains(.byteOrder32Little) {
            alphaByte = bytes[offset + 3]
        } else {
            alphaByte = bytes[offset]
        }
        return CGFloat(alphaByte) / 255
    }

    /// The visible crop of the displayed image in thumbnail mode, or the whole image.
    var visibleCropRect: CGRect {
        let img = displayImage
        if thumbnailMode, let region = thumbnailRegion {
            return region.integral.intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height))
        }
        return CGRect(x: 0, y: 0, width: img.width, height: img.height)
    }

    func toggleLockForAutomation() {
        locked.toggle()
    }

    @objc private func menuToggleThumbnail() {
        toggleThumbnailMode()
    }

    @objc private func menuCrop() {
        cropToThumbnailRegion()
    }

    @objc private func menuSetLayerMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = TransparentLayerMode(rawValue: raw) else { return }
        transparentLayerMode = mode
        panel.contentView?.needsDisplay = true
        owner?.writeAutomationState()
    }

    @objc private func menuToggleShade() {
        panel.hasShadow.toggle()
        owner?.writeAutomationState()
    }

    func menuToggleShadeForAutomation() {
        panel.hasShadow.toggle()
        owner?.writeAutomationState()
    }

    @objc private func menuHideOthers() {
        owner?.hideOtherPins(except: self)
    }

    @objc private func menuDestroy() {
        destroy()
    }

    @objc private func moveToGroup(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let owner, owner.groups.contains(name) else { return }
        groupName = name
        if name != owner.currentGroup {
            setHidden(true)
        }
        owner.writeAutomationState()
    }

    @objc private func setTitlePrompt() {
        let alert = NSAlert()
        alert.messageText = L("Set Pin Title")
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = pinTitle ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: L("OK"))
        alert.addButton(withTitle: L("Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            let value = field.stringValue.trimmingCharacters(in: .whitespaces)
            pinTitle = value.isEmpty ? nil : value
            owner?.writeAutomationState()
        }
    }

    @objc private func closeFromMenu() {
        close()
    }

    var clickThroughActive: Bool { clickThroughPanel != nil }

    @objc private func toggleClickThrough() {
        if clickThroughPanel != nil {
            clickThroughPanel?.close()
            clickThroughPanel = nil
            panel.ignoresMouseEvents = false
            owner?.writeAutomationState()
            return
        }
        panel.ignoresMouseEvents = true
        let size = NSSize(width: 132, height: 28)
        let origin = CGPoint(x: panel.frame.midX - size.width / 2, y: panel.frame.maxY + 4)
        let control = NSPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        control.isOpaque = false
        control.backgroundColor = .clear
        control.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        control.collectionBehavior = panel.collectionBehavior
        let visual = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        visual.material = .hudWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 8
        visual.layer?.masksToBounds = true
        let button = NSButton(title: L("Exit click-through"), target: self, action: #selector(toggleClickThrough))
        button.frame = CGRect(x: 6, y: 3, width: size.width - 12, height: 22)
        button.bezelStyle = .accessoryBarAction
        button.font = .systemFont(ofSize: 11, weight: .medium)
        visual.addSubview(button)
        control.contentView = visual
        control.orderFront(nil)
        clickThroughPanel = control
        owner?.writeAutomationState()
    }
}

private final class PinImageView: NSView {
    private weak var controller: PinWindowController?

    init(controller: PinWindowController, frame: NSRect) {
        self.controller = controller
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let controller else { return }
        NSColor.clear.setFill()
        dirtyRect.fill()
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            let clip = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
            clip.addClip()
            if controller.transparentLayerMode == .acceptMouse {
                // manual: 接受鼠标 — transparent parts stay transparent but still belong to the pin.
                // A near-zero alpha fill keeps the window surface hit-testable for the window server.
                context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.02))
                context.fill(bounds)
            }
            if controller.transparentLayerMode == .checkerboard {
                // manual default: transparent parts show a checkerboard so edges stay visible
                let cell: CGFloat = 8
                context.setFillColor(CGColor(srgbRed: 0.82, green: 0.82, blue: 0.82, alpha: 1))
                var row = 0
                var y = bounds.minY
                while y < bounds.maxY {
                    var x = bounds.minX + (row % 2 == 0 ? 0 : cell)
                    while x < bounds.maxX {
                        context.fill(CGRect(x: x, y: y, width: cell, height: cell))
                        x += cell * 2
                    }
                    y += cell
                    row += 1
                }
                context.setFillColor(CGColor(srgbRed: 0.94, green: 0.94, blue: 0.94, alpha: 1))
                row = 0
                y = bounds.minY
                while y < bounds.maxY {
                    var x = bounds.minX + (row % 2 == 0 ? cell : 0)
                    while x < bounds.maxX {
                        context.fill(CGRect(x: x, y: y, width: cell, height: cell))
                        x += cell * 2
                    }
                    y += cell
                    row += 1
                }
            }
            context.interpolationQuality = .high
            let image = controller.currentImage
            let crop = controller.visibleCropRect
            let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            if crop != full, let cropped = image.cropping(to: crop) {
                context.draw(cropped, in: bounds)
            } else {
                context.draw(image, in: bounds)
            }
            context.restoreGState()
            NSColor.white.withAlphaComponent(0.35).setStroke()
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
            border.lineWidth = 1
            border.stroke()
        }
    }

    private var panning = false

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
        if event.clickCount == 2, event.modifierFlags.contains(.shift), controller?.thumbnailMode == false {
            // manual: shift+double-click also enters thumbnail mode
            controller?.toggleThumbnailMode()
            return
        }
        if event.clickCount == 2 { controller?.doubleClick(); return }
        if controller?.thumbnailMode == true, event.modifierFlags.contains(.shift) {
            panning = true
            controller?.thumbnailPanStart()
            return
        }
        controller?.beginDrag(at: NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        if panning {
            controller?.thumbnailPan()
            return
        }
        controller?.drag(to: NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        if panning {
            panning = false
            controller?.thumbnailPanEnd()
            return
        }
        controller?.endDrag()
    }

    override func scrollWheel(with event: NSEvent) {
        controller?.scroll(
            deltaY: event.scrollingDeltaY,
            fine: event.modifierFlags.contains(.option),
            opacityMode: event.modifierFlags.contains(.command)
        )
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 {
            controller?.resetZoom()
        }
    }

    private var rightDownPoint: CGPoint?

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if controller?.thumbnailMode == true {
            rightDownPoint = point
            controller?.thumbnailRightDragStart(at: point)
            return
        }
        controller?.showMenu(at: point)
    }

    override func rightMouseDragged(with event: NSEvent) {
    }

    override func rightMouseUp(with event: NSEvent) {
        guard let controller else { return }
        let point = convert(event.locationInWindow, from: nil)
        if controller.thumbnailMode, let start = rightDownPoint {
            let distance = hypot(point.x - start.x, point.y - start.y)
            if distance < 4 {
                controller.showMenu(at: point)
            } else {
                controller.thumbnailRightDragEnd(at: point)
            }
            rightDownPoint = nil
            return
        }
        rightDownPoint = nil
    }

    override func keyDown(with event: NSEvent) {
        controller?.key(event)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let controller, controller.transparentLayerMode == .ignoreMouse else {
            return super.hitTest(point)
        }
        let local = convert(point, from: nil)
        if controller.alphaAtViewPoint(local, viewSize: bounds.size) < 0.05 {
            return nil  // click passes through the transparent part (manual: 忽略鼠标)
        }
        return super.hitTest(point)
    }
}
