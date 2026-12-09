import Foundation
import CoreLocation

#if canImport(HealthKit)
import HealthKit
#endif

struct HealthAuthorizationSnapshot: Equatable {
    let isHealthDataAvailable: Bool
    let requestState: HealthAuthorizationRequestState
    let workoutShareState: HealthShareAuthorizationState
    let readDataTypeTitles: [String]

    static let unavailable = HealthAuthorizationSnapshot(
        isHealthDataAvailable: false,
        requestState: .unavailable,
        workoutShareState: .unknown,
        readDataTypeTitles: []
    )

    var statusTitle: String {
        guard isHealthDataAvailable else { return "Not available on this device" }

        switch workoutShareState {
        case .authorized:
            return "Write-back ready"
        case .denied:
            return "Access reviewed"
        case .notDetermined:
            return requestState == .reviewed ? "Access reviewed" : "Permission not requested"
        case .unknown:
            switch requestState {
            case .notRequested:
                return "Permission not requested"
            case .reviewed:
                return "Access reviewed"
            case .unknown:
                return "Available on this iPhone"
            case .unavailable:
                return "Not available on this device"
            }
        }
    }

    var statusDetail: String {
        guard isHealthDataAvailable else {
            return "Apple Health is only available on supported iPhone hardware."
        }

        switch workoutShareState {
        case .authorized:
            return "Plainstride can request workout write-back once HealthKit entitlements are enabled for this app."
        case .denied:
            return "Health permissions were previously reviewed. You can reopen the system sheet to adjust access."
        case .notDetermined:
            switch requestState {
            case .reviewed:
                return "The system has already reviewed this permission set for at least one type."
            case .notRequested, .unknown:
                return "Start with workouts, routes, heart rate, active energy, distance, and resting heart rate."
            case .unavailable:
                return "Apple Health is unavailable in the current environment."
            }
        case .unknown:
            switch requestState {
            case .notRequested:
                return "Start with workouts, routes, heart rate, active energy, distance, and resting heart rate."
            case .reviewed:
                return "Health permissions were previously reviewed for this app."
            case .unknown:
                return "This scaffold can request workout import and write-back access when the build is properly signed."
            case .unavailable:
                return "Apple Health is unavailable in the current environment."
            }
        }
    }
}

struct HealthPersonalizationData: Equatable {
    let dateOfBirth: Date?
    let biologicalSex: OnboardingBodySex
    let heightCentimeters: Double?
    let weightKilograms: Double?
    let recentWorkouts: [ImportedWorkout]
}

enum HealthAuthorizationRequestState: Equatable {
    case unknown
    case notRequested
    case reviewed
    case unavailable
}

enum HealthShareAuthorizationState: Equatable {
    case unknown
    case notDetermined
    case denied
    case authorized
}

protocol HealthKitServing {
    func currentAuthorizationSnapshot() -> HealthAuthorizationSnapshot
    func refreshAuthorizationSnapshot() async -> HealthAuthorizationSnapshot
    func requestAuthorization() async throws -> HealthAuthorizationSnapshot
    func fetchRecentWorkouts(limit: Int) async throws -> [ImportedWorkout]
    func fetchPersonalizationData(since: Date) async throws -> HealthPersonalizationData
    func saveWorkout(_ activity: SavedActivity, sport: SportType, energyKilocalories: Double?) async throws
}

enum HealthKitServiceError: LocalizedError {
    case unavailable
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Apple Health is not available on this device."
        case let .requestFailed(message):
            return message
        }
    }
}

struct HealthWorkoutDetails {
    let locations: [CLLocation]
    let health: ActivityHealthMetrics?
    let distanceMeters: Double?
    let segmentStarts: Set<Int>
    var route: SavedRoute? {
        locations.count > 1 ? SavedRoute(points: locations.enumerated().map {
            SavedRoutePoint(location: $0.element, startsNewSegment: segmentStarts.contains($0.offset))
        }) : nil
    }
    static let empty = HealthWorkoutDetails(locations: [], health: nil, distanceMeters: nil, segmentStarts: [])
}

