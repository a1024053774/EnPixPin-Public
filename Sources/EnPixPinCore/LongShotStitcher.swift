import CoreGraphics
import Foundation

public enum StitchAxis: String, Sendable {
    case vertical
    case horizontal
}

public enum StitchStatus: Equatable, Sendable {
    case started
    case unchanged
    case appended
    case prepended
    case noMovement
    case mismatch(score: Double)
    case ambiguous(score: Double)
}

public struct StitchUpdate: Sendable {
    public let status: StitchStatus
    public let delta: Int
    public let score: Double
    public let viewportStart: Int
    public let logicalLength: Int
}

public enum StitcherFailure: Error, Equatable {
    case emptyFrame
    case inconsistentFrameSize
    case frameRasterizationFailed
    case canvasCompositionFailed
}

/// Content-overlap stitcher for scrolling captures.
///
/// Positive delta means the viewport moved down (vertical) or right (horizontal).
/// The implementation deliberately depends only on image input; timers, permissions,
/// scrolling injection, and windows belong to the app boundary.
public final class LongShotStitcher {
    private let axis: StitchAxis
    private let maximumDeltaRatio: Double
    private let acceptanceScore: Double
    private let ambiguityMargin: Double

    private var fragments: [CanvasFragment] = []
    private var previousRaster: RasterFrame?
    private var canvasStart = 0
    private var canvasEnd = 0
    private var viewportStart = 0
    private var mismatchStreak = 0
    private var canvasCrossLength = 0

    public init(axis: StitchAxis = .vertical, maximumDeltaRatio: Double = 0.65, acceptanceScore: Double = 0.01, ambiguityMargin: Double = 0.004) {
        self.axis = axis
        self.maximumDeltaRatio = maximumDeltaRatio
        self.acceptanceScore = acceptanceScore
        self.ambiguityMargin = ambiguityMargin
    }

    public var logicalLength: Int { canvasEnd - canvasStart }
    public var currentViewportStart: Int { viewportStart - canvasStart }

    @discardableResult
    public func addFrame(_ frame: CGImage) throws -> StitchUpdate {
        let frameLength = Self.length(of: frame, axis: axis)
        guard frameLength > 1, Self.crossLength(of: frame, axis: axis) > 0 else {
            throw StitcherFailure.emptyFrame
        }
        guard let raster = Self.rasterize(frame, axis: axis) else {
            throw StitcherFailure.frameRasterizationFailed
        }

        guard let previousRaster, !fragments.isEmpty else {
            fragments = [CanvasFragment(start: 0, length: frameLength, image: frame)]
            self.previousRaster = raster
            canvasStart = 0
            canvasEnd = frameLength
            viewportStart = 0
            canvasCrossLength = Self.crossLength(of: frame, axis: axis)
            return StitchUpdate(status: .started, delta: 0, score: 0, viewportStart: 0, logicalLength: frameLength)
        }

        guard previousRaster.width == raster.width, previousRaster.height == raster.height else {
            throw StitcherFailure.inconsistentFrameSize
        }

        let estimate = Self.estimateDisplacement(from: previousRaster, to: raster, axis: axis, maximumDeltaRatio: maximumDeltaRatio, ambiguityMargin: ambiguityMargin)
        // Tolerate isolated noisy frames (mid-scroll animation tears, overlay flashers):
        // keep the older reference so the next clean frame measures the full displacement
        // and no content is lost. After a sustained mismatch streak the reference frame
        // has genuinely gone stale (e.g. scrolling paused on a torn frame): accepting the
        // vote-based displacement is strictly better than losing rows permanently, so the
        // frame is stitched despite the imperfect score.
        if estimate.score > acceptanceScore, estimate.delta != 0 {
            mismatchStreak += 1
            if mismatchStreak <= 3 {
                return StitchUpdate(
                    status: .mismatch(score: estimate.score),
                    delta: 0,
                    score: estimate.score,
                    viewportStart: viewportStart - canvasStart,
                    logicalLength: canvasEnd - canvasStart
                )
            }
        } else if estimate.score > acceptanceScore {
            return StitchUpdate(
                status: .noMovement,
                delta: 0,
                score: estimate.score,
                viewportStart: viewportStart - canvasStart,
                logicalLength: canvasEnd - canvasStart
            )
        }

        if estimate.delta == 0 {
            mismatchStreak = 0
            self.previousRaster = raster
            return StitchUpdate(
                status: .noMovement,
                delta: 0,
                score: estimate.score,
                viewportStart: viewportStart - canvasStart,
                logicalLength: canvasEnd - canvasStart
            )
        }

        guard !estimate.ambiguous else {
            return StitchUpdate(
                status: .ambiguous(score: estimate.score),
                delta: 0,
                score: estimate.score,
                viewportStart: viewportStart - canvasStart,
                logicalLength: canvasEnd - canvasStart
            )
        }

        let oldStart = canvasStart
        let oldEnd = canvasEnd
        let newViewportStart = viewportStart + estimate.delta

        if newViewportStart < canvasStart {
            let missing = min(canvasStart - newViewportStart, frameLength)
            guard let piece = Self.pieceImage(from: frame, axis: axis, edge: .start, missing: missing) else {
                throw StitcherFailure.canvasCompositionFailed
            }
            fragments.insert(CanvasFragment(start: newViewportStart, length: missing, image: piece), at: 0)
            canvasStart = newViewportStart
        }

        if newViewportStart + frameLength > canvasEnd {
            let missing = min(newViewportStart + frameLength - canvasEnd, frameLength)
            guard let piece = Self.pieceImage(from: frame, axis: axis, edge: .end, missing: missing) else {
                throw StitcherFailure.canvasCompositionFailed
            }
            fragments.append(CanvasFragment(start: canvasEnd, length: missing, image: piece))
            canvasEnd = newViewportStart + frameLength
        }

        mismatchStreak = 0
        self.previousRaster = raster
        viewportStart = newViewportStart
        let status: StitchStatus = estimate.delta > 0 ? .appended : .prepended
        return StitchUpdate(
            status: oldStart == canvasStart && oldEnd == canvasEnd ? .unchanged : status,
            delta: estimate.delta,
            score: estimate.score,
            viewportStart: viewportStart - canvasStart,
            logicalLength: canvasEnd - canvasStart
        )
    }

