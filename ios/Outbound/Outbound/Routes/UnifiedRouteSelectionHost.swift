import SwiftUI

/// Attachment ownership is supplied by the presenting flow. Event drafts never
/// write Today selection, even in nested Saved or imported-route previews.
struct RouteSelectionContext {
    var updatesToday = true
    var isEmbeddedBrowser = false
    var sharedFinderModes = false
    var defaultStart: LoopPlanningPlace? = nil
    var selectsForGarminExport = false
    var socialActions: SocialRouteFinderActions? = nil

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

    var body: some View {
        NavigationStack {
            Group {
                if let planner = draft.planner {
                    LoopPlannerHost(presentation: planner, onSelect: { onSelect($0) },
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

struct SocialRouteFinderActions {
    let onImport: () -> Void
    let savedRouteRequest: Int
}

/// Social owns a private browsing draft; saving never changes the launch dock.
struct SocialRouteFinderView: View {
    @EnvironmentObject private var store: CommunityRouteStore
    @StateObject private var draft = CommunityRouteSelectionDraft(initialSelection: nil, usesLaunchPreferences: false)
    let importRequestID: Int
    let isActive: Bool
    @State private var fileRequest = 0
    @State private var savedRouteRequest = 0
    @State private var handledImportRequestID = 0

    var body: some View {
        UnifiedRouteSelectionHost(draft: draft, activity: .running, distanceM: nil,
            onSelect: { route in if let route { _ = store.launch(route) } }, onCancel: {}, isActive: isActive)
            .environment(\.routeSelectionContext, RouteSelectionContext(
                updatesToday: false, isEmbeddedBrowser: true, sharedFinderModes: true,
                socialActions: .init(onImport: openFiles, savedRouteRequest: savedRouteRequest)
            ))
            .modifier(SocialRouteFileImport(requestID: fileRequest, isActive: isActive) { savedRouteRequest += 1 })
            .onAppear { presentImportIfNeeded() }
            .onChange(of: importRequestID) { _, _ in presentImportIfNeeded() }
            .onChange(of: isActive) { _, active in
                if active { draft.planner?.activateRequests(); draft.planner?.session.resumeRequests(); presentImportIfNeeded() }
                else { draft.planner?.suspendRequests() }
            }
    }

    private func presentImportIfNeeded() {
        guard isActive, importRequestID > handledImportRequestID else { return }
        handledImportRequestID = importRequestID
        openFiles()
    }

    private func openFiles() {
        guard isActive else { return }
        fileRequest += 1
    }
}