struct HealthKitService: HealthKitServing {
#if canImport(HealthKit)
    private let healthStore = HKHealthStore()
#endif

    func currentAuthorizationSnapshot() -> HealthAuthorizationSnapshot {
        makeSnapshot(requestState: .unknown)
    }

    func refreshAuthorizationSnapshot() async -> HealthAuthorizationSnapshot {
#if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else {
            ActivityDiagnosticLog.notice(.healthKit, "Health authorization refresh skipped result=unavailable")
            return .unavailable
        }

        do {
            let requestStatus = try await fetchRequestStatus()
            ActivityDiagnosticLog.notice(.healthKit, "Health authorization refresh completed")
            return makeSnapshot(requestState: mapRequestStatus(requestStatus))
        } catch {
            ActivityDiagnosticLog.error(
                .healthKit,
                "Health authorization refresh failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            return makeSnapshot(requestState: .unknown)
        }
#else
        return .unavailable
#endif
    }

    func requestAuthorization() async throws -> HealthAuthorizationSnapshot {
#if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else {
            ActivityDiagnosticLog.notice(.healthKit, "Health authorization request skipped result=unavailable")
            throw HealthKitServiceError.unavailable
        }

        ActivityDiagnosticLog.notice(.healthKit, "Health authorization request started")
        do {
            try await requestAuthorizationInternal()
        } catch {
            ActivityDiagnosticLog.error(
                .healthKit,
                "Health authorization request failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            throw HealthKitServiceError.requestFailed(error.localizedDescription)
        }

        ActivityDiagnosticLog.notice(.healthKit, "Health authorization request completed")
        return await refreshAuthorizationSnapshot()
#else
        throw HealthKitServiceError.unavailable
#endif
    }

    func fetchRecentWorkouts(limit: Int) async throws -> [ImportedWorkout] {
#if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else {
            ActivityDiagnosticLog.notice(.healthKit, "Health workout fetch skipped result=unavailable")
            throw HealthKitServiceError.unavailable
        }

        ActivityDiagnosticLog.notice(.healthKit, "Health workout fetch started")
        do {
            let workouts = try await fetchRecentWorkoutsInternal(limit: limit)
            ActivityDiagnosticLog.notice(
                .healthKit,
                "Health workout fetch completed candidates=\(ActivityDiagnosticLog.countBucket(workouts.count))"
            )
            return workouts
        } catch {
            ActivityDiagnosticLog.error(
                .healthKit,
                "Health workout fetch failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            throw error
        }
#else
        throw HealthKitServiceError.unavailable
#endif
    }

    func fetchPersonalizationData(since: Date) async throws -> HealthPersonalizationData {
#if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthKitServiceError.unavailable
        }

        async let workouts = fetchRecentWorkoutsInternal(limit: 200, since: since)
        async let height = mostRecentQuantity(.height, unit: .meterUnit(with: .centi))
        async let weight = mostRecentQuantity(.bodyMass, unit: .gramUnit(with: .kilo))

