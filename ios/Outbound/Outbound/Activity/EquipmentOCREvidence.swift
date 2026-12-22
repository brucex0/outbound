import CoreGraphics
import Foundation
import ImageIO
import Vision

nonisolated enum DisplayOCR {
    static func image(_ jpeg: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw EquipmentScanFailure.invalidImage }
        return image
    }

    static func recognize(_ image: CGImage, level: VNRequestTextRecognitionLevel = .accurate) throws -> [VNRecognizedTextObservation] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        return request.results ?? []
    }
}

/// OCR supplies independent evidence, never guessed corrections. Coordinates are
/// used only to associate a value with its nearest visible equipment label.
nonisolated struct EquipmentOCREvidence: Codable, Sendable {
    struct Token: Codable, Sendable {
        let text: String
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }
    enum Metric: String, Codable, Sendable { case distance, elapsed, calories, excluded }
    struct Readout: Codable, Sendable { let metric: Metric; let label: String; let token: Token }
    let tokens: [Token]
    let readouts: [Readout]

    static func recognize(_ image: CGImage) throws -> Self {
        let tokens = try DisplayOCR.recognize(image).prefix(80).compactMap { observation -> Token? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = String(candidate.string.prefix(80))
            let box = observation.boundingBox
            return Token(text: text, x: box.minX, y: box.minY, width: box.width, height: box.height)
        }
        let labels = tokens.enumerated().compactMap { index, token -> (Int, Metric)? in
            classify(token.text).map { (index, $0) }
        }
        var readouts: [Readout] = []
        for (index, token) in tokens.enumerated() where token.text.contains(where: \.isNumber) {
            let candidates = labels.compactMap { labelIndex, metric -> (Double, Int, Metric)? in
                let label = tokens[labelIndex]
                let dx = max(0, max(label.rect.minX - token.rect.maxX, token.rect.minX - label.rect.maxX))
                let dy = max(0, max(label.rect.minY - token.rect.maxY, token.rect.minY - label.rect.maxY))
                guard dx <= 0.12, dy <= 0.10 else { return nil }
                let score = labelIndex == index ? 0 : dx * 2 + dy + abs(label.rect.midX - token.rect.midX) * 0.15
                return (score, labelIndex, metric)
            }.sorted { $0.0 < $1.0 }
            guard let best = candidates.first, best.0 < 0.14,
                  candidates.count == 1 || candidates[1].0 - best.0 > 0.008,
                  best.2 != .excluded else { continue }
            readouts.append(Readout(metric: best.2, label: tokens[best.1].text, token: token))
        }
        return Self(tokens: tokens, readouts: Array(readouts.prefix(12)))
    }

    private static func classify(_ text: String) -> Metric? {
        let letters = text.uppercased().filter(\.isLetter)
        if ["PACE", "SPEED", "REMAIN", "TARGET", "GOAL", "HEARTRATE", "INCLINE", "RESISTANCE"].contains(where: letters.contains) { return .excluded }
        if letters.contains("DISTANCE") { return .distance }
        if letters.contains("CALORIE") || letters == "KCAL" { return .calories }
        if letters.contains("ELAPSED") || letters == "TIME" || letters.contains("TOTALTIME") || letters.contains("WORKOUTTIME") { return .elapsed }
        return nil
    }

    var promptContext: String {
        readouts.map { "\($0.metric.rawValue) label=\($0.label); visible text=\($0.token.text)" }.joined(separator: "\n")
    }
    func supports(_ value: Double?, metric: Metric) -> Bool {
        guard let value else { return false }
        return readouts.filter { $0.metric == metric }.contains { readout in
            guard !readout.token.text.contains(":") else { return false }
            return matches(#"(?<![0-9.,])[0-9]+(?:[.,][0-9]+)?(?![0-9.,])"#, in: readout.token.text)
                .compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
                .contains { abs($0 - value) < 0.000001 }
        }
    }
    func supportsElapsed(_ elapsed: String?) -> Bool {
        guard let elapsed else { return false }
        return readouts.filter { $0.metric == .elapsed }.contains { readout in
            matches(#"(?<![0-9:])[0-9]{1,3}:[0-9]{2}(?::[0-9]{2})?(?![0-9:])"#, in: readout.token.text).contains(elapsed)
        }
    }
    func verifiedDistanceUnit(_ proposed: String?) -> String? {
        guard let proposed else { return nil }
        // A lone OCR 'm'/'ml' commonly confuses the small miles glyph. Never
        // expand those tokens to miles, or claim meters without the full word.
        let pattern: String
        switch proposed {
        case "km": pattern = #"(?i)(?<![a-z])(?:km|kilometers?|kilometres?)(?![a-z])"#
        case "mi": pattern = #"(?i)(?<![a-z])(?:mi|miles?)(?![a-z])"#
        case "m": pattern = #"(?i)(?<![a-z])(?:meters?|metres?)(?![a-z])"#
        default: return nil
        }
        return readouts.filter { $0.metric == .distance }.contains { !matches(pattern, in: $0.token.text).isEmpty } ? proposed : nil
    }
    private func matches(_ pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { result in
            Range(result.range, in: text).map { String(text[$0]) }
        }
    }
}

#if DEBUG
nonisolated struct LocalEquipmentScanAudit: Codable, Sendable {
    struct RawModel: Codable, Sendable {
        let distance: Double?
        let unit: String?
        let elapsed: String?
        let calories: Double?
    }
    let evidence: EquipmentOCREvidence
    let rawModel: RawModel
    let validated: EquipmentScanResponse
}
#endif
