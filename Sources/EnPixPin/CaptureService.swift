import AppKit
import CoreMedia
import CoreVideo
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

enum CaptureFailure: Error, LocalizedError {
    case screenRecordingUnavailable
    case emptyCapture
    case unavailableAPI
    case imageEncodingFailed
    case noDisplayIntersection
    case streamFrameConversionFailed

    var errorDescription: String? {
        switch self {
        case .screenRecordingUnavailable: L("Screen Recording permission is not available.")
        case .emptyCapture: L("The capture returned no image.")
        case .unavailableAPI: L("EnPixPin requires macOS 15.2 or newer.")
        case .imageEncodingFailed: L("The image could not be encoded.")
        case .noDisplayIntersection: L("The selected area does not intersect a capturable display.")
        case .streamFrameConversionFailed: L("A streamed frame could not be converted.")
        }
    }
}

@MainActor
final class FrozenDisplay {
    let screenFrame: CGRect
    let image: CGImage
    let scale: CGFloat
    private let pixelData: Data?
    private let bytesPerRow: Int
    private let byteOrderInfo: CGImageByteOrderInfo
    private let alphaInfo: CGImageAlphaInfo

    init(screenFrame: CGRect, image: CGImage) {
        self.screenFrame = screenFrame
        self.image = image
        self.scale = CGFloat(image.width) / max(screenFrame.width, 1)
        self.pixelData = image.dataProvider?.data as Data?
        self.bytesPerRow = image.bytesPerRow
        self.byteOrderInfo = image.byteOrderInfo
        self.alphaInfo = image.alphaInfo
    }

    func contains(cocoaRect rect: CGRect) -> Bool {
        screenFrame.contains(rect)
    }

    func crop(cocoaRect rect: CGRect) -> CGImage? {
        let local = CGRect(
            x: (rect.minX - screenFrame.minX) * scale,
            y: (screenFrame.maxY - rect.maxY) * scale,
            width: rect.width * scale,
            height: rect.height * scale
        ).integral
        guard local.width >= 1, local.height >= 1 else { return nil }
        return image.cropping(to: local)
    }

    func color(atCocoaPoint point: CGPoint) -> NSColor? {
        let x = Int(((point.x - screenFrame.minX) * scale).rounded(.down))
        let y = Int(((screenFrame.maxY - point.y) * scale).rounded(.down))
        guard x >= 0, x < image.width, y >= 0, y < image.height else { return nil }
        return rawColor(x: x, y: y)
    }

    private func rawColor(x: Int, y: Int) -> NSColor? {
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              let pixelData, y * bytesPerRow + x * 4 + 3 < pixelData.count else { return nil }
        let offset = y * bytesPerRow + x * 4
        let b0 = pixelData[offset]
        let b1 = pixelData[offset + 1]
        let b2 = pixelData[offset + 2]
        let b3 = pixelData[offset + 3]
        let byteOrder = byteOrderInfo
        let alpha = alphaInfo
        let red: UInt8
        let green: UInt8
        let blue: UInt8
        let alphaByte: UInt8
        switch (byteOrder, alpha) {
        case (.order32Little, .premultipliedFirst), (.order32Little, .first), (.order32Little, .noneSkipFirst):
            blue = b0; green = b1; red = b2; alphaByte = b3
        case (.order32Big, .premultipliedLast), (.order32Big, .last), (.order32Big, .noneSkipLast):
            red = b0; green = b1; blue = b2; alphaByte = b3
        case (.order32Big, .premultipliedFirst), (.order32Big, .first), (.order32Big, .noneSkipFirst):
            alphaByte = b0; red = b1; green = b2; blue = b3
        default:
            return nil
        }
        return NSColor(deviceRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: CGFloat(alphaByte) / 255)
    }
}

enum CaptureService {
    /// (pins are screen content users expect in screenshots; overlays/cards are not).
    nonisolated(unsafe) static var pinWindowNumbers: () -> Set<Int> = { [] }

    static func capture(cocoaRect: CGRect) async throws -> CGImage {
        try await capture(quartzRect: quartzRect(forCocoaRect: cocoaRect).integral)
    }

