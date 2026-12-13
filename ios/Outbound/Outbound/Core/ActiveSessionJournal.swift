import CoreLocation
import Foundation
import UIKit

struct LiveWorkoutSessionOptions: Codable {
    var voiceGuideEnabled: Bool?
    var aiCoachEnabled: Bool?
    var pauseAtGoalEnabled: Bool?
    var goal: ActivityGoal?
    var goalModeRawValue: String?
    var goalPauseHandled = false
}

struct ActiveSessionJournal {
    let startedAt: Date
    let elapsedSeconds: Int
    let movingTimeTracker: MovingTimeTracker?
    let completedAt: Date?
    let wasPaused: Bool
    let activityType: ActivityType?
    let liveWorkoutOptions: LiveWorkoutSessionOptions?
    let workoutSnapshot: SessionWorkoutRecoverySnapshot?
    let isIndoor: Bool?
    let indoorDistanceMeters: Double?
    let indoorWorkoutLocation: IndoorWorkoutLocation?
    let autoPauseEnabled: Bool?
    let walkingStepCount: Int?
    let cadenceTracker: RunningCadenceTracker?
    let companionType: ActivityCompanionType?
    let routeGuidanceRecoverySeed: RouteGuidanceRecoverySeed?
    let sessionMetadata: ActivityRecordingSessionMetadata?
    let heartRateEffortEngine: HeartRateEffortEngine?
    let lastWatchLifecycle: PlainstrideWorkoutLifecycle?
    let lastWatchMessageSequence: UInt64?
    let recoveryStage: ActiveSessionRecoveryStage
    let activityEvent: ActivityEventLaunchContext?
    let liveGroupSessionID: String?
    let goalDistanceAdjustmentMeters: Double?
    let runSimulation: RunSimulationState?
    let trackPoints: [JournalTrackPoint]

    init(
        startedAt: Date,
        elapsedSeconds: Int,
        movingTimeTracker: MovingTimeTracker? = nil,
        completedAt: Date? = nil,
        wasPaused: Bool,
        activityType: ActivityType?,
        liveWorkoutOptions: LiveWorkoutSessionOptions? = nil,
        workoutSnapshot: SessionWorkoutRecoverySnapshot? = nil,
        isIndoor: Bool? = nil,
        indoorDistanceMeters: Double? = nil,
        indoorWorkoutLocation: IndoorWorkoutLocation? = nil,
        autoPauseEnabled: Bool? = nil,
        walkingStepCount: Int? = nil,
        cadenceTracker: RunningCadenceTracker? = nil,
        companionType: ActivityCompanionType? = nil,
        routeGuidanceRecoverySeed: RouteGuidanceRecoverySeed?,
        sessionMetadata: ActivityRecordingSessionMetadata? = nil,
        heartRateEffortEngine: HeartRateEffortEngine? = nil,
        lastWatchLifecycle: PlainstrideWorkoutLifecycle? = nil,
        lastWatchMessageSequence: UInt64? = nil,
        recoveryStage: ActiveSessionRecoveryStage = .recording,
        activityEvent: ActivityEventLaunchContext? = nil,
        liveGroupSessionID: String? = nil,
        goalDistanceAdjustmentMeters: Double? = nil,
        runSimulation: RunSimulationState? = nil,
        trackPoints: [JournalTrackPoint] = []
    ) {
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
        self.movingTimeTracker = movingTimeTracker
        self.completedAt = completedAt
        self.wasPaused = wasPaused
        self.activityType = activityType
        self.liveWorkoutOptions = liveWorkoutOptions
        self.workoutSnapshot = workoutSnapshot
        self.isIndoor = isIndoor
        self.indoorDistanceMeters = indoorDistanceMeters
        self.indoorWorkoutLocation = indoorWorkoutLocation
        self.autoPauseEnabled = autoPauseEnabled
        self.walkingStepCount = walkingStepCount
        self.cadenceTracker = cadenceTracker
        self.companionType = companionType
        self.routeGuidanceRecoverySeed = routeGuidanceRecoverySeed
        self.sessionMetadata = sessionMetadata
        self.heartRateEffortEngine = heartRateEffortEngine
        self.lastWatchLifecycle = lastWatchLifecycle
        self.lastWatchMessageSequence = lastWatchMessageSequence
        self.recoveryStage = recoveryStage
        self.activityEvent = activityEvent
        self.liveGroupSessionID = liveGroupSessionID
        self.goalDistanceAdjustmentMeters = goalDistanceAdjustmentMeters
        self.runSimulation = runSimulation
        self.trackPoints = trackPoints
    }

