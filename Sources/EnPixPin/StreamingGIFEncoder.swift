import CGifCore
import CoreGraphics
import Foundation

/// (rust/gifcore/). The encoder core — palette LUT quantization, fixed-width 9-bit
/// original Swift implementation (kept below as `SwiftGIFEncoder` for verification),
///
/// Why Rust: quantization+LZW is the one hot, pure-compute path in the app (every
/// GIF frame at recording time). Rust gives the hot loops compiler vectorization
/// without ARC traffic and a smaller runtime footprint; the rest of the app stays
/// Swift because its cost is system-API orchestration, not computation.
final class StreamingGIFEncoder {
    private let handle: UnsafeMutableRawPointer
    private let frameDelayCentiseconds: UInt16
    private(set) var frameCount = 0
    private(set) var suppressedFrames = 0

    init?(url: URL, width: Int, height: Int, frameDelay: Double) {
        frameDelayCentiseconds = UInt16(max(2, (frameDelay * 100).rounded()))
        let cs = frameDelayCentiseconds
        guard let handle = url.path.withCString({ path in
            gif_encoder_create(path, Int32(width), Int32(height), Int32(cs))
        }) else { return nil }
        self.handle = handle
    }

    /// Append one frame. Pixels must be BGRA, width*height, bytesPerRow given.
    func appendFrame(pixels: UnsafePointer<UInt8>, bytesPerRow: Int, delayCentiseconds: UInt16? = nil) {
        gif_encoder_append(handle, pixels, Int32(bytesPerRow), Int32(delayCentiseconds ?? 0))
        frameCount = Int(gif_encoder_frame_count(handle))
        suppressedFrames = Int(gif_encoder_suppressed_count(handle))
    }

    func finish() {
        gif_encoder_finish(handle)
        // The handle is consumed by finish; nil-ing is impossible on a let, so finish
        // must only be called once — same contract as the Swift implementation.
    }
}

/// produces identical output for identical input. Not used by the app itself.
final class SwiftGIFEncoder {
    private let file: FileHandle
    private let width: Int
    private let height: Int
    private let frameDelayCentiseconds: UInt16
    private var wroteHeader = false
    private(set) var frameCount = 0
    private var pendingIndices: [UInt8]?
    private var pendingDelay: Int = 0
    private(set) var suppressedFrames = 0

    private static func buildPalette() -> [UInt8] {
        var palette = [UInt8]()
        palette.reserveCapacity(256 * 3)
        for r in 0..<6 {
            for g in 0..<6 {
                for b in 0..<6 {
                    palette.append(UInt8(r * 51))
                    palette.append(UInt8(g * 51))
                    palette.append(UInt8(b * 51))
                }
            }
        }
        for i in 0..<40 {
            let v = UInt8(i * 255 / 39)
            palette.append(v)
            palette.append(v)
            palette.append(v)
        }
        return palette
    }

    init?(url: URL, width: Int, height: Int, frameDelay: Double) {
        self.width = width
        self.height = height
        frameDelayCentiseconds = UInt16(max(2, (frameDelay * 100).rounded()))
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let file = try? FileHandle(forWritingTo: url) else { return nil }
        self.file = file
    }

    private func writeHeaderOnce() {
        guard !wroteHeader else { return }
        wroteHeader = true
        var header = Data()
        header.append(contentsOf: [0x47, 0x49, 0x46, 0x38, 0x39, 0x61])
        header.append(UInt8(width & 0xff))
        header.append(UInt8((width >> 8) & 0xff))
        header.append(UInt8(height & 0xff))
        header.append(UInt8((height >> 8) & 0xff))
        header.append(0xF7)
        header.append(0x00)
        header.append(0x00)
        header.append(contentsOf: Self.buildPalette())
        header.append(contentsOf: [0x21, 0xFF, 0x0B])
        header.append(contentsOf: "NETSCAPE2.0".utf8)
        header.append(contentsOf: [0x03, 0x01, 0x00, 0x00, 0x00])
        file.write(header)
    }

    private static let colorLUT: [UInt8] = {
        var lut = [UInt8](repeating: 0, count: 1 << 15)
        for key in 0..<(1 << 15) {
            let r = ((key >> 10) & 31) * 8 + 4
            let g = ((key >> 5) & 31) * 8 + 4
            let b = (key & 31) * 8 + 4
            let ri = min(5, (r + 25) / 51)
            let gi = min(5, (g + 25) / 51)
            let bi = min(5, (b + 25) / 51)
            let cr = ri * 51, cg = gi * 51, cb = bi * 51
            let cubeDist = (cr - r) * (cr - r) + (cg - g) * (cg - g) + (cb - b) * (cb - b)
            let lum = (r * 299 + g * 587 + b * 114) / 1000
            let grayIndex = min(39, lum * 39 / 255)
            let gv = grayIndex * 255 / 39
            let grayDist = (gv - r) * (gv - r) + (gv - g) * (gv - g) + (gv - b) * (gv - b)
            lut[key] = grayDist < cubeDist ? UInt8(216 + grayIndex) : UInt8(ri * 36 + gi * 6 + bi)
        }
        return lut
    }()

