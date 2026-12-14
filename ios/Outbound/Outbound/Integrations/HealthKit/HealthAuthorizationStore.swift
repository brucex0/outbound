import Combine
import Foundation

struct ImportedWorkout: Identifiable, Equatable {
    let id: String
    let activityName: String
    let sourceName: String
    let startedAt: Date
    let endedAt: Date
    let durationSeconds: Int
    let distanceMeters: Double?
    let energyBurnedKilocalories: Double?
    let activityType: ActivityType

    var plainstrideSessionUUID: UUID? = nil
    var sourceBundleIdentifier: String? = nil

    var isRunning: Bool { activityType == .running }

    var summaryLine: String {
        summaryLine(unitSystem: .metric)
    }

    func summaryLine(unitSystem: MeasurementUnitSystem) -> String {
        let minutes = max(1, Int((Double(durationSeconds) / 60).rounded()))
        var parts = [String(format: String(localized: "health.import.minutes.format", defaultValue: "%d min"), locale: .autoupdatingCurrent, minutes)]

        if let distanceMeters {
            parts.append(unitSystem.distanceString(meters: distanceMeters))
        }

        if let energyBurnedKilocalories {
            parts.append("\(Int(energyBurnedKilocalories.rounded())) kcal")
        }

        return parts.joined(separator: " • ")
    }
}

@MainActor
final class HealthAuthorizationStore: ObservableObject {
    @Published private(set) var snapshot: HealthAuthorizationSnapshot
    @Published private(set) var isRefreshing = false
    @Published private(set) var isRequestingAccess = false
    @Published private(set) var lastErrorMessage: String?

    private let service: HealthKitServing
    private var authorizationRevision = 0

    init(service: HealthKitServing? = nil) {
#if DEBUG && targetEnvironment(simulator)
        let resolvedService: HealthKitServing = service ?? (ProcessInfo.processInfo.arguments.contains("-OutboundDebugConnections") ? DebugConnectionsHealthService() : HealthKitService())
#else
        let resolvedService = service ?? HealthKitService()
#endif
        self.service = resolvedService
        self.snapshot = resolvedService.currentAuthorizationSnapshot()
    }

    func refresh() async {
        guard !isRefreshing, !isRequestingAccess else { return }
        isRefreshing = true
        let revision = authorizationRevision
        let refreshedSnapshot = await service.refreshAuthorizationSnapshot()
        isRefreshing = false
        guard revision == authorizationRevision else { return }
        snapshot = refreshedSnapshot
        if refreshedSnapshot.requestState == .reviewed { lastErrorMessage = nil }
    }

    func requestAuthorization() async {
        guard snapshot.isHealthDataAvailable, !isRequestingAccess else { return }

        authorizationRevision += 1
        isRequestingAccess = true
        lastErrorMessage = nil

        do {
            snapshot = try await service.requestAuthorization()
        } catch {
            ActivityDiagnosticLog.error(.healthKit, "Health settings operation=request_authorization error=\(ActivityDiagnosticLog.errorCategory(error))")
            lastErrorMessage = HealthAuthorizationStore.message(for: error)
            snapshot = await service.refreshAuthorizationSnapshot()
        }

        isRequestingAccess = false
    }

    var actionLabel: String {
        switch snapshot.requestState {
        case .notRequested:
            return "Connect Apple Health"
        case .reviewed:
            return "Review Access"
        case .unknown:
            return "Check Access"
        case .unavailable:
            return "Unavailable"
        }
    }

    private static func message(for error: Error) -> String {
        if let localizedError = error as? LocalizedError,
           let description = localizedError.errorDescription {
            return description
        }
        return "Apple Health access could not be updated in this build."
    }
}

@MainActor
final class HealthImportStore: ObservableObject {
    @Published private(set) var recentWorkouts: [ImportedWorkout] = []
    @Published private(set) var possibleDuplicates: [String: [String]] = [:]
    @Published private(set) var importCandidates: [ImportedWorkout] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastErrorMessage: String?
    @Published var isReviewPresented = false

