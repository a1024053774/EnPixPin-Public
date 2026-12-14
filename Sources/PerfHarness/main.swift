import CoreGraphics
import Darwin
import EnPixPinCore
import Foundation

setvbuf(stdout, nil, _IONBF, 0)

func makeImage(width: Int, height: Int) -> CGImage {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    var state: UInt32 = 0x6e50_6958
    func nextByte() -> UInt8 {
        state ^= state << 13
        state ^= state >> 17
        state ^= state << 5
        return UInt8(truncatingIfNeeded: state)
    }
    for y in 0..<height {
        for x in 0..<width {
            let i = (y * width + x) * 4
            bytes[i] = nextByte()
            bytes[i + 1] = nextByte()
            bytes[i + 2] = nextByte()
            bytes[i + 3] = 255
        }
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func uptimeNs() -> UInt64 {
    clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
}

func residentBytes() -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.stride) / 4
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.resident_size : 0
}

let width = 2000
let viewportHeight = 1200
let frameCount = 30
let step = 120
let sourceHeight = viewportHeight + (frameCount - 1) * step
print("scenario width=\(width) viewport=\(viewportHeight) frames=\(frameCount) step=\(step) axis=vertical")
print("acceptance mean<20ms p95<40ms total<1000ms cadenceTarget=100ms")
let source = makeImage(width: width, height: sourceHeight)
if let diagnosticFrame = source.cropping(to: CGRect(x: 0, y: 0, width: width, height: viewportHeight)) {
    var firstSamples: [Double] = []
    for index in 0..<8 {
        guard let freshFrame = source.cropping(to: CGRect(x: 0, y: index, width: width, height: viewportHeight)) else { continue }
        let diagnosticStitcher = LongShotStitcher(axis: .vertical)
        let start = uptimeNs()
        _ = try? diagnosticStitcher.addFrame(freshFrame)
        firstSamples.append(Double(uptimeNs() - start) / 1_000_000)
    }
    let previewStitcher = LongShotStitcher(axis: .vertical)
    _ = try? previewStitcher.addFrame(diagnosticFrame)
    var previewSamples: [Double] = []
    for _ in 0..<12 {
        let start = uptimeNs()
        _ = previewStitcher.makePreviewImage(maxLongSide: 256)
        previewSamples.append(Double(uptimeNs() - start) / 1_000_000)
    }
    print("diagnostic firstAddMs=\(String(format: "%.2f", firstSamples.reduce(0, +) / Double(firstSamples.count))) previewMs=\(String(format: "%.2f", previewSamples.reduce(0, +) / Double(previewSamples.count)))")
}
let stitcher = LongShotStitcher(axis: .vertical)
var samples: [Double] = []
var statuses: [String] = []
let memoryBefore = residentBytes()
for index in 0..<frameCount {
    guard let frame = source.cropping(to: CGRect(x: 0, y: index * step, width: width, height: viewportHeight)) else {
        print("FAIL frame-crop index=\(index)")
        exit(2)
    }
    let start = uptimeNs()
    do {
        let update = try stitcher.addFrame(frame)
        if stitcher.makePreviewImage(maxLongSide: 256) == nil {
            print("FAIL preview-render index=\(index)")
            exit(2)
        }
        statuses.append("\(update.status)")
    } catch {
        print("FAIL stitch-error index=\(index) error=\(error)")
        exit(2)
    }
    let elapsed = Double(uptimeNs() - start) / 1_000_000
    samples.append(elapsed)
}
let memoryAfter = residentBytes()
let sorted = samples.sorted()
let mean = samples.reduce(0, +) / Double(samples.count)
let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
let maxSample = sorted.last ?? 0
let finalLength = stitcher.logicalLength
let finalStart = uptimeNs()
let finalImage = stitcher.makeImage()
let finalComposeMs = Double(uptimeNs() - finalStart) / 1_000_000
let total = samples.reduce(0, +)
print("finalLength=\(finalLength) expected=\(sourceHeight)")
print("finalImage=\(finalImage?.width ?? 0)x\(finalImage?.height ?? 0) composeMs=\(String(format: "%.2f", finalComposeMs))")
print("meanMs=\(String(format: "%.2f", mean)) p95Ms=\(String(format: "%.2f", p95)) maxMs=\(String(format: "%.2f", maxSample)) totalMs=\(String(format: "%.2f", total))")
let residentDeltaMiB = Double(Int64(memoryAfter) - Int64(memoryBefore)) / 1048576
print("firstMs=\(String(format: "%.2f", samples.first ?? 0)) lastMs=\(String(format: "%.2f", samples.last ?? 0)) residentDeltaMiB=\(String(format: "%.1f", residentDeltaMiB))")
print("statuses=\(statuses)")
let pass = mean < 20 && p95 < 40 && total < 1000 && finalLength == sourceHeight && finalImage?.width == width && finalImage?.height == sourceHeight
print(pass ? "PERF PASS" : "PERF FAIL")
exit(pass ? 0 : 1)
