import CoreLocation
import Foundation

struct ActiveSessionSnapshot: Equatable {
    let recordedAt: Date
    let startedAt: Date?
    let elapsedSeconds: Int
    let distanceMeters: Double
    let currentPaceSecsPerKm: Double?
    let activityType: ActivityType
    let heartRate: Int?
    let location: SessionLocation?
    let isActive: Bool
    var paceEvidenceTimestamp: Date? = nil
    var movingSeconds: Int? = nil
    // Local-only sensor evidence; never included in cloud coaching or analytics.
    var cadenceStepsPerMinute: Int? = nil
    var cadenceEvidenceTimestamp: Date? = nil
    var isSimulated = false

    static var empty: ActiveSessionSnapshot {
        ActiveSessionSnapshot(
            recordedAt: Date(),
            startedAt: nil,
            elapsedSeconds: 0,
            distanceMeters: 0,
            currentPaceSecsPerKm: nil,
            activityType: .running,
            heartRate: nil,
            location: nil,
            isActive: false
        )
    }

    var distanceKilometers: Double {
        distanceMeters / 1000
    }

    var averagePaceSecsPerKm: Double? {
        activityType.plausibleAveragePace(
            durationSeconds: Double(movingSeconds ?? elapsedSeconds),
            distanceMeters: distanceMeters
        )
    }
}

nonisolated enum SessionCoachingPhase: String, Codable, Hashable, Sendable {
    case warmup
    case easy
    case work
    case recovery
    case walk
    case cooldown
    case open
}

nonisolated enum SessionPaceReference: String, Codable, Hashable, Sendable {
    case athleteReference = "athlete_reference"
    case absolute
}

nonisolated struct SessionPaceTarget: Codable, Hashable, Sendable {
    let reference: SessionPaceReference
    let targetSecondsPerKilometer: Double?
    let athleteReferenceOffsetSeconds: Double
    let fasterToleranceSeconds: Double
    let slowerToleranceSeconds: Double?

    init(
        reference: SessionPaceReference,
        targetSecondsPerKilometer: Double? = nil,
        athleteReferenceOffsetSeconds: Double = 0,
        fasterToleranceSeconds: Double,
        slowerToleranceSeconds: Double? = nil
    ) {
        self.reference = reference
        self.targetSecondsPerKilometer = targetSecondsPerKilometer
        self.athleteReferenceOffsetSeconds = athleteReferenceOffsetSeconds
        self.fasterToleranceSeconds = fasterToleranceSeconds
        self.slowerToleranceSeconds = slowerToleranceSeconds
    }

    func resolvedTarget(athleteReferencePace: Double?) -> Double? {
        let value: Double?
        switch reference {
        case .athleteReference:
            value = athleteReferencePace.map { $0 + athleteReferenceOffsetSeconds }
        case .absolute:
            value = targetSecondsPerKilometer
        }
        guard let value, value.isFinite, (60...3_600).contains(value) else { return nil }
        return value
    }
}

nonisolated struct SessionCoachingTarget: Codable, Hashable, Sendable {
    let phase: SessionCoachingPhase
    let pace: SessionPaceTarget?
    let recognizesTargetLock: Bool
    let paceEstimatePolicy: String?

    init(
        phase: SessionCoachingPhase,
        pace: SessionPaceTarget? = nil,
        recognizesTargetLock: Bool = false,
        paceEstimatePolicy: String? = nil
    ) {
        self.phase = phase
        self.pace = pace
        self.recognizesTargetLock = recognizesTargetLock
        self.paceEstimatePolicy = paceEstimatePolicy
    }

    static let warmup = SessionCoachingTarget(
        phase: .warmup,
        pace: SessionPaceTarget(
            reference: .athleteReference,
            athleteReferenceOffsetSeconds: 30,
            fasterToleranceSeconds: 20
        )
    )

    static let easy = SessionCoachingTarget(
        phase: .easy,
        pace: SessionPaceTarget(
            reference: .athleteReference,
            fasterToleranceSeconds: 20,
            slowerToleranceSeconds: 35
        ),
        recognizesTargetLock: true
    )

    static let work = SessionCoachingTarget(phase: .work)

    static let recovery = SessionCoachingTarget(
        phase: .recovery,
        pace: SessionPaceTarget(
            reference: .athleteReference,
            athleteReferenceOffsetSeconds: 45,
            fasterToleranceSeconds: 25
        )
    )

    static let walk = SessionCoachingTarget(phase: .walk)

    static let cooldown = SessionCoachingTarget(
        phase: .cooldown,
        pace: SessionPaceTarget(
            reference: .athleteReference,
            athleteReferenceOffsetSeconds: 60,
            fasterToleranceSeconds: 30
        )
    )

    static let open = SessionCoachingTarget(phase: .open)
}