    private let service: HealthKitServing
    private let defaults: UserDefaults
    private let accountProvider: @MainActor () -> String?
    private let lastCheckKey = "apple_health_import_last_check_v1"
    private var accountID: String?
    private var accountRevision = 0
    private var recentWorkoutRefreshID: UUID?
    private var scanRevision: Int?
    private var scanWaiters: [CheckedContinuation<Void, Never>] = []
    private var dismissedIDsKey: String { "apple_health_import_dismissed_ids_v2.\(accountID ?? "local")" }

    // Defaults stay on this device and use the same account boundary as review decisions.
    private var preferredTypesKey: String { "apple_health_import_activity_types_v1.\(accountID ?? "local")" }

    var preferredActivityTypes: Set<ActivityType> {
        guard let values = defaults.stringArray(forKey: preferredTypesKey) else {
            return Set(ActivityType.allCases)
        }
        return Set(values.compactMap(ActivityType.init(rawValue:)))
    }

    func setPreferredActivityTypes(_ types: Set<ActivityType>) {
        defaults.set(types.map(\.rawValue).sorted(), forKey: preferredTypesKey)
    }

    func activateAccount(_ id: String?) {
        guard accountID != id else { return }
        accountID = id
        accountRevision += 1
        importCandidates = []
        possibleDuplicates = [:]
        isReviewPresented = false
    }

    func updatePossibleDuplicates(savedActivities: [SavedActivity]) {
        possibleDuplicates = Dictionary(uniqueKeysWithValues: importCandidates.compactMap { workout in
            // A shared session UUID is exact recovery, never similarity review.
            if let sessionUUID = workout.plainstrideSessionUUID,
               savedActivities.contains(where: { $0.recordingSession?.sessionUUID == sessionUUID }) { return nil }
            let matches = savedActivities.filter { HealthWorkoutDuplicateMatcher.likelyMatch(workout.duplicateEvidence, $0.duplicateEvidence) }
            return matches.isEmpty ? nil : (workout.id, matches.map(\.title))
        })
    }

    var hasDismissibleCandidates: Bool {
        importCandidates.contains { possibleDuplicates[$0.id] == nil }
    }

    func skipCandidate(id: String) {
        guard importCandidates.contains(where: { $0.id == id }) else { return }
        let prior = Set(defaults.stringArray(forKey: dismissedIDsKey) ?? [])
        defaults.set(Array(prior.union([id])).sorted(), forKey: dismissedIDsKey)
        importCandidates.removeAll { $0.id == id }
        possibleDuplicates.removeValue(forKey: id)
    }

    init(service: HealthKitServing? = nil, defaults: UserDefaults = .standard, accountProvider: @escaping @MainActor () -> String? = { AuthStore.currentUserId }) {
#if DEBUG && targetEnvironment(simulator)
        self.service = service ?? (ProcessInfo.processInfo.arguments.contains("-OutboundDebugConnections") ? DebugConnectionsHealthService() : HealthKitService())
#else
        self.service = service ?? HealthKitService()
#endif
        self.defaults = defaults
        self.accountProvider = accountProvider
    }

    func refreshRecentWorkouts(limit: Int = 3) async {
        let refreshID = UUID()
        recentWorkoutRefreshID = refreshID
        isLoading = true
        defer {
            if recentWorkoutRefreshID == refreshID {
                recentWorkoutRefreshID = nil
                isLoading = scanRevision != nil
            }
        }

        do {
            let workouts = try await service.fetchRecentWorkouts(limit: limit)
            guard recentWorkoutRefreshID == refreshID, !Task.isCancelled else { return }
            recentWorkouts = workouts
            lastErrorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard recentWorkoutRefreshID == refreshID, !Task.isCancelled else { return }
            recentWorkouts = []
            if let localizedError = error as? LocalizedError,
               let description = localizedError.errorDescription {
                lastErrorMessage = description
            } else {
                lastErrorMessage = "Recent Apple Health workouts could not be loaded."
            }
        }
    }


    func personalizationData(since: Date) async throws -> HealthPersonalizationData {
        try await service.fetchPersonalizationData(since: since)
    }

