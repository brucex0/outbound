import Foundation
import Testing
@testable import Outbound

@Suite(.serialized)
struct HealthKitStoreTests {

    @MainActor
    @Test func importTypeDefaultsPersistPerAccountIncludingEmptySelection() throws {
        let suite = "health-import-types-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HealthImportStore(defaults: defaults)
        store.activateAccount("account-a")
        #expect(store.preferredActivityTypes == Set(ActivityType.allCases))
        store.setPreferredActivityTypes([.running])
        let reopened = HealthImportStore(defaults: defaults)
        reopened.activateAccount("account-a")
        #expect(reopened.preferredActivityTypes == [.running])
        reopened.activateAccount("account-b")
        #expect(reopened.preferredActivityTypes == Set(ActivityType.allCases))
        reopened.setPreferredActivityTypes([])
        #expect(reopened.preferredActivityTypes.isEmpty)
        reopened.activateAccount("account-a")
        #expect(reopened.preferredActivityTypes == [.running])
        reopened.activateAccount("account-b")
        #expect(reopened.preferredActivityTypes.isEmpty)
    }

    @MainActor
    @Test func healthImportStoreLoadsRecentWorkoutsFromService() async throws {
        let workout = ImportedWorkout(
            id: "health-workout-1",
            activityName: "Run",
            sourceName: "Apple Watch",
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            endedAt: Date(timeIntervalSince1970: 1_800_000_900),
            durationSeconds: 900,
            distanceMeters: 5000,
            energyBurnedKilocalories: 420,
            activityType: .running
        )
        let store = HealthImportStore(service: MockHealthKitService(recentWorkouts: [workout]))

        await store.refreshRecentWorkouts(limit: 1)

        #expect(store.recentWorkouts == [workout])
        #expect(store.lastErrorMessage == nil)
        #expect(store.isLoading == false)
    }

    @MainActor
    @Test func latestRecentWorkoutRefreshOwnsResultsErrorsAndLoading() async {
        var reads: [CheckedContinuation<[ImportedWorkout], Error>] = []
        let service = MockHealthKitService(recentWorkoutsLoader: {
            try await withCheckedThrowingContinuation { reads.append($0) }
        })
        let store = HealthImportStore(service: service)
        let outdatedSuccess = Task { await store.refreshRecentWorkouts() }
        while reads.count < 1 { await Task.yield() }
        let outdatedFailure = Task { await store.refreshRecentWorkouts() }
        while reads.count < 2 { await Task.yield() }
        let current = Task { await store.refreshRecentWorkouts() }
        while reads.count < 3 { await Task.yield() }

        reads[1].resume(throwing: MockError.healthUnavailable)
        await outdatedFailure.value
        #expect(store.isLoading)
        #expect(store.lastErrorMessage == nil)

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let outdated = ImportedWorkout(id: "outdated", activityName: "Run", sourceName: "Health", startedAt: start, endedAt: start.addingTimeInterval(900), durationSeconds: 900, distanceMeters: nil, energyBurnedKilocalories: nil, activityType: .running)
        reads[2].resume(returning: [])
        await current.value
        reads[0].resume(returning: [outdated])
        await outdatedSuccess.value
        #expect(store.recentWorkouts.isEmpty)
        #expect(!store.isLoading)
    }