        return HealthPersonalizationData(
            dateOfBirth: try? healthStore.dateOfBirthComponents().date,
            biologicalSex: biologicalSex(),
            heightCentimeters: try await height,
            weightKilograms: try await weight,
            recentWorkouts: try await workouts
        )
#else
        throw HealthKitServiceError.unavailable
#endif
    }

    func workoutDetails(id: String) async throws -> HealthWorkoutDetails {
#if canImport(HealthKit)
        guard let uuid = UUID(uuidString: id) else { return .empty }
        let workouts: [HKWorkout] = try await samples(type: .workoutType(), predicate: HKQuery.predicateForObject(with: uuid))
        guard let workout = workouts.first else { return .empty }
        let routes: [HKWorkoutRoute] = try await samples(type: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObjects(from: workout))
        var locations: [CLLocation] = []
        for route in routes {
            let points: [CLLocation] = try await withCheckedThrowingContinuation { continuation in
                var result: [CLLocation] = []
                healthStore.execute(HKWorkoutRouteQuery(route: route) { _, batch, done, error in
                    if let error { continuation.resume(throwing: error); return }
                    result.append(contentsOf: batch ?? [])
                    if done { continuation.resume(returning: result) }
                })
            }
            locations.append(contentsOf: points)
        }
        let type = HKQuantityType(.heartRate)
        let heart: [HKQuantitySample] = try await samples(type: type, predicate: HKQuery.predicateForObjects(from: workout))
        let values = heart.map { $0.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())) }
        let health = values.isEmpty ? nil : ActivityHealthMetrics(
            averageHeartRateBPM: Int((values.reduce(0, +) / Double(values.count)).rounded()),
            maxHeartRateBPM: values.max().map { Int($0.rounded()) }, heartRateSampleCount: values.count)
        let sorted = locations.sorted { $0.timestamp < $1.timestamp }
        let pauses = (workout.workoutEvents ?? []).filter { $0.type == .pause }.map { $0.dateInterval.start }
        let starts = Set(sorted.indices.filter { index in
            index == 0 || sorted[index].timestamp.timeIntervalSince(sorted[index - 1].timestamp) > 30 ||
                pauses.contains { $0 >= sorted[index - 1].timestamp && $0 < sorted[index].timestamp }
        })
        return HealthWorkoutDetails(locations: sorted, health: health,
            distanceMeters: workout.totalDistance?.doubleValue(for: .meter()), segmentStarts: starts)
#else
        return .empty
#endif
    }

#if canImport(HealthKit)
    private func samples<T: HKSample>(type: HKSampleType, predicate: NSPredicate) async throws -> [T] {
        try await withCheckedThrowingContinuation { continuation in
            healthStore.execute(HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples as? [T] ?? []) }
            })
        }
    }
#endif

    func saveWorkout(_ activity: SavedActivity, sport: SportType, energyKilocalories: Double?) async throws {
        guard ActivitySaveEligibility.evaluate(durationSecs: activity.durationSecs, distanceM: activity.distanceM) == .eligible else {
            ActivityDiagnosticLog.notice(.healthKit, "Health workout write-back skipped result=too_short")
            return
        }
#if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else {
            ActivityDiagnosticLog.notice(.healthKit, "Health workout write-back skipped result=unavailable")
            throw HealthKitServiceError.unavailable
        }

        guard healthStore.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
            ActivityDiagnosticLog.notice(.healthKit, "Health workout write-back skipped result=not_authorized")
            throw HealthKitServiceError.requestFailed("Apple Health workout write access has not been granted.")
        }

        ActivityDiagnosticLog.notice(
            .healthKit,
            "Health workout write-back started type=\(activity.activityType.rawValue) duration=\(ActivityDiagnosticLog.durationBucket(seconds: activity.durationSecs)) distance=\(ActivityDiagnosticLog.distanceBucket(meters: activity.distanceM)) route_points=\(ActivityDiagnosticLog.countBucket(activity.routePoints.count))"
        )
        do {
            try await saveWorkoutInternal(activity, sport: sport, energyKilocalories: energyKilocalories)
            ActivityDiagnosticLog.notice(.healthKit, "Health workout write-back completed")
        } catch {
            ActivityDiagnosticLog.error(
                .healthKit,
                "Health workout write-back failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            throw error
        }
#else
        throw HealthKitServiceError.unavailable
#endif
    }

    private func makeSnapshot(requestState: HealthAuthorizationRequestState) -> HealthAuthorizationSnapshot {
#if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }

        let workoutType = HKObjectType.workoutType()
        let workoutShareState = mapShareStatus(healthStore.authorizationStatus(for: workoutType))

        return HealthAuthorizationSnapshot(
            isHealthDataAvailable: true,
            requestState: requestState,
            workoutShareState: workoutShareState,
            readDataTypeTitles: readDataTypes.map(\.title)
        )
#else
        return .unavailable
#endif
    }
}