nonisolated struct SessionIntentStep: Identifiable, Hashable, Codable, Sendable {
    nonisolated enum TransitionCountdown: String, Codable, Hashable, Sendable {
        case none
        case fiveSecond = "five_second"
    }

    let id: String
    let label: String
    let durationSeconds: Int
    let detail: String?
    let coachingTarget: SessionCoachingTarget?
    let transitionInstruction: String?
    let transitionLeadSeconds: Int?
    let transitionCountdown: TransitionCountdown?

    init(
        id: String,
        label: String,
        durationSeconds: Int,
        detail: String?,
        coachingTarget: SessionCoachingTarget? = nil,
        transitionInstruction: String? = nil,
        transitionLeadSeconds: Int? = nil,
        transitionCountdown: TransitionCountdown? = nil
    ) {
        self.id = id
        self.label = label
        self.durationSeconds = durationSeconds
        self.detail = detail
        self.coachingTarget = coachingTarget
        self.transitionInstruction = transitionInstruction
        self.transitionLeadSeconds = transitionLeadSeconds
        self.transitionCountdown = transitionCountdown
    }
}

/// Private retained server issuance; persists with the recording and upload outbox.
nonisolated struct CompletedWorkoutDisplayContext: Codable, Hashable {
    var workoutTitle: String
    let planTitleKey: String
    let dayNumber: Int
    let weekNumber: Int
}

nonisolated struct PerformedWorkoutReference: Codable, Hashable {
    let policyVersion: String
    let issuanceId: String
    let revision: String
    let plannedWorkoutId: String
    let planVersionId: String
    var performedAsIssued: Bool
    let workoutEditId: String?
    let workoutRevision: String?
    var displayContext: CompletedWorkoutDisplayContext? = nil

    func locallyModified() -> Self {
        var result = self
        result.performedAsIssued = false
        return result
    }
}

struct SessionWorkoutReference: Hashable, Codable {
    let source: String
    let id: String
    let version: Int?
    var workoutEditId: String? = nil
    var workoutRevision: String? = nil
    var performedWorkoutReference: PerformedWorkoutReference? = nil

    func locallyModified() -> Self {
        var result = self
        result.performedWorkoutReference = performedWorkoutReference?.locallyModified()
        return result
    }
}

nonisolated struct SessionWorkoutCueTrigger: Hashable, Codable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable {
        case distance
        case elapsedTime = "elapsed_time"
    }

    let type: Kind
    let startMeters: Double?
    let endMeters: Double?
    let startSeconds: Int?
    let endSeconds: Int?
}

nonisolated struct SessionWorkoutCue: Identifiable, Hashable, Codable, Sendable {
    nonisolated struct Effort: Hashable, Codable, Sendable {
        let rpeMin: Int
        let rpeMax: Int
        let feel: String
    }

    let id: String
    let trigger: SessionWorkoutCueTrigger
    let effort: Effort
    let instruction: String
    let cue: String
    let fallback: String
}

struct ActiveSessionCoachingSegment: Hashable {
    let id: String
    let target: SessionCoachingTarget
    let elapsedSeconds: Int
    let durationSeconds: Int?
}

enum RaceGoalMode: String, Codable, Hashable {
    case finish
    case targetTime = "target_time"
    case targetPace = "target_pace"
}

enum RacePacingStrategy: String, Codable, Hashable {
    case even
    case negativeSplit = "negative_split"
    case effortBased = "effort_based"
}

struct RaceExecutionIntent: Codable, Hashable {
    let distanceMeters: Double
    let goalMode: RaceGoalMode
    let goalTimeSeconds: Int?
    let targetPaceSecondsPerKilometer: Double?
    let pacingStrategy: RacePacingStrategy
    let recommendationSource: String

    var hasValidatedPaceTarget: Bool {
        guard let pace = targetPaceSecondsPerKilometer else { return false }
        return pace.isFinite && (120...1_200).contains(pace)
    }
}

