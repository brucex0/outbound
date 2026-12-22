import Combine
import Foundation

/// One temporary editor. Only confirmation changes the authoritative activity draft.
@MainActor final class IndoorTotalsEditorModel: ObservableObject {
    @Published private(set) var distance: String
    @Published private(set) var duration: String
    @Published private(set) var calories: String
    @Published private(set) var elevation: String
    private var elevationFactor: Double
    private var originalElevation: Double
    private var initialElevationText: String
    private var elevationEdited = false
    @Published private(set) var distanceNeedsReview = false
    @Published private(set) var durationNeedsReview = false
    @Published private(set) var caloriesNeedsReview = false
    @Published private(set) var unit: String
    private let account = ActivityAccountBoundary.current
    private var initialDistanceText: String
    private var initialUnit: String
    private var originalDistance: Double
    private var originalDuration: Double
    private var originalCalories: Double?
    private var distanceMeters: Double?
    private var distanceSource: IndoorMetricCorrection.Source?
    private var durationSource: IndoorMetricCorrection.Source?
    private var caloriesSource: IndoorMetricCorrection.Source?
    private var manuallyEditedFields = [false, false, false]
    private var revisions = [0, 0, 0]
    private var attemptRevisions = [0, 0, 0]

    init(summary: ActivitySummary, energy: Int?, unitSystem: MeasurementUnitSystem) {
        let elevationFactor = unitSystem == .imperial ? 0.3048 : 1
        self.elevationFactor = elevationFactor
        originalElevation = summary.elevationGainM
        let elevationText = Self.formatted(summary.elevationGainM / elevationFactor)
        elevation = elevationText; initialElevationText = elevationText
        let unit = unitSystem == .imperial ? "mi" : "km"
        self.unit = unit
        originalDistance = summary.distanceM; distanceMeters = summary.distanceM
        originalDuration = Double(summary.durationSecs); originalCalories = energy.map(Double.init)
        let distanceText = Self.formatted(summary.distanceM / Self.factor(unit))
        distance = distanceText; initialDistanceText = distanceText; initialUnit = unit
        duration = Self.time(summary.durationSecs)
        calories = energy.map(String.init) ?? ""
    }
    func reset(summary: ActivitySummary, energy: Int?, unitSystem: MeasurementUnitSystem) {
        let fresh = IndoorTotalsEditorModel(summary: summary, energy: energy, unitSystem: unitSystem)
        elevationFactor = fresh.elevationFactor
        elevation = fresh.elevation; initialElevationText = fresh.initialElevationText; originalElevation = fresh.originalElevation; elevationEdited = false
        distance = fresh.distance; duration = fresh.duration; calories = fresh.calories; unit = fresh.unit
        initialDistanceText = fresh.initialDistanceText; initialUnit = fresh.initialUnit
        originalDistance = fresh.originalDistance; originalDuration = fresh.originalDuration; originalCalories = fresh.originalCalories
        distanceMeters = fresh.distanceMeters
        distanceSource = nil; durationSource = nil; caloriesSource = nil
        distanceNeedsReview = false; durationNeedsReview = false; caloriesNeedsReview = false
        manuallyEditedFields = [false, false, false]; revisions = [0, 0, 0]; attemptRevisions = [0, 0, 0]
    }
    var previewDistanceMeters: Double { distanceMeters ?? originalDistance }
    var previewDurationSeconds: Double { durationValue ?? originalDuration }
    func editDistance(_ text: String) {
        let previousText = distance
        let previousMeters = distanceMeters
        revisions[0] += 1; manuallyEditedFields[0] = true; distanceNeedsReview = false; distance = text; distanceSource = .manual
        if text == previousText { distanceMeters = previousMeters }
        else if text == initialDistanceText && unit == initialUnit { distanceMeters = originalDistance }
        else { distanceMeters = Self.number(text).flatMap { unit.isEmpty ? nil : $0 * Self.factor(unit) } }
    }
    func editDuration(_ text: String) { revisions[1] += 1; manuallyEditedFields[1] = true; durationNeedsReview = false; duration = text; durationSource = .manual }
    func editElevation(_ text: String) { elevation = text; elevationEdited = true }
    private var elevationMeters: Double? {
        elevation == initialElevationText ? originalElevation : Self.number(elevation).map { $0 * elevationFactor }
    }
    func editCalories(_ text: String) { revisions[2] += 1; manuallyEditedFields[2] = true; caloriesNeedsReview = false; calories = text; caloriesSource = .manual }
    func editUnit(_ value: String) {
        revisions[0] += 1; manuallyEditedFields[0] = true
        if let meters = distanceMeters, !unit.isEmpty {
            distance = Self.formatted(meters / Self.factor(value))
        } else {
            distanceMeters = Self.number(distance).map { $0 * Self.factor(value) }
        }
        unit = value
    }
    func beginAttempt() { attemptRevisions = revisions }
    func accept(_ response: EquipmentScanResponse, source: EquipmentScanSource?) {
        guard account == ActivityAccountBoundary.current else { return }
        let provenance: IndoorMetricCorrection.Source = source == .onDevice ? .onDeviceScan : .equipmentScan
        let metrics = response.metrics
        if !manuallyEditedFields[0], revisions[0] == attemptRevisions[0], metrics.distance.isAvailable, let value = metrics.distance.value, value <= 500000 {
            unit = ["km", "mi", "m"].contains(metrics.distance.unit ?? "") ? metrics.distance.unit! : ""
            distance = Self.formatted(value)
            distanceMeters = unit.isEmpty ? nil : value * Self.factor(unit)
            distanceSource = provenance; distanceNeedsReview = metrics.distance.state == "needs_review"
        }
        if !manuallyEditedFields[1], revisions[1] == attemptRevisions[1], metrics.duration.isAvailable, metrics.duration.unit == "s", let value = metrics.duration.value, (1...86400).contains(value) {
            duration = Self.time(Int(value.rounded())); durationSource = provenance; durationNeedsReview = metrics.duration.state == "needs_review"
        }
        if !manuallyEditedFields[2], revisions[2] == attemptRevisions[2], metrics.calories.isAvailable, metrics.calories.unit == "kcal", let value = metrics.calories.value, value <= 20000 {
            calories = Self.formatted(value.rounded()); caloriesSource = provenance; caloriesNeedsReview = metrics.calories.state == "needs_review"
        }
    }
    private var durationValue: Double? {
        let parts = duration.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let seconds = Double(parts.last!), let minutes = Double(parts[parts.count - 2]), seconds < 60,
              parts.count == 2 || minutes < 60 else { return nil }
        return (parts.count == 3 ? (Double(parts[0]) ?? 0) * 3600 : 0) + minutes * 60 + seconds
    }
    var isCurrentAccount: Bool { account == ActivityAccountBoundary.current }
    var valid: Bool {
        isCurrentAccount
            && (distanceSource == nil || (!unit.isEmpty && distanceMeters.map { $0.isFinite && (0...500000).contains($0) } == true))
            && (durationSource == nil || durationValue.map { $0.isFinite && (1...86400).contains($0) } == true)
            && (!elevationEdited || elevationMeters.map { $0.isFinite && (0...100000).contains($0) } == true)
            && (caloriesSource == nil || Self.number(calories).map { $0.isFinite && (0...20000).contains($0) } == true)
    }
    var elevationUnit: String { elevationFactor == 1 ? "m" : "ft" }
    var hasElevationChange: Bool { elevationEdited && elevationMeters.map { abs($0 - originalElevation) > 0.000001 } == true }
    private var changedDistance: Double? {
        distanceMeters.flatMap { abs($0 - originalDistance) > 0.000001 ? $0 : nil }
    }
    private var changedDuration: Double? {
        durationValue.map { $0.rounded() }.flatMap { $0 != originalDuration ? $0 : nil }
    }
    private var changedCalories: Double? {
        Self.number(calories).map { $0.rounded() }.flatMap { $0 != originalCalories ? $0 : nil }
    }
    var hasChanges: Bool {
        hasElevationChange || (distanceSource != nil && changedDistance != nil)
            || (durationSource != nil && changedDuration != nil)
            || (caloriesSource != nil && changedCalories != nil)
    }
    func apply(to draft: IndoorActivityDraft) {
        guard valid else { return }
        if hasElevationChange, let value = elevationMeters {
            draft.edit(elevationGainM: value, source: .manual)
        }
        if let source = distanceSource, let value = changedDistance {
            draft.edit(distanceM: value, source: source)
        }
        if let source = durationSource, let value = changedDuration {
            draft.edit(durationSecs: value, source: source)
        }
        if let source = caloriesSource, let value = changedCalories {
            draft.edit(calories: value, source: source)
        }
    }
    private static func factor(_ unit: String) -> Double { unit == "mi" ? 1609.344 : unit == "km" ? 1000 : 1 }
    private static func formatted(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
    private static func number(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = NumberFormatter(); formatter.locale = .current; formatter.numberStyle = .decimal
        // NumberFormatter accepts numeric prefixes. Require every character to belong to a number.
        let allowed = CharacterSet.decimalDigits.union(CharacterSet(charactersIn: (formatter.decimalSeparator ?? ".") + (formatter.groupingSeparator ?? ",") + "+-"))
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let normalized = text.replacingOccurrences(of: formatter.groupingSeparator ?? ",", with: "")
            .replacingOccurrences(of: formatter.decimalSeparator ?? ".", with: ".")
        guard Double(normalized) != nil else { return nil }
        return formatter.number(from: text)?.doubleValue
    }
    private static func time(_ seconds: Int) -> String {
        seconds < 3600 ? String(format: "%d:%02d", seconds / 60, seconds % 60)
            : String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}
