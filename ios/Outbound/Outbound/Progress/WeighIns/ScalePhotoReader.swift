import CoreImage
import Foundation
import Vision

nonisolated enum ScalePhotoSuggestion: Equatable, Sendable {
    case reading(ScaleReading)
    case needsUnit(Double)

    var amount: Double {
        switch self {
        case .reading(let reading): Double(reading.grams) / reading.unit.gramsPerUnit
        case .needsUnit(let amount): amount
        }
    }
}

nonisolated enum ScalePhotoReader {
    static func read(jpeg: Data) throws -> ScalePhotoSuggestion? {
        let original = VNImageRequestHandler(data: jpeg, orientation: .up)
        switch try recognize(original) {
        case let .result(suggestion, regions):
            let glyphs = try recognizeText(VNImageRequestHandler(data: jpeg, orientation: .up), level: .fast)
            return glyphs.contains { glyph in
                guard regions.contains(where: { $0.intersects(glyph.boundingBox) }),
                      let text = glyph.topCandidates(1).first, text.confidence >= 0.40 else { return false }
                return confirmsNumber(text, suggestion: suggestion)
            } ? suggestion : nil
        case .ambiguous: return nil
        case .missing: break
        }

        // Segmented LCD digits can be split into separate strokes. Expand the
        // darker strokes slightly and require both passes to agree on the number.
        guard let image = CIImage(data: jpeg) else { return nil }
        let context = CIContext()
        let scale = max(image.extent.width, image.extent.height) / 840
        let radius = min(max(scale * 3, 1), 12)
        let lightTouch = try recognize(image, radius: radius, context: context)
        let stronger = try recognize(image, radius: min(radius * 1.67, 18), context: context)
        guard case let .result(first, _) = lightTouch,
              case let .result(second, _) = stronger,
              abs(first.amount - second.amount) < 0.002 else { return nil }
        return .needsUnit(first.amount)
    }

    private enum Observation {
        case result(ScalePhotoSuggestion, [CGRect]), ambiguous, missing
    }

    private static func recognize(_ image: CIImage, radius: CGFloat, context: CIContext) throws -> Observation {
        let expanded = image.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: radius])
        guard let processed = context.createCGImage(expanded, from: image.extent) else { return .missing }
        return try recognize(VNImageRequestHandler(cgImage: processed, orientation: .up))
    }

    private static func recognizeText(
        _ handler: VNImageRequestHandler,
        level: VNRequestTextRecognitionLevel
    ) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        try handler.perform([request])
        return request.results ?? []
    }

    private static func recognize(_ handler: VNImageRequestHandler) throws -> Observation {
        let blocks = try recognizeText(handler, level: .accurate).compactMap { observation -> TextBlock? in
            let candidates = observation.topCandidates(3)
            guard let best = candidates.first, best.confidence >= 0.40 else { return nil }
            return TextBlock(bounds: observation.boundingBox, strings: candidates
                .filter { best.confidence - $0.confidence <= 0.10 }
                .map { $0.string.trimmingCharacters(in: .whitespacesAndNewlines) })
        }
        var candidates: [TextBlock] = []
        for block in blocks {
            let numericPrefix = blocks.contains { $0.canStartNumber && $0.hasSameLineNeighbor(block) }
            let matchesPairedReading = block.strings.contains(where: ScaleReading.looksPaired)
            let matchesUnitlessReading = block.strings.contains { unitlessAmount($0) != nil }
            if matchesPairedReading || matchesUnitlessReading || !numericPrefix { candidates.append(block) }
            guard !numericPrefix, !matchesPairedReading, block.canStartNumber else { continue }
            let neighbor = blocks.filter { block.hasSameLineNeighbor($0) }.min { $0.bounds.minX < $1.bounds.minX }
            if let neighbor {
                candidates.append(.init(bounds: block.bounds.union(neighbor.bounds), strings:
                    block.strings.flatMap { number in neighbor.strings.map { "\(number) \($0)" } }))
            }
        }
        return resolve(candidates)
    }

    private static func resolve(_ candidates: [TextBlock]) -> Observation {
        let groups = candidates.map(\.strings)
        let paired = groups.contains { $0.contains(where: ScaleReading.looksPaired) }
        let reading = ScaleReading.unambiguous(groups)
        if paired && reading == nil { return .ambiguous }

        var unitless: Double?
        for group in groups where group.contains(where: { unitlessAmount($0) != nil }) {
            guard let amount = group.first.flatMap(unitlessAmount),
                  group.allSatisfy({ unitlessAmount($0) == amount }),
                  unitless == nil || unitless == amount else { return .ambiguous }
            unitless = amount
        }
        if let reading {
            let amount = Double(reading.grams) / reading.unit.gramsPerUnit
            guard unitless.map({ abs($0 - amount) < 0.002 }) ?? true else { return .ambiguous }
            return .result(.reading(reading), candidates.filter { $0.strings.first.flatMap(ScaleReading.parse) == reading }.map(\.bounds))
        }
        if let unitless {
            let regions = candidates.filter { $0.strings.first.flatMap(unitlessAmount) == unitless }.map(\.bounds)
            return .result(.needsUnit(unitless), regions)
        }
        return .missing
    }

    private static func unitlessAmount(_ candidate: String) -> Double? {
        // Vision can read the lowercase L in lb as a capital I. Treat that
        // token as unreadable and let the user select the unit themselves.
        let match = candidate.lowercased().wholeMatch(of: /([0-9]{1,4})(?:([.,])([0-9]{1,3}))?(?:[ \t]*(?:ib|ibs))?/)
        guard let (_, integer, separator, fraction) = match?.output else { return nil }
        if separator != nil, fraction?.count == 3, integer.first != "0" { return nil }
        let decimal = fraction.map { "." + $0 } ?? ""
        guard let amount = Double(integer + decimal), (0.001...2_204).contains(amount) else { return nil }
        return amount
    }

    private static func confirmsNumber(_ text: VNRecognizedText, suggestion: ScalePhotoSuggestion) -> Bool {
        guard let match = text.string.wholeMatch(of: /[ \t]*([0-9]{1,4}(?:[.,][0-9]{1,3})?)[ \t]*(?:[a-zA-Z]{1,4})?[ \t]*/) else {
            return false
        }
        if case .reading(let reading) = suggestion,
           let recognized = ScaleReading.parse(text.string), recognized != reading { return false }
        let number = match.output.1
        guard let value = Double(number.replacingOccurrences(of: ",", with: ".")),
              abs(value - suggestion.amount) < 0.002 else { return false }
        var previousDigit: (character: Character, bounds: CGRect)?
        for index in number.indices {
            let character = number[index]
            let next = text.string.index(after: index)
            guard let glyph = try? text.boundingBox(for: index..<next),
                  glyph.boundingBox.width > 0, glyph.boundingBox.height > 0 else { return false }
            if character == "." || character == "," {
                previousDigit = nil
                continue
            }
            let bounds = glyph.boundingBox
            if let previousDigit {
                // The glyph 1 is narrow on common scale displays, leaving more
                // white space at the same pitch. Reject overlapping word boxes.
                let narrowDigit = previousDigit.character == "1" || character == "1"
                let maxGap = max(previousDigit.bounds.width, bounds.width) * (narrowDigit ? 0.68 : 0.42)
                let gap = bounds.minX - previousDigit.bounds.maxX
                guard bounds.midX > previousDigit.bounds.midX, gap <= maxGap else { return false }
            }
            previousDigit = (character, bounds)
        }
        return true
    }

    private struct TextBlock {
        let bounds: CGRect
        let strings: [String]
        var canStartNumber: Bool {
            strings.contains { text in
                guard let first = text.first else { return false }
                return first.isNumber || "+−-., ".contains(first)
            }
        }

        func hasSameLineNeighbor(_ neighbor: Self) -> Bool {
            let right = neighbor.bounds
            let gap = right.minX - bounds.maxX
            let overlap = min(bounds.maxY, right.maxY) - max(bounds.minY, right.minY)
            return gap >= -0.005 && right.midX > bounds.midX && gap <= bounds.height
                && overlap >= min(bounds.height, right.height) * 0.5
        }
    }
}
