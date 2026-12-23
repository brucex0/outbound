import Testing
@testable import Outbound

@MainActor struct ManualWorkoutTotalsTests {
    @Test func scanPreservesSecondsAndMetersAcrossDisplayUnits() {
        var totals = ManualWorkoutTotals(draft: .init())
        let response = scan(distance: 1.234, unit: "mi", elapsed: "1:02:03", type: .stationaryBike)
        let meters = 1.234 * 1609.344

        let accepted = totals.acceptScan(response)
        #expect(accepted)
        #expect(totals.durationText == "1:02:03")
        #expect(totals.durationSeconds == 3723)
        #expect(totals.distanceMeters(in: .metric) == meters)
        #expect(totals.distanceMeters(in: .imperial) == meters)

        totals.editDistance(totals.distanceText(in: .metric), in: .metric)
        #expect(totals.distanceMeters(in: .metric) == meters)
        totals.editDistance("2,5", in: .metric)
        totals.editDuration("42")
        #expect(totals.distanceMeters(in: .metric) == 2500)
        #expect(totals.durationSeconds == 2520)
    }

    @Test func rejectsUnusableProviderResultsBeforeSelection() {
        let caloriesOnly = scan(distance: nil, unit: nil, elapsed: nil)
        let unitlessDistance = scan(distance: 6.25, unit: nil, elapsed: nil)
        let timeOnly = scan(distance: nil, unit: nil, elapsed: "32:10")
        let distanceOnly = scan(distance: 6.25, unit: "mi", elapsed: nil)

        #expect(caloriesOnly.hasReadableMetrics)
        #expect(unitlessDistance.hasReadableMetrics)
        #expect(!ManualWorkoutTotals.hasUsableMetrics(caloriesOnly))
        #expect(!ManualWorkoutTotals.hasUsableMetrics(unitlessDistance))
        #expect(ManualWorkoutTotals.hasUsableMetrics(timeOnly))
        #expect(ManualWorkoutTotals.hasUsableMetrics(distanceOnly))
    }

    @Test func missingOrAmbiguousMetricsLeaveOtherFieldsAlone() {
        var totals = ManualWorkoutTotals(draft: .init())
        let ambiguous = totals.acceptScan(scan(distance: 6.25, unit: nil, elapsed: nil))
        #expect(!ambiguous)
        #expect(totals.durationSeconds == 1800)
        #expect(totals.distanceText(in: .metric).isEmpty)

        let timeOnly = totals.acceptScan(scan(distance: 6.25, unit: nil, elapsed: "32:10"))
        #expect(timeOnly)
        #expect(totals.durationSeconds == 1930)
        #expect(totals.distanceText(in: .metric).isEmpty)

        let distanceOnly = totals.acceptScan(scan(distance: 3210, unit: "m", elapsed: nil))
        #expect(distanceOnly)
        #expect(totals.durationSeconds == 1930)
        #expect(totals.distanceMeters(in: .metric) == 3210)
    }

    @Test func explicitAndPrefilledValuesTakePrecedenceOverLaterScans() {
        var newWorkout = ManualWorkoutTotals(draft: .init())
        newWorkout.editDuration("30") // An explicit entry can equal the default.
        newWorkout.editDistance("", in: .metric) // A cleared distance is also a manual edit.
        let response = scan(distance: 6.25, unit: "km", elapsed: "32:10")
        let acceptedByNewWorkout = newWorkout.acceptScan(response)
        #expect(acceptedByNewWorkout)
        #expect(newWorkout.durationSeconds == 1800)
        #expect(newWorkout.distanceText(in: .metric).isEmpty)

        var prefilled = ManualWorkoutTotals(draft: .init(durationMinutes: 45, distanceMeters: 8000))
        let acceptedByPrefilled = prefilled.acceptScan(response)
        #expect(acceptedByPrefilled)
        #expect(prefilled.durationSeconds == 2700)
        #expect(prefilled.distanceMeters(in: .metric) == 8000)
    }

    @Test func durationKeepsWholeMinuteInputAndRejectsInvalidClockEdits() {
        var totals = ManualWorkoutTotals(draft: .init())
        #expect(!totals.usesClockDuration)
        #expect(totals.durationSeconds == 1800)
        let accepted = totals.acceptScan(scan(distance: nil, unit: nil, elapsed: "0:48"))
        #expect(accepted)
        #expect(totals.durationSeconds == 48)

        totals.editDuration("25:59")
        #expect(totals.durationSeconds == 1559)
        totals.editDuration("25:60")
        #expect(totals.durationSeconds == nil)
        totals.editDuration(String(Int.max))
        #expect(totals.durationSeconds == nil)
    }

    private func scan(distance: Double?, unit: String?, elapsed: String?, type: IndoorEquipmentType = .treadmill) -> EquipmentScanResponse {
        .extracted(distance: distance, unit: unit, elapsed: elapsed, calories: 321, type: type)
    }
}