    public func makeImage() -> CGImage? {
        compositeImage(maxLongSide: nil)
    }

    /// Crop in logical canvas coordinates measured from the canvas start (top for vertical, left for horizontal).
    public func makeCroppedImage(start: Int?, end: Int?) -> CGImage? {
        compositeImage(maxLongSide: nil, cropStart: start, cropEnd: end)
    }

    public func makePreviewImage(maxLongSide: Int = 512) -> CGImage? {
        compositeImage(maxLongSide: maxLongSide)
    }

    private enum Edge {
        case start
        case end
    }

    private struct CanvasFragment {
        let start: Int
        let length: Int
        let image: CGImage
    }

    private struct RasterFrame {
        let width: Int
        let height: Int
        let reduced: ReducedLuminance
    }

    private struct ReducedLuminance {
        let width: Int
        let height: Int
        let crossStep: Int
        let pixels: [UInt8]
        let primarySignatures: [UInt64]
    }

    private enum PixelLayout {
        case rgba
        case bgra

        var redOffset: Int { self == .rgba ? 0 : 2 }
        var greenOffset: Int { 1 }
        var blueOffset: Int { self == .rgba ? 2 : 0 }
    }

    private struct MatchEstimate {
        let delta: Int
        let score: Double
        let ambiguous: Bool
    }

    private static func length(of image: CGImage, axis: StitchAxis) -> Int {
        axis == .vertical ? image.height : image.width
    }

    private static func crossLength(of image: CGImage, axis: StitchAxis) -> Int {
        axis == .vertical ? image.width : image.height
    }

