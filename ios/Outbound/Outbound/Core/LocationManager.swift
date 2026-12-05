import Combine
import CoreLocation
import CoreMotion

struct LocationRecordingDiagnostics: Equatable {
    let receivedBatchCount: Int
    let maximumBatchSize: Int
    let acceptedTrackPointCount: Int
    let rejectedLocationCount: Int
    let stationaryLocationCount: Int
    let segmentCount: Int
    let motionAssistedDistanceMeters: Double
    let finalDistanceCorrectionPercent: Double
    let routeMatchResult: String
    let signalQuality: LocationSignalQuality
    let accuracyAuthorization: CLAccuracyAuthorization

    var deliveryMode: String {
        if receivedBatchCount == 0 { return "no_updates" }
        return maximumBatchSize > 1 ? "batched_updates" : "single_updates"
    }

    var result: String {
        if acceptedTrackPointCount == 0 { return "no_usable_points" }
        return rejectedLocationCount == 0 && stationaryLocationCount == 0
            ? "all_accepted"
            : "some_filtered"
    }

    var precisionMode: String {
        accuracyAuthorization == .fullAccuracy ? "full" : "reduced"
    }
}

struct StoppedLocationTrack {
    let segments: [[CLLocation]]
    let liveDistanceMeters: Double
    let motionSupplementDistanceMeters: Double
    let motionTailDistanceMeters: Double
    let walkingStepCount: Int?
    let preservesLiveMetrics: Bool
}

enum MotionPermissionResult: String {
    case authorized
    case denied
    case restricted
    case unavailable
    case failed
}

@MainActor
final class LocationManager: NSObject, ObservableObject {
    @Published var location: CLLocation?
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy
    @Published private(set) var signalQuality: LocationSignalQuality = .unavailable
    @Published var trackPoints: [CLLocation] = []
    @Published private(set) var trackCoordinates: [CLLocationCoordinate2D] = []
    @Published private(set) var walkingStepCount: Int?
    private(set) var runningCadenceReading: RunningCadenceReading?
    private var pedometerGeneration = UUID()
    private var loggedPedometerError: String?

    private let maximumPublishedLocationAccuracyMeters: Double = 80
    private let minimumValidPaceDistanceMeters: Double = 25
    private let minimumValidPaceDurationSeconds: TimeInterval = 8
    private let paceWindowSeconds: TimeInterval = 30
    private let maximumPreStartLocationAgeSeconds: TimeInterval = 3
    private let maximumFutureLocationSeconds: TimeInterval = 5
    private let maximumPreparationLocationAgeSeconds: TimeInterval = 8
    private let motionGapThresholdSeconds: TimeInterval = 8
    /// Readiness for activities that wait for GPS before starting. Recording
    /// baselines use the stricter preparation age/accuracy checks below.
    private let maximumPublishedLocationAgeSeconds: TimeInterval = 15

    private let manager = CLLocationManager()
    private let foregroundSource: ForegroundLocationSource?
    private var foregroundSubscription: AnyCancellable?
    private var foregroundTask: Task<Void, Never>?
    private let pedometer = CMPedometer()
    private let permissionPedometer = CMPedometer()
    private var activityType: ActivityType = .running
    private var filter = LocationTrackFilter(activityType: .running)
    private var probeFilter = LocationTrackFilter(activityType: .running)
    private var wantsTracking = false
    private var isManuallyPaused = false
    private var isLocationDeliverySuspended = false
    private var isIndoorTracking = false
    private var wantsPreparation = false
    private var wantsOneShotLocation = false
    private var isAutoPauseProbing = false
    private var requiresNewSegment = false
    private var trackingStartedAt: Date?
    private var preparedLocation: CLLocation?
    private var probeLocations: [CLLocation] = []
    private var segmentStartIndices = Set<Int>()
    private var accumulatedDistanceMeters: Double = 0
    private var elevationAccumulator = ElevationGainCalculator.StreamingRangeAccumulator()
    private var currentMotionSpeed: Double?
    private var previousMotionLocation: CLLocation?
    private var receivedBatchCount = 0
    private var maximumBatchSize = 0
    private var acceptedTrackPointCount = 0
    private var rejectedLocationCount = 0
    private var stationaryLocationCount = 0
    private var motionAssistedDistanceMeters: Double = 0
    private var finalDistanceCorrectionPercent: Double = 0
    private var routeMatchResult = "not_available"
    private var pedometerDistanceMeters: Double = 0
    private var pedometerDistanceAtLastTrackPoint: Double = 0
    private var pedometerDistanceAtProbeStart: Double = 0
    private var accumulatedWalkingStepCount = 0
    private var isRequestingStepMotionPermission = false
    private var lastAcceptedDeliveryAt: Date?
#if DEBUG
    private var testDistanceMeters: Double?
    private var testElevationGainMeters: Double?
    private var testCurrentPaceSecsPerKm: Double?
    private var isSimulatingLocations = false
    private var simulatedSpeedMetersPerSecond: Double?
#endif