    static func load() -> ActiveSessionJournal? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        do {
            let data = try Data(contentsOf: fileURL)
            let metadata = try JSONDecoder().decode(Metadata.self, from: data)
            return ActiveSessionJournal(
                startedAt: metadata.startedAt,
                elapsedSeconds: metadata.elapsedSeconds,
                movingTimeTracker: metadata.movingTimeTracker,
                completedAt: metadata.completedAt,
                wasPaused: metadata.wasPaused,
                activityType: metadata.activityType,
                liveWorkoutOptions: metadata.liveWorkoutOptions,
                workoutSnapshot: metadata.workoutSnapshot,
                isIndoor: metadata.isIndoor,
                indoorDistanceMeters: metadata.indoorDistanceMeters,
                indoorWorkoutLocation: metadata.indoorWorkoutLocation,
                autoPauseEnabled: metadata.autoPauseEnabled,
                walkingStepCount: metadata.walkingStepCount,
                cadenceTracker: metadata.cadenceTracker,
                companionType: metadata.companionType,
                routeGuidanceRecoverySeed: metadata.routeGuidanceRecoverySeed,
                sessionMetadata: metadata.sessionMetadata,
                heartRateEffortEngine: metadata.heartRateEffortEngine,
                lastWatchLifecycle: metadata.lastWatchLifecycle,
                lastWatchMessageSequence: metadata.lastWatchMessageSequence,
                recoveryStage: metadata.recoveryStage ?? .recording,
                activityEvent: metadata.activityEvent,
                liveGroupSessionID: metadata.liveGroupSessionID,
                goalDistanceAdjustmentMeters: metadata.goalDistanceAdjustmentMeters,
                runSimulation: metadata.runSimulation,
                trackPoints: ActiveSessionTrackJournal.load()
            )
        } catch {
            FeedbackDiagnosticHistory.shared.record(.recoveryReadFailed)
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery metadata load failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            return nil
        }
    }

    func checkpoint(newTrackPoints: [JournalTrackPoint], force: Bool, onSuccess: (@Sendable () -> Void)? = nil) {
        let metadata = Metadata(
            startedAt: startedAt,
            elapsedSeconds: elapsedSeconds,
            movingTimeTracker: movingTimeTracker,
            completedAt: completedAt,
            wasPaused: wasPaused,
            activityType: activityType,
            liveWorkoutOptions: liveWorkoutOptions,
            workoutSnapshot: workoutSnapshot,
            isIndoor: isIndoor,
            indoorDistanceMeters: indoorDistanceMeters,
            indoorWorkoutLocation: indoorWorkoutLocation,
            autoPauseEnabled: autoPauseEnabled,
            walkingStepCount: walkingStepCount,
            cadenceTracker: cadenceTracker,
            companionType: companionType,
            routeGuidanceRecoverySeed: routeGuidanceRecoverySeed,
            sessionMetadata: sessionMetadata,
            heartRateEffortEngine: heartRateEffortEngine,
            lastWatchLifecycle: lastWatchLifecycle,
            lastWatchMessageSequence: lastWatchMessageSequence,
            recoveryStage: recoveryStage,
            activityEvent: activityEvent,
            liveGroupSessionID: liveGroupSessionID,
            goalDistanceAdjustmentMeters: goalDistanceAdjustmentMeters,
            runSimulation: runSimulation
        )

        RecoveryCheckpointWriter.shared.submit(
            metadata: metadata, points: newTrackPoints,
            metadataURL: Self.fileURL, trackURL: ActiveSessionTrackJournal.fileURL,
            force: force, onSuccess: onSuccess
        )
    }

    static func clear(reason: ActiveSessionClearReason) {
        // Drain queued writes before deleting, so a discarded/saved session
        // cannot be resurrected by a late periodic checkpoint.
        RecoveryCheckpointWriter.shared.drainAndReset()
        let metadataPresent = FileManager.default.fileExists(atPath: fileURL.path)
        let metadataCleared = removeIfPresent(fileURL)
        let trackCleared = ActiveSessionTrackJournal.clear()
        let routeCleared = ActiveRouteGuidanceSnapshot.clear()
        let succeeded = metadataCleared && trackCleared && routeCleared
        FeedbackDiagnosticHistory.shared.record(succeeded ? .recoveryCleared : .recoveryClearFailed)
        ActivityDiagnosticLog.notice(
            .recovery,
            "Recovery artifacts cleared reason=\(reason.rawValue) metadata_present=\(metadataPresent) result=\(succeeded ? "success" : "failure")"
        )
    }

    private static func removeIfPresent(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Outbound", isDirectory: true)
            .appendingPathComponent("active-session.json")
    }

    nonisolated struct Metadata: Codable, Sendable {
        let startedAt: Date
        let elapsedSeconds: Int
        let movingTimeTracker: MovingTimeTracker?
        let completedAt: Date?
        let wasPaused: Bool
        let activityType: ActivityType?
        let liveWorkoutOptions: LiveWorkoutSessionOptions?
        var workoutSnapshot: SessionWorkoutRecoverySnapshot? = nil
        var isIndoor: Bool? = nil
        var indoorDistanceMeters: Double? = nil
        var indoorWorkoutLocation: IndoorWorkoutLocation? = nil
        let autoPauseEnabled: Bool?
        let walkingStepCount: Int?
        let cadenceTracker: RunningCadenceTracker?
        let companionType: ActivityCompanionType?
        let routeGuidanceRecoverySeed: RouteGuidanceRecoverySeed?
        let sessionMetadata: ActivityRecordingSessionMetadata?
        let heartRateEffortEngine: HeartRateEffortEngine?
        let lastWatchLifecycle: PlainstrideWorkoutLifecycle?
        let lastWatchMessageSequence: UInt64?
        let recoveryStage: ActiveSessionRecoveryStage?
        let activityEvent: ActivityEventLaunchContext?
        let liveGroupSessionID: String?
        let goalDistanceAdjustmentMeters: Double?
        let runSimulation: RunSimulationState?
    }
}