#if canImport(HealthKit)
private extension HealthKitService {
    var readDataTypes: [HealthReadableType] {
        var types: [HealthReadableType] = [
            HealthReadableType(title: String(localized: "library.workouts", defaultValue: "Workouts"), objectType: HKObjectType.workoutType()),
            HealthReadableType(title: "Workout routes", objectType: HKSeriesType.workoutRoute())
        ]

        let quantityIdentifiers: [(HKQuantityTypeIdentifier, String)] = [
            (.height, String(localized: "health.data.height", defaultValue: "Height")),
            (.bodyMass, String(localized: "health.data.weight", defaultValue: "Weight")),
            (.heartRate, "Heart rate"),
            (.activeEnergyBurned, "Active energy"),
            (.distanceWalkingRunning, "Running distance"),
            (.restingHeartRate, "Resting heart rate")
        ]

        for (identifier, title) in quantityIdentifiers {
            if let objectType = HKObjectType.quantityType(forIdentifier: identifier) {
                types.append(HealthReadableType(title: title, objectType: objectType))
            }
        }

        if let dateOfBirth = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) {
            types.append(HealthReadableType(title: String(localized: "health.data.date_of_birth", defaultValue: "Date of birth"), objectType: dateOfBirth))
        }
        if let biologicalSex = HKObjectType.characteristicType(forIdentifier: .biologicalSex) {
            types.append(HealthReadableType(title: String(localized: "health.data.biological_sex", defaultValue: "Biological sex"), objectType: biologicalSex))
        }

