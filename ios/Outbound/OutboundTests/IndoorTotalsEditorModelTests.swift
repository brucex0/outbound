import Foundation
import Testing
@testable import Outbound

@MainActor struct IndoorTotalsEditorModelTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private var summary: ActivitySummary {
        ActivitySummary(startedAt: start, endedAt: start.addingTimeInterval(1_800), durationSecs: 1_800,
                        distanceM: 5_000.123, avgPace: 360, elevationGainM: 10, trackPoints: [])
    }

    @Test func unknownDistanceCanBeAppliedWithAppDefault() {
        let editor = IndoorTotalsEditorModel(summary: summary, energy: nil, unitSystem: .imperial)
        editor.beginAttempt()
        editor.accept(scan(distance: 6.25, unit: nil), source: .onDevice)

        #expect(editor.unit == .miles)
        #expect(editor.distanceUnitNeedsReview)
        #expect(editor.valid)
        let draft = makeDraft()
        #expect(draft.corrections.distance == nil)
        editor.apply(to: draft)
        #expect(draft.corrections.distance?.value == 6.25 * 1609.344)
        #expect(draft.corrections.distance?.source == .onDeviceScan)
    }

    @Test func unknownDistanceUnitChangesPreserveTheOriginalNumber() {
        let editor = IndoorTotalsEditorModel(summary: summary, energy: nil, unitSystem: .imperial, preferredDistanceUnit: .meters)
        let reading = 6.25123456
        editor.beginAttempt()
        editor.accept(scan(distance: reading, unit: nil), source: .cloud)
        let originalText = editor.distance

        #expect(editor.unit == .meters)
        editor.editUnit(.miles)
        #expect(editor.distance == originalText)
        #expect(editor.previewDistanceMeters == reading * 1609.344)
        editor.editUnit(.kilometers)
        #expect(editor.distance == originalText)
        #expect(editor.previewDistanceMeters == reading * 1000)
        let draft = makeDraft()
        editor.apply(to: draft)
        #expect(draft.corrections.distance?.value == reading * 1000)
        #expect(draft.corrections.distance?.source == .equipmentScan)
    }

    @Test func editingUnitlessDistanceKeepsItsDigitsAndUnitReview() {
        let editor = IndoorTotalsEditorModel(summary: summary, energy: nil, unitSystem: .imperial)
        editor.beginAttempt()
        editor.accept(scan(distance: 4, unit: nil), source: .onDevice)
        editor.editDistance("")
        #expect(!editor.valid)
        #expect(editor.distanceUnitNeedsReview)
        editor.editDistance("5")
        editor.editUnit(.kilometers)
        #expect(editor.distanceUnitNeedsReview)
        #expect(editor.distance == "5")
        let draft = makeDraft()
        editor.apply(to: draft)
        #expect(draft.corrections.distance?.value == 5_000)
        #expect(draft.corrections.distance?.source == .manual)
    }

    @Test func recognizedAndSavedDistancesRetainCanonicalMetersWhenChangingUnits() {
        let editor = IndoorTotalsEditorModel(summary: summary, energy: nil, unitSystem: .imperial, preferredDistanceUnit: .meters)
        editor.editUnit(.miles)
        editor.editUnit(.kilometers)
        let draft = makeDraft()
        editor.apply(to: draft)
        #expect(draft.corrections.distance == nil)

        editor.reset(summary: summary, energy: nil, unitSystem: .imperial, preferredDistanceUnit: .meters)
        editor.beginAttempt()
        let reading = 1.234567
        editor.accept(scan(distance: reading, unit: "mi"), source: .onDevice)
        #expect(editor.unit == .miles)
        #expect(!editor.distanceUnitNeedsReview)
        editor.editUnit(.kilometers)
        editor.editUnit(.meters)
        editor.apply(to: draft)
        #expect(draft.corrections.distance?.value == reading * 1609.344)
        #expect(draft.corrections.distance?.source == .onDeviceScan)
    }

    private func makeDraft() -> IndoorActivityDraft {
        let draft = IndoorActivityDraft()
        draft.configure(id: UUID(), summary: summary, isIndoor: true)
        return draft
    }

    private func scan(distance: Double, unit: String?) -> EquipmentScanResponse {
        .extracted(distance: distance, unit: unit, elapsed: nil, calories: nil, type: .treadmill)
    }
}
