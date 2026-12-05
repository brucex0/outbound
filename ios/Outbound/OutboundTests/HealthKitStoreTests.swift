import Foundation
import Testing
@testable import Outbound

struct HealthKitStoreTests {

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
        #expect(exactStore.possibleDuplicates.isEmpty)
        let ambiguousStore = HealthImportStore(service: MockHealthKitService(recentWorkouts: [workout]), defaults: defaults, accountProvider: { account })
        await ambiguousStore.checkForNewWorkouts(existingExternalIDs: [], savedActivities: [saved, saved], presentWhenFound: false)
        #expect(ambiguousStore.possibleDuplicates[workout.id]?.count == 2)
    }

    @MainActor
    @Test func exactSessionIdentityRecoversWithoutCreatingAnotherActivity() async throws {
        let start = Date(timeIntervalSince1970: 1_795_901_606)
        let session = UUID()
        let saved = SavedActivity(id: UUID(), title: "Exact identity fixture", guideNudge: "", reflection: nil, createdAt: start,
            startedAt: start, endedAt: start.addingTimeInterval(2661), durationSecs: 2661, distanceM: 6562, avgPace: nil,
            recordingSession: .init(sessionUUID: session, origin: .iPhone, recordingDevice: .phoneOnly, healthKitOwnership: .phoneWriteBack, healthKitWorkoutExternalReference: nil), route: nil, photos: [], sync: nil)
        try await ActivityPersistence.shared.replaceOrInsert(saved)
        defer { Task { try? await ActivityPersistence.shared.delete(saved) } }
        let store = ActivityStore(healthDetailsLoader: { _ in .empty })
        await store.activateAccount()
        let before = store.activities.count
        let workout = ImportedWorkout(id: UUID().uuidString, activityName: "Run", sourceName: "Plainstride", startedAt: start,
            endedAt: start.addingTimeInterval(2661), durationSeconds: 2661, distanceMeters: 6562, energyBurnedKilocalories: nil,
            activityType: .running, plainstrideSessionUUID: session)
        let imported = await store.importHealthWorkouts([workout])
        #expect(imported == [workout.id])
        #expect(store.activities.count == before)
        #expect(store.activities.first(where: { $0.id == saved.id })?.recordingSession?.healthKitWorkoutExternalReference == workout.id)
        #expect(await store.importHealthWorkouts([workout]) == [workout.id])
        #expect(store.activities.count == before)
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
    var personalizationLoader: (() async throws -> HealthPersonalizationData)?

    func currentAuthorizationSnapshot() -> HealthAuthorizationSnapshot {
        snapshot
    }

    func refreshAuthorizationSnapshot() async -> HealthAuthorizationSnapshot {
        snapshot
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