    private func indexPixels(_ pixels: UnsafePointer<UInt8>, bytesPerRow: Int) -> [UInt8] {
        var indices = [UInt8](repeating: 0, count: width * height)
        let lut = Self.colorLUT
        indices.withUnsafeMutableBufferPointer { dst in
            guard let dstBase = dst.baseAddress else { return }
            var out = 0
            for y in 0..<height {
                var offset = y * bytesPerRow
                for _ in 0..<width {
                    let b = Int(pixels[offset])
                    let g = Int(pixels[offset + 1])
                    let r = Int(pixels[offset + 2])
                    let key = ((r & 0xF8) << 7) | ((g & 0xF8) << 2) | (b >> 3)
                    dstBase[out] = lut[key]
                    out += 1
                    offset += 4
                }
            }
        }
        return indices
    }

    private static func lzwEncode(indices: [UInt8]) -> Data {
        let minCodeSize = 8
        let clearCode = 1 << minCodeSize
        let endCode = clearCode + 1
        let codeSize = minCodeSize + 1

        var output = Data()
        var bitBuffer: UInt32 = 0
        var bitCount = 0

        func emit(_ code: Int) {
            bitBuffer |= UInt32(code) << UInt32(bitCount)
            bitCount += codeSize
            while bitCount >= 8 {
                output.append(UInt8(bitBuffer & 0xff))
                bitBuffer >>= 8
                bitCount -= 8
            }
        }

        let tableSize = 1 << 14
        var table = [Int64](repeating: -1, count: tableSize)
        func resetTable() {
            for i in 0..<tableSize { table[i] = -1 }
        }
        func hashKey(_ key: Int) -> Int {
            (key &* 2_654_435_761) & (tableSize - 1)
        }

        emit(clearCode)
        resetTable()
        var nextCode = clearCode + 2

        guard var prefix = indices.first.map(Int.init) else {
            emit(endCode)
            if bitCount > 0 { output.append(UInt8(bitBuffer & 0xff)) }
            return Self.blockify(output)
        }
        for byte in indices.dropFirst() {
            let b = Int(byte)
            let key = (prefix << 8) | b
            var slot = hashKey(key)
            var found = -1
            var probe = 0
            while probe < tableSize {
                let entry = table[slot]
                if entry == -1 { break }
                if Int(entry >> 16) == key {
                    found = Int(entry & 0xffff)
                    break
                }
                slot = (slot + 1) & (tableSize - 1)
                probe += 1
            }
            if found >= 0 {
                prefix = found
            } else {
                emit(prefix)
                if nextCode < 510 {
                    table[slot] = Int64(key << 16 | nextCode)
                    nextCode += 1
                } else {
                    emit(clearCode)
                    resetTable()
                    nextCode = clearCode + 2
                }
                prefix = b
            }
        }
        emit(prefix)
        emit(endCode)
        if bitCount > 0 { output.append(UInt8(bitBuffer & 0xff)) }
        return Self.blockify(output)
    }

    private static func blockify(_ data: Data) -> Data {
        var result = Data()
        result.reserveCapacity(data.count + data.count / 255 + 2)
        var offset = 0
        while offset < data.count {
            let chunk = min(255, data.count - offset)
            result.append(UInt8(chunk))
            result.append(data[offset..<(offset + chunk)])
            offset += chunk
        }
        return result
    }

    func appendFrame(pixels: UnsafePointer<UInt8>, bytesPerRow: Int, delayCentiseconds: UInt16? = nil) {
        writeHeaderOnce()
        let indices = indexPixels(pixels, bytesPerRow: bytesPerRow)
        let delay = Int(delayCentiseconds ?? frameDelayCentiseconds)
        if let pending = pendingIndices, pending == indices, pendingDelay + delay <= 60000 {
            pendingDelay += delay
            suppressedFrames += 1
            return
        }
        flushPending()
        pendingIndices = indices
        pendingDelay = delay
    }

    private func flushPending() {
        guard let indices = pendingIndices else { return }
        pendingIndices = nil
        let delay = min(pendingDelay, 65535)
        pendingDelay = 0
        var frame = Data()
        frame.append(contentsOf: [0x21, 0xF9, 0x04, 0x00,
                                  UInt8(delay & 0xff),
                                  UInt8((delay >> 8) & 0xff),
                                  0x00, 0x00])
        frame.append(0x2C)
        frame.append(contentsOf: [0, 0, 0, 0])
        frame.append(UInt8(width & 0xff))
        frame.append(UInt8((width >> 8) & 0xff))
        frame.append(UInt8(height & 0xff))
        frame.append(UInt8((height >> 8) & 0xff))
        frame.append(0x00)
        frame.append(0x08)
        frame.append(Self.lzwEncode(indices: indices))
        frame.append(0x00)
        file.write(frame)
        frameCount += 1
    }

    func finish() {
        flushPending()
        file.write(Data([0x3B]))
        try? file.close()
    }
}
