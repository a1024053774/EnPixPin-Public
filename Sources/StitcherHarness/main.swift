import CoreGraphics
import CoreImage
import EnPixPinCore
import Foundation

func makeDeterministicImage(width: Int, height: Int) -> CGImage {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    var state: UInt32 = 0x2f6e2b1
    func random() -> UInt8 {
        state = state &* 1664525 &+ 1013904223
        return UInt8((state >> 16) & 0xff)
    }
    for y in 0..<height {
        for x in 0..<width {
            let index = (y * width + x) * 4
            bytes[index] = UInt8((x * 17 + y * 29) % 251)
            bytes[index + 1] = random()
            bytes[index + 2] = UInt8((x * 31 + y * 7) % 241)
            bytes[index + 3] = 255
        }
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )!
}

func makePeriodicImage(width: Int, height: Int) -> CGImage {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let index = (y * width + x) * 4
            let stripe = ((y / 24) % 2) == 0 ? 220 : 80
            bytes[index] = UInt8(stripe)
            bytes[index + 1] = UInt8(stripe)
            bytes[index + 2] = UInt8(stripe)
            bytes[index + 3] = 255
        }
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )!
}

func makeStripedTextImage(width: Int, height: Int) -> CGImage {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        let row = y / 32
        let inRowY = y % 32
        let stripe: UInt8 = row % 2 == 0 ? 255 : 240
        for x in 0..<width {
            let index = (y * width + x) * 4
            var red = stripe
            var green = stripe
            var blue = stripe
            if x >= 12 && x < 102 && inRowY >= 6 && inRowY < 26 {
                red = UInt8((row * 37 + 80) % 220)
                green = UInt8((row * 67 + 120) % 220)
                blue = UInt8((row * 97 + 160) % 220)
            }
            if x >= 116 && x < 420 && inRowY >= 8 && inRowY < 20 {
                let bitIndex = (x - 116) / 6 + (inRowY - 8) / 4 * 48
                let bit = ((row * 7919 + 12345) >> (bitIndex % 24)) & 1
                if bit == 1 && (x - 116) % 6 < 2 {
                    red = 0
                    green = 0
                    blue = 0
                }
            }
            bytes[index] = red
            bytes[index + 1] = green
            bytes[index + 2] = blue
            bytes[index + 3] = 255
        }
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )!
}

func rgbaBytes(_ image: CGImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    CIContext().render(
        CIImage(cgImage: image),
        toBitmap: &bytes,
        rowBytes: image.width * 4,
        bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
        format: .RGBA8,
        colorSpace: CGColorSpaceCreateDeviceRGB()
    )
    return bytes
}

func rowMapping(_ actual: [UInt8], _ expected: [UInt8], width: Int) -> String {
    let rowBytes = width * 4
    let rows = actual.count / rowBytes
    var pairs: [String] = []
    for actualRow in [0, 1, rows / 2, rows - 2, rows - 1] where actualRow >= 0 && actualRow < rows {
        let start = actualRow * rowBytes
        let row = actual[start..<(start + rowBytes)]
        var match = -1
        for expectedRow in 0..<rows {
            let eStart = expectedRow * rowBytes
            if row == expected[eStart..<(eStart + rowBytes)] { match = expectedRow; break }
        }
        pairs.append("\(actualRow)->\(match)")
    }
    return pairs.joined(separator: ",")
}

func mismatchSummary(_ actual: [UInt8], _ expected: [UInt8], width: Int) -> String {
    guard actual.count == expected.count else { return "byte-count-mismatch" }
    let rows = actual.count / (width * 4)
    var bad: [Int] = []
    for row in 0..<rows {
        let start = row * width * 4
        if actual[start..<(start + width * 4)] != expected[start..<(start + width * 4)] { bad.append(row) }
    }
    if bad.isEmpty { return "all-rows-match" }
    return "badRows=\(bad.count)/\(rows) first=\(bad.prefix(12)) last=\(bad.suffix(8))"
}