struct SessionIntent: Identifiable, Hashable {
    let id: String
    let sport: SportType
    let title: String
    let detail: String
    let guideLine: String
    let startLabel: String
    let targetDistanceMeters: Double?
    let targetDurationSeconds: Int?
    let targetCalories: Int?
    let estimatedDistanceMeters: Double?
    let estimatedDurationSeconds: Int?
    let allowsCalorieGoal: Bool
    let routeName: String?
    let preparedRoute: PreparedRoute?
    let activityTypeOverride: ActivityType?
    let workoutSteps: [SessionIntentStep]
    let coachingTarget: SessionCoachingTarget?
    let workoutReference: SessionWorkoutReference?
    let workoutCues: [SessionWorkoutCue]
    let raceIntent: RaceExecutionIntent?
    var activityEvent: ActivityEventLaunchContext?
    let startedFromWorkoutReminder: Bool
    let startsStandaloneRouteSetup: Bool

    init(
        id: String,
        sport: SportType,
        title: String,
        detail: String,
        guideLine: String,
        startLabel: String,
        targetDistanceMeters: Double? = nil,
        targetDurationSeconds: Int? = nil,
        targetCalories: Int? = nil,
        estimatedDistanceMeters: Double? = nil,
        estimatedDurationSeconds: Int? = nil,
        allowsCalorieGoal: Bool = false,
        routeName: String? = nil,
        preparedRoute: PreparedRoute? = nil,
        activityTypeOverride: ActivityType? = nil,
        workoutSteps: [SessionIntentStep] = [],
        coachingTarget: SessionCoachingTarget? = nil,
        workoutReference: SessionWorkoutReference? = nil,
        workoutCues: [SessionWorkoutCue] = [],
        raceIntent: RaceExecutionIntent? = nil,
        activityEvent: ActivityEventLaunchContext? = nil,
        startedFromWorkoutReminder: Bool = false,
        startsStandaloneRouteSetup: Bool = false
    ) {
        self.id = id
        self.sport = sport
        self.title = title
        self.detail = detail
        self.guideLine = guideLine
        self.startLabel = startLabel
        self.targetDistanceMeters = targetDistanceMeters
        self.targetDurationSeconds = targetDurationSeconds
        self.targetCalories = targetCalories
        self.estimatedDistanceMeters = estimatedDistanceMeters
        self.estimatedDurationSeconds = estimatedDurationSeconds
        self.allowsCalorieGoal = allowsCalorieGoal
        self.routeName = routeName
        self.preparedRoute = preparedRoute
        self.activityTypeOverride = activityTypeOverride
        self.workoutSteps = workoutSteps
        self.coachingTarget = coachingTarget
        self.workoutReference = workoutReference
        self.workoutCues = workoutCues
        self.raceIntent = raceIntent
        self.activityEvent = activityEvent
        self.startedFromWorkoutReminder = startedFromWorkoutReminder
        self.startsStandaloneRouteSetup = startsStandaloneRouteSetup
    }

    var systemImage: String { sport.systemImage }

    var resolvedActivityType: ActivityType {
        activityTypeOverride ?? sport.activityType
    }

    var resolvedTargetDistanceMeters: Double? {
        if let targetDistanceMeters { return targetDistanceMeters }
        // Authored targets and phase prescriptions outrank descriptive text. A
        // planning explanation can mention weekly totals or estimated distances.
        guard targetCalories == nil, targetDurationSeconds == nil,
              estimatedDistanceMeters == nil, workoutSteps.isEmpty,
              workoutReference == nil else { return nil }
        guard preparedRoute == nil else { return nil }
        return SessionIntentGoalParser.distanceMeters(from: title)
            ?? SessionIntentGoalParser.distanceMeters(from: detail)
    }

    var resolvedTargetDurationSeconds: Int? {
        if let targetDurationSeconds { return targetDurationSeconds }
        guard targetCalories == nil, targetDistanceMeters == nil else { return nil }
        guard preparedRoute == nil else { return nil }
        let phaseDuration = workoutSteps.reduce(0) { $0 + max(0, $1.durationSeconds) }
        if phaseDuration > 0 { return phaseDuration }
        guard estimatedDurationSeconds == nil, workoutReference == nil else { return nil }
        return SessionIntentGoalParser.durationSeconds(from: detail)
    }

    var resolvedTargetCalories: Int? {
        targetCalories
    }

    var hasPlannedStructure: Bool {
        resolvedTargetDistanceMeters != nil
            || resolvedTargetDurationSeconds != nil
            || resolvedTargetCalories != nil
            || routeName != nil
            || !workoutSteps.isEmpty
    }