    private static func rasterize(_ image: CGImage, axis: StitchAxis) -> RasterFrame? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let reduced = reducedLuminance(for: image, axis: axis) else { return nil }
        return RasterFrame(width: width, height: height, reduced: reduced)
    }

    private static func pixelLayout(for image: CGImage) -> PixelLayout? {
        guard image.bitsPerPixel == 32, image.bitsPerComponent == 8 else { return nil }
        switch (image.byteOrderInfo, image.alphaInfo) {
        case (.order32Little, .premultipliedFirst), (.order32Little, .first), (.order32Little, .noneSkipFirst):
            return .bgra
        case (.orderDefault, .premultipliedLast), (.orderDefault, .last), (.orderDefault, .noneSkipLast),
             (.order32Big, .premultipliedLast), (.order32Big, .last), (.order32Big, .noneSkipLast):
            return .rgba
        default:
            return nil
        }
    }

    private static func reducedLuminance(for image: CGImage, axis: StitchAxis) -> ReducedLuminance? {
        let width = image.width
        let height = image.height
        if let layout = pixelLayout(for: image), let data = image.dataProvider?.data {
            let requiredBytes = max(0, (height - 1) * image.bytesPerRow + width * 4)
            if CFDataGetLength(data) >= requiredBytes, let bytes = CFDataGetBytePtr(data) {
                return extractReducedLuminance(bytes: bytes, width: width, height: height, bytesPerRow: image.bytesPerRow, layout: layout, axis: axis)
            }
        }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let baseAddress = buffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return nil }
        return pixels.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return nil }
            return extractReducedLuminance(bytes: baseAddress.assumingMemoryBound(to: UInt8.self), width: width, height: height, bytesPerRow: bytesPerRow, layout: .rgba, axis: axis)
        }
    }

    private static func signature(_ bytes: [UInt8], start: Int, count: Int, stride: Int = 1) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        var index = start
        for _ in 0..<count {
            hash ^= UInt64(bytes[index])
            hash &*= 0x100000001b3
            index += stride
        }
        return hash
    }

    private static func extractReducedLuminance(bytes: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int, layout: PixelLayout, axis: StitchAxis) -> ReducedLuminance {
        let cross = axis == .vertical ? width : height
        let crossStep = max(1, cross / 256)

        func luminance(atPixel pixel: Int) -> UInt8 {
            let red = Int(bytes[pixel + layout.redOffset])
            let green = Int(bytes[pixel + layout.greenOffset])
            let blue = Int(bytes[pixel + layout.blueOffset])
            return UInt8((77 * red + 150 * green + 29 * blue) >> 8)
        }

        if axis == .vertical {
            let sampledWidth = (width + crossStep - 1) / crossStep
            var output = [UInt8](repeating: 0, count: height * sampledWidth)
            for row in 0..<height {
                var outputIndex = row * sampledWidth
                var column = 0
                while column < width {
                    let end = min(width, column + crossStep)
                    var sum = 0
                    for sampleColumn in column..<end {
                        sum += Int(luminance(atPixel: row * bytesPerRow + sampleColumn * 4))
                    }
                    output[outputIndex] = UInt8(sum / (end - column))
                    outputIndex += 1
                    column = end
                }
            }
            var primarySignatures = [UInt64](repeating: 0, count: height)
            for row in 0..<height {
                primarySignatures[row] = signature(output, start: row * sampledWidth, count: sampledWidth)
            }
            return ReducedLuminance(width: sampledWidth, height: height, crossStep: crossStep, pixels: output, primarySignatures: primarySignatures)
        }

        let sampledHeight = (height + crossStep - 1) / crossStep
        var output = [UInt8](repeating: 0, count: sampledHeight * width)
        var outputRow = 0
        var row = 0
        while row < height {
            let end = min(height, row + crossStep)
            for column in 0..<width {
                var sum = 0
                for sampleRow in row..<end {
                    sum += Int(luminance(atPixel: sampleRow * bytesPerRow + column * 4))
                }
                output[outputRow * width + column] = UInt8(sum / (end - row))
            }
            outputRow += 1
            row = end
        }
        var primarySignatures = [UInt64](repeating: 0, count: width)
        for column in 0..<width {
            var hash: UInt64 = 0xcbf29ce484222325
            for sampleRow in 0..<sampledHeight {
                hash ^= UInt64(output[sampleRow * width + column])
                hash &*= 0x100000001b3
            }
            primarySignatures[column] = hash
        }
        return ReducedLuminance(width: width, height: sampledHeight, crossStep: crossStep, pixels: output, primarySignatures: primarySignatures)
    }

    private static func pieceImage(from frame: CGImage, axis: StitchAxis, edge: Edge, missing: Int) -> CGImage? {
        guard missing > 0 else { return nil }
        let frameLength = length(of: frame, axis: axis)
        let cross = crossLength(of: frame, axis: axis)
        let cropRect: CGRect
        if axis == .vertical {
            cropRect = CGRect(x: 0, y: edge == .start ? 0 : frameLength - missing, width: cross, height: missing)
        } else {
            cropRect = CGRect(x: edge == .start ? 0 : frameLength - missing, y: 0, width: missing, height: cross)
        }
        guard let piece = frame.cropping(to: cropRect),
              let context = makeRGBContext(width: axis == .vertical ? cross : missing, height: axis == .vertical ? missing : cross) else { return nil }
        context.interpolationQuality = .none
        context.draw(piece, in: CGRect(x: 0, y: 0, width: piece.width, height: piece.height))
        return context.makeImage()
    }

    private func compositeImage(maxLongSide: Int?, cropStart: Int? = nil, cropEnd: Int? = nil) -> CGImage? {
        guard !fragments.isEmpty, canvasCrossLength > 0 else { return nil }
        let fullLogicalLength = canvasEnd - canvasStart
        guard fullLogicalLength > 0 else { return nil }
        let cropLo = max(0, cropStart ?? 0)
        let cropHi = min(fullLogicalLength, cropEnd ?? fullLogicalLength)
        guard cropHi - cropLo > 1 else { return nil }
        let logicalLength = cropHi - cropLo
        let fullWidth = axis == .vertical ? canvasCrossLength : logicalLength
        let fullHeight = axis == .vertical ? logicalLength : canvasCrossLength
        var outputWidth = fullWidth
        var outputHeight = fullHeight
        if let maxLongSide {
            let scale = min(1.0, Double(maxLongSide) / Double(max(fullWidth, fullHeight)))
            outputWidth = max(1, Int((Double(fullWidth) * scale).rounded()))
            outputHeight = max(1, Int((Double(fullHeight) * scale).rounded()))
        }
        guard let context = Self.makeRGBContext(width: outputWidth, height: outputHeight) else { return nil }
        context.interpolationQuality = maxLongSide == nil ? .none : .medium
        if outputWidth != fullWidth || outputHeight != fullHeight {
            context.scaleBy(x: CGFloat(outputWidth) / CGFloat(fullWidth), y: CGFloat(outputHeight) / CGFloat(fullHeight))
        }

        func bottomLeftRect(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: CGFloat(fullHeight) - rect.minY - rect.height, width: rect.width, height: rect.height)
        }

        for fragment in fragments {
            let relativeStart = fragment.start - canvasStart - cropLo
            let destination: CGRect
            if axis == .vertical {
                destination = CGRect(x: 0, y: relativeStart, width: canvasCrossLength, height: fragment.length)
            } else {
                destination = CGRect(x: relativeStart, y: 0, width: fragment.length, height: canvasCrossLength)
            }
            context.saveGState()
            if axis == .vertical {
                context.clip(to: bottomLeftRect(CGRect(x: 0, y: 0, width: canvasCrossLength, height: logicalLength)))
            } else {
                context.clip(to: bottomLeftRect(CGRect(x: 0, y: 0, width: logicalLength, height: canvasCrossLength)))
            }
            context.draw(fragment.image, in: bottomLeftRect(destination))
            context.restoreGState()
        }
        return context.makeImage()
    }

    private static func makeRGBContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func scoreFullResolution(oldRaster: RasterFrame, newRaster: RasterFrame, axis: StitchAxis, delta: Int) -> Double? {
        let length = axis == .vertical ? oldRaster.height : oldRaster.width
        let cross = axis == .vertical ? oldRaster.width : oldRaster.height
        let overlap = length - abs(delta)
        guard overlap > 0 else { return nil }
        let primaryStep = overlap <= 640 ? 1 : max(1, overlap / 256)
        let crossStep = oldRaster.reduced.crossStep
        var sum = 0
        var count = 0

        if axis == .vertical {
            let oldStart = delta >= 0 ? delta : 0
            let newStart = delta >= 0 ? 0 : -delta
            for row in stride(from: 0, to: overlap, by: primaryStep) {
                let oldBase = (oldStart + row) * oldRaster.reduced.width
                let newBase = (newStart + row) * newRaster.reduced.width
                for column in 0..<oldRaster.reduced.width {
                    sum += abs(Int(oldRaster.reduced.pixels[oldBase + column]) - Int(newRaster.reduced.pixels[newBase + column]))
                    count += 1
                }
            }
        } else {
            let oldStart = delta >= 0 ? delta : 0
            let newStart = delta >= 0 ? 0 : -delta
            var sampledRow = 0
            for _ in stride(from: 0, to: cross, by: crossStep) {
                let rowBase = sampledRow * oldRaster.reduced.width
                for column in stride(from: 0, to: overlap, by: primaryStep) {
                    sum += abs(Int(oldRaster.reduced.pixels[rowBase + oldStart + column]) - Int(newRaster.reduced.pixels[rowBase + newStart + column]))
                    count += 1
                }
                sampledRow += 1
            }
        }

        guard count > 0 else { return nil }
        return Double(sum) / Double(count * 255)
    }

    private static func estimateDisplacement(from previous: RasterFrame, to current: RasterFrame, axis: StitchAxis, maximumDeltaRatio: Double, ambiguityMargin: Double) -> MatchEstimate {
        let originalLength = axis == .vertical ? previous.height : previous.width
        let maximumDelta = max(1, Int((Double(originalLength) * maximumDeltaRatio).rounded(.down)))
        let minimumOverlap = max(8, originalLength / 6)

        var positionsBySignature: [UInt64: [Int]] = [:]
        positionsBySignature.reserveCapacity(previous.reduced.primarySignatures.count)
        for (index, signature) in previous.reduced.primarySignatures.enumerated() {
            positionsBySignature[signature, default: []].append(index)
        }

        let voteStep = max(1, originalLength / 512)
        var votesByDelta: [Int: Int] = [:]
        for newIndex in stride(from: 0, to: originalLength, by: voteStep) {
            let signature = current.reduced.primarySignatures[newIndex]
            guard let matches = positionsBySignature[signature], matches.count <= 64 else { continue }
            for oldIndex in matches {
                let delta = oldIndex - newIndex
                let overlap = originalLength - abs(delta)
                guard abs(delta) <= maximumDelta, overlap >= minimumOverlap else { continue }
                votesByDelta[delta, default: 0] += 1
            }
        }

        let ranked = votesByDelta.sorted { lhs, rhs in
            if lhs.value == rhs.value { return abs(lhs.key) < abs(rhs.key) }
            return lhs.value > rhs.value
        }
        guard let bestVote = ranked.first else {
            return MatchEstimate(delta: 0, score: 1, ambiguous: true)
        }

        let voteCutoff = max(1, (bestVote.value * 2) / 3)
        var seeds: [(delta: Int, votes: Int)] = []
        for candidate in ranked where candidate.value >= voteCutoff {
            guard seeds.count < 24 else { break }
            if seeds.allSatisfy({ abs($0.delta - candidate.key) > 2 }) {
                seeds.append((delta: candidate.key, votes: candidate.value))
            }
        }
        if seeds.isEmpty, let first = ranked.first {
            seeds.append((delta: first.key, votes: first.value))
        }

        var refinedByDelta: [Int: Double] = [:]

        func refine(_ delta: Int) {
            guard refinedByDelta[delta] == nil else { return }
            let overlap = originalLength - abs(delta)
            guard abs(delta) <= maximumDelta, overlap >= minimumOverlap,
                  let score = scoreFullResolution(oldRaster: previous, newRaster: current, axis: axis, delta: delta) else { return }
            refinedByDelta[delta] = score
        }

        for seed in seeds {
            refine(seed.delta)
        }

        func bestCandidate() -> (delta: Int, score: Double)? {
            refinedByDelta.map { (delta: $0.key, score: $0.value) }.min(by: { $0.score < $1.score })
        }

        guard let seedBest = bestCandidate() else {
            return MatchEstimate(delta: 0, score: 1, ambiguous: true)
        }

        if seeds.count > 1 || seedBest.score > 0 {
            var refinementDeltas = Set<Int>()
            for seed in seeds {
                for offset in -2...2 {
                    refinementDeltas.insert(seed.delta + offset)
                }
            }
            for delta in refinementDeltas {
                refine(delta)
            }
        }

        let candidates = refinedByDelta.map { (delta: $0.key, score: $0.value) }
        guard let best = candidates.min(by: { $0.score < $1.score }) else {
            return MatchEstimate(delta: 0, score: 1, ambiguous: true)
        }
        let secondBest = candidates.filter { abs($0.delta - best.delta) > 2 }.map(\.score).min()
        let ambiguous = secondBest.map { $0 - best.score < ambiguityMargin } ?? false
        if ProcessInfo.processInfo.environment["ENPIXPIN_STITCH_DEBUG"] != nil {
            let seedText = seeds.map { "\($0.delta):\($0.votes)v" }.joined(separator: ",")
            let refinedText = candidates.sorted(by: { $0.score < $1.score }).prefix(10).map { "\($0.delta):\(String(format: "%.6f", $0.score))" }.joined(separator: ",")
            print("stitch-debug voteBest=\(bestVote.key):\(bestVote.value) seeds=\(seedText) refined=\(refinedText)")
        }
        return MatchEstimate(delta: best.delta, score: min(1, best.score), ambiguous: ambiguous)
    }
}
