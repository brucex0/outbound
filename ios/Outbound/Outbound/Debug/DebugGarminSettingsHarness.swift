#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Isolated, synthetic presentation evidence. Never contacts Garmin or production.
struct DebugGarminSettingsHarness: View {
    var body: some View {
        NavigationStack {
            GarminSettingsView(store: GarminConnectionStore(api: FixtureAPI()))
        }
    }

    private struct FixtureAPI: GarminConnectionAPI {
        func garminStatus() async throws -> GarminConnectionStatus {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-GarminFixtureFailure") { throw URLError(.notConnectedToInternet) }
            return .init(available: !args.contains("-GarminFixtureUnavailable"),
                         connected: args.contains("-GarminFixtureConnected"),
                         activityImportEnabled: !args.contains("-GarminFixturePaused"), lastImportedAt: nil,
                         disconnectPending: args.contains("-GarminFixtureDisconnectPending"))
        }
        func startGarminAuthorization() async throws -> GarminAuthorizationResponse {
            throw URLError(.notConnectedToInternet)
        }
        func disconnectGarmin() async throws -> GarminConnectionStatus {
            throw URLError(.notConnectedToInternet)
        }
    }
}
#endif