    func activeCoachingSegment(at elapsedSeconds: Int) -> ActiveSessionCoachingSegment? {
        let timedSteps = workoutSteps.filter { $0.durationSeconds > 0 }
        var boundary = 0
        for step in timedSteps {
            let start = boundary
            boundary += step.durationSeconds
            guard elapsedSeconds < boundary else { continue }
            guard let target = step.coachingTarget else { return nil }
            return ActiveSessionCoachingSegment(
                id: step.id,
                target: target,
                elapsedSeconds: max(0, elapsedSeconds - start),
                durationSeconds: step.durationSeconds
            )
        }

        if let last = timedSteps.last, let target = last.coachingTarget {
            return ActiveSessionCoachingSegment(
                id: last.id,
                target: target,
                elapsedSeconds: max(0, elapsedSeconds - max(0, boundary - last.durationSeconds)),
                durationSeconds: last.durationSeconds
            )
        }

        guard let coachingTarget else { return nil }
        return ActiveSessionCoachingSegment(
            id: "session",
            target: coachingTarget,
            elapsedSeconds: max(0, elapsedSeconds),
            durationSeconds: resolvedTargetDurationSeconds
        )
    }

    static let freestyleRun = SessionIntent(
        id: "freestyle-run",
        sport: .run,
        title: SportType.run.displayName,
        detail: String(localized: "activity.goal.freestyle.detail.short", defaultValue: "Run • no preset target"),
        guideLine: String(localized: "activity.goal.companion.freestyle", defaultValue: "No pressure. Just start where you are."),
        startLabel: String(localized: "Start now")
    )

    static let todayComfortableRun = SessionIntent(
        id: "today-comfortable-run",
        sport: .run,
        title: String(localized: "Easy run"),
        detail: String(localized: "Run · 30 min · conversational effort"),
        guideLine: String(localized: "Settle into a conversational effort and keep this one comfortable."),
        startLabel: String(localized: "Start workout"),
        targetDurationSeconds: 30 * 60,
        workoutSteps: [
            SessionIntentStep(
                id: "warmup",
                label: String(localized: "Warm-up"),
                durationSeconds: 5 * 60,
                detail: String(localized: "Very easy"),
                coachingTarget: .warmup
            ),
            SessionIntentStep(
                id: "relaxed",
                label: String(localized: "Relaxed"),
                durationSeconds: 20 * 60,
                detail: String(localized: "Conversational effort"),
                coachingTarget: .easy
            ),
            SessionIntentStep(
                id: "cooldown",
                label: String(localized: "Cool-down"),
                durationSeconds: 5 * 60,
                detail: String(localized: "Ease down"),
                coachingTarget: .cooldown
            ),
        ]
    )
}

nonisolated struct ActivityEventLaunchContext: Hashable, Codable, Sendable {
    let id: String
    let title: String
    let role: String
    let attendanceMode: String?
    let organizerName: String
}

