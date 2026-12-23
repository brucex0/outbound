import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import Outbound

struct WeighInTests {
    @Test func readsOnlyPairedSupportedWeightUnits() {
        #expect(ScaleReading.parse("72,4 KG") == .init(grams: 72_400, unit: .kilograms))
        #expect(ScaleReading.parse("150.5 lb") == .init(grams: 68_266, unit: .pounds))
        #expect(ScaleReading.parse("150 lbs") == .init(grams: 68_039, unit: .pounds))
        for text in ["72.4", "72.4 oz", "72 4 kg", "72..4 kg", "72.400 kg", "1,000 kg", "-72.4 kg", "72.4 kg 160 lb"] {
            #expect(ScaleReading.parse(text) == nil, "\(text)")
        }
    }

    @Test func rejectsCompetingUnitsAndDecimallyAmbiguousOCR() {
        let reading = ScaleReading(grams: 72_400, unit: .kilograms)
        #expect(ScaleReading.unambiguous([["72.4 kg", "72,4 KG"], ["battery low"]]) == reading)
        #expect(ScaleReading.unambiguous([["72.4 kg", "724 kg"]]) == nil)
        #expect(ScaleReading.unambiguous([["72.4", "72.4 kg"]]) == nil)
        #expect(ScaleReading.unambiguous([["72.4 kg"], ["159.6 lb"]]) == nil)
        #expect(ScaleReading.unambiguous([["72.4 kg"], ["1.234 kg"]]) == nil)
    }

    @Test func visionRejectsSeparatedDigitsAndDoesNotGuessTheUnit() throws {
        #expect(try scaleEvidence("724 kg").suggestion == .reading(.init(grams: 724_000, unit: .kilograms)))
        #expect(try scaleEvidence("72.4 kg").suggestion == .reading(.init(grams: 72_400, unit: .kilograms)))
        #expect(try scaleEvidence("72 4 kg").suggestion == nil)
        #expect(try scaleEvidence("72.4").suggestion == .needsUnit(72.4))
    }

    @Test func modelCannotOverrideConflictingScaleEvidence() throws {
        let missing = ScaleOCREvidence(suggestion: nil, isAmbiguous: false, promptContext: "")
        #expect(missing.validate(72.4, unit: "kg") == .needsUnit(72.4))

        let unitless = try scaleEvidence("72.4")
        #expect(unitless.validate(72.4, unit: "kg") == .needsUnit(72.4))
        #expect(unitless.validate(724, unit: "kg") == nil)

        let paired = try scaleEvidence("72.4 kg")
        #expect(paired.validate(72.4, unit: "lb") == nil)
        #expect(paired.validate(72.4, unit: "kg") == .reading(.init(grams: 72_400, unit: .kilograms)))

        let separated = try scaleEvidence("72 4 kg")
        #expect(separated.validate(724, unit: "kg") == nil)
    }