nonisolated enum ActiveSessionRecoveryStage: String, Codable, Sendable {
    case recording
    case awaitingSave
}

enum ActiveSessionClearReason: String {
    case newRecording = "new_recording"
    case saved
    case discarded
}

enum ActiveSessionTrackJournal {
    static func load() -> [JournalTrackPoint] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery track load failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            return []
        }
        guard !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        var malformedChunks = 0
        let points = data.split(separator: 0x0A).flatMap { line in
            do {
                return try decoder.decode([JournalTrackPoint].self, from: Data(line))
            } catch {
                malformedChunks += 1
                return []
            }
        }
        if malformedChunks > 0 {
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery track load skipped malformed_chunks=\(ActivityDiagnosticLog.countBucket(malformedChunks))"
            )
        }
        return points
    }

    @discardableResult
    static func append(_ points: [JournalTrackPoint]) -> Bool {
        guard !points.isEmpty else { return true }
        guard var data = try? JSONEncoder().encode(points) else { return false }
        data.append(0x0A)
        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                try data.write(to: fileURL, options: .atomic)
                return true
            }
            let file = try FileHandle(forWritingTo: fileURL)
            defer { try? file.close() }
            try file.seekToEnd()
            var appendedData = Data([0x0A])
            appendedData.append(data)
            try file.write(contentsOf: appendedData)
            try file.synchronize()
            return true
        } catch {
            return false
        }
    }

    static func clear() -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return true }
        do {
            try FileManager.default.removeItem(at: fileURL)
            return true
        } catch {
            return false
        }
    }

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Outbound", isDirectory: true)
            .appendingPathComponent("active-session-track.jsonl")
    }
}