var failures = 0
@MainActor
func check(_ condition: Bool, _ name: String, detail: String = "") {
    if condition {
        print("PASS \(name) \(detail)")
    } else {
        print("FAIL \(name) \(detail)")
        failures += 1
    }
}

@MainActor
func verticalDown() throws {
    let source = makeDeterministicImage(width: 120, height: 420)
    let first = source.cropping(to: CGRect(x: 0, y: 0, width: 120, height: 180))!
    let second = source.cropping(to: CGRect(x: 0, y: 55, width: 120, height: 180))!
    let stitcher = LongShotStitcher(axis: .vertical)
    _ = try stitcher.addFrame(first)
    let update = try stitcher.addFrame(second)
    check(update.delta == 55, "vertical-down-delta", detail: "delta=\(update.delta)")
    check(update.status == .appended, "vertical-down-status", detail: "status=\(update.status)")
    let image = stitcher.makeImage()!
    check(image.height == 235 && image.width == 120, "vertical-down-canvas", detail: "size=\(image.width)x\(image.height)")
    let expected = source.cropping(to: CGRect(x: 0, y: 0, width: 120, height: 235))!
    let actualBytes = rgbaBytes(image)
    let expectedBytes = rgbaBytes(expected)
    check(actualBytes == expectedBytes, "vertical-down-pixels", detail: mismatchSummary(actualBytes, expectedBytes, width: 120) + " map=" + rowMapping(actualBytes, expectedBytes, width: 120))
}

@MainActor
func verticalUp() throws {
    let source = makeDeterministicImage(width: 120, height: 420)
    let first = source.cropping(to: CGRect(x: 0, y: 80, width: 120, height: 180))!
    let second = source.cropping(to: CGRect(x: 0, y: 35, width: 120, height: 180))!
    let stitcher = LongShotStitcher(axis: .vertical)
    _ = try stitcher.addFrame(first)
    let update = try stitcher.addFrame(second)
    check(update.delta == -45, "vertical-up-delta", detail: "delta=\(update.delta)")
    check(update.status == .prepended, "vertical-up-status", detail: "status=\(update.status)")
    let image = stitcher.makeImage()!
    check(image.height == 225, "vertical-up-canvas", detail: "height=\(image.height)")
    let expected = source.cropping(to: CGRect(x: 0, y: 35, width: 120, height: 225))!
    let actualBytes = rgbaBytes(image)
    let expectedBytes = rgbaBytes(expected)
    check(actualBytes == expectedBytes, "vertical-up-pixels", detail: mismatchSummary(actualBytes, expectedBytes, width: 120) + " map=" + rowMapping(actualBytes, expectedBytes, width: 120))
}

@MainActor
func horizontalRight() throws {
    let source = makeDeterministicImage(width: 420, height: 120)
    let first = source.cropping(to: CGRect(x: 0, y: 0, width: 180, height: 120))!
    let second = source.cropping(to: CGRect(x: 62, y: 0, width: 180, height: 120))!
    let stitcher = LongShotStitcher(axis: .horizontal)
    _ = try stitcher.addFrame(first)
    let update = try stitcher.addFrame(second)
    check(update.delta == 62, "horizontal-right-delta", detail: "delta=\(update.delta)")
    check(update.status == .appended, "horizontal-right-status", detail: "status=\(update.status)")
    let image = stitcher.makeImage()!
    check(image.width == 242 && image.height == 120, "horizontal-right-canvas", detail: "size=\(image.width)x\(image.height)")
    let expected = source.cropping(to: CGRect(x: 0, y: 0, width: 242, height: 120))!
    let actualBytes = rgbaBytes(image)
    check(actualBytes == rgbaBytes(expected), "horizontal-right-pixels", detail: "bytes=\(actualBytes.count)")
}