enum SessionIntentGoalParser {
    nonisolated static func distanceMeters(from text: String) -> Double? {
        let lowercased = text.lowercased()
        guard !lowercased.contains("no preset") else { return nil }
        if lowercased.range(of: #"\b[0-9]+(?:\.[0-9]+)?\s*x\s*[0-9]"#, options: .regularExpression) != nil {
            return nil
        }

        let patterns: [(String, Double)] = [
            (#"([0-9]+(?:\.[0-9]+)?)\s*(?:km|kilometer|kilometers|kilómetro|kilómetros|公里)\b"#, 1000),
            (#"\b([0-9]+(?:\.[0-9]+)?)\s*k\b"#, 1000),
            (#"([0-9]+(?:\.[0-9]+)?)\s*(?:mi|mile|miles|milla|millas|英里)\b"#, 1609.344),
            (#"([0-9]+(?:\.[0-9]+)?)\s*(?:m|meter|meters|metro|metros|米)\b"#, 1)
        ]

        for (pattern, multiplier) in patterns {
            guard let value = firstNumber(in: lowercased, pattern: pattern) else { continue }
            if multiplier == 1, value < 100 { continue }
            return value * multiplier
        }

        return nil
    }

    nonisolated static func durationSeconds(from text: String) -> Int? {
        let lowercased = text.lowercased()
        guard !lowercased.contains("no preset") else { return nil }

        if let minutes = firstNumber(in: lowercased, pattern: #"([0-9]+(?:\.[0-9]+)?)\s*(?:min|mins|minute|minutes|minuto|minutos|分钟)\b"#) {
            return Int((minutes * 60).rounded())
        }

        if let hours = firstNumber(in: lowercased, pattern: #"([0-9]+(?:\.[0-9]+)?)\s*(?:hr|hrs|hour|hours|hora|horas|小时)\b"#) {
            return Int((hours * 3600).rounded())
        }

        return nil
    }

    nonisolated private static func firstNumber(in text: String, pattern: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }

        return Double(text[valueRange])
    }
}

struct SessionLocation: Equatable {
    let measuredAt: Date
    let latitude: Double
    let longitude: Double
    let altitudeMeters: Double
    let horizontalAccuracyMeters: Double
    let verticalAccuracyMeters: Double
    let speedMetersPerSecond: Double?
    let courseDegrees: Double?

    init(_ location: CLLocation, measuredAt: Date? = nil) {
        self.measuredAt = measuredAt ?? location.timestamp
        latitude = location.coordinate.latitude
        longitude = location.coordinate.longitude
        altitudeMeters = location.altitude
        horizontalAccuracyMeters = location.horizontalAccuracy
        verticalAccuracyMeters = location.verticalAccuracy
        speedMetersPerSecond = location.speed >= 0 ? location.speed : nil
        courseDegrees = location.course >= 0 ? location.course : nil
    }
}

/// Immutable workout execution only; route geometry and group attribution retain their existing journals.
struct SessionWorkoutRecoverySnapshot: Codable, Hashable {
    let id: String
    let sport: SportType
    let title: String
    let detail: String
    let guideLine: String
    let startLabel: String
    let targetDistanceMeters: Double?
    let targetDurationSeconds: Int?
    let targetCalories: Int?
    let estimatedDistanceMeters: Double?
    let estimatedDurationSeconds: Int?
    let allowsCalorieGoal: Bool
    let routeName: String?
    let activityTypeOverride: ActivityType?
    let workoutSteps: [SessionIntentStep]
    let coachingTarget: SessionCoachingTarget?
    let workoutReference: SessionWorkoutReference?
    let workoutCues: [SessionWorkoutCue]
    let raceIntent: RaceExecutionIntent?
    let startedFromWorkoutReminder: Bool
    init(_ intent: SessionIntent) {
        id = intent.id
        sport = intent.sport
        title = intent.title
        detail = intent.detail
        guideLine = intent.guideLine
        startLabel = intent.startLabel
        targetDistanceMeters = intent.targetDistanceMeters
        targetDurationSeconds = intent.targetDurationSeconds
        targetCalories = intent.targetCalories
        estimatedDistanceMeters = intent.estimatedDistanceMeters
        estimatedDurationSeconds = intent.estimatedDurationSeconds
        allowsCalorieGoal = intent.allowsCalorieGoal
        routeName = intent.routeName
        activityTypeOverride = intent.activityTypeOverride
        workoutSteps = intent.workoutSteps
        coachingTarget = intent.coachingTarget
        workoutReference = intent.workoutReference
        workoutCues = intent.workoutCues
        raceIntent = intent.raceIntent
        startedFromWorkoutReminder = intent.startedFromWorkoutReminder
    }
    func intent(preparedRoute: PreparedRoute?, activityEvent: ActivityEventLaunchContext?, preservesRouteName: Bool = true) -> SessionIntent {
        SessionIntent(
            id: id,
            sport: sport,
            title: title,
            detail: detail,
            guideLine: guideLine,
            startLabel: startLabel,
            targetDistanceMeters: targetDistanceMeters,
            targetDurationSeconds: targetDurationSeconds,
            targetCalories: targetCalories,
            estimatedDistanceMeters: estimatedDistanceMeters,
            estimatedDurationSeconds: estimatedDurationSeconds,
            allowsCalorieGoal: allowsCalorieGoal,
            routeName: preservesRouteName ? routeName : nil,
            preparedRoute: preparedRoute,
            activityTypeOverride: activityTypeOverride,
            workoutSteps: workoutSteps,
            coachingTarget: coachingTarget,
            workoutReference: workoutReference,
            workoutCues: workoutCues,
            raceIntent: raceIntent,
            activityEvent: activityEvent,
            startedFromWorkoutReminder: startedFromWorkoutReminder
        )
    }
}