@MainActor
enum ActiveSessionPhotoJournal {
    static func load() -> [(UIImage, PhotoMetadata)] {
        loadEntries().compactMap { entry in
            let imageURL = directoryURL.appendingPathComponent(entry.fileName)
            guard let image = UIImage(contentsOfFile: imageURL.path) else { return nil }
            return (image, entry.metadata)
        }
    }

    @discardableResult
    static func append(_ photo: (UIImage, PhotoMetadata)) -> Bool {
        let entry = Entry(metadata: photo.1)
        let imageURL = directoryURL.appendingPathComponent(entry.fileName)
        guard let imageData = photo.0.jpegData(compressionQuality: 0.9) else {
            ActivityDiagnosticLog.error(.recovery, "Recovery photo save failed error=image_encoding")
            return false
        }

        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try imageData.write(to: imageURL, options: .atomic)
            var entries = loadEntries()
            entries.append(entry)
            try save(entries)
            return true
        } catch {
            try? FileManager.default.removeItem(at: imageURL)
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery photo save failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            return false
        }
    }

    static func replace(with photos: [(UIImage, PhotoMetadata)]) {
        let cleared = clear()
        let saved = photos.map(append).allSatisfy { $0 }
        ActivityDiagnosticLog.notice(
            .recovery,
            "Recovery photo set replaced photos=\(ActivityDiagnosticLog.countBucket(photos.count)) result=\(cleared && saved ? "success" : "failure")"
        )
    }

    static func removePreActivityPhotos() {
        let entries = loadEntries()
        let removedEntries = entries.filter { $0.captureContext == .preActivity }
        guard !removedEntries.isEmpty else { return }
        let retainedEntries = entries.filter { $0.captureContext != .preActivity }

        if retainedEntries.isEmpty {
            clear()
            return
        }

        do {
            try save(retainedEntries)
            for entry in removedEntries {
                try? FileManager.default.removeItem(
                    at: directoryURL.appendingPathComponent(entry.fileName)
                )
            }
        } catch {
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery pre-activity photo removal failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            return
        }
    }

    @discardableResult
    static func clear() -> Bool {
        guard FileManager.default.fileExists(atPath: directoryURL.path) else { return true }
        do {
            try FileManager.default.removeItem(at: directoryURL)
            return true
        } catch {
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery photo clear failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            return false
        }
    }

    private static func loadEntries() -> [Entry] {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: manifestURL)
            return try JSONDecoder().decode(Manifest.self, from: data).photos
        } catch {
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery photo manifest load failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            return []
        }
    }

    private static func save(_ entries: [Entry]) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Manifest(photos: entries))
        try data.write(to: manifestURL, options: .atomic)
    }

    private static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Outbound", isDirectory: true)
            .appendingPathComponent("active-session-photos", isDirectory: true)
    }

    private static var manifestURL: URL {
        directoryURL.appendingPathComponent("manifest.json")
    }

    private struct Manifest: Codable {
        let photos: [Entry]
    }

    private struct Entry: Codable {
        let id: UUID
        let takenAt: Date
        let paceAtShot: Double?
        let hrAtShot: Int?
        let distAtShot: Double
        let latitude: Double?
        let longitude: Double?
        let captureContext: PhotoCaptureContext
        let isImported: Bool?

        init(metadata: PhotoMetadata) {
            id = UUID()
            takenAt = metadata.takenAt
            paceAtShot = metadata.paceAtShot
            hrAtShot = metadata.hrAtShot
            distAtShot = metadata.distAtShot
            latitude = metadata.coordinate?.latitude
            longitude = metadata.coordinate?.longitude
            captureContext = metadata.captureContext
            isImported = metadata.isImported
        }

        var fileName: String {
            "photo-\(id.uuidString).jpg"
        }

        var metadata: PhotoMetadata {
            let coordinate = latitude.flatMap { latitude in
                longitude.map { longitude in
                    CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
                }
            }
            return PhotoMetadata(
                takenAt: takenAt,
                paceAtShot: paceAtShot,
                hrAtShot: hrAtShot,
                distAtShot: distAtShot,
                coordinate: coordinate,
                captureContext: captureContext,
                isImported: isImported ?? false
            )
        }
    }
}

