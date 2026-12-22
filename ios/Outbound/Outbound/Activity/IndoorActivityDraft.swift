import Combine
import CoreLocation
import Foundation

/// Private session-time location. Never a route point or shared/exported geometry.
nonisolated struct IndoorWorkoutLocation: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double
    let horizontalAccuracy: Double
    let capturedAt: Date
    init(_ location: CLLocation) {
        latitude = location.coordinate.latitude; longitude = location.coordinate.longitude
        horizontalAccuracy = location.horizontalAccuracy; capturedAt = location.timestamp
    }
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var mapSpanMeters: Double { max(350, min(2000, horizontalAccuracy * 4)) }
}

nonisolated struct IndoorMetricCorrection: Codable, Hashable {
    enum Source: String, Codable { case manual, equipmentScan, onDeviceScan }
    let value: Double
    let source: Source
    let editedAt: Date
}
nonisolated struct IndoorCorrectedTotals: Codable, Hashable {
    var distance: IndoorMetricCorrection?
    var duration: IndoorMetricCorrection?
    var calories: IndoorMetricCorrection?
    var elevation: IndoorMetricCorrection?
    var originalElevationGainM: Double?
    var originalDistanceM: Double?
    var originalDurationSecs: Int?
    var originalEnergyKilocalories: Int?
    var editedFields: [String] {
        [(distance != nil ? "distance" : nil), (duration != nil ? "duration" : nil), (calories != nil ? "calories" : nil), (elevation != nil ? "elevation" : nil)].compactMap { $0 }
    }
}

@MainActor final class IndoorActivityDraft: ObservableObject {
    @Published private(set) var corrections = IndoorCorrectedTotals()
    @Published private(set) var originalSummary: ActivitySummary?
    @Published var equipmentPhoto: MeasurementPhoto?
    var isIndoor = false
    var measuredEnergy: Int?
    private var activityID: UUID?
    func configure(id: UUID, summary: ActivitySummary, isIndoor: Bool) {
        if activityID != id {
            corrections = IndoorCorrectedTotals()
            equipmentPhoto = nil
            activityID = id
        }
        self.isIndoor = isIndoor
        originalSummary = summary
    }
    func edit(distanceM: Double? = nil, durationSecs: Double? = nil, calories: Double? = nil, elevationGainM: Double? = nil, source: IndoorMetricCorrection.Source) {
        guard isIndoor, let originalSummary else { return }
        if corrections.originalDistanceM == nil {
            corrections.originalElevationGainM = originalSummary.elevationGainM
            corrections.originalDistanceM = originalSummary.distanceM
            corrections.originalDurationSecs = originalSummary.durationSecs
            corrections.originalEnergyKilocalories = measuredEnergy
        }
        let now = Date()
        if let distanceM, distanceM.isFinite, (0...500000).contains(distanceM) { corrections.distance = .init(value: distanceM, source: source, editedAt: now) }
        if let durationSecs, durationSecs.isFinite, (1...86400).contains(durationSecs) { corrections.duration = .init(value: durationSecs.rounded(), source: source, editedAt: now) }
        if let elevationGainM, elevationGainM.isFinite, (0...100000).contains(elevationGainM) { corrections.elevation = .init(value: elevationGainM, source: .manual, editedAt: now) }
        if let calories, calories.isFinite, (0...20000).contains(calories) { corrections.calories = .init(value: calories.rounded(), source: source, editedAt: now) }
    }
    func effectiveSummary(_ raw: ActivitySummary, type: ActivityType) -> ActivitySummary {
        guard isIndoor else { return raw }
        let distance = corrections.distance?.value ?? raw.distanceM
        let duration = corrections.duration.map { Int($0.value) } ?? raw.durationSecs
        return ActivitySummary(startedAt: raw.startedAt, endedAt: raw.endedAt, durationSecs: duration, distanceM: distance,
            avgPace: type.plausibleAveragePace(durationSeconds: Double(duration), distanceMeters: distance),
            elevationGainM: corrections.elevation?.value ?? raw.elevationGainM, elevationMetadata: raw.elevationMetadata, originalElevationRoute: raw.originalElevationRoute,
            walkingStepCount: raw.walkingStepCount, cadence: raw.cadence, healthMetrics: raw.healthMetrics, heartRateZones: raw.heartRateZones,
            sessionMetadata: raw.sessionMetadata, routeGuidance: nil, trackPoints: [], trackSegmentStartIndices: [])
    }
    /// Preview badges were earned against the recorded draft. Suppress them after
    /// a total correction; the coordinator recomputes against canonical facts at Save.
    func reviewRecognitions(_ original: [RecognitionPreview]) -> [RecognitionPreview] {
        corrections.distance == nil && corrections.duration == nil && corrections.elevation == nil ? original : []
    }
    func energy(summary: ActivitySummary, type: ActivityType, weight: Double?) -> Int? {
        corrections.calories.map { Int($0.value) } ?? measuredEnergy
            ?? WorkoutCalorieEstimator.estimate(for: summary, activityType: type, weightKilograms: weight).kilocalories
    }
}