    @MainActor
    @Test func ownedHealthCandidatesRespectEitherSaveThresholdAndExternalImportsStayAvailable() async throws {
        let suite = "health-short-session-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func workout(_ duration: Int, _ distance: Double?, owned: Bool = true) -> ImportedWorkout {
            .init(id: UUID().uuidString, activityName: "Run", sourceName: "Test Health",
                  startedAt: start, endedAt: start.addingTimeInterval(Double(duration)), durationSeconds: duration,
                  distanceMeters: distance, energyBurnedKilocalories: nil, activityType: .running,
                  plainstrideSessionUUID: owned ? UUID() : nil)
        }
        let short = workout(299, 499)
        let missingDistance = workout(299, nil)
        let durationOnly = workout(300, nil)
        let distanceOnly = workout(1, 500)
        let external = workout(1, 1, owned: false)
        let imports = HealthImportStore(service: MockHealthKitService(recentWorkouts: [short, missingDistance, durationOnly, distanceOnly, external]), defaults: defaults)
        await imports.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [], presentWhenFound: false)
        #expect(Set(imports.importCandidates.map(\.id)) == [durationOnly.id, distanceOnly.id, external.id])

        let store = ActivityStore(healthDetailsLoader: { _ in .empty })
        await store.activateAccount()
        let before = store.activities.count
        #expect(await store.importHealthWorkouts([short, missingDistance], requiresDuplicateReview: true).isEmpty)
        #expect(store.activities.count == before)
        #expect(await store.importHealthWorkouts([external]) == [external.id])
    }

    @MainActor
    @Test func healthImportStoreSurfacesServiceErrors() async throws {
        let store = HealthImportStore(service: MockHealthKitService(fetchRecentWorkoutsError: MockError.healthUnavailable))

        await store.refreshRecentWorkouts(limit: 2)

        #expect(store.recentWorkouts.isEmpty)
        #expect(store.lastErrorMessage == "Health data is unavailable for tests.")
        #expect(store.isLoading == false)
    }

    @Test func similarityRequiresConsistentSportTimingAndMetrics() {
        let start = Date(timeIntervalSince1970: 1_795_901_606)
        let saved = HealthWorkoutDuplicateMatcher.Evidence(activityType: .running, startedAt: start, endedAt: start.addingTimeInterval(2661), durationSeconds: 2661, distanceMeters: 6562)
        func evidence(offset: Double = 8, duration: Int = 2621, distance: Double? = 6192, sport: ActivityType = .running) -> HealthWorkoutDuplicateMatcher.Evidence {
            .init(activityType: sport, startedAt: start.addingTimeInterval(offset), endedAt: start.addingTimeInterval(offset + Double(duration)), durationSeconds: duration, distanceMeters: distance)
        }
        #expect(HealthWorkoutDuplicateMatcher.likelyMatch(saved, evidence()))
        #expect(!HealthWorkoutDuplicateMatcher.likelyMatch(saved, evidence(offset: 180)))
        #expect(!HealthWorkoutDuplicateMatcher.likelyMatch(saved, evidence(duration: 900, distance: 2000)))
        #expect(!HealthWorkoutDuplicateMatcher.likelyMatch(saved, evidence(distance: 4000)))
        #expect(!HealthWorkoutDuplicateMatcher.likelyMatch(saved, evidence(sport: .walking)))
        #expect(HealthWorkoutDuplicateMatcher.likelyMatch(saved, evidence(distance: nil)))
        #expect(!HealthWorkoutDuplicateMatcher.likelyMatch(saved, evidence(offset: 50, distance: nil)))
    }

    @MainActor
    @Test func reviewRetainsPendingAndOnlyExplicitSkipPersistsPerAccount() async throws {
        let suite = "health-import-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var account = "account-a"
        let start = Date(timeIntervalSince1970: 1_795_901_606)
        let saved = SavedActivity(id: UUID(), title: "Saturday Afternoon Run", guideNudge: "", reflection: nil, createdAt: start, startedAt: start, endedAt: start.addingTimeInterval(2661), durationSecs: 2661, distanceM: 6562, avgPace: nil, route: nil, photos: [], sync: nil)
        let workout = ImportedWorkout(id: "synthetic-health", activityName: "Run", sourceName: "Health Connect", startedAt: start.addingTimeInterval(8), endedAt: start.addingTimeInterval(2629), durationSeconds: 2621, distanceMeters: 6192, energyBurnedKilocalories: nil, activityType: .running)
        let store = HealthImportStore(service: MockHealthKitService(recentWorkouts: [workout]), defaults: defaults, accountProvider: { account })
        await store.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved], presentWhenFound: true)
        #expect(store.possibleDuplicates[workout.id] == [saved.title])
        store.closeReview()
        store.finishImport(importedIDs: ["some-other-id"])
        store.dismissCandidates()
        #expect(store.importCandidates == [workout])
        store.skipCandidate(id: workout.id)
        await store.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved], presentWhenFound: true)
        #expect(store.importCandidates.isEmpty)
        let reopened = HealthImportStore(service: MockHealthKitService(recentWorkouts: [workout]), defaults: defaults, accountProvider: { account })
        await reopened.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved], presentWhenFound: false)
        #expect(reopened.importCandidates.isEmpty)
        account = "account-b"
        await store.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved], presentWhenFound: true)
        #expect(store.importCandidates == [workout])
        await store.checkForNewWorkouts(existingExternalIDs: [workout.id], savedActivities: [saved], presentWhenFound: false)
        #expect(store.importCandidates.isEmpty)
        var exact = workout
        exact.plainstrideSessionUUID = UUID()
        let exactStore = HealthImportStore(service: MockHealthKitService(recentWorkouts: [exact]), defaults: defaults, accountProvider: { account })
        await exactStore.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved], presentWhenFound: false)
        #expect(exactStore.importCandidates == [exact])
        // A different nonnil UUID is still only a similarity hint, not exact recovery.
        #expect(exactStore.possibleDuplicates[exact.id] == [saved.title])
        let ambiguousStore = HealthImportStore(service: MockHealthKitService(recentWorkouts: [workout]), defaults: defaults, accountProvider: { account })
        await ambiguousStore.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved, saved], presentWhenFound: false)
        #expect(ambiguousStore.possibleDuplicates[workout.id]?.count == 2)
    }

    @MainActor
    @Test func watchSessionWithDifferentUUIDUsesReviewWithoutChangingThresholds() async throws {
        let suite = "watch-duplicate-review-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let phoneSession = UUID()
        let saved = SavedActivity(id: UUID(), title: "Synthetic phone run", guideNudge: "", reflection: nil,
            createdAt: start, startedAt: start, endedAt: start.addingTimeInterval(1702), durationSecs: 1458, distanceM: 3020, avgPace: nil,
            recordingSession: .init(sessionUUID: phoneSession, origin: .iPhone, recordingDevice: .phoneOnly,
                healthKitOwnership: .phoneWriteBack, healthKitWorkoutExternalReference: nil), route: nil, photos: [], sync: nil)
        var watch = ImportedWorkout(id: UUID().uuidString, activityName: "Run", sourceName: "Plainstride Watch",
            startedAt: start.addingTimeInterval(-10), endedAt: start.addingTimeInterval(1702), durationSeconds: 1709,
            distanceMeters: 3206, energyBurnedKilocalories: nil, activityType: .running, plainstrideSessionUUID: UUID())
        let store = HealthImportStore(service: MockHealthKitService(recentWorkouts: [watch]), defaults: defaults)
        await store.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved], presentWhenFound: false)
        #expect(store.possibleDuplicates[watch.id] == [saved.title])
        store.dismissCandidates()
        #expect(store.importCandidates == [watch])
        watch.plainstrideSessionUUID = phoneSession
        let exactStore = HealthImportStore(service: MockHealthKitService(recentWorkouts: [watch]), defaults: defaults)
        await exactStore.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved], presentWhenFound: false)
        #expect(exactStore.possibleDuplicates.isEmpty)
    }

    @MainActor
    @Test func automaticWatchImportHoldsLikelyMatchButExplicitOverrideStillImports() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let saved = SavedActivity(id: UUID(), title: "Automatic review fixture", guideNudge: "", reflection: nil,
            createdAt: start, startedAt: start, endedAt: start.addingTimeInterval(1702), durationSecs: 1458, distanceM: 3020,
            avgPace: nil, route: nil, photos: [], sync: nil)
        try await ActivityPersistence.shared.replaceOrInsert(saved)
        let watch = ImportedWorkout(id: UUID().uuidString, activityName: "Run", sourceName: "Plainstride Watch",
            startedAt: start.addingTimeInterval(-10), endedAt: start.addingTimeInterval(1702), durationSeconds: 1709,
            distanceMeters: 3206, energyBurnedKilocalories: nil, activityType: .running, plainstrideSessionUUID: UUID())
        let store = ActivityStore(healthDetailsLoader: { _ in .empty })
        await store.activateAccount()
        let before = store.activities.count
        #expect(await store.importHealthWorkouts([watch], requiresDuplicateReview: true) == [])
        #expect(store.activities.count == before)
        #expect(await store.importHealthWorkouts([watch]) == [watch.id])
        #expect(store.activities.count == before + 1)
        #expect(await store.importHealthWorkouts([watch]) == [watch.id])
        #expect(store.activities.count == before + 1)
        let unmatched = ImportedWorkout(id: UUID().uuidString, activityName: "Run", sourceName: "Plainstride Watch",
            startedAt: start.addingTimeInterval(3600), endedAt: start.addingTimeInterval(4500), durationSeconds: 900,
            distanceMeters: 2000, energyBurnedKilocalories: nil, activityType: .running, plainstrideSessionUUID: UUID())
        #expect(await store.importHealthWorkouts([unmatched], requiresDuplicateReview: true) == [unmatched.id])
        #expect(store.activities.count == before + 2)
        for activity in store.activities where activity.id == saved.id || activity.source.externalID == watch.id || activity.source.externalID == unmatched.id {
            try await ActivityPersistence.shared.delete(activity)
        }
    }

    @MainActor
    @Test(arguments: [PlainstrideWorkoutOrigin.iPhone, .appleWatch])
    func exactSessionIdentityRecoversWithoutCreatingAnotherActivity(_ origin: PlainstrideWorkoutOrigin) async throws {
        let start = Date(timeIntervalSince1970: 1_795_901_606)
        let session = UUID()
        let saved = SavedActivity(id: UUID(), title: "Exact identity fixture", guideNudge: "", reflection: nil, createdAt: start,
            startedAt: start, endedAt: start.addingTimeInterval(2661), durationSecs: 2661, distanceM: 6562, avgPace: nil,
            recordingSession: .init(sessionUUID: session, origin: origin == .appleWatch ? .appleWatch : .iPhone, recordingDevice: .phoneOnly, healthKitOwnership: .phoneWriteBack, healthKitWorkoutExternalReference: nil), route: nil, photos: [], sync: nil)
        try await ActivityPersistence.shared.replaceOrInsert(saved)
        defer { Task { try? await ActivityPersistence.shared.delete(saved) } }
        let store = ActivityStore(healthDetailsLoader: { _ in .empty })
        await store.activateAccount()
        let before = store.activities.count
        let workout = ImportedWorkout(id: UUID().uuidString, activityName: "Run", sourceName: "Plainstride", startedAt: start,
            endedAt: start.addingTimeInterval(2661), durationSeconds: 2661, distanceMeters: 6562, energyBurnedKilocalories: nil,
            activityType: .running, plainstrideSessionUUID: session)
        let imported = await store.importHealthWorkouts([workout], requiresDuplicateReview: true)
        #expect(imported == [workout.id])
        #expect(store.activities.count == before)
        #expect(store.activities.first(where: { $0.id == saved.id })?.recordingSession?.healthKitWorkoutExternalReference == workout.id)
        #expect(await store.importHealthWorkouts([workout]) == [workout.id])
        #expect(store.activities.count == before)
    }

    @MainActor
    @Test(arguments: [false, true])
    func automaticImportRechecksPhoneSaveAfterHealthDetailsLoad(exactSession: Bool) async throws {
        var detailGate: CheckedContinuation<HealthWorkoutDetails, Never>?
        let store = ActivityStore(healthDetailsLoader: { _ in
            if detailGate != nil { return .empty }
            return await withCheckedContinuation { detailGate = $0 }
        })
        await store.activateAccount()
        let before = store.activities.count
        let start = Date(timeIntervalSince1970: 1_800_200_000)
        let sessionUUID = UUID()
        let watch = ImportedWorkout(id: UUID().uuidString, activityName: "Run", sourceName: "Plainstride Watch",
            startedAt: start.addingTimeInterval(-10), endedAt: start.addingTimeInterval(1702), durationSeconds: 1709,
            distanceMeters: 3206, energyBurnedKilocalories: nil, activityType: .running, plainstrideSessionUUID: sessionUUID)
        let importing = Task { await store.importHealthWorkouts([watch], requiresDuplicateReview: true) }
        while detailGate == nil { await Task.yield() }
        let metadata = ActivityRecordingSessionMetadata(sessionUUID: exactSession ? sessionUUID : UUID(), origin: .iPhone,
            recordingDevice: .phoneOnly, healthKitOwnership: .phoneWriteBack, healthKitWorkoutExternalReference: nil)
        let summary = ActivitySummary(startedAt: start, endedAt: start.addingTimeInterval(1702), durationSecs: 1458,
            distanceM: 3020, avgPace: nil, sessionMetadata: metadata, trackPoints: [])
        let saved = try await store.save(summary: summary, photos: [], reflection: nil, recordingSession: metadata)
        detailGate?.resume(returning: .empty)
        let imported = await importing.value
        #expect(imported == (exactSession ? [watch.id] : []))
        #expect(store.activities.count == before + 1)
        #expect(store.activities.first(where: { $0.id == saved.id })?.recordingSession?.healthKitWorkoutExternalReference == (exactSession ? watch.id : nil))
        try await ActivityPersistence.shared.delete(saved)
    }

    @MainActor
    @Test func watchFirstSavedCallbacksAndHealthRecoveryPersistOneRun() async throws {
        let store = ActivityStore(healthDetailsLoader: { _ in .empty })
        await store.activateAccount()
        let before = store.activities.count
        let sessionUUID = UUID()
        let externalID = UUID().uuidString
        let start = Date(timeIntervalSince1970: 1_800_100_000)
        let identity = PlainstrideWorkoutIdentity(activity: .running, isIndoor: true, origin: .appleWatch, canonicalStartDate: start)
        let final = PlainstrideFinalWorkoutMetrics(averageBPM: nil, maximumBPM: nil, timeInZones: [],
            elapsedTime: 1712, distanceMeters: 3206, activeEnergyKilocalories: nil)
        let saved = try #require(await store.saveWatchWorkoutIfNeeded(sessionUUID: sessionUUID, identity: identity,
            finalMetrics: final, externalReference: externalID))
        #expect(await store.saveWatchWorkoutIfNeeded(sessionUUID: sessionUUID, identity: identity,
            finalMetrics: final, externalReference: externalID)?.id == saved.id)
        let health = ImportedWorkout(id: externalID, activityName: "Run", sourceName: "Plainstride Watch", startedAt: start,
            endedAt: start.addingTimeInterval(1712), durationSeconds: 1709, distanceMeters: 3206,
            energyBurnedKilocalories: nil, activityType: .running, plainstrideSessionUUID: sessionUUID)
        #expect(await store.importHealthWorkouts([health], requiresDuplicateReview: true) == [externalID])
        #expect(store.activities.count == before + 1)
        #expect(store.activities.filter { $0.recordingSession?.sessionUUID == sessionUUID }.count == 1)
        try await ActivityPersistence.shared.delete(saved)
    }

    @MainActor
    @Test func overlappingScanRetriesForNewAccountAndSharesSameAccountRead() async throws {
        let suite = "health-import-overlap-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var account = "a"
        var gates: [CheckedContinuation<HealthPersonalizationData, Error>] = []
        let service = MockHealthKitService(personalizationLoader: {
            try await withCheckedThrowingContinuation { gates.append($0) }
        })
        let store = HealthImportStore(service: service, defaults: defaults, accountProvider: { account })
        let old = Task { await store.checkForNewWorkouts(existingExternalIDs: [], presentWhenFound: false) }
        while gates.count < 1 { await Task.yield() }
        account = "b"
        let fresh = Task { await store.checkForNewWorkouts(existingExternalIDs: [], presentWhenFound: false) }
        let explicit = Task { await store.checkForNewWorkouts(existingExternalIDs: [], presentWhenFound: true) }
        for _ in 0..<10 { await Task.yield() }
        let start = Date(timeIntervalSince1970: 1_795_901_606)
        let candidate = ImportedWorkout(id: "b-workout", activityName: "Run", sourceName: "Health", startedAt: start, endedAt: start.addingTimeInterval(900), durationSeconds: 900, distanceMeters: nil, energyBurnedKilocalories: nil, activityType: .running)
        let empty = HealthPersonalizationData(dateOfBirth: nil, biologicalSex: .notSpecified, heightCentimeters: nil, weightKilograms: nil, recentWorkouts: [])
        gates[0].resume(returning: empty)
        while gates.count < 2 { await Task.yield() }
        gates[1].resume(returning: .init(dateOfBirth: nil, biologicalSex: .notSpecified, heightCentimeters: nil, weightKilograms: nil, recentWorkouts: [candidate]))
        await old.value; await fresh.value; await explicit.value
        #expect(gates.count == 2)
        #expect(store.importCandidates == [candidate])
        #expect(store.isReviewPresented)
    }

    @MainActor
    @Test func healthAuthorizationStoreUsesInitialSnapshotAndActionLabel() {
        let snapshot = HealthAuthorizationSnapshot(
            isHealthDataAvailable: true,
            requestState: .notRequested,
            workoutShareState: .notDetermined,
            readDataTypeTitles: ["Workouts"]
        )
        let store = HealthAuthorizationStore(service: MockHealthKitService(snapshot: snapshot))

        #expect(store.snapshot == snapshot)
        #expect(store.actionLabel == "Connect Apple Health")
    }

    @MainActor
    @Test func authorizationRequestWinsOverOlderRefresh() async {
        let initial = HealthAuthorizationSnapshot(isHealthDataAvailable: true, requestState: .notRequested, workoutShareState: .notDetermined, readDataTypeTitles: [])
        let reviewed = HealthAuthorizationSnapshot(isHealthDataAvailable: true, requestState: .reviewed, workoutShareState: .authorized, readDataTypeTitles: [])
        var resumeRefresh: CheckedContinuation<HealthAuthorizationSnapshot, Never>?
        var service = MockHealthKitService(snapshot: initial)
        service.requestAuthorizationResult = .success(reviewed)
        service.authorizationRefreshLoader = { await withCheckedContinuation { resumeRefresh = $0 } }
        let store = HealthAuthorizationStore(service: service)
        let refresh = Task { await store.refresh() }
        while resumeRefresh == nil { await Task.yield() }
        await store.requestAuthorization()
        #expect(store.snapshot == reviewed)
        resumeRefresh?.resume(returning: initial)
        await refresh.value
        #expect(store.snapshot == reviewed)
    }
    @MainActor
    @Test func reviewedRefreshClearsPreviousAuthorizationError() async {
        let unknown = HealthAuthorizationSnapshot(isHealthDataAvailable: true, requestState: .unknown, workoutShareState: .unknown, readDataTypeTitles: [])
        let reviewed = HealthAuthorizationSnapshot(isHealthDataAvailable: true, requestState: .reviewed, workoutShareState: .denied, readDataTypeTitles: [])
        var refreshedSnapshot = unknown
        let service = MockHealthKitService(
            snapshot: unknown,
            requestAuthorizationResult: .failure(MockError.healthUnavailable),
            authorizationRefreshLoader: { refreshedSnapshot }
        )
        let store = HealthAuthorizationStore(service: service)
        await store.requestAuthorization()
        #expect(store.snapshot == unknown)
        #expect(store.lastErrorMessage != nil)

        refreshedSnapshot = reviewed
        await store.refresh()
        #expect(store.snapshot == reviewed)
        #expect(store.lastErrorMessage == nil)
    }
}