@MainActor
func verticalLargeExactStep() throws {
    let width = 2000
    let viewport = 1200
    let step = 120
    let source = makeDeterministicImage(width: width, height: viewport + step)
    let first = source.cropping(to: CGRect(x: 0, y: 0, width: width, height: viewport))!
    let second = source.cropping(to: CGRect(x: 0, y: step, width: width, height: viewport))!
    let stitcher = LongShotStitcher(axis: .vertical)
    _ = try stitcher.addFrame(first)
    let update = try stitcher.addFrame(second)
    check(update.delta == step, "vertical-large-exact-delta", detail: "delta=\(update.delta) expected=\(step) status=\(update.status) score=\(update.score)")
    check(stitcher.logicalLength == viewport + step, "vertical-large-exact-length", detail: "length=\(stitcher.logicalLength) expected=\(viewport + step)")
}

@MainActor
func periodicTextureIsRejected() throws {
    let source = makePeriodicImage(width: 120, height: 420)
    let first = source.cropping(to: CGRect(x: 0, y: 0, width: 120, height: 180))!
    let second = source.cropping(to: CGRect(x: 0, y: 55, width: 120, height: 180))!
    let stitcher = LongShotStitcher(axis: .vertical)
    _ = try stitcher.addFrame(first)
    let update = try stitcher.addFrame(second)
    let didExtend = update.status == .appended || update.status == .prepended || stitcher.logicalLength != 180
    check(!didExtend, "periodic-texture-no-unique-motion", detail: "status=\(update.status) length=\(stitcher.logicalLength) delta=\(update.delta)")
}

@MainActor
func stripedTextExactStep() throws {
    let width = 960
    let viewport = 520
    let step = 100
    let source = makeStripedTextImage(width: width, height: viewport + step)
    let first = source.cropping(to: CGRect(x: 0, y: 0, width: width, height: viewport))!
    let second = source.cropping(to: CGRect(x: 0, y: step, width: width, height: viewport))!
    let stitcher = LongShotStitcher(axis: .vertical)
    _ = try stitcher.addFrame(first)
    let update = try stitcher.addFrame(second)
    check(update.delta == step, "striped-text-exact-delta", detail: "delta=\(update.delta) expected=\(step) status=\(update.status) score=\(update.score)")
    check(stitcher.logicalLength == viewport + step, "striped-text-exact-length", detail: "length=\(stitcher.logicalLength) expected=\(viewport + step)")
}

@MainActor
func stripedTextDisplacementSweep() throws {
    let width = 960
    let viewport = 520
    let maximumStep = 100
    let source = makeStripedTextImage(width: width, height: viewport + maximumStep)
    let first = source.cropping(to: CGRect(x: 0, y: 0, width: width, height: viewport))!
    var exact = 0
    var wrong: [String] = []
    var rejected = 0
    for step in 1...maximumStep {
        let second = source.cropping(to: CGRect(x: 0, y: step, width: width, height: viewport))!
        let stitcher = LongShotStitcher(axis: .vertical)
        _ = try stitcher.addFrame(first)
        if ProcessInfo.processInfo.environment["ENPIXPIN_STITCH_DEBUG"] != nil { print("sweep-step=\(step)") }
        let update = try stitcher.addFrame(second)
        if update.delta == step {
            exact += 1
        } else {
            switch update.status {
            case .ambiguous, .mismatch, .noMovement:
                rejected += 1
            default:
                wrong.append("\(step)->\(update.delta)/\(update.status)")
            }
        }
    }
    check(wrong.isEmpty && exact == maximumStep, "striped-text-displacement-sweep", detail: "exact=\(exact)/\(maximumStep) rejected=\(rejected) wrong=\(wrong.prefix(12))")
}

do {
    try verticalDown()
    try verticalUp()
    try horizontalRight()
    try verticalLargeExactStep()
    try periodicTextureIsRejected()
    try stripedTextExactStep()
    try stripedTextDisplacementSweep()
} catch {
    print("FAIL harness-error \(error)")
    failures += 1
}
print(failures == 0 ? "HARNESS PASS" : "HARNESS FAIL failures=\(failures)")
exit(failures == 0 ? 0 : 1)