        return types
    }

    var shareTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute()
        ]

        let distanceIdentifiers: [HKQuantityTypeIdentifier] = [
            .distanceWalkingRunning,
            .distanceCycling,
            .distanceSwimming,
        ]
        for identifier in distanceIdentifiers {
            if let distanceType = HKQuantityType.quantityType(forIdentifier: identifier) {
                types.insert(distanceType)
            }
        }
        if let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            types.insert(energyType)
        }
        return types
    }

    var readTypes: Set<HKObjectType> {
        Set(readDataTypes.map(\.objectType))
    }

    func fetchRequestStatus() async throws -> HKAuthorizationRequestStatus {
        try await withCheckedThrowingContinuation { continuation in
            healthStore.getRequestStatusForAuthorization(toShare: shareTypes, read: readTypes) { status, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: status)
                }
            }
        }
    }

    func requestAuthorizationInternal() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            healthStore.requestAuthorization(toShare: shareTypes, read: readTypes) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: HealthKitServiceError.requestFailed("Apple Health access was not granted."))
                }
            }
        }
    }

    func fetchRecentWorkoutsInternal(limit: Int, since: Date? = nil) async throws -> [ImportedWorkout] {
        try await withCheckedThrowingContinuation { continuation in
            let sortDescriptors = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            let predicate = since.map {
                HKQuery.predicateForSamples(withStart: $0, end: nil, options: .strictEndDate)
            }
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: limit,
                sortDescriptors: sortDescriptors
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                let workouts: [ImportedWorkout] = (samples as? [HKWorkout] ?? [])
                    .filter { !isOutboundWorkout($0) || $0.metadata?["ai.plainstride.session_uuid"] != nil }
                    .compactMap { workout -> ImportedWorkout? in
                        guard let activityType = workout.workoutActivityType.outboundActivityType else { return nil }
                        return ImportedWorkout(
                        id: workout.uuid.uuidString,
                        activityName: workout.workoutActivityType.displayName,
                        sourceName: workout.sourceRevision.source.name,
                        startedAt: workout.startDate,
                        endedAt: workout.endDate,
                        durationSeconds: Int(workout.duration.rounded()),
                        distanceMeters: workout.totalDistance?.doubleValue(for: .meter()),
                        energyBurnedKilocalories: energyBurnedKilocalories(for: workout),
                        activityType: activityType,
                        plainstrideSessionUUID: (workout.metadata?["ai.plainstride.session_uuid"] as? String).flatMap(UUID.init(uuidString:)),
                        sourceBundleIdentifier: workout.sourceRevision.source.bundleIdentifier
                        )
                    }

                continuation.resume(returning: workouts)
            }

            healthStore.execute(query)
        }
    }


    func mostRecentQuantity(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: nil,
                limit: 1,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    let value = (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit)
                    continuation.resume(returning: value)
                }
            }
            healthStore.execute(query)
        }
    }

    func biologicalSex() -> OnboardingBodySex {
        guard let value = try? healthStore.biologicalSex().biologicalSex else { return .notSpecified }
        switch value {
        case .female: return .female
        case .male: return .male
        default: return .notSpecified
        }
    }

    func isOutboundWorkout(_ workout: HKWorkout) -> Bool {
        if workout.metadata?["ai.plainstride.session_uuid"] != nil
            || workout.sourceRevision.source.bundleIdentifier == "plainstride.watchapp" {
            return true
        }
        if workout.metadata?[HKMetadataKeyExternalUUID] != nil,
           workout.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier {
            return true
        }
        return workout.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    func saveWorkoutInternal(
        _ activity: SavedActivity,
        sport _: SportType,
        energyKilocalories: Double?
    ) async throws {
        let metadata: [String: Any] = [
            HKMetadataKeyExternalUUID: activity.id.uuidString,
            HKMetadataKeyIndoorWorkout: activity.indoor?.isIndoor ?? false,
            "com.plainstride.outbound.activity-title": activity.title,
            "com.plainstride.outbound.source": activity.source.displayName
        ]
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = switch activity.activityType {
        case .running: .running
        case .cycling: .cycling
        case .walking: .walking
        case .hiking: .hiking
        case .swimming: .swimming
        case .strengthTraining: .functionalStrengthTraining
        case .mobility: .flexibility
        }
        configuration.locationType = activity.indoor?.isIndoor == true ? .indoor : .outdoor
        var samples: [HKSample] = []
        let distanceIdentifier: HKQuantityTypeIdentifier = switch activity.activityType {
        case .cycling: .distanceCycling
        case .swimming: .distanceSwimming
        case .running, .walking, .hiking, .strengthTraining, .mobility: .distanceWalkingRunning
        }
        if activity.distanceM > 0,
           let distanceType = HKQuantityType.quantityType(forIdentifier: distanceIdentifier) {
            samples.append(HKQuantitySample(
                type: distanceType,
                quantity: HKQuantity(unit: .meter(), doubleValue: activity.distanceM),
                start: activity.startedAt,
                end: activity.endedAt
            ))
        }
        if let energyKilocalories,
           energyKilocalories > 0,
           let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            samples.append(HKQuantitySample(
                type: energyType,
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: energyKilocalories),
                start: activity.startedAt,
                end: activity.endedAt
            ))
        }
        if activity.indoor?.isIndoor == true, activity.indoor?.correctedTotals?.duration != nil {
            // Builder derives duration from timestamps. The supported explicit-duration
            // initializer preserves the user's equipment total without fabricating pauses.
            // Recorded timestamps remain unchanged, including in private correction provenance.
            let workout = HKWorkout(activityType: configuration.activityType, start: activity.startedAt,
                end: activity.endedAt, duration: TimeInterval(activity.durationSecs),
                totalEnergyBurned: energyKilocalories.map { HKQuantity(unit: .kilocalorie(), doubleValue: $0) },
                totalDistance: HKQuantity(unit: .meter(), doubleValue: activity.distanceM), metadata: metadata)
            try await healthStore.save(workout)
            if !samples.isEmpty {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    healthStore.add(samples, to: workout) { success, error in
                        if let error { continuation.resume(throwing: error) }
                        else if success { continuation.resume() }
                        else { continuation.resume(throwing: HealthKitServiceError.requestFailed("Health workout totals could not be associated.")) }
                    }
                }
            }
            return
        }
        let workoutBuilder = HKWorkoutBuilder(
            healthStore: healthStore,
            configuration: configuration,
            device: .local()
        )

        try await begin(workoutBuilder, at: activity.startedAt)
        try await add(metadata, to: workoutBuilder)

        if !samples.isEmpty {
            try await add(samples, to: workoutBuilder)
        }

        try await end(workoutBuilder, at: activity.endedAt)
        let workout = try await finish(workoutBuilder)

        guard activity.indoor?.isIndoor != true else { return }
        let locations = activity.routePoints.map { point in
            CLLocation(
                coordinate: point.coordinate,
                altitude: point.altitude ?? 0,
                horizontalAccuracy: -1,
                verticalAccuracy: point.verticalAccuracy ?? -1,
                timestamp: point.timestamp
            )
        }
        guard locations.count > 1 else { return }

        let routeBuilder = HKWorkoutRouteBuilder(healthStore: healthStore, device: .local())
        try await insert(locations, into: routeBuilder)
        try await finish(routeBuilder, workout: workout, metadata: metadata)
    }

    func begin(_ builder: HKWorkoutBuilder, at date: Date) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.beginCollection(withStart: date) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: HealthKitServiceError.requestFailed("Apple Health did not start the workout save."))
                }
            }
        }
    }

    func add(_ metadata: [String: Any], to builder: HKWorkoutBuilder) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.addMetadata(metadata) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: HealthKitServiceError.requestFailed("Apple Health did not save workout metadata."))
                }
            }
        }
    }

    func add(_ samples: [HKSample], to builder: HKWorkoutBuilder) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.add(samples) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: HealthKitServiceError.requestFailed("Apple Health did not save workout totals."))
                }
            }
        }
    }

    func end(_ builder: HKWorkoutBuilder, at date: Date) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.endCollection(withEnd: date) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: HealthKitServiceError.requestFailed("Apple Health did not finish collecting the workout."))
                }
            }
        }
    }

    func finish(_ builder: HKWorkoutBuilder) async throws -> HKWorkout {
        try await withCheckedThrowingContinuation { continuation in
            builder.finishWorkout { workout, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let workout {
                    continuation.resume(returning: workout)
                } else {
                    continuation.resume(throwing: HealthKitServiceError.requestFailed("Apple Health did not save the workout."))
                }
            }
        }
    }

    func insert(_ locations: [CLLocation], into routeBuilder: HKWorkoutRouteBuilder) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            routeBuilder.insertRouteData(locations) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: HealthKitServiceError.requestFailed("Apple Health did not save the workout route."))
                }
            }
        }
    }

    func finish(_ routeBuilder: HKWorkoutRouteBuilder, workout: HKWorkout, metadata: [String: Any]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            routeBuilder.finishRoute(with: workout, metadata: metadata) { route, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if route != nil {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: HealthKitServiceError.requestFailed("Apple Health did not finish the workout route."))
                }
            }
        }
    }

    func mapRequestStatus(_ status: HKAuthorizationRequestStatus) -> HealthAuthorizationRequestState {
        switch status {
        case .shouldRequest:
            return .notRequested
        case .unnecessary:
            return .reviewed
        case .unknown:
            return .unknown
        @unknown default:
            return .unknown
        }
    }

    func mapShareStatus(_ status: HKAuthorizationStatus) -> HealthShareAuthorizationState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .sharingDenied:
            return .denied
        case .sharingAuthorized:
            return .authorized
        @unknown default:
            return .unknown
        }
    }

    func energyBurnedKilocalories(for workout: HKWorkout) -> Double? {
        if #available(iOS 18.0, *) {
            guard let activeEnergyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) else {
                return nil
            }

            return workout
                .statistics(for: activeEnergyType)?
                .sumQuantity()?
                .doubleValue(for: .kilocalorie())
        } else {
            return workout.totalEnergyBurned?.doubleValue(for: .kilocalorie())
        }
    }
}

private extension HKWorkoutActivityType {
    var outboundActivityType: ActivityType? {
        switch self {
        case .cycling: .cycling
        case .hiking: .hiking
        case .walking: .walking
        case .swimming: .swimming
        case .running: .running
        case .traditionalStrengthTraining, .functionalStrengthTraining: .strengthTraining
        case .flexibility, .yoga: .mobility
        default: nil
        }
    }
}

private struct HealthReadableType {
    let title: String
    let objectType: HKObjectType
}

private extension HKWorkoutActivityType {
    var displayName: String {
        switch self {
        case .running:
            return "Run"
        case .walking:
            return "Walk"
        case .cycling:
            return "Ride"
        case .hiking:
            return "Hike"
        case .traditionalStrengthTraining:
            return "Strength"
        case .functionalStrengthTraining:
            return "Functional strength"
        case .yoga:
            return "Yoga"
        case .mixedCardio:
            return "Cardio"
        default:
            return "Workout"
        }
    }
}
#endif
