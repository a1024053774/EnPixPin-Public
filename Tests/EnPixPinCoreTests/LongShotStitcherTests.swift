import CoreGraphics
import XCTest
@testable import EnPixPinCore

final class LongShotStitcherTests: XCTestCase {
    func testVerticalScrollDownAppendsNewContent() throws {
        let source = Self.makeDeterministicImage(width: 120, height: 420)
        let first = try XCTUnwrap(source.cropping(to: CGRect(x: 0, y: 0, width: 120, height: 180)))
        let second = try XCTUnwrap(source.cropping(to: CGRect(x: 0, y: 55, width: 120, height: 180)))

        let stitcher = LongShotStitcher(axis: .vertical)
        _ = try stitcher.addFrame(first)
        let update = try stitcher.addFrame(second)

        XCTAssertEqual(update.delta, 55)
        XCTAssertEqual(update.status, .appended)
        XCTAssertEqual(update.logicalLength, 235)
        XCTAssertEqual(update.image.height, 235)
        XCTAssertEqual(update.image.width, 120)
    }

    func testVerticalScrollUpPrependsNewContent() throws {
        let source = Self.makeDeterministicImage(width: 120, height: 420)
        let first = try XCTUnwrap(source.cropping(to: CGRect(x: 0, y: 80, width: 120, height: 180)))
        let second = try XCTUnwrap(source.cropping(to: CGRect(x: 0, y: 35, width: 120, height: 180)))

        let stitcher = LongShotStitcher(axis: .vertical)
        _ = try stitcher.addFrame(first)
        let update = try stitcher.addFrame(second)

        XCTAssertEqual(update.delta, -45)
        XCTAssertEqual(update.status, .prepended)
        XCTAssertEqual(update.logicalLength, 225)
        XCTAssertEqual(update.image.height, 225)
    }

    func testHorizontalScrollRightAppendsNewContent() throws {
        let source = Self.makeDeterministicImage(width: 420, height: 120)
        let first = try XCTUnwrap(source.cropping(to: CGRect(x: 0, y: 0, width: 180, height: 120)))
        let second = try XCTUnwrap(source.cropping(to: CGRect(x: 62, y: 0, width: 180, height: 120)))

        let stitcher = LongShotStitcher(axis: .horizontal)
        _ = try stitcher.addFrame(first)
        let update = try stitcher.addFrame(second)

        XCTAssertEqual(update.delta, 62)
        XCTAssertEqual(update.status, .appended)
        XCTAssertEqual(update.logicalLength, 242)
        XCTAssertEqual(update.image.width, 242)
        XCTAssertEqual(update.image.height, 120)
    }

    func testRepeatedFrameIsNoMovement() throws {
        let source = Self.makeDeterministicImage(width: 100, height: 220)
        let frame = try XCTUnwrap(source.cropping(to: CGRect(x: 0, y: 0, width: 100, height: 180)))
        let stitcher = LongShotStitcher(axis: .vertical)
        _ = try stitcher.addFrame(frame)
        let update = try stitcher.addFrame(frame)

        XCTAssertEqual(update.status, .noMovement)
        XCTAssertEqual(update.logicalLength, 180)
    }

    private static func makeDeterministicImage(width: Int, height: Int) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt32 = 0x2f6e2b1
        func random() -> UInt8 {
            state = state &* 1664525 &+ 1013904223
            return UInt8((state >> 16) & 0xff)
        }
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                // Structured noise: easy to match, but still has row/column structure.
                bytes[index] = UInt8((x * 17 + y * 29) % 251)
                bytes[index + 1] = random()
                bytes[index + 2] = UInt8((x * 31 + y * 7) % 241)
                bytes[index + 3] = 255
            }
        }
        let data = Data(bytes) as CFData
        let provider = CGDataProvider(data: data)!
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
}
