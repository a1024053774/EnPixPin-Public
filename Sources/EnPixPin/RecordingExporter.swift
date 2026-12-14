import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum RecordingFormat: String {
    case gif, mp4

    var fileExtension: String { rawValue }
}

/// Incremental GIF writer backed by StreamingGIFEncoder — truly streaming, constant memory.
/// (CGImageDestination deferred all encoding to finalize: measured +745MB spike for 600 frames.)
final class GIFRecordingWriter {
    let url: URL
    private let frameDelay: Double
    private var encoder: StreamingGIFEncoder?
    private var lastOutputTime: Double?
    private(set) var frameCount = 0

    init?(url: URL, frameDelay: Double) {
        self.url = url
        self.frameDelay = frameDelay
    }

    /// encoded full backing-resolution frames (heavy quantization + oversized output).
    var maxPixelSize: CGSize?

    func append(_ image: CGImage, at outputTime: Double? = nil) {
        var source = image
        if let maxSize = maxPixelSize, source.width > Int(maxSize.width) || source.height > Int(maxSize.height) {
            let scale = min(maxSize.width / CGFloat(source.width), maxSize.height / CGFloat(source.height))
            let w = max(1, Int((CGFloat(source.width) * scale).rounded()))
            let h = max(1, Int((CGFloat(source.height) * scale).rounded()))
            if let context = CGContext(
                data: nil, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                context.interpolationQuality = .medium
                context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
                if let scaled = context.makeImage() {
                    source = scaled
                }
            }
        }
        // draw into a BGRA buffer — the encoder's native input format
        let w = source.width
        let h = source.height
        let bytesPerRow = w * 4
        guard let buffer = malloc(bytesPerRow * h) else { return }
        defer { free(buffer) }
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: buffer, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else { return }
        context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        if encoder == nil {
            encoder = StreamingGIFEncoder(url: url, width: w, height: h, frameDelay: frameDelay)
        }
        var delayCS: UInt16?
        if let t = outputTime {
            if let last = lastOutputTime {
                delayCS = UInt16(max(2, min(600, ((t - last) * 100).rounded())))
            }
            lastOutputTime = t
        }
        encoder?.appendFrame(pixels: buffer.assumingMemoryBound(to: UInt8.self), bytesPerRow: bytesPerRow, delayCentiseconds: delayCS)
        frameCount += 1
    }

    /// when no scaling is needed (the common case). The buffer stays locked only for the
    /// duration of the encode.
    func matchesInput(image: CGImage) -> Bool {
        guard let maxSize = maxPixelSize else { return true }
        return image.width == Int(maxSize.width) && image.height == Int(maxSize.height)
    }

    func append(pixels: UnsafePointer<UInt8>, bytesPerRow: Int, width: Int, height: Int, at outputTime: Double? = nil) {
        if encoder == nil {
            encoder = StreamingGIFEncoder(url: url, width: width, height: height, frameDelay: frameDelay)
        }
        var delayCS: UInt16?
        if let t = outputTime {
            if let last = lastOutputTime {
                delayCS = UInt16(max(2, min(600, ((t - last) * 100).rounded())))
            }
            lastOutputTime = t
        }
        encoder?.appendFrame(pixels: pixels, bytesPerRow: bytesPerRow, delayCentiseconds: delayCS)
        frameCount += 1
    }

    func finish() -> Bool {
        encoder?.finish()
        return frameCount > 0
    }
}

/// Incremental H.264 MP4 writer.
final class MP4RecordingWriter {
    let outputURL: URL
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let frameInterval: CMTime
    private var lastPresentationTime: CMTime?
    private var started = false
    private(set) var frameCount = 0

    init?(url: URL, width: Int, height: Int, fps: Int) {
        outputURL = url
        inputWidth = width
        inputHeight = height
        do {
            writer = try AVAssetWriter(url: url, fileType: .mp4)
        } catch {
            return nil
        }
        frameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        let sourceAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: sourceAttributes)
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        started = true
    }

    private let inputWidth: Int
    private let inputHeight: Int

    /// the zero-copy fast path can hand the pixel buffer straight to VideoToolbox.
    func matchesInput(image: CGImage) -> Bool {
        image.width == inputWidth && image.height == inputHeight
    }

    /// Zero-copy append: the buffer goes straight to the encoder, no CPU redraw.
    func append(pixelBuffer: CVPixelBuffer, at outputTime: Double? = nil) {
        var attempts = 0
        while !input.isReadyForMoreMediaData && attempts < 50 {
            Thread.sleep(forTimeInterval: 0.005)
            attempts += 1
        }
        guard input.isReadyForMoreMediaData else { return }
        // ScreenCaptureKit can deliver a burst in one run loop iteration. Duplicate
        var time = outputTime.map { CMTime(seconds: $0, preferredTimescale: 600) }
            ?? CMTimeMultiply(frameInterval, multiplier: Int32(frameCount))
        if let last = lastPresentationTime, time <= last {
            time = last + CMTime(value: 1, timescale: 600)
        }
        if adaptor.append(pixelBuffer, withPresentationTime: time) {
            lastPresentationTime = time
            frameCount += 1
        }
    }

    func append(_ image: CGImage, at outputTime: Double? = nil) {
        guard let pool = adaptor.pixelBufferPool else { return }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let pixelBuffer = buffer else { return }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else { return }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer), let context = CGContext(
            data: base,
            width: inputWidth,
            height: inputHeight,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Little.rawValue
        ) else {
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            return
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: inputWidth, height: inputHeight))
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        append(pixelBuffer: pixelBuffer, at: outputTime)
    }

    func finish(completion: @escaping (Bool) -> Void) {
        guard started else {
            completion(false)
            return
        }
        input.markAsFinished()
        writer.finishWriting {
            completion(self.writer.status == .completed && self.frameCount > 0)
        }
    }
}
