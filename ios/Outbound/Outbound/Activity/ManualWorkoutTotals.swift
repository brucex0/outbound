import Foundation

/// Temporary inputs for Add Workout. Equipment scan suggestions fill only fields the user has not entered.
struct ManualWorkoutTotals {
    private(set) var durationText: String
    private(set) var usesClockDuration = false
    private var hasManualDuration: Bool
    private let initialDistanceMeters: Double?
    private var manualDistanceText: String?
    private var scannedDistanceMeters: Double?

    init(draft: ManualWorkoutDraft) {
        durationText = String(draft.durationMinutes ?? 30)
        hasManualDuration = draft.durationMinutes != nil
        initialDistanceMeters = draft.distanceMeters
    }

    mutating func editDuration(_ text: String) {
        hasManualDuration = true
        durationText = text
    }

    mutating func editDistance(_ text: String, in unitSystem: MeasurementUnitSystem) {
        if text != distanceText(in: unitSystem) { scannedDistanceMeters = nil }
        manualDistanceText = text
    }

    var durationSeconds: Int? {
        if usesClockDuration, durationText.contains(":") {
            return Self.parseClock(durationText)
        }
        guard let minutes = Int(durationText), minutes > 0 else { return nil }
        let (seconds, overflow) = minutes.multipliedReportingOverflow(by: 60)
        return overflow ? nil : seconds
    }

    func distanceText(in unitSystem: MeasurementUnitSystem) -> String {
        if let scannedDistanceMeters {
            let distance = unitSystem.distanceValue(meters: scannedDistanceMeters)
            let fractionDigits = distance > 0 && distance < 0.01 ? 4 : 2
            return unitSystem.distanceValueString(meters: scannedDistanceMeters, fractionDigits: fractionDigits)
        }
        if let manualDistanceText { return manualDistanceText }
        guard let initialDistanceMeters, initialDistanceMeters > 0 else { return "" }
        return unitSystem.distanceValueString(meters: initialDistanceMeters, fractionDigits: 2)
    }

    func distanceMeters(in unitSystem: MeasurementUnitSystem) -> Double? {
        if let scannedDistanceMeters { return scannedDistanceMeters }
        let text = distanceText(in: unitSystem)
        if text.isEmpty { return 0 }
        guard let distance = Double(text.replacingOccurrences(of: ",", with: ".")) else { return nil }
        return max(0, unitSystem.distanceMeters(from: distance))
    }

    /// A provider can win the scan only if Add Workout can use at least one of its totals.
    static func hasUsableMetrics(_ response: EquipmentScanResponse) -> Bool {
        suggestions(from: response) != nil
    }

    /// Returns whether the read contained a usable duration or distance, even if manual input took precedence.
    mutating func acceptScan(_ response: EquipmentScanResponse) -> Bool {
        guard let (duration, distance) = Self.suggestions(from: response) else { return false }
        if !hasManualDuration, let duration {
            durationText = Self.clock(duration)
            usesClockDuration = true
        }
        if initialDistanceMeters == nil, manualDistanceText == nil, let distance {
            scannedDistanceMeters = distance
        }
        return true
    }

    private static func suggestions(from response: EquipmentScanResponse) -> (duration: Int?, distance: Double?)? {
        let duration = scannedDuration(response.metrics.duration)
        let distance = scannedDistance(response.metrics.distance)
        guard duration != nil || distance != nil else { return nil }
        return (duration, distance)
    }

    private static func scannedDuration(_ metric: EquipmentScanResponse.Metric) -> Int? {
        guard metric.state == "read", metric.unit == "s", let seconds = metric.value,
              (1...86400).contains(seconds) else { return nil }
        return Int(exactly: seconds)
    }

    private static func scannedDistance(_ metric: EquipmentScanResponse.Metric) -> Double? {
        guard metric.state == "read", let value = metric.value, let unit = metric.unit else { return nil }
        let meters: Double
        switch unit {
        case "km": meters = MeasurementUnitSystem.metric.distanceMeters(from: value)
        case "mi": meters = MeasurementUnitSystem.imperial.distanceMeters(from: value)
        case "m": meters = value
        default: return nil
        }
        return (0...500000).contains(meters) ? meters : nil
    }

    private static func clock(_ seconds: Int) -> String {
        if seconds < 3600 { return String(format: "%d:%02d", seconds / 60, seconds % 60) }
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    private static func parseClock(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == parts.count, let last = values.last, last < 60,
              values.count == 2 || values[1] < 60 else { return nil }
        var seconds = 0
        for value in values {
            let (shifted, multiplyOverflow) = seconds.multipliedReportingOverflow(by: 60)
            let (total, addOverflow) = shifted.addingReportingOverflow(value)
            guard !multiplyOverflow, !addOverflow else { return nil }
            seconds = total
        }
        return seconds > 0 ? seconds : nil
    }
}