    init(foregroundSource: ForegroundLocationSource? = nil) {
        self.foregroundSource = foregroundSource
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 1
        manager.activityType = .fitness
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        updateSignalQuality(using: nil)
        foregroundSubscription = foregroundSource?.$latestLocation.sink { [weak self] fix in
            guard let self else { return }
            // This facade is for app preview only; recording retains its own raw-fix pipeline.
            guard !self.wantsTracking, !self.wantsPreparation else { return }
            self.location = self.isLocationPermissionGranted
                ? fix.flatMap { ForegroundLocationSource.Policy.activityPreview.accepts($0) ? $0 : nil } : nil
            self.updateSignalQuality(using: self.location)
        }
    }

    var trackCoordinateSegments: [[CLLocationCoordinate2D]] {
        locationSegments.map { $0.map(\.coordinate) }
    }

    /// True when iOS grants the app live location updates. `notDetermined` is
    /// treated as not granted because no fix can arrive until the user answers
    /// the system prompt.
    var isLocationPermissionGranted: Bool {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return true
        case .notDetermined, .denied, .restricted: return false
        @unknown default: return false
        }
    }

    /// True when the app holds a recent usable fix for outdoor launch preflight.
    /// This includes the shared foreground fix displayed on Today; the recorder
    /// still owns raw recording delivery and applies stricter baseline checks.
    var hasRecentValidLocation: Bool {
#if DEBUG
        if isSimulatingLocations { return true }
        if testDistanceMeters != nil { return true }
#endif
        return availableLaunchLocation != nil
    }

    private var availableLaunchLocation: CLLocation? {
        guard isLocationPermissionGranted else { return nil }
        return [location, ForegroundLocationSource.shared.latestLocation]
            .compactMap { $0 }
            .filter {
                isPublishable($0)
                    && Date().timeIntervalSince($0.timestamp) <= maximumPublishedLocationAgeSeconds
            }
            .max { $0.timestamp < $1.timestamp }
    }

    /// Re-checks permission and pulls a fresh fix when the app returns to the
    /// foreground, so a permission revoked in Settings cannot keep a stale
    /// readiness state alive.
    func refreshForForeground() {
        foregroundSource?.refreshAuthorization()
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        updateSignalQuality(using: location)
        reconcileLocationDelivery()
    }

    /// Forces a one-shot refresh of the published location for screens that
    /// need current data without recording. Never triggers the permission
    /// prompt.
    func requestForegroundLocationRefresh() {
        guard isLocationPermissionGranted else { return }
        requestCurrentLocation()
    }

    var locationSegments: [[CLLocation]] {
        Self.segments(from: trackPoints, starts: segmentStartIndices)
    }

    var currentSpeedMetersPerSecond: Double? {
        guard !isIndoorTracking else { return nil }
#if DEBUG
        if isSimulatingLocations { return simulatedSpeedMetersPerSecond }
#endif
        return currentMotionSpeed
    }

    func requestPermission() {
        ForegroundLocationSource.shared.requestAuthorizationIfNeeded()
    }

    @discardableResult
    func requestStepMotionPermissionIfNeeded(
        completion: @escaping @MainActor (MotionPermissionResult) -> Void
    ) -> Bool {
        guard CMPedometer.isStepCountingAvailable() else { return false }
        guard CMPedometer.authorizationStatus() == .notDetermined,
              !isRequestingStepMotionPermission
        else { return false }

        isRequestingStepMotionPermission = true
        let now = Date()
        permissionPedometer.queryPedometerData(
            from: now.addingTimeInterval(-1),
            to: now
        ) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                self.isRequestingStepMotionPermission = false
                let result: MotionPermissionResult = switch CMPedometer.authorizationStatus() {
                case .authorized: .authorized
                case .denied: .denied
                case .restricted: .restricted
                case .notDetermined: .failed
                @unknown default: .failed
                }
                if result == .failed {
                    let technicalError = error as NSError?
                    ActivityDiagnosticLog.error(.lifecycle,
                        "Motion authorization request failed domain=\(technicalError?.domain ?? "none") code=\(technicalError?.code ?? 0)")
                }
                // Denial/restriction is expected permission control flow.
                completion(result)
            }
        }
        return true
    }

    func requestCurrentLocation() {
        guard !isIndoorTracking || !wantsTracking else { return }
        if let foregroundSource, !wantsTracking, !wantsPreparation {
            foregroundSource.requestAuthorizationIfNeeded()
            foregroundTask?.cancel()
            foregroundTask = Task { [weak self] in
                do {
                    _ = try await foregroundSource.locate(id: UUID(), policy: .activityPreview, reuseCached: false)
                } catch is CancellationError { return }
                catch {
                    guard !Task.isCancelled else { return }
                    ActivityDiagnosticLog.error(.lifecycle, "activity_preview_location_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                    // A cached fix does not establish current signal availability after failure.
                    self?.signalQuality = .unavailable
                    self?.currentMotionSpeed = nil
                }
            }
            return
        }
        wantsOneShotLocation = true
        switch manager.authorizationStatus {
        case .notDetermined:
            requestPermission()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            wantsOneShotLocation = false
        @unknown default:
            wantsOneShotLocation = false
        }
    }

    /// Starts high-accuracy acquisition during the visible countdown so the
    /// first recorded point can use a warm, recent fix.
    func prepareForRecording(activityType: ActivityType, isIndoor: Bool = false) {
        if isIndoor {
            cancelPreparation()
            return
        }
#if DEBUG
        guard !isSimulatingLocations else { return }
#endif
        isIndoorTracking = false
        self.activityType = activityType
        configureFilters(for: activityType)
        wantsPreparation = true
        // Today and recording have separate Core Location clients. Reuse an
        // available fix rather than waiting for a duplicate physical delivery.
        // startTracking still requires <= 8 seconds and <= 30 m for the baseline.
        if let candidate = availableLaunchLocation {
            if preparedLocation == nil || candidate.timestamp > preparedLocation!.timestamp {
                preparedLocation = candidate
            }
            location = candidate
            updateSignalQuality(using: candidate)
        }
        switch manager.authorizationStatus {
        case .notDetermined:
            requestPermission()
        case .authorizedAlways, .authorizedWhenInUse:
            requestTemporaryFullAccuracyIfNeeded()
            manager.startUpdatingLocation()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    func cancelPreparation() {
        wantsPreparation = false
        preparedLocation = nil
        guard !wantsTracking else { return }
        manager.stopUpdatingLocation()
    }

    func startTracking(activityType: ActivityType = .running, isIndoor: Bool = false) {
        isIndoorTracking = isIndoor
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestSeedData"),
           ProcessInfo.processInfo.arguments.contains("-OutboundUITestLiveLocationSingleFix") {
            // Exercise real recorder snapshots/checkpoints without depending on
            // Simulator GPS. Keep physical callbacks suppressed after this fix
            // so the freshness UI must age out using its display clock alone.
            startSimulatedTracking(activityType: activityType)
            ingestSimulatedLocation(CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 47.670, longitude: -122.120),
                altitude: 12, horizontalAccuracy: 5, verticalAccuracy: 5,
                timestamp: Date()
            ))
            return
        }
#endif
#if DEBUG
        clearTestOverrides()
        isSimulatingLocations = false
        simulatedSpeedMetersPerSecond = nil
#endif
        let warmLocation = (isIndoor ? nil : preparedLocation).flatMap { candidate in
            let age = abs(Date().timeIntervalSince(candidate.timestamp))
            return age <= maximumPreparationLocationAgeSeconds && candidate.horizontalAccuracy <= 30
                ? candidate
                : nil
        }
        self.activityType = activityType
        configureFilters(for: activityType)
        resetRecordingState(preserving: warmLocation)
        trackingStartedAt = Date()
        // Stop detection needs observations even when no distance is covered.
        // Route filtering still suppresses stationary points and GPS jitter.
        manager.distanceFilter = kCLDistanceFilterNone
        wantsTracking = true
        isManuallyPaused = false
        isLocationDeliverySuspended = false
        wantsPreparation = false
        preparedLocation = nil
        startPedometerIfAvailable()
        if isIndoor {
            location = nil
            signalQuality = .unavailable
            manager.stopUpdatingLocation()
            return
        }

        if let warmLocation {
            beginSegment(with: warmLocation)
            location = warmLocation
            updateSignalQuality(using: warmLocation)
        }

        switch manager.authorizationStatus {
        case .notDetermined:
            requestPermission()
        case .authorizedAlways, .authorizedWhenInUse:
            requestTemporaryFullAccuracyIfNeeded()
            manager.startUpdatingLocation()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    private func startTrackingIfPermitted() {
        reconcileLocationDelivery()
    }

    /// Session intent survives permission changes. Manual pause must never
    /// restart delivery on a foreground/authorization callback; auto-pause
    /// deliberately keeps GPS and motion probing alive.
    private func reconcileLocationDelivery() {
#if DEBUG
        guard !isSimulatingLocations else { return }
#endif
        guard !isIndoorTracking else {
            manager.stopUpdatingLocation()
            return
        }
        let shouldDeliver = isLocationPermissionGranted
            && (wantsPreparation || (wantsTracking && !isManuallyPaused))
        guard shouldDeliver else {
            manager.stopUpdatingLocation()
            if wantsTracking, !isLocationPermissionGranted {
                if !isLocationDeliverySuspended {
                    isLocationDeliverySuspended = true
                    requiresNewSegment = true
                    previousMotionLocation = nil
                    probeLocations = []
                    probeFilter.reset()
                    // Motion permission is independent of GPS permission;
                    // retain cadence/steps, including indoor walking sessions.
                    ActivityDiagnosticLog.notice(.lifecycle,
                        "Location delivery suspended reason=permission_unavailable")
                }
                currentMotionSpeed = nil
                signalQuality = .unavailable
            }
            return
        }
        requestTemporaryFullAccuracyIfNeeded()
        if isLocationDeliverySuspended {
            isLocationDeliverySuspended = false
            if wantsTracking {
                let motionTail = pendingMotionGapDistance
                accumulatedDistanceMeters += motionTail
                motionAssistedDistanceMeters += motionTail
                pedometerDistanceAtLastTrackPoint = pedometerDistanceMeters
                requiresNewSegment = true
                filter.reset()
                pedometerDistanceAtProbeStart = pedometerDistanceMeters
                ActivityDiagnosticLog.notice(.lifecycle,
                    "Location delivery restored segment=new")
            }
        }
        manager.startUpdatingLocation()
    }

    func pauseTracking() {
        guard wantsTracking else { return }
        if isIndoorTracking {
            let motionTail = pendingMotionGapDistance
            accumulatedDistanceMeters += motionTail
            motionAssistedDistanceMeters += motionTail
            pedometerDistanceAtLastTrackPoint = pedometerDistanceMeters
        }
        isManuallyPaused = true
        manager.stopUpdatingLocation()
        stopPedometer()
        requiresNewSegment = true
        currentMotionSpeed = nil
    }

    func beginAutoPauseProbing() {
        guard wantsTracking, !isIndoorTracking, !isAutoPauseProbing else { return }
        isAutoPauseProbing = true
        probeLocations = []
        probeFilter = LocationTrackFilter(activityType: activityType)
        probeFilter.reset()
        pedometerDistanceAtProbeStart = pedometerDistanceMeters
        currentMotionSpeed = 0
    }

    @discardableResult
    func resumeTracking(fromAutoPause: Bool = false) -> TimeInterval {
        guard wantsTracking else { return 0 }
        manager.distanceFilter = kCLDistanceFilterNone
        isManuallyPaused = false
        let promotedActiveDuration: TimeInterval
        if fromAutoPause {
            promotedActiveDuration = promoteAutoPauseProbe()
        } else {
            promotedActiveDuration = 0
            requiresNewSegment = true
            filter.reset()
            pedometerDistanceAtLastTrackPoint = pedometerDistanceMeters
            startPedometerIfAvailable()
        }
        isAutoPauseProbing = false
        probeLocations = []
        startTrackingIfPermitted()
        return promotedActiveDuration
    }

    func stopTracking() -> StoppedLocationTrack {
        let motionTail = pendingMotionGapDistance
        let liveDistance = totalDistanceMeters
#if DEBUG
        let preservesLiveMetrics = testDistanceMeters != nil
#else
        let preservesLiveMetrics = false
#endif
        let result = StoppedLocationTrack(
            segments: locationSegments,
            liveDistanceMeters: liveDistance,
            motionSupplementDistanceMeters: motionAssistedDistanceMeters,
            motionTailDistanceMeters: motionTail,
            walkingStepCount: walkingStepCount,
            preservesLiveMetrics: preservesLiveMetrics
        )
        motionAssistedDistanceMeters += motionTail
        wantsTracking = false
        isIndoorTracking = false
        isManuallyPaused = false
        isLocationDeliverySuspended = false
        wantsPreparation = false
        isAutoPauseProbing = false
        trackingStartedAt = nil
        manager.distanceFilter = 1
        manager.stopUpdatingLocation()
        stopPedometer()
#if DEBUG
        isSimulatingLocations = false
        simulatedSpeedMetersPerSecond = nil
#endif
        return result
    }

    func restoreTracking(
        from points: [CLLocation],
        segmentStartIndices restoredSegmentStarts: Set<Int> = [],
        activityType: ActivityType = .running,
        walkingStepCount restoredWalkingStepCount: Int? = nil,
        isIndoor: Bool = false,
        indoorDistanceMeters: Double = 0
    ) {
#if DEBUG
        isSimulatingLocations = false
        simulatedSpeedMetersPerSecond = nil
#endif
        self.activityType = activityType
        isIndoorTracking = isIndoor
        if isIndoor { resetRecordingState(preserving: nil) }
        accumulatedWalkingStepCount = max(0, restoredWalkingStepCount ?? 0)
        walkingStepCount = activityType == .walking ? restoredWalkingStepCount : nil
        configureFilters(for: activityType)
        trackPoints = points
        trackCoordinates = points.map(\.coordinate)
        segmentStartIndices = restoredSegmentStarts.isEmpty && !points.isEmpty
            ? [0]
            : restoredSegmentStarts
        accumulatedDistanceMeters = locationSegments.reduce(0) { total, segment in
            total + zip(segment, segment.dropFirst()).reduce(0) { $0 + $1.0.distance(from: $1.1) }
        }
        if isIndoor {
            accumulatedDistanceMeters = max(0, indoorDistanceMeters)
            motionAssistedDistanceMeters = accumulatedDistanceMeters
        }
        elevationAccumulator.reset()
        for segment in locationSegments {
            elevationAccumulator.startNewSegment()
            for point in segment { elevationAccumulator.ingest(point) }
        }
        location = points.last
        updateSignalQuality(using: points.last)
        trackingStartedAt = Date()
        wantsTracking = true
        isManuallyPaused = true // Recovered sessions await explicit Resume.
        isLocationDeliverySuspended = false
        requiresNewSegment = true
        filter.reset()
        manager.stopUpdatingLocation()
    }

    var totalDistanceMeters: Double {
#if DEBUG
        if let testDistanceMeters { return testDistanceMeters }
#endif
        return accumulatedDistanceMeters + pendingMotionGapDistance
    }

    var elevationGainMeters: Double {
#if DEBUG
        if let testElevationGainMeters { return testElevationGainMeters }
#endif
        return elevationAccumulator.gainMeters
    }

    var recordingDiagnostics: LocationRecordingDiagnostics {
        LocationRecordingDiagnostics(
            receivedBatchCount: receivedBatchCount,
            maximumBatchSize: maximumBatchSize,
            acceptedTrackPointCount: acceptedTrackPointCount,
            rejectedLocationCount: rejectedLocationCount,
            stationaryLocationCount: stationaryLocationCount,
            segmentCount: locationSegments.count,
            motionAssistedDistanceMeters: motionAssistedDistanceMeters,
            finalDistanceCorrectionPercent: finalDistanceCorrectionPercent,
            routeMatchResult: routeMatchResult,
            signalQuality: signalQuality,
            accuracyAuthorization: accuracyAuthorization
        )
    }

    var currentPaceSecsPerKm: Double? {
        guard !isIndoorTracking else { return nil }
#if DEBUG
        if let testCurrentPaceSecsPerKm { return testCurrentPaceSecsPerKm }
        if isSimulatingLocations,
           let simulatedSpeedMetersPerSecond,
           simulatedSpeedMetersPerSecond > 0 {
            return 1_000 / simulatedSpeedMetersPerSecond
        }
#endif
        guard let segment = locationSegments.last, segment.count > 2 else { return nil }
        let latestTimestamp = segment.last!.timestamp
        let recent = segment.drop { latestTimestamp.timeIntervalSince($0.timestamp) > paceWindowSeconds }
        guard recent.count > 2, let first = recent.first, let last = recent.last else { return nil }
        let distance = zip(recent, recent.dropFirst()).reduce(0.0) {
            $0 + $1.0.distance(from: $1.1)
        }
        let duration = last.timestamp.timeIntervalSince(first.timestamp)
        guard distance >= minimumValidPaceDistanceMeters,
              duration >= minimumValidPaceDurationSeconds
        else { return nil }

        let pace = duration / distance * 1_000
        guard let bounds = activityType.plausiblePaceSecondsPerKilometer,
              bounds.contains(pace)
        else { return nil }
        return pace
    }

    /// Coaching needs fresh, densely covered fixes; display pace can remain available
    /// during a brief dropout without being treated as new coaching evidence.
    var coachingPaceEvidenceTimestamp: Date? {
#if DEBUG
        // Controlled run simulations supply fresh synthetic pace on every tick.
        if testCurrentPaceSecsPerKm != nil { return Date() }
#endif
        guard let segment = locationSegments.last, let last = segment.last else { return nil }
#if DEBUG
        // Accelerated simulations timestamp fixes on the session clock. Wall time
        // would reject every future-dated fix; duplicate ticks still share one ID.
        let evidenceNow = isSimulatingLocations ? last.timestamp : Date()
#else
        let evidenceNow = Date()
#endif
        guard (0...5).contains(evidenceNow.timeIntervalSince(last.timestamp)) else { return nil }
        let recent = Array(segment.drop { last.timestamp.timeIntervalSince($0.timestamp) > paceWindowSeconds })
        guard recent.count >= 8, let first = recent.first,
              last.timestamp.timeIntervalSince(first.timestamp) >= 20,
              recent.allSatisfy({ (0...20).contains($0.horizontalAccuracy) }),
              zip(recent, recent.dropFirst()).allSatisfy({ edge in
                  let gap = edge.1.timestamp.timeIntervalSince(edge.0.timestamp)
                  return gap > 0 && gap <= 5
              }) else { return nil }
        return last.timestamp
    }

    func recordFinalReconciliation(
        liveDistanceMeters: Double,
        finalDistanceMeters: Double,
        routeMatchResult: String
    ) {
        if liveDistanceMeters > 0 {
            finalDistanceCorrectionPercent = min(
                100,
                abs(finalDistanceMeters - liveDistanceMeters) / liveDistanceMeters * 100
            )
        } else {
            finalDistanceCorrectionPercent = 0
        }
        self.routeMatchResult = routeMatchResult
    }

    func journalTrackPoints(startingAt index: Int) -> [JournalTrackPoint] {
        guard trackPoints.indices.contains(index) || index == trackPoints.count else { return [] }
        return trackPoints.indices.dropFirst(index).map { pointIndex in
            JournalTrackPoint(
                trackPoints[pointIndex],
                startsNewSegment: segmentStartIndices.contains(pointIndex)
            )
        }
    }

    private var pendingMotionGapDistance: Double {
        if isIndoorTracking {
            guard wantsTracking, !isManuallyPaused, supportsPedometerDistance else { return 0 }
            return max(0, pedometerDistanceMeters - pedometerDistanceAtLastTrackPoint)
        }
        guard wantsTracking,
              !isAutoPauseProbing,
              supportsPedometerDistance,
              let lastAcceptedDeliveryAt,
              Date().timeIntervalSince(lastAcceptedDeliveryAt) >= motionGapThresholdSeconds
        else { return 0 }
        return max(0, pedometerDistanceMeters - pedometerDistanceAtLastTrackPoint)
    }

    private var supportsPedometerDistance: Bool {
        CMPedometer.isDistanceAvailable()
            && [.running, .walking, .hiking].contains(activityType)
    }

    private func resetRecordingState(preserving warmLocation: CLLocation?) {
        trackPoints = []
        trackCoordinates = []
        segmentStartIndices = []
        accumulatedDistanceMeters = 0
        elevationAccumulator.reset()
        receivedBatchCount = 0
        maximumBatchSize = 0
        acceptedTrackPointCount = 0
        rejectedLocationCount = 0
        stationaryLocationCount = 0
        motionAssistedDistanceMeters = 0
        finalDistanceCorrectionPercent = 0
        routeMatchResult = "not_available"
        pedometerDistanceMeters = 0
        pedometerDistanceAtLastTrackPoint = 0
        accumulatedWalkingStepCount = 0
        walkingStepCount = nil
        runningCadenceReading = nil
        previousMotionLocation = nil
        currentMotionSpeed = nil
        lastAcceptedDeliveryAt = nil
        isAutoPauseProbing = false
        requiresNewSegment = false
        probeLocations = []
        filter.reset(with: warmLocation)
        location = warmLocation
    }

    private func configureFilters(for activityType: ActivityType) {
        filter = LocationTrackFilter(activityType: activityType)
        probeFilter = LocationTrackFilter(activityType: activityType)
    }

    private func requestTemporaryFullAccuracyIfNeeded() {
        accuracyAuthorization = manager.accuracyAuthorization
        guard wantsTracking || wantsPreparation,
              manager.accuracyAuthorization == .reducedAccuracy
        else { return }
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "WorkoutRoute")
    }

    private func startPedometerIfAvailable() {
        guard supportsPedometerDistance || supportsWalkingStepCount || supportsRunningCadence else { return }
        pedometer.stopUpdates()
        pedometerGeneration = UUID()
        let generation = pedometerGeneration
        runningCadenceReading = nil
        loggedPedometerError = nil
        pedometerDistanceMeters = 0
        pedometerDistanceAtLastTrackPoint = 0
        pedometer.startUpdates(from: Date()) { [weak self] data, error in
            Task { @MainActor in
                guard let self, self.pedometerGeneration == generation else { return }
                if let error {
                    self.runningCadenceReading = nil
                    let technicalError = error as NSError
                    let signature = "\(technicalError.domain):\(technicalError.code)"
                    if self.loggedPedometerError != signature {
                        self.loggedPedometerError = signature
                        ActivityDiagnosticLog.error(.lifecycle,
                            "Pedometer update failed domain=\(technicalError.domain) code=\(technicalError.code)")
                    }
                    return
                }
                guard let data else { return }
                if self.supportsRunningCadence {
                    self.runningCadenceReading = data.currentCadence.map {
                        RunningCadenceReading(stepsPerMinute: $0.doubleValue * 60, measuredAt: data.endDate)
                    }
                }
                if let distance = data.distance?.doubleValue {
                    self.pedometerDistanceMeters = max(0, distance)
                }
                if self.supportsWalkingStepCount {
                    self.walkingStepCount = self.accumulatedWalkingStepCount
                        + max(0, data.numberOfSteps.intValue)
                }
            }
        }
    }

    private func stopPedometer() {
        if let walkingStepCount {
            accumulatedWalkingStepCount = walkingStepCount
        }
        pedometerGeneration = UUID()
        runningCadenceReading = nil
        pedometer.stopUpdates()
    }

    private var supportsRunningCadence: Bool {
        activityType == .running && CMPedometer.isCadenceAvailable()
    }

    private var supportsWalkingStepCount: Bool {
        activityType == .walking && CMPedometer.isStepCountingAvailable()
    }

    private func promoteAutoPauseProbe() -> TimeInterval {
        guard !probeLocations.isEmpty else {
            requiresNewSegment = true
            filter.reset()
            pedometerDistanceAtLastTrackPoint = pedometerDistanceMeters
            return 0
        }
        let configuration = LocationFilterConfiguration(activityType: activityType)
        let promotedActiveDuration = zip(probeLocations, probeLocations.dropFirst()).reduce(0.0) {
            duration, edge in
            let interval = edge.1.timestamp.timeIntervalSince(edge.0.timestamp)
            guard interval > 0, interval <= 30 else { return duration }
            let speed = edge.0.distance(from: edge.1) / interval
            guard speed >= configuration.stationarySpeedMetersPerSecond else { return duration }
            return duration + interval
        }
        requiresNewSegment = true
        filter.reset()
        let priorSegmentCount = locationSegments.count
        for location in probeLocations {
            appendRecordedLocation(location, distanceIncrement: nil, allowsMotionBridge: false)
        }
        let probeMotionDistance = max(0, pedometerDistanceMeters - pedometerDistanceAtProbeStart)
        let promotedDistance = locationSegments.count > priorSegmentCount
            ? locationSegments.last.map { segment in
                zip(segment, segment.dropFirst()).reduce(0) { $0 + $1.0.distance(from: $1.1) }
            } ?? 0
            : 0
        if probeMotionDistance > promotedDistance {
            let supplement = probeMotionDistance - promotedDistance
            accumulatedDistanceMeters += supplement
            motionAssistedDistanceMeters += supplement
        }
        filter.reset(with: probeLocations.last)
        pedometerDistanceAtLastTrackPoint = pedometerDistanceMeters
        return promotedActiveDuration
    }

    private func beginSegment(with location: CLLocation) {
        requiresNewSegment = true
        filter.reset(with: location)
        appendRecordedLocation(location, distanceIncrement: 0, allowsMotionBridge: false)
    }

    private func handleLocation(_ newLocation: CLLocation, allowsMotionBridge: Bool) {
        guard !isIndoorTracking,
              !wantsTracking || (!isManuallyPaused && isLocationPermissionGranted) else { return }
        updateSignalQuality(using: newLocation)
        guard isPublishable(newLocation) else {
            if wantsTracking { rejectedLocationCount += 1 }
            return
        }

        currentMotionSpeed = motionSpeed(for: newLocation)
        previousMotionLocation = newLocation
        location = newLocation
        // Physical delivery only: synthetic/debug/recovered tracks never enter the foreground source.
        ForegroundLocationSource.shared.publish(newLocation)

        if wantsPreparation && !wantsTracking {
            if preparedLocation == nil
                || newLocation.horizontalAccuracy < preparedLocation!.horizontalAccuracy
                || newLocation.timestamp > preparedLocation!.timestamp.addingTimeInterval(2) {
                preparedLocation = newLocation
            }
            return
        }
        guard wantsTracking, !isManuallyPaused, isLocationPermissionGranted else { return }

        if isAutoPauseProbing {
            let output = probeFilter.ingest(newLocation)
            currentMotionSpeed = output.estimatedSpeedMetersPerSecond ?? currentMotionSpeed
            if output.decision == .recorded, let filtered = output.filteredLocation {
                probeLocations.append(filtered)
            }
            return
        }

        if requiresNewSegment {
            filter.reset()
        }
        let output = filter.ingest(newLocation)
        currentMotionSpeed = output.estimatedSpeedMetersPerSecond ?? currentMotionSpeed
        switch output.decision {
        case .recorded:
            guard let filtered = output.filteredLocation else { return }
            appendRecordedLocation(
                filtered,
                distanceIncrement: output.distanceIncrementMeters,
                allowsMotionBridge: allowsMotionBridge
            )
        case .stationary:
            stationaryLocationCount += 1
        case .rejected:
            rejectedLocationCount += 1
        }
    }

    private func appendRecordedLocation(
        _ newLocation: CLLocation,
        distanceIncrement: Double?,
        allowsMotionBridge: Bool
    ) {
        var increment = distanceIncrement ?? trackPoints.last.map { $0.distance(from: newLocation) } ?? 0
        if requiresNewSegment || trackPoints.isEmpty {
            if !trackPoints.isEmpty { elevationAccumulator.startNewSegment() }
            segmentStartIndices.insert(trackPoints.count)
            increment = 0
            requiresNewSegment = false
        } else if allowsMotionBridge,
                  let previous = trackPoints.last,
                  newLocation.timestamp.timeIntervalSince(previous.timestamp) >= motionGapThresholdSeconds {
            let pedometerDistance = max(0, pedometerDistanceMeters - pedometerDistanceAtLastTrackPoint)
            if pedometerDistance > increment {
                motionAssistedDistanceMeters += pedometerDistance - increment
                increment = pedometerDistance
            }
        }

        accumulatedDistanceMeters += max(0, increment)
        trackPoints.append(newLocation)
        trackCoordinates.append(newLocation.coordinate)
        elevationAccumulator.ingest(newLocation)
        acceptedTrackPointCount += 1
        pedometerDistanceAtLastTrackPoint = pedometerDistanceMeters
        lastAcceptedDeliveryAt = Date()
    }

    private func motionSpeed(for current: CLLocation) -> Double? {
        let maximum = LocationFilterConfiguration(activityType: activityType).maximumSpeedMetersPerSecond
        if current.speed >= 0,
           current.speedAccuracy >= 0,
           current.speedAccuracy <= 3,
           current.speed <= maximum {
            return current.speed
        }
        guard let previousMotionLocation else { return nil }
        let duration = current.timestamp.timeIntervalSince(previousMotionLocation.timestamp)
        guard duration > 0 else { return nil }
        let uncertainty = hypot(
            max(0, current.horizontalAccuracy),
            max(0, previousMotionLocation.horizontalAccuracy)
        )
        let distance = max(0, previousMotionLocation.distance(from: current) - uncertainty * 0.5)
        let speed = distance / duration
        return speed <= maximum ? speed : nil
    }

    private func isPublishable(_ location: CLLocation) -> Bool {
        guard location.coordinate.latitude.isFinite,
              location.coordinate.longitude.isFinite,
              abs(location.coordinate.latitude) <= 90,
              abs(location.coordinate.longitude) <= 180,
              location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= maximumPublishedLocationAccuracyMeters,
              location.timestamp.timeIntervalSinceNow <= maximumFutureLocationSeconds
        else { return false }
        guard wantsTracking, let trackingStartedAt else { return true }
        return location.timestamp >= trackingStartedAt.addingTimeInterval(-maximumPreStartLocationAgeSeconds)
    }

    private func updateSignalQuality(using location: CLLocation?) {
        accuracyAuthorization = manager.accuracyAuthorization
        signalQuality = LocationSignalQuality.classify(
            location,
            accuracyAuthorization: accuracyAuthorization
        )
    }

    private static func segments(
        from points: [CLLocation],
        starts: Set<Int>
    ) -> [[CLLocation]] {
        guard !points.isEmpty else { return [] }
        var result: [[CLLocation]] = []
        var current: [CLLocation] = []
        for index in points.indices {
            if starts.contains(index), !current.isEmpty {
                result.append(current)
                current = []
            }
            current.append(points[index])
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

#if DEBUG
    /// Retain the recovered trail while keeping physical GPS out of a test run.
    func restoreSimulatedTracking() {
        manager.stopUpdatingLocation()
        isSimulatingLocations = true
        simulatedSpeedMetersPerSecond = nil
        signalQuality = .excellent
    }

    func startSimulatedTracking(activityType: ActivityType = .running) {
        isIndoorTracking = false
        manager.stopUpdatingLocation()
        clearTestOverrides()
        isSimulatingLocations = true
        simulatedSpeedMetersPerSecond = nil
        self.activityType = activityType
        configureFilters(for: activityType)
        resetRecordingState(preserving: nil)
        trackingStartedAt = Date()
        wantsTracking = true
        isManuallyPaused = false
        isLocationDeliverySuspended = false
        signalQuality = .excellent
    }

    func ingestSimulatedLocation(_ newLocation: CLLocation) {
        guard wantsTracking, isSimulatingLocations else { return }
        guard trackPoints.last.map({ newLocation.timestamp > $0.timestamp }) ?? true else {
            rejectedLocationCount += 1
            return
        }
        receivedBatchCount += 1
        maximumBatchSize = max(maximumBatchSize, 1)
        simulatedSpeedMetersPerSecond = newLocation.speed > 0 ? newLocation.speed : nil
        let output = filter.ingest(newLocation)
        if output.decision == .recorded, let filtered = output.filteredLocation {
            appendRecordedLocation(
                filtered,
                distanceIncrement: output.distanceIncrementMeters,
                allowsMotionBridge: false
            )
        }
        location = newLocation
    }

    func seedLiveRunForUITest(
        distanceMeters: Double,
        elevationGainMeters: Double,
        currentPaceSecsPerKm: Double,
        trackPoints: [CLLocation]
    ) {
        isSimulatingLocations = false
        simulatedSpeedMetersPerSecond = nil
        testDistanceMeters = distanceMeters
        testElevationGainMeters = elevationGainMeters
        testCurrentPaceSecsPerKm = currentPaceSecsPerKm
        self.trackPoints = trackPoints
        trackCoordinates = trackPoints.map(\.coordinate)
        segmentStartIndices = trackPoints.isEmpty ? [] : [0]
        location = trackPoints.last
        signalQuality = .excellent
    }

    private func clearTestOverrides() {
        testDistanceMeters = nil
        testElevationGainMeters = nil
        testCurrentPaceSecsPerKm = nil
    }
#endif
}

extension LocationManager: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !locations.isEmpty else { return }
        Task { @MainActor in
            self.wantsOneShotLocation = false
#if DEBUG
            guard !self.isSimulatingLocations else { return }
#endif
            if self.wantsTracking {
                self.receivedBatchCount += 1
                self.maximumBatchSize = max(self.maximumBatchSize, locations.count)
            }
            for (index, location) in locations.enumerated() {
                self.handleLocation(
                    location,
                    allowsMotionBridge: locations.count == 1 || index == locations.count - 1
                )
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.authorizationStatus = manager.authorizationStatus
            self.accuracyAuthorization = manager.accuracyAuthorization
            self.updateSignalQuality(using: self.location)
            switch manager.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                self.reconcileLocationDelivery()
                if self.wantsOneShotLocation && !self.wantsTracking && !self.wantsPreparation {
                    manager.requestLocation()
                }
            case .denied, .restricted:
                self.wantsPreparation = false
                self.reconcileLocationDelivery()
            case .notDetermined:
                break
            @unknown default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.wantsOneShotLocation = false
            // Cached accuracy is not evidence of current signal availability.
            self.signalQuality = .unavailable
            self.currentMotionSpeed = nil
            let technical = error as NSError
            if technical.domain == kCLErrorDomain,
               technical.code == CLError.locationUnknown.rawValue {
                return // Temporary GPS acquisition failure is expected.
            }
            ActivityDiagnosticLog.error(.lifecycle,
                "Location delivery failed domain=\(technical.domain) code=\(technical.code)")
        }
    }
}