    func checkForNewWorkouts(existingExternalIDs: Set<String>, savedActivities: [SavedActivity] = [], presentWhenFound: Bool) async {
        activateAccount(accountProvider())
        let requestedRevision = accountRevision
        let requestedAccount = accountProvider()
        while let runningRevision = scanRevision {
            await withCheckedContinuation { scanWaiters.append($0) }
            guard !Task.isCancelled, requestedAccount == accountProvider() else { return }
            if runningRevision == requestedRevision, requestedRevision == accountRevision, accountID == accountProvider() {
                importCandidates.removeAll { existingExternalIDs.contains($0.id) }
                updatePossibleDuplicates(savedActivities: savedActivities)
                if presentWhenFound, !importCandidates.isEmpty { isReviewPresented = true }
                return
            }
            guard accountID == accountProvider() else { return }
        }
        let revision = accountRevision
        scanRevision = revision
        isLoading = true
        defer {
            scanRevision = nil
            isLoading = recentWorkoutRefreshID != nil
            let waiting = scanWaiters
            scanWaiters = []
            waiting.forEach { $0.resume() }
        }

        do {
            let initialStart = Calendar.current.date(byAdding: .weekOfYear, value: -8, to: Date()) ?? .distantPast
            // A Watch can stay offline for days; its workout may arrive much
            // later than its end date. UUID filtering makes this bounded rescan safe.
            let data = try await service.fetchPersonalizationData(since: initialStart)
            guard revision == accountRevision, accountID == accountProvider() else { return }
            let dismissedIDs = Set(defaults.stringArray(forKey: dismissedIDsKey) ?? [])
            let suppressedSessions = Set(defaults.stringArray(forKey: "watch.suppressedSessionIDs") ?? [])
            importCandidates = data.recentWorkouts.filter {
                ($0.plainstrideSessionUUID == nil || ActivitySaveEligibility.evaluate(durationSecs: $0.durationSeconds, distanceM: $0.distanceMeters ?? 0) == .eligible) &&
                !existingExternalIDs.contains($0.id) && !dismissedIDs.contains($0.id) &&
                    ($0.plainstrideSessionUUID.map { suppressedSessions.contains($0.uuidString) } != true) &&
                    ($0.plainstrideSessionUUID == nil || $0.plainstrideSessionUUID != PhoneWorkoutSessionCoordinator.shared.currentSessionUUID)
            }
            updatePossibleDuplicates(savedActivities: savedActivities)
            let legacyDismissed = Set(defaults.stringArray(forKey: "apple_health_import_dismissed_ids_v1") ?? [])
            importCandidates.removeAll { legacyDismissed.contains($0.id) && possibleDuplicates[$0.id] == nil }
            lastErrorMessage = nil
            if presentWhenFound, !importCandidates.isEmpty {
                isReviewPresented = true
            }
        } catch {
            guard revision == accountRevision else { return }
            ActivityDiagnosticLog.error(.healthKit, "Health import scan failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            lastErrorMessage = Self.message(for: error)
        }
    }

    func finishImport(importedIDs: Set<String>, closeReview: Bool = true) {
        importCandidates.removeAll { importedIDs.contains($0.id) }
        possibleDuplicates = possibleDuplicates.filter { !importedIDs.contains($0.key) }
        if importCandidates.isEmpty {
            defaults.set(Date(), forKey: lastCheckKey)
        }
        if closeReview { isReviewPresented = false }
    }

    func dismissCandidates() {
        // Inbox batch dismissal must not decide possible duplicates on the user's behalf.
        for id in importCandidates.map(\.id) where possibleDuplicates[id] == nil { skipCandidate(id: id) }
        isReviewPresented = false
    }

    func closeReview() {
        isReviewPresented = false
    }

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription
            ?? String(localized: "health.import.load_error", defaultValue: "Apple Health workouts could not be loaded.")
    }
}

/// Local deletion/discard must not be undone by delayed Watch Health sync.
@MainActor
enum WatchWorkoutImportSuppression {
    static func remember(_ metadata: ActivityRecordingSessionMetadata?) {
        guard let metadata, metadata.healthKitOwnership == .appleWatchPrimary else { return }
        let key = "watch.suppressedSessionIDs"
        let previous = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard !previous.contains(metadata.sessionUUID.uuidString) else { return }
        UserDefaults.standard.set(previous + [metadata.sessionUUID.uuidString], forKey: key)
    }
}