private struct MockHealthKitService: HealthKitServing {
    var snapshot: HealthAuthorizationSnapshot = HealthAuthorizationSnapshot(
        isHealthDataAvailable: true,
        requestState: .unknown,
        workoutShareState: .unknown,
        readDataTypeTitles: []
    )
    var requestAuthorizationResult: Result<HealthAuthorizationSnapshot, Error>?
    var recentWorkouts: [ImportedWorkout] = []
    var fetchRecentWorkoutsError: Error?
    var recentWorkoutsLoader: (() async throws -> [ImportedWorkout])?
    var authorizationRefreshLoader: (() async -> HealthAuthorizationSnapshot)?
    var personalizationLoader: (() async throws -> HealthPersonalizationData)?

    func currentAuthorizationSnapshot() -> HealthAuthorizationSnapshot {
        snapshot
    }

    func refreshAuthorizationSnapshot() async -> HealthAuthorizationSnapshot {
        if let authorizationRefreshLoader { return await authorizationRefreshLoader() }
        return snapshot
    }

    func requestAuthorization() async throws -> HealthAuthorizationSnapshot {
        switch requestAuthorizationResult {
        case let .success(snapshot):
            return snapshot
        case let .failure(error):
            throw error
        case .none:
            return snapshot
        }
    }

    func fetchRecentWorkouts(limit: Int) async throws -> [ImportedWorkout] {
        if let recentWorkoutsLoader { return try await recentWorkoutsLoader() }
        if let fetchRecentWorkoutsError {
            throw fetchRecentWorkoutsError
        }
        return Array(recentWorkouts.prefix(limit))
    }

    func fetchPersonalizationData(since: Date) async throws -> HealthPersonalizationData {
        if let personalizationLoader { return try await personalizationLoader() }
        return .init(dateOfBirth: nil, biologicalSex: .notSpecified, heightCentimeters: nil, weightKilograms: nil, recentWorkouts: recentWorkouts)
    }

    func saveWorkout(_ activity: SavedActivity, sport: SportType, energyKilocalories: Double?) async throws {}
}

private enum MockError: LocalizedError {
    case healthUnavailable

    var errorDescription: String? {
        switch self {
        case .healthUnavailable:
            return "Health data is unavailable for tests."
        }
    }
}
