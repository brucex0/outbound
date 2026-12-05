#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Opt-in isolated simulator scenario; no HealthKit writes or authenticated network requests.
struct DebugHealthImportHarness: View {
    @StateObject private var activities = ActivityStore(healthDetailsLoader: { _ in .empty })
    @StateObject private var imports = HealthImportStore(service: DebugHealthImportService(), defaults: UserDefaults(suiteName: "health-import-duplicate-fixture")!)
    @StateObject private var measurements = MeasurementPreferences()
    @State private var ready = false

    var body: some View {
        Button("Review synthetic imports") { imports.isReviewPresented = true }
            .disabled(!ready)
            .sheet(isPresented: $imports.isReviewPresented) {
                HealthWorkoutImportView().environmentObject(activities).environmentObject(imports).environmentObject(measurements)
            }
            .task {
                do {
                    if ProcessInfo.processInfo.arguments.contains("-OutboundDebugHealthImportReset") {
                        UserDefaults(suiteName: "health-import-duplicate-fixture")?.removePersistentDomain(forName: "health-import-duplicate-fixture")
                        let fixtureIDs: Set<String> = ["possible-duplicate", "distinct-run"]
                        for activity in try await ActivityPersistence.shared.load() where activity.source.externalID.map(fixtureIDs.contains) == true {
                            try await ActivityPersistence.shared.delete(activity)
                        }
                    }
                    try await ActivityPersistence.shared.replaceOrInsert(DebugHealthImportService.saved)
                    await activities.activateAccount()
                    await imports.checkForNewWorkouts(existingExternalIDs: activities.importedHealthExternalIDs, savedActivities: activities.healthImportReviewActivities, presentWhenFound: true)
                    ready = true
                } catch {
                    ActivityDiagnosticLog.error(.persistence, "Synthetic Health review setup failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
    }
}

private struct DebugHealthImportService: HealthKitServing {
    static let start = ISO8601DateFormatter().date(from: "2026-11-28T21:33:26Z")!
    static var saved: SavedActivity {
        SavedActivity(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, title: "Saturday Afternoon Run", guideNudge: "", reflection: nil,
            createdAt: start, startedAt: start, endedAt: start.addingTimeInterval(2661), durationSecs: 2661, distanceM: 6562, avgPace: nil, route: nil, photos: [], sync: nil)
    }
    var workouts: [ImportedWorkout] {
        [ImportedWorkout(id: "possible-duplicate", activityName: "Run", sourceName: "Health Connect", startedAt: Self.start.addingTimeInterval(8), endedAt: Self.start.addingTimeInterval(2629), durationSeconds: 2621, distanceMeters: 6192, energyBurnedKilocalories: nil, activityType: .running),
         ImportedWorkout(id: "distinct-run", activityName: "Run", sourceName: "Apple Health", startedAt: Self.start.addingTimeInterval(3600), endedAt: Self.start.addingTimeInterval(4500), durationSeconds: 900, distanceMeters: 2000, energyBurnedKilocalories: nil, activityType: .running)]
    }
    func currentAuthorizationSnapshot() -> HealthAuthorizationSnapshot { .init(isHealthDataAvailable: true, requestState: .reviewed, workoutShareState: .unknown, readDataTypeTitles: []) }
    func refreshAuthorizationSnapshot() async -> HealthAuthorizationSnapshot { currentAuthorizationSnapshot() }
    func requestAuthorization() async throws -> HealthAuthorizationSnapshot { currentAuthorizationSnapshot() }
    func fetchRecentWorkouts(limit: Int) async throws -> [ImportedWorkout] { Array(workouts.prefix(limit)) }
    func fetchPersonalizationData(since: Date) async throws -> HealthPersonalizationData {
        .init(dateOfBirth: nil, biologicalSex: .notSpecified, heightCentimeters: nil, weightKilograms: nil, recentWorkouts: workouts)
    }
    func saveWorkout(_ activity: SavedActivity, sport: SportType, energyKilocalories: Double?) async throws {}
}
#endif