struct ActiveRouteGuidanceJournal: Codable, Equatable {
    let route: PreparedRoute
    let recoverySeed: RouteGuidanceRecoverySeed?
}

private struct ActiveRouteGuidanceSnapshot: Codable {
    let route: PreparedRoute

    static func load() -> PreparedRoute? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        do {
            let data = try Data(contentsOf: fileURL)
            let route = try JSONDecoder().decode(Self.self, from: data).route
            guard route.isUsableForGuidance else {
                ActivityDiagnosticLog.error(.recovery, "Recovery route load failed error=invalid_route")
                return nil
            }
            return route
        } catch {
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery route load failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            return nil
        }
    }

    static func save(route: PreparedRoute) {
        do {
            let data = try JSONEncoder().encode(Self(route: route))
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            ActivityDiagnosticLog.error(
                .recovery,
                "Recovery route save failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
        }
    }

    static func clear() -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return true }
        do {
            try FileManager.default.removeItem(at: fileURL)
            return true
        } catch {
            return false
        }
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Outbound", isDirectory: true)
            .appendingPathComponent("active-route-guidance.json")
    }
}

extension ActiveRouteGuidanceJournal {
    static func load(recoverySeed: RouteGuidanceRecoverySeed?) -> ActiveRouteGuidanceJournal? {
        ActiveRouteGuidanceSnapshot.load().map { ActiveRouteGuidanceJournal(route: $0, recoverySeed: recoverySeed) }
    }

    func saveRouteSnapshot() {
        ActiveRouteGuidanceSnapshot.save(route: route)
    }
}

nonisolated struct JournalTrackPoint: Codable, Sendable {
    let latitude: Double
    let longitude: Double
    let altitude: Double
    let horizontalAccuracy: Double
    let verticalAccuracy: Double
    let course: Double
    let courseAccuracy: Double
    let speed: Double
    let speedAccuracy: Double
    let timestamp: Date
    let startsNewSegment: Bool

    init(_ location: CLLocation, startsNewSegment: Bool = false) {
        latitude = location.coordinate.latitude
        longitude = location.coordinate.longitude
        altitude = location.altitude
        horizontalAccuracy = location.horizontalAccuracy
        verticalAccuracy = location.verticalAccuracy
        course = location.course
        courseAccuracy = location.courseAccuracy
        speed = location.speed
        speedAccuracy = location.speedAccuracy
        timestamp = location.timestamp
        self.startsNewSegment = startsNewSegment
    }

    var location: CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            altitude: altitude,
            horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: verticalAccuracy,
            course: course,
            courseAccuracy: courseAccuracy,
            speed: speed,
            speedAccuracy: speedAccuracy,
            timestamp: timestamp
        )
    }

    private enum CodingKeys: String, CodingKey {
        case latitude, longitude, altitude, horizontalAccuracy, verticalAccuracy
        case course, courseAccuracy, speed, speedAccuracy, timestamp, startsNewSegment
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        latitude = try container.decode(Double.self, forKey: .latitude)
        longitude = try container.decode(Double.self, forKey: .longitude)
        altitude = try container.decode(Double.self, forKey: .altitude)
        horizontalAccuracy = try container.decode(Double.self, forKey: .horizontalAccuracy)
        verticalAccuracy = try container.decode(Double.self, forKey: .verticalAccuracy)
        course = try container.decode(Double.self, forKey: .course)
        courseAccuracy = try container.decodeIfPresent(Double.self, forKey: .courseAccuracy) ?? -1
        speed = try container.decode(Double.self, forKey: .speed)
        speedAccuracy = try container.decodeIfPresent(Double.self, forKey: .speedAccuracy) ?? -1
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        startsNewSegment = try container.decodeIfPresent(Bool.self, forKey: .startsNewSegment) ?? false
    }
}
