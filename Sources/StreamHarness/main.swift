import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

setvbuf(stdout, nil, _IONBF, 0)

func uptimeNs() -> UInt64 {
    clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
}

func makeImage(pixelBuffer: CVPixelBuffer) -> CGImage? {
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

final class StreamProbeOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var times: [UInt64] = []
    private var firstPixelDescription = "none"
    private var firstAttachments = "none"
    private var conversionSamples: [Double] = []
    private var convertedDescription = "none"
    private var statusCounts: [Int: Int] = [:]

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        var pixelDescription = "no-image-buffer"
        if let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
            let hasBaseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) != nil
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
            pixelDescription = "\(width)x\(height) bpr=\(bytesPerRow) format=\(format) direct=\(hasBaseAddress)"
            let conversionStart = uptimeNs()
            if let image = makeImage(pixelBuffer: pixelBuffer) {
                let elapsed = Double(uptimeNs() - conversionStart) / 1_000_000
                lock.lock()
                conversionSamples.append(elapsed)
                if convertedDescription == "none" {
                    convertedDescription = "\(image.width)x\(image.height) bitmapInfo=\(image.bitmapInfo.rawValue)"
                }
                lock.unlock()
            }
        }
        var attachmentsDescription = "none"
        var statusValue = -1
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [NSDictionary],
           let first = attachments.first {
            statusValue = first["SCStreamUpdateFrameStatus"] as? Int ?? -1
            attachmentsDescription = first.allKeys.map { String(describing: $0) }.sorted().joined(separator: ",") + " status=\(statusValue)"
        }
        lock.lock()
        statusCounts[statusValue, default: 0] += 1
        if times.isEmpty {
            firstPixelDescription = pixelDescription
            firstAttachments = attachmentsDescription
        }
        times.append(uptimeNs())
        lock.unlock()
    }

    func report() -> (text: String, pass: Bool) {
        lock.lock()
        let values = times
        let pixel = firstPixelDescription
        let attachments = firstAttachments
        let conversions = conversionSamples
        let converted = convertedDescription
        let statuses = statusCounts
        lock.unlock()
        guard values.count > 1 else {
            return ("STREAM FAIL frames=\(values.count) pixel=\(pixel) attachments=\(attachments)", false)
        }
        var intervals: [Double] = []
        for index in 1..<values.count {
            intervals.append(Double(values[index] - values[index - 1]) / 1_000_000)
        }
        let sorted = intervals.sorted()
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let conversionMean = conversions.isEmpty ? 0 : conversions.reduce(0, +) / Double(conversions.count)
        let validStatuses: Set<Int> = [0, 1, 4]
        let invalidStatusCount = statuses.filter { !validStatuses.contains($0.key) }.values.reduce(0, +)
        let pass = values.count >= 30 && invalidStatusCount == 0 && mean >= 90 && mean <= 115 && p95 <= 130
        let verdict = pass ? "STREAM PASS" : "STREAM FAIL"
        return ("\(verdict) frames=\(values.count) interval meanMs=\(String(format: "%.2f", mean)) p95Ms=\(String(format: "%.2f", p95)) minMs=\(String(format: "%.2f", sorted.first ?? 0)) maxMs=\(String(format: "%.2f", sorted.last ?? 0)) cadenceGate=mean90-115,p95<=130 validStatuses=complete+idle+started invalidStatusCount=\(invalidStatusCount) pixel=\(pixel) conversion meanMs=\(String(format: "%.2f", conversionMean)) converted=\(converted) statuses=\(statuses) attachments=\(attachments)", pass)
    }
}

if #available(macOS 15.2, *) {
    Task {
        do {
            guard CGPreflightScreenCaptureAccess() else {
                print("STREAM FAIL permission")
                exit(2)
            }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first else {
                print("STREAM FAIL no-display")
                exit(2)
            }
            print("scenario sourceRect=1000x600pt output=2000x1200 targetInterval=100ms displays=\(content.displays.map { "\($0.displayID):\($0.frame)" })")
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = CGRect(x: 0, y: 0, width: 1000, height: 600)
            configuration.width = 2000
            configuration.height = 1200
            configuration.pixelFormat = OSType(kCVPixelFormatType_32BGRA)
            configuration.minimumFrameInterval = CMTime(seconds: 0.1, preferredTimescale: 600)
            configuration.queueDepth = 3
            configuration.showsCursor = false
            let output = StreamProbeOutput()
            let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "EnPixPin.StreamHarness"))
            try await stream.startCapture()
            try await Task.sleep(nanoseconds: 4_000_000_000)
            try await stream.stopCapture()
            let report = output.report()
            print(report.text)
            exit(report.pass ? 0 : 1)
        } catch {
            print("STREAM FAIL error=\(error.localizedDescription)")
            exit(2)
        }
    }
    RunLoop.main.run()
} else {
    print("STREAM FAIL unavailable-api")
    exit(2)
}
