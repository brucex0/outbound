#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Synthetic, isolated simulator evidence for normal Garmin presentation and export.
struct DebugGarminAttributionHarness: View {
    @EnvironmentObject private var activities: ActivityStore
    @State private var ready = false
    static let activity: SavedActivity = {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return SavedActivity(id: UUID(uuidString: "21000000-0000-4000-8000-000000000099")!,
            title: "Morning run", guideNudge: "", reflection: nil,
            createdAt: start, startedAt: start, endedAt: start.addingTimeInterval(1800),
            durationSecs: 1800, distanceM: 5_000, avgPace: 360,
            source: .init(kind: .garmin, displayName: "Garmin Connect", deviceName: ProcessInfo.processInfo.arguments.contains("-GarminAttributionLongModel") ? String(repeating: "Forerunner 965 ", count: 13) : ProcessInfo.processInfo.arguments.contains("-GarminAttributionUnknown") ? "unknown" : "Forerunner 910XT", externalID: "synthetic-attribution", importedAt: start),
            route: nil, photos: [], sync: nil)
    }()

    var body: some View {
        NavigationStack {
            List {
                NavigationLink("History") { ActivityHistoryView() }
                NavigationLink("Detail") { ActivityDetailView(activity: Self.activity, usesStoredActivity: false) }
                NavigationLink("Share card") {
                    GeometryReader { proxy in
                        ActivityShareCardView(activity: Self.activity, unitSystem: .metric,
                            mapImage: nil, avatarImage: nil, qrCodeImage: nil, appLogoImage: nil)
                            .frame(width: 1080, height: 1920)
                            .scaleEffect(min(proxy.size.width / 1080, proxy.size.height / 1920), anchor: .topLeading)
                    }
                }
                GarminStatisticsAttribution(includesGarminActivities: true)
            }
            .disabled(!ready)
            .task {
                do {
                    try await ActivityPersistence.shared.replaceOrInsert(Self.activity)
                    await activities.activateAccount()
                    ready = true
                } catch {
                    ActivityDiagnosticLog.error(.sync, "Garmin fixture operation=prepare error=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
        }
    }
}
#endif
