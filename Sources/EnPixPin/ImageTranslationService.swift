import AppKit
import Vision
import Translation

struct TextBlock {
    let text: String
    /// normalized, Vision bottom-left origin
    let box: CGRect
}

@MainActor
enum ImageTranslationService {
    nonisolated static func recognizeBlocks(in image: CGImage) async -> [TextBlock] {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let blocks = (request.results as? [VNRecognizedTextObservation] ?? []).compactMap { observation -> TextBlock? in
                    guard let candidate = observation.topCandidates(1).first else { return nil }
                    return TextBlock(text: candidate.string, box: observation.boundingBox)
                }
                continuation.resume(returning: blocks)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = RecognitionService.recognitionLanguages
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([request])
                if request.results == nil { continuation.resume(returning: []) }
            }
        }
    }

    /// Translate each block, render the image with background-matched boxes and fitted translations.
    nonisolated static func translateImage(_ image: CGImage, source: Locale.Language, target: Locale.Language) async -> CGImage? {
        guard #available(macOS 26, *) else { return nil }
        let blocks = await recognizeBlocks(in: image)
        guard !blocks.isEmpty else { return nil }
        guard let session = try? await TranslationSession(installedSource: source, target: target) else { return nil }
        var translated: [(block: TextBlock, text: String)] = []
        for block in blocks {
            let trimmed = block.text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if let response = try? await session.translate(trimmed) {
                translated.append((block, response.targetText))
            }
        }
        guard !translated.isEmpty else { return nil }
        return renderTranslated(image: image, blocks: translated)
    }

    nonisolated static func renderTranslated(image: CGImage, blocks: [(block: TextBlock, text: String)]) -> CGImage? {
        let width = image.width
        let height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let backing = context.makeImage() else { return nil }
        // sample background colors from the backing bitmap
        guard let provider = backing.dataProvider, let data = provider.data, let ptr = CFDataGetBytePtr(data) else { return nil }
        let bytesPerRow = backing.bytesPerRow
        func pixel(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
            let clampedX = min(max(0, x), width - 1), clampedY = min(max(0, y), height - 1)
            let offset = clampedY * bytesPerRow + clampedX * 4
            return (ptr[offset], ptr[offset + 1], ptr[offset + 2])
        }
        let nsContext = NSGraphicsContext(cgContext: context, flipped: false)
        for entry in blocks {
            // vision box: normalized bottom-left origin -> pixel rect in top-left drawing terms
            let bx = entry.block.box.origin.x * CGFloat(width)
            let bw = entry.block.box.width * CGFloat(width)
            let bh = entry.block.box.height * CGFloat(height)
            let byBottom = entry.block.box.origin.y * CGFloat(height)  // distance from bottom
            let byTop = CGFloat(height) - byBottom - bh  // y in CG bottom-left coords is byBottom; drawing uses CG coords
            let rect = CGRect(x: bx, y: byBottom, width: bw, height: bh)
            // sample edge pixels for background color (just inside the rect corners expanded slightly)
            var r = 0, g = 0, b = 0, n = 0
            let inset = 2
            for fraction in stride(from: 0.0, through: 1.0, by: 0.25) {
                for (px, py) in [
                    (Int(bx + bw * CGFloat(fraction)), Int(height - Int(byTop) - inset)),
                    (Int(bx + bw * CGFloat(fraction)), Int(height - Int(byTop + bh) + inset)),
                    (Int(bx) + inset, Int(height - Int(byTop + bh * CGFloat(fraction)))),
                    (Int(bx + bw) - inset, Int(height - Int(byTop + bh * CGFloat(fraction)))),
                ] {
                    let p = pixel(px, py)
                    r += Int(p.0); g += Int(p.1); b += Int(p.2); n += 1
                }
            }
            let bg = NSColor(red: CGFloat(r) / CGFloat(n) / 255, green: CGFloat(g) / CGFloat(n) / 255, blue: CGFloat(b) / CGFloat(n) / 255, alpha: 1)
            // text color: black on light backgrounds, white on dark
            let luminance = 0.299 * Double(r) / Double(n) + 0.587 * Double(g) / Double(n) + 0.114 * Double(b) / Double(n)
            let fg = luminance > 128 ? NSColor.black : NSColor.white

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsContext
            // expand slightly to fully cover antialiased edges
            let cover = rect.insetBy(dx: -1, dy: -1)
            bg.setFill()
            cover.fill()
            // fit text: start at block height and shrink until width fits
            var fontSize = max(5, bh * 0.72)
            var font = NSFont.systemFont(ofSize: fontSize)
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]
            var size = (entry.text as NSString).size(withAttributes: attrs)
            while (size.width > bw - 2 || size.height > bh) && fontSize > 5 {
                fontSize -= 1
                font = NSFont.systemFont(ofSize: fontSize)
                attrs[.font] = font
                size = (entry.text as NSString).size(withAttributes: attrs)
            }
            // render text right-side-up into a small image, then composite into the bottom-left context
            let textImage = NSImage(size: NSSize(width: max(1, bw - 2), height: max(1, bh)), flipped: true) { rect in
                (entry.text as NSString).draw(in: rect, withAttributes: attrs)
                return true
            }
            if let textCG = textImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let ty = byBottom
                context.draw(textCG, in: CGRect(x: bx + 1, y: ty, width: bw - 2, height: bh))
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        return context.makeImage()
    }
}