    static func capture(quartzRect rect: CGRect, excludeOwnWindows: Bool = false) async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureFailure.screenRecordingUnavailable }
        guard rect.width >= 1, rect.height >= 1 else { throw CaptureFailure.emptyCapture }
        // platform level (verified: pure capture+drop leaks 1/cycle, bitmap-copying does not
        // shows the same leak larger). SCStream frame delivery does not leak, so still
        // captures are implemented as a single-frame stream grab.
        return try await StillFrameGrabber.grab(quartzRect: rect, excludeOwnWindows: excludeOwnWindows)
    }

    @MainActor
    static func captureFrozenDisplays(excludeOwnWindows: Bool = false) async throws -> [FrozenDisplay] {
        let screens = NSScreen.screens.map { (frame: $0.frame, rect: quartzRect(forCocoaRect: $0.frame).integral) }
        let images = try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
            for (index, screen) in screens.enumerated() {
                group.addTask {
                    let image = try await capture(quartzRect: screen.rect, excludeOwnWindows: excludeOwnWindows)
                    return (index, image)
                }
            }
            var results: [(Int, CGImage)] = []
            for try await result in group { results.append(result) }
            return results.sorted { $0.0 < $1.0 }
        }
        return zip(screens, images).map { screen, pair in FrozenDisplay(screenFrame: screen.frame, image: pair.1) }
    }

    @MainActor
    static func captureFrozen(cocoaRect rect: CGRect, displays: [FrozenDisplay]) -> CGImage? {
        if let display = displays.first(where: { $0.contains(cocoaRect: rect) }) {
            return display.crop(cocoaRect: rect)
        }
        let intersecting = displays.filter { $0.screenFrame.intersects(rect) }
        guard !intersecting.isEmpty else { return nil }
        let outputScale = intersecting.map(\.scale).max() ?? 1
        let width = max(1, Int((rect.width * outputScale).rounded()))
        let height = max(1, Int((rect.height * outputScale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        ) else { return nil }
        context.interpolationQuality = .none
        for display in intersecting {
            let intersection = display.screenFrame.intersection(rect)
            guard let piece = display.crop(cocoaRect: intersection) else { continue }
            let destination = CGRect(
                x: (intersection.minX - rect.minX) * outputScale,
                y: (intersection.minY - rect.minY) * outputScale,
                width: intersection.width * outputScale,
                height: intersection.height * outputScale
            )
            context.draw(piece, in: destination)
        }
        return context.makeImage()
    }


    static func applyingEffects(_ effects: CaptureEffects, to image: CGImage, scale: CGFloat) -> CGImage {
        guard effects.outputEnabled else { return image }
        var current = image
        if effects.roundedCorners || effects.border {
            guard let context = bitmapContext(width: current.width, height: current.height) else { return current }
            context.clear(CGRect(x: 0, y: 0, width: current.width, height: current.height))
            let inset: CGFloat = effects.border ? max(1, scale) / 2 : 0
            let contentRect = CGRect(x: inset, y: inset, width: CGFloat(current.width) - inset * 2, height: CGFloat(current.height) - inset * 2)
            let radius = effects.roundedCorners ? 12 * scale : 0
            let path = CGPath(roundedRect: contentRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.saveGState()
            if effects.roundedCorners {
                context.addPath(path)
                context.clip()
            }
            context.draw(current, in: CGRect(x: 0, y: 0, width: current.width, height: current.height))
            context.restoreGState()
            if effects.border {
                context.addPath(path)
                context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
                context.setLineWidth(max(1, scale))
                context.strokePath()
            }
            if let effected = context.makeImage() { current = effected }
        }
        if effects.shadow {
            let padding = max(1, Int((24 * scale).rounded()))
            let width = current.width + padding * 2
            let height = current.height + padding * 2
            guard let context = bitmapContext(width: width, height: height) else { return current }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.setShadow(offset: .zero, blur: 14 * scale, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34))
            context.draw(current, in: CGRect(x: padding, y: padding, width: current.width, height: current.height))
            if let shadowed = context.makeImage() { current = shadowed }
        }
        return current
    }

    private static func bitmapContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        )
    }


    @MainActor
    static func compositingCursor(in image: CGImage, cocoaRect rect: CGRect) -> CGImage? {
        let mouse = NSEvent.mouseLocation
        guard rect.contains(mouse) else { return nil }
        let scale = CGFloat(image.width) / max(rect.width, 1)
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let cursor = NSCursor.current
        let cursorImage = cursor.image
        let pointSize = cursorImage.size
        let pixelSize = CGSize(width: pointSize.width * scale, height: pointSize.height * scale)
        let localX = (mouse.x - rect.minX) * scale
        let localY = (mouse.y - rect.minY) * scale
        let hotSpot = CGPoint(x: cursor.hotSpot.x * scale, y: cursor.hotSpot.y * scale)
        let destination = CGRect(
            x: localX - hotSpot.x,
            y: localY - (pixelSize.height - hotSpot.y),
            width: pixelSize.width,
            height: pixelSize.height
        )
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        cursorImage.draw(in: destination, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    /// SCScreenshotManager uses Quartz display coordinates (top-left primary display),
    /// while AppKit windows use Cocoa global coordinates (bottom-left primary display).
    static func quartzRect(forCocoaRect rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? rect.maxY
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func quartzPoint(forCocoaPoint point: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? point.y
        return CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    static func cocoaPoint(forQuartzPoint point: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? point.y
        return CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    static func backingScale(for rect: CGRect) -> CGFloat {
        var scale: CGFloat = 1
        for screen in NSScreen.screens where screen.frame.intersects(rect) {
            scale = max(scale, screen.backingScaleFactor)
        }
        return scale
    }

    static func image(pixelBuffer: CVPixelBuffer) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let sourceBytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let tightBytesPerRow = width * 4
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        var data = Data(count: tightBytesPerRow * height)
        data.withUnsafeMutableBytes { destinationBuffer in
            guard let destination = destinationBuffer.baseAddress else { return }
            for row in 0..<height {
                memcpy(
                    destination.advanced(by: row * tightBytesPerRow),
                    baseAddress.advanced(by: row * sourceBytesPerRow),
                    tightBytesPerRow
                )
            }
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: tightBytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

/// capture sessions so it is cached briefly and refreshed in the background after expiry.
actor ShareableContentCache {
    private static let shared = ShareableContentCache()
    private var cached: (content: SCShareableContent, at: Date)?
    private var refreshTask: Task<SCShareableContent, Error>?

    static func current() async throws -> SCShareableContent {
        try await shared.currentImpl()
    }

    private func currentImpl() async throws -> SCShareableContent {
        if let cached, Date().timeIntervalSince(cached.at) < 5 {
            return cached.content
        }
        if let refreshTask {
            return try await refreshTask.value
        }
        let task = Task { try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) }
        refreshTask = task
        do {
            let content = try await task.value
            cached = (content, Date())
            refreshTask = nil
            return content
        } catch {
            refreshTask = nil
            throw error
        }
    }

    /// Re-fetch in the background so the next capture hits the cache. Called after each capture session.
    static func warm() {
        Task { await shared.warmImpl() }
    }

    private func warmImpl() {
        guard refreshTask == nil else { return }
        refreshTask = Task {
            try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        }
        Task { [refreshTask] in
            guard let task = refreshTask, let content = try? await task.value else { return }
            await self.finishWarm(content)
        }
    }

    private func finishWarm(_ content: SCShareableContent) {
        cached = (content, Date())
        refreshTask = nil
    }
}

/// CGImage object per capture at the platform level; stream frames do not.
final class StillFrameGrabber: NSObject, SCStreamOutput, @unchecked Sendable {
    private let outputQueue = DispatchQueue(label: "EnPixPin.StillFrameGrabber")
    private var stream: SCStream?
    private var continuation: CheckedContinuation<CGImage, Error>?
    private var resolved = false

    static func grab(quartzRect rect: CGRect, excludeOwnWindows: Bool = false) async throws -> CGImage {
        let content = try await ShareableContentCache.current()
        var bestDisplay: SCDisplay?
        var bestIntersection = CGRect.zero
        for display in content.displays {
            let intersection = rect.intersection(display.frame)
            if intersection.width * intersection.height > bestIntersection.width * bestIntersection.height {
                bestDisplay = display
                bestIntersection = intersection
            }
        }
        guard let display = bestDisplay, bestIntersection.width >= 1, bestIntersection.height >= 1 else {
            throw CaptureFailure.noDisplayIntersection
        }
        let fullDisplay = rect.equalTo(display.frame.integral) || rect.contains(display.frame)
        let localRect: CGRect
        if fullDisplay {
            localRect = CGRect(origin: .zero, size: display.frame.size)
        } else {
            localRect = bestIntersection.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY).integral
        }
        let filter: SCContentFilter
        if excludeOwnWindows, let ownApp = content.applications.first(where: { $0.processID == ProcessInfo.processInfo.processIdentifier }) {
            // required for the optimistic overlay, which is already on screen while the
            // frozen frames are being captured.
            let pinIDs = CaptureService.pinWindowNumbers()
            let pinWindows = content.windows.filter { window in
                window.owningApplication?.processID == ownApp.processID && pinIDs.contains(Int(window.windowID))
            }
            filter = SCContentFilter(display: display, excludingApplications: [ownApp], exceptingWindows: pinWindows)
        } else {
            filter = SCContentFilter(display: display, excludingWindows: [])
        }
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = localRect
        configuration.width = max(1, Int((localRect.width * scale).rounded()))
        configuration.height = max(1, Int((localRect.height * scale).rounded()))
        configuration.pixelFormat = OSType(kCVPixelFormatType_32BGRA)
        configuration.minimumFrameInterval = CMTime(seconds: 1.0 / 60.0, preferredTimescale: 600)
        configuration.queueDepth = 3
        configuration.showsCursor = false

        let grabber = StillFrameGrabber()
        return try await grabber.run(filter: filter, configuration: configuration)
    }

    @MainActor static func grab(window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = max(1, Int((window.frame.width * scale).rounded()))
        configuration.height = max(1, Int((window.frame.height * scale).rounded()))
        configuration.ignoreShadowsSingleWindow = true
        configuration.showsCursor = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        return try await StillFrameGrabber().run(filter: filter, configuration: configuration)
    }

    private func run(filter: SCContentFilter, configuration: SCStreamConfiguration) async throws -> CGImage {
        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        self.stream = stream
        let image: CGImage
        do {
            image = try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                stream.startCapture { error in
                    if let error { self.fail(error) }
                }
            }
        } catch {
            self.stream = nil
            self.continuation = nil
            stream.stopCapture { _ in }
            throw error
        }
        self.stream = nil
        self.continuation = nil
        stream.stopCapture { _ in }
        return image
    }

    private func fail(_ error: Error) {
        outputQueue.async { [weak self] in
            guard let self, !self.resolved, let continuation = self.continuation else { return }
            self.resolved = true
            continuation.resume(throwing: error)
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !resolved, sampleBuffer.isValid,
              let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let statusRawValue = attachments[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRawValue),
              status == .complete || status == .started,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let image = CaptureService.image(pixelBuffer: pixelBuffer),
              let continuation else { return }
        resolved = true
        continuation.resume(returning: image)
    }
}

final class ScreenFrameStream: NSObject, SCStreamOutput, @unchecked Sendable {
    private let cocoaRect: CGRect
    private let frameInterval: Double
    private let onFrame: @Sendable (CGImage, CVPixelBuffer) -> Void
    private let onError: @Sendable (Error) -> Void
    private let outputQueue = DispatchQueue(label: "EnPixPin.ScreenFrameStream")
    private var stream: SCStream?
    private var didReportConversionFailure = false

    init(cocoaRect: CGRect, frameInterval: Double = 0.1, onFrame: @escaping @Sendable (CGImage, CVPixelBuffer) -> Void, onError: @escaping @Sendable (Error) -> Void) {
        self.cocoaRect = cocoaRect
        self.frameInterval = frameInterval
        self.onFrame = onFrame
        self.onError = onError
    }

    func start() async throws {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureFailure.screenRecordingUnavailable }
        let quartzRect = CaptureService.quartzRect(forCocoaRect: cocoaRect).integral
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        var bestDisplay: SCDisplay?
        var bestIntersection = CGRect.zero
        for display in content.displays {
            let intersection = quartzRect.intersection(display.frame)
            if intersection.width * intersection.height > bestIntersection.width * bestIntersection.height {
                bestDisplay = display
                bestIntersection = intersection
            }
        }
        guard let display = bestDisplay, bestIntersection.width >= 2, bestIntersection.height >= 2 else {
            throw CaptureFailure.noDisplayIntersection
        }

        let localRect = bestIntersection.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let shareable = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let ownWindows = (shareable?.windows ?? []).filter { $0.owningApplication?.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = localRect
        configuration.width = max(1, Int((localRect.width * scale).rounded()))
        configuration.height = max(1, Int((localRect.height * scale).rounded()))
        configuration.pixelFormat = OSType(kCVPixelFormatType_32BGRA)
        configuration.minimumFrameInterval = CMTime(seconds: frameInterval, preferredTimescale: 600)
        configuration.queueDepth = 3
        configuration.showsCursor = false

        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let statusRawValue = attachments[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRawValue),
              status == .complete || status == .started,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        if let image = CaptureService.image(pixelBuffer: pixelBuffer) {
            onFrame(image, pixelBuffer)
        } else if !didReportConversionFailure {
            didReportConversionFailure = true
            onError(CaptureFailure.streamFrameConversionFailed)
        }
    }
}

enum ImageIO {
    static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CaptureFailure.imageEncodingFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CaptureFailure.imageEncodingFailed }
        return data as Data
    }

    static func copyToPasteboard(_ image: CGImage, scale: CGFloat = 1) throws {
        let pointSize = NSSize(width: CGFloat(image.width) / max(scale, 0.1), height: CGFloat(image.height) / max(scale, 0.1))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: pointSize) as NSPasteboardWriting])
    }

    static func saveWithPanel(_ image: CGImage, suggestedName: String = "Screenshot") throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = suggestedName + ".png"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try pngData(image).write(to: url, options: .atomic)
    }

    static func nsImage(_ image: CGImage, scale: CGFloat = 1) -> NSImage {
        NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }
}
