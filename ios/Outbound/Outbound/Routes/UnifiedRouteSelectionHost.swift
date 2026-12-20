import SwiftUI

/// Attachment ownership is supplied by the presenting flow. Event drafts never
/// write Today selection, even in nested Saved or imported-route previews.
struct RouteSelectionContext {
    var updatesToday = true
    var isEmbeddedBrowser = false
    var sharedFinderModes = false
    var defaultStart: LoopPlanningPlace? = nil
    var selectsForGarminExport = false

    var garminActionTitle: String? {
        selectsForGarminExport ? String(localized: "connections.flow.garmin_route_select", defaultValue: "Send to Garmin…") : nil
    }
}
private struct RouteSelectionContextKey: EnvironmentKey {
    static let defaultValue = RouteSelectionContext()
}
extension EnvironmentValues {
    var routeSelectionContext: RouteSelectionContext {
        get { self[RouteSelectionContextKey.self] }
        set { self[RouteSelectionContextKey.self] = newValue }
    }
}

enum RouteSelectionMode: String, CaseIterable, Identifiable {
    case generate, nearby, saved
    var id: String { rawValue }
    var title: String {
        switch self {
        case .generate: String(localized: "route.mode.generate", defaultValue: "Generate")
        case .nearby: String(localized: "route.discovery.nearby", defaultValue: "Nearby")
        case .saved: String(localized: "route.discovery.saved", defaultValue: "Saved")
        }
    }
}

/// Opts an entry point into direct Saved management and preview-first Files import.
enum RouteFinderEntry {
    case today, workoutSetup, social, plannedActivity, joinedActivity, garmin, myRoutes, connectionFiles, debug

    var importAnalyticsFeature: String? {
        switch self {
        case .today: "today_route_import"
        case .workoutSetup: "workout_setup_route_import"
        case .social: "social_route_import"
        case .plannedActivity: "planned_activity_route_import"
        case .joinedActivity: "joined_activity_route_import"
        case .myRoutes: "my_routes_file_import"
        case .connectionFiles: "connection_route_file_import"
        case .garmin, .debug: nil
        }
    }

    var libraryTitle: String? {
        switch self {
        case .myRoutes, .connectionFiles: String(localized: "library.my_routes", defaultValue: "My Routes")
        case .debug: String(localized: "route.library.title.explore", defaultValue: "Explore Routes")
        default: nil
        }
    }
}

struct RouteFinderActions {
    let entry: RouteFinderEntry
    let onImport: () -> Void
    let onImportGoogle: () -> Void
    let savedRouteRequest: Int
}

/// Composes existing planner and library features without starting hidden work.
struct UnifiedRouteSelectionHost: View {
    @ObservedObject var draft: CommunityRouteSelectionDraft
    @EnvironmentObject private var store: CommunityRouteStore
    @EnvironmentObject private var preferences: MeasurementPreferences
    @Environment(\.routeSelectionContext) private var selectionContext
    @Environment(\.analyticsManager) private var analytics
    let activity: ActivityType
    let distanceM: Double?
    let onSelect: (PreparedRoute?) -> Void
    let onCancel: () -> Void
    var isActive = true
    let finderEntry: RouteFinderEntry
    var externalImportRequest = 0
    @State private var fileRequest = 0
    @State private var googleRequest = 0
    @State private var savedRouteRequest = 0
    @State private var handledExternalImportRequest = 0

    var body: some View {
        let actions = RouteFinderActions(entry: finderEntry, onImport: openFiles, onImportGoogle: openGoogle,
                                        savedRouteRequest: savedRouteRequest)
        planner(actions: actions)
            .modifier(RouteFileImport(entry: finderEntry, requestID: fileRequest, googleRequestID: googleRequest, isActive: isActive) {
                savedRouteRequest += 1
            })
            .onAppear(perform: handleExternalImport)
            .onChange(of: externalImportRequest) { _, _ in handleExternalImport() }
            .onChange(of: isActive) { _, active in
                if active { handleExternalImport() }
            }
    }

    private func handleExternalImport() {
        guard isActive, externalImportRequest > handledExternalImportRequest else { return }
        handledExternalImportRequest = externalImportRequest
        openFiles()
    }

    private func openFiles() {
        guard isActive, draft.belongsToCurrentPresentation else { return }
        fileRequest += 1
    }

    private func openGoogle() {
        guard isActive, draft.belongsToCurrentPresentation else { return }
        googleRequest += 1
    }

    private func planner(actions: RouteFinderActions) -> some View {
        NavigationStack {
            Group {
                if let planner = draft.planner {
                    LoopPlannerHost(presentation: planner, finderActions: actions, onSelect: { onSelect($0) },
                        onSavedSelection: onSelect, onCancel: onCancel, embedded: true)
                } else { ProgressView() }
            }
            .navigationTitle(String(localized: "record.setup.route", defaultValue: "Route"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .task(id: isActive) {
                guard isActive, draft.belongsToCurrentPresentation else { return }
                // Layout is shared even when generation/public discovery is unavailable.
                // Their data owners retain capability, sport and readiness gates.
                draft.preparePlanner(activity: activity, distanceM: distanceM, preferences: preferences, store: store)
                if let session = draft.planner?.session, !session.mapFirstEnabled {
                    session.enableMapFirst(sharedCreateDrafts: true)
                    if draft.routeMode == .generate { session.showCreate() }
                }
                await analytics?.track(.init(.featureExposed, properties: [
                    .feature: .string("map_first_route_finder"), .result: .string("shared")]))
            }
        }
    }
}

/// Social owns a private browsing draft; saving never changes the launch dock.
struct SocialRouteFinderView: View {
    @EnvironmentObject private var store: CommunityRouteStore
    @StateObject private var draft = CommunityRouteSelectionDraft(initialSelection: nil, usesLaunchPreferences: false)
    let importRequestID: Int
    let isActive: Bool

    var body: some View {
        UnifiedRouteSelectionHost(draft: draft, activity: .running, distanceM: nil,
            onSelect: { route in if let route { _ = store.launch(route) } }, onCancel: {},
            isActive: isActive, finderEntry: .social, externalImportRequest: importRequestID)
            .environment(\.routeSelectionContext, RouteSelectionContext(
                updatesToday: false, isEmbeddedBrowser: true, sharedFinderModes: true
            ))
            .onChange(of: isActive) { _, active in
                if active { draft.planner?.activateRequests(); draft.planner?.session.resumeRequests() }
                else { draft.planner?.suspendRequests() }
            }
    }
}

/// The My Routes page and Connections share the same list and open the same map for discovery and Create.
struct SavedRouteLibrary: View {
    @EnvironmentObject private var routes: CommunityRouteStore
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var preferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @State private var presenter = StableSheetPresenter()
    @State private var draft: CommunityRouteSelectionDraft?
    let entry: RouteFinderEntry

    var body: some View {
        RouteFindView(filter: .saved, entry: entry, showsClose: false, onExplore: openMap)
            .background { StableSheetPresentationHost(presenter: presenter).frame(width: 0, height: 0) }
    }

    private func openMap() {
        guard draft == nil else { return }
        let opening = CommunityRouteSelectionDraft(initialSelection: nil, presenter: presenter, usesLaunchPreferences: false)
        draft = opening
        opening.openRouteSelection(activity: .running, distanceM: nil, preferences: preferences, store: routes,
                                   authStore: authStore, analytics: analytics, finderEntry: entry,
                                   onCancel: { draft = nil }, onSelect: { route in
            draft = nil
            if let route { _ = routes.launch(route) }
        })
    }
}
