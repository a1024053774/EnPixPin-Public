import AppKit
import Vision

enum AutoPrivacyCandidateKind: String {
    case link
    case phoneNumber
    case face
    case text
}

struct AutoPrivacyCandidate {
    let rect: CGRect
    let text: String
    let kind: AutoPrivacyCandidateKind
    let sensitive: Bool
}

final class AutoMosaicReviewState {
    var onChange: (() -> Void)?
    private(set) var active = false
    private(set) var candidates: [AutoPrivacyCandidate] = []
    private(set) var hoveredIndex: Int?

    func begin(candidates: [AutoPrivacyCandidate]) {
        active = true
        self.candidates = candidates
        hoveredIndex = nil
        onChange?()
    }

    func clear() {
        guard active || !candidates.isEmpty || hoveredIndex != nil else { return }
        active = false
        candidates = []
        hoveredIndex = nil
        onChange?()
    }

    func updateHovered(at point: CGPoint) {
        guard active else {
            if hoveredIndex != nil {
                hoveredIndex = nil
                onChange?()
            }
            return
        }
        let next = candidateIndex(at: point)
        guard next != hoveredIndex else { return }
        hoveredIndex = next
        onChange?()
    }

    func candidateIndex(at point: CGPoint) -> Int? {
        candidates.indices
            .filter { candidates[$0].rect.insetBy(dx: -2, dy: -2).contains(point) }
            .sorted { first, second in
                let firstArea = candidates[first].rect.width * candidates[first].rect.height
                let secondArea = candidates[second].rect.width * candidates[second].rect.height
                if firstArea != secondArea { return firstArea < secondArea }
                return candidates[first].sensitive && !candidates[second].sensitive
            }
            .first
    }

    func consumeCandidate(at index: Int) -> AutoPrivacyCandidate? {
        guard candidates.indices.contains(index) else { return nil }
        let candidate = candidates[index]
        candidates.removeAll { other in
            let overlap = other.rect.intersection(candidate.rect)
            return !overlap.isNull && overlap.width * overlap.height > 0.2 * min(other.rect.width * other.rect.height, candidate.rect.width * candidate.rect.height)
        }
        hoveredIndex = nil
        onChange?()
        return candidate
    }

    var hoveredCandidate: AutoPrivacyCandidate? {
        guard let hoveredIndex, candidates.indices.contains(hoveredIndex) else { return nil }
        return candidates[hoveredIndex]
    }

    func stateDictionary() -> [String: Any] {
        var object: [String: Any] = [
            "active": active,
            "candidateCount": candidates.count,
            "sensitiveCandidateCount": candidates.filter(\.sensitive).count,
            "candidates": candidates.map { candidateDictionary($0) },
        ]
        if let hoveredIndex { object["hoveredIndex"] = hoveredIndex }
        if let hoveredCandidate { object["hoveredCandidate"] = candidateDictionary(hoveredCandidate) }
        return object
    }

    private func candidateDictionary(_ candidate: AutoPrivacyCandidate) -> [String: Any] {
        [
            "rect": [
                "x": candidate.rect.minX,
                "y": candidate.rect.minY,
                "width": candidate.rect.width,
                "height": candidate.rect.height,
            ],
            "text": candidate.text,
            "kind": candidate.kind.rawValue,
            "sensitive": candidate.sensitive,
        ]
    }
}

enum AutoPrivacyMosaic {
    static func sensitiveRects(in image: CGImage, selection: CGRect) -> [CGRect] {
        merged(candidates(in: image, selection: selection).filter(\.sensitive).map(\.rect))
    }

    static func candidates(in image: CGImage, selection: CGRect) -> [AutoPrivacyCandidate] {
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = false
        let faceRequest = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([textRequest, faceRequest])
        } catch {
            return []
        }

        var result: [AutoPrivacyCandidate] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType([.link, .phoneNumber]).rawValue) {
            for observation in textRequest.results ?? [] {
                guard let candidate = observation.topCandidates(1).first else { continue }
                let text = candidate.string
                if let lineRect = convert(observation.boundingBox, image: image, selection: selection, padding: 1) {
                    result.append(AutoPrivacyCandidate(rect: lineRect, text: text, kind: .text, sensitive: false))
                }
                let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
                for match in matches {
                    guard let range = Range(match.range, in: text), let box = try? candidate.boundingBox(for: range) else { continue }
                    guard let rect = convert(box.boundingBox, image: image, selection: selection, padding: 2) else { continue }
                    let matchedText = String(text[range])
                    let kind: AutoPrivacyCandidateKind = match.resultType == .phoneNumber ? .phoneNumber : .link
                    result.append(AutoPrivacyCandidate(rect: rect, text: matchedText, kind: kind, sensitive: true))
                }
            }
        }
        for face in faceRequest.results ?? [] {
            if let rect = convert(face.boundingBox, image: image, selection: selection, padding: 2) {
                result.append(AutoPrivacyCandidate(rect: rect, text: "face", kind: .face, sensitive: true))
            }
        }
        return deduplicated(result)
    }

    private static func convert(_ normalized: CGRect, image: CGImage, selection: CGRect, padding: CGFloat) -> CGRect? {
        let scaleX = CGFloat(image.width) / max(selection.width, 1)
        let scaleY = CGFloat(image.height) / max(selection.height, 1)
        let pixelWidth = normalized.width * CGFloat(image.width)
        let pixelHeight = normalized.height * CGFloat(image.height)
        let pixelTop = (1 - normalized.maxY) * CGFloat(image.height)
        let width = pixelWidth / scaleX
        let height = pixelHeight / scaleY
        let x = selection.minX + normalized.minX * CGFloat(image.width) / scaleX
        let maxY = selection.maxY - pixelTop / scaleY
        let rect = CGRect(x: x, y: maxY - height, width: width, height: height).insetBy(dx: -padding, dy: -padding).intersection(selection)
        guard rect.width >= 2, rect.height >= 2 else { return nil }
        return rect
    }

    private static func deduplicated(_ candidates: [AutoPrivacyCandidate]) -> [AutoPrivacyCandidate] {
        var result: [AutoPrivacyCandidate] = []
        for candidate in candidates {
            let duplicate = result.contains { existing in
                existing.kind == candidate.kind && existing.text == candidate.text && abs(existing.rect.minX - candidate.rect.minX) < 1 && abs(existing.rect.minY - candidate.rect.minY) < 1 && abs(existing.rect.width - candidate.rect.width) < 1 && abs(existing.rect.height - candidate.rect.height) < 1
            }
            if !duplicate { result.append(candidate) }
        }
        return result
    }

    private static func merged(_ rects: [CGRect]) -> [CGRect] {
        var result: [CGRect] = []
        for rect in rects.sorted(by: { $0.minY == $1.minY ? $0.minX < $1.minX : $0.minY > $1.minY }) {
            if let index = result.firstIndex(where: { $0.intersects(rect) || horizontalGap($0, rect) <= 4 && verticalOverlap($0, rect) > 0.55 }) {
                result[index] = result[index].union(rect)
            } else {
                result.append(rect)
            }
        }
        return result
    }

    private static func horizontalGap(_ first: CGRect, _ second: CGRect) -> CGFloat {
        max(0, max(first.minX, second.minX) - min(first.maxX, second.maxX))
    }

    private static func verticalOverlap(_ first: CGRect, _ second: CGRect) -> CGFloat {
        let overlap = min(first.maxY, second.maxY) - max(first.minY, second.minY)
        return overlap / max(1, min(first.height, second.height))
    }
}
