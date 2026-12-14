#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// In-memory header fixture. No pairing, authorization, account or recording mutation.
struct DebugConnectionsHarness: View {
    static var garminStatus: GarminConnectionStatus {
        let arguments = ProcessInfo.processInfo.arguments
        let linked = arguments.firstIndex(of: "-OutboundDebugConnectionsCount").map { index in
            arguments.indices.contains(index + 1) && arguments[index + 1] == "2"
        } ?? false
        let paused = arguments.contains("-OutboundDebugGarminImportPaused")
        let waiting = arguments.contains("-OutboundDebugGarminImportWaiting")
        var status = GarminConnectionStatus(available: true, connected: linked,
            activityImportEnabled: linked && !paused, lastImportedAt: linked && !waiting ? "2026-12-12T16:42:00Z" : nil)
        status.exportEnabled = true
        return status
    }

    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Open pushed page") {
                    List { Text("Existing content") }
                        .navigationTitle("Details")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Save") {} } }
                }
                Text("Connection focus never changes workout settings")
                TextField("Example input", text: .constant(""))
            }
            .navigationTitle("Connections preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ConnectionsButton()
                    Button {} label: { Image(systemName: "bell") }
                }
            }
        }
    }
}
/// Deterministic permission states, with no Health samples or system authorization.
struct DebugConnectionsHealthService: HealthKitServing {
    func currentAuthorizationSnapshot() -> HealthAuthorizationSnapshot {
        let arguments = ProcessInfo.processInfo.arguments
        let state = arguments.firstIndex(of: "-OutboundDebugHealthState").flatMap { index in
            arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        } ?? "reviewed"
        return .init(isHealthDataAvailable: true, requestState: state == "notRequested" ? .notRequested : (state == "unknown" ? .unknown : .reviewed), workoutShareState: .unknown, readDataTypeTitles: [])
    }
    func refreshAuthorizationSnapshot() async -> HealthAuthorizationSnapshot { currentAuthorizationSnapshot() }
    func requestAuthorization() async throws -> HealthAuthorizationSnapshot { currentAuthorizationSnapshot() }
    func fetchRecentWorkouts(limit: Int) async throws -> [ImportedWorkout] { [] }
    func fetchPersonalizationData(since: Date) async throws -> HealthPersonalizationData {
        .init(dateOfBirth: nil, biologicalSex: .notSpecified, heightCentimeters: nil, weightKilograms: nil, recentWorkouts: [])
    }
    func saveWorkout(_ activity: SavedActivity, sport: SportType, energyKilocalories: Double?) async throws { }
}
#endif