    @Test func cloudScaleContractPreservesUnknownUnits() throws {
        func decode(_ weight: String) throws -> ScaleScanResponse {
            let response = """
            {"contractVersion":"scale-scan-v1","requestId":"fixture","type":"body_scale","weight":\(weight),"warnings":[]}
            """
            return try JSONDecoder().decode(ScaleScanResponse.self, from: Data(response.utf8))
        }
        let read = try decode(#"{"value":150.5,"unit":"lb","state":"read"}"#)
        #expect(read.suggestion == .reading(.init(grams: 68_266, unit: .pounds)))
        #expect(try decode(#"{"value":72.4,"unit":null,"state":"needs_review"}"#).suggestion == .needsUnit(72.4))
        #expect(try decode(#"{"value":72.4,"unit":"kg","state":"missing"}"#).suggestion == nil)
        #expect(try decode(#"{"value":1001,"unit":"kg","state":"read"}"#).suggestion == nil)
    }

    private func scaleEvidence(_ text: String) throws -> ScaleOCREvidence {
        try ScaleOCREvidence.recognize(DisplayOCR.image(scaleDisplay(text)))
    }

    private func scaleDisplay(_ text: String) throws -> Data {
        let width = 800
        let height = 260
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Menlo-Regular" as CFString, 128, nil)
        let styled = NSAttributedString(string: text, attributes: [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ])
        let line = CTLineCreateWithAttributedString(styled)
        let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: (Double(width) - lineWidth) / 2, y: 80)
        CTLineDraw(line, context)
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test func localizesManualInputAndRoundTripsCanonicalGrams() {
        let english = Locale(identifier: "en_US")
        let german = Locale(identifier: "de_DE")
        #expect(WeighInUnit.pounds.parse("150.5", locale: english) == 68_266)
        #expect(WeighInUnit.pounds.number(grams: 68_266, locale: english) == "150.5")
        #expect(WeighInUnit.kilograms.parse("72,4", locale: german) == 72_400)
        #expect(WeighInUnit.kilograms.parse("72.4", locale: german) == nil)
        #expect(WeighInUnit.kilograms.parse("1,000.5", locale: english) == nil)
        #expect(WeighInUnit.kilograms.parse("0", locale: english) == nil)
        #expect(WeighInUnit.kilograms.parse("1000.001", locale: english) == nil)
        for unit in WeighInUnit.allCases {
            for grams in [1, 2, 68_265, 75_501, 1_000_000] {
                #expect(unit.parse(unit.number(grams: grams, locale: german), locale: german) == grams)
            }
        }
    }

    #if canImport(UIKit)
    @Test @MainActor func changingTheUnitPreservesTypedNumbersAndConvertsSavedMass() throws {
        let date = try #require(WeighInDay(label: "2026-12-21"))
        let store = WeighInStore(account: .init(owner: "account:fixture", epoch: 0))
        let manual = WeighInEditorModel(store: store, entry: nil, today: date, preferredUnit: .kilograms)
        manual.editText("180")
        manual.selectUnit(.pounds)
        #expect(manual.text == "180")
        #expect(manual.grams == 81_647)

        let existing = WeighIn(id: UUID(), measuredOn: date, weightGrams: 81_647, revision: 1, hasPhoto: false)
        let edit = WeighInEditorModel(store: store, entry: existing, today: date, preferredUnit: .kilograms)
        edit.selectUnit(.pounds)
        #expect(edit.grams == existing.weightGrams)

        manual.acceptReading(.reading(.init(grams: 80_000, unit: .kilograms)))
        #expect(manual.unit == .kilograms)
        #expect(manual.grams == 80_000)

        manual.acceptReading(.needsUnit(180))
        #expect(manual.unit == .pounds)
        #expect(manual.grams == 81_647)
        #expect(manual.needsScaleUnitReview)
        manual.editText("180.5")
        #expect(manual.needsScaleUnitReview)
        manual.editText("180")
        manual.selectUnit(.kilograms)
        #expect(manual.grams == 180_000)
        #expect(!manual.needsScaleUnitReview)
        manual.selectUnit(.pounds)
        #expect(manual.text == "180")
        #expect(manual.grams == 81_647)
    }

    @Test @MainActor func explicitWeighInUnitIsStoredPerAccount() throws {
        let suite = "weigh-in-unit-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = WeighInUnitPreference(owner: "account:first", defaults: defaults)
        #expect(preference.unit == nil)
        preference.unit = .pounds
        let reopened = WeighInUnitPreference(owner: "account:first", defaults: defaults)
        let otherAccount = WeighInUnitPreference(owner: "account:second", defaults: defaults)
        #expect(reopened.unit == .pounds)
        #expect(otherAccount.unit == nil)
    }
    #endif

    @Test func dayLabelsAndMondayAveragesSurviveTravelAndDST() throws {
        let instant = try #require(ISO8601DateFormatter().date(from: "2026-03-09T06:30:00Z"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let accountDay = WeighInDay(instant, in: losAngeles)
        #expect(accountDay.label == "2026-03-08")
        #expect(WeighInDay(instant, in: tokyo).label == "2026-03-09")
        #expect(WeighInDay(accountDay.date) == accountDay)
        #expect(accountDay.adding(days: 1).label == "2026-03-09")
        #expect(WeighInDay(label: "2026-02-29") == nil)
        #expect(WeighInDay(label: "2026-02-3") == nil)
        let priorMonday = try #require(WeighInDay(label: "2026-03-02"))
        let readings = [
            WeighIn(id: UUID(), measuredOn: accountDay, weightGrams: 74_000, revision: 1, hasPhoto: false),
            WeighIn(id: UUID(), measuredOn: priorMonday, weightGrams: 72_000, revision: 1, hasPhoto: false),
            WeighIn(id: UUID(), measuredOn: accountDay.adding(days: 1), weightGrams: 71_000, revision: 1, hasPhoto: false)
        ]
        let averages = WeighIn.weeklyAverages(readings)
        #expect(averages.count == 1)
        #expect(averages.first?.monday == priorMonday.date)
        #expect(averages.first?.grams == 73_000)
    }

    @Test func photoWriteDistinguishesKeepRemoveAndReplace() throws {
        let date = try #require(WeighInDay(label: "2026-12-19"))
        func body(_ change: WeighInPhotoChange, id: UUID? = nil) throws -> [String: Any] {
            let payload = WeighInWrite(id: id, measuredOn: date, weightGrams: 75_500, photo: change)
            let data = try JSONEncoder().encode(payload)
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let id = UUID()
        let create = try body(.unchanged, id: id)
        #expect(create["id"] as? String == id.uuidString.lowercased())
        #expect(create["measuredOn"] as? String == "2026-12-19")
        #expect(create["weightGrams"] as? Int == 75_500)
        #expect(create["photoUploadId"] == nil)
        let remove = try body(.remove)
        #expect(remove["id"] == nil)
        #expect(remove["photoUploadId"] is NSNull)
        #expect(try body(.attach("staged"))["photoUploadId"] as? String == "staged")
    }
}
