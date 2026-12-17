import SwiftUI

/// Attachment ownership is supplied by the presenting flow. Event drafts never
/// write Today selection, even in nested Saved or imported-route previews.
struct RouteSelectionContext {
    var updatesToday = true
    var savesToLibrary = false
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

/// Composes existing planner and library features without starting hidden work.
struct UnifiedRouteSelectionHost: View {
    @ObservedObject var draft: CommunityRouteSelectionDraft
    @EnvironmentObject private var store: CommunityRouteStore
    @EnvironmentObject private var preferences: MeasurementPreferences
    @Environment(\.routeSelectionContext) private var selectionContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.analyticsManager) private var analytics
    let activity: ActivityType
    let distanceM: Double?
    let onSelect: (PreparedRoute?) -> Void
    let onCancel: () -> Void
    var isActive = true

    @StateObject private var routeFinder = RouteFinderStore()
    @State private var showsRouteSearch = false
    @State private var capabilityResolved = false
    @State private var mapFirstEnabled = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !capabilityResolved { ProgressView() }
                else if mapFirstEnabled, let planner = draft.planner {
                    LoopPlannerHost(presentation: planner, onSelect: { onSelect($0) },
                        onSavedSelection: onSelect, onCancel: onCancel, embedded: true)
                } else if selectionContext.savesToLibrary {
                    if draft.routeMode == .generate, let planner = draft.planner {
                        Button(String(localized: "route.finder.manage", defaultValue: "Route library")) { selectMode(.nearby) }
                            .buttonStyle(OutboundButtonStyle(.secondary))
                            .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                            .padding(.horizontal, OutboundSpacing.screen).padding(.bottom, OutboundSpacing.compact)
                            .accessibilityIdentifier("route.find.return_library")
                        LoopPlannerHost(presentation: planner, onSelect: { onSelect($0) },
                            onSavedSelection: onSelect, onCancel: { selectMode(.nearby) }, embedded: true)
                    } else {
                        legacyFindAction
                        CommunityRouteLibraryView(embedded: true)
                    }
                } else {
                if selectionContext.sharedFinderModes { legacyFindAction }
                modeControl
                    .padding(.horizontal, OutboundSpacing.screen)
                    .padding(.bottom, OutboundSpacing.compact)
                if draft.routeMode == .generate {
                    if let planner = draft.planner {
                        LoopPlannerHost(presentation: planner, onSelect: { onSelect($0) },
                            onSavedSelection: onSelect, onCancel: onCancel, embedded: true)
                    }
                } else {
                    CommunityRouteLibraryView(selection: draft.selectedRoute, onClose: onCancel, onSelect: onSelect)
                        .planningContext(activity: activity, distanceM: distanceM)
                        .unifiedMode(draft.routeMode == .saved ? .mine : .discover, onGenerate: { selectMode(.generate) })
                }
                }
            }
            .navigationTitle(String(localized: "record.setup.route", defaultValue: "Route"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(mapFirstEnabled ? .hidden : .automatic, for: .navigationBar)
            .task(id: isActive) {
                guard isActive, !capabilityResolved else { return }
                let account = ActivityAccountBoundary.current
                do { mapFirstEnabled = try await APIClient.shared.routePlanningCapabilities().mapFirstRouteFinderEnabled == true }
                catch {
                    if !Task.isCancelled { ActivityDiagnosticLog.error(.sync, "map_first_capabilities_failed category=\(ActivityDiagnosticLog.errorCategory(error))") }
                }
                guard isActive, !Task.isCancelled, account == ActivityAccountBoundary.current else { return }
#if DEBUG
                // Verification opt-ins are never stored or compiled into Release.
                mapFirstEnabled = mapFirstEnabled || ProcessInfo.processInfo.arguments.contains("-OutboundDebugMapFirstRouteFinder")
#if OUTBOUND_MAP_FIRST_PHONE_PREVIEW
                // Explicit signed Debug build opt-in also works after a manual phone launch.
                mapFirstEnabled = true
#endif
#endif
                mapFirstEnabled = selectionContext.selectsForGarminExport || (mapFirstEnabled && [.running, .walking, .hiking].contains(activity))
                if mapFirstEnabled {
                    draft.preparePlanner(activity: activity, distanceM: distanceM, preferences: preferences, store: store)
                    draft.planner?.session.enableMapFirst(sharedCreateDrafts: selectionContext.sharedFinderModes)
                }
                capabilityResolved = true
                await analytics?.track(.init(.featureExposed, properties: [.feature: .string("map_first_route_finder"), .result: .string(mapFirstEnabled ? "enabled" : "legacy")]))
            }
            .sheet(isPresented: $showsRouteSearch) {
                RouteFindView(near: nil, finder: routeFinder, onUse: { route in
                    guard !selectionContext.updatesToday || ActivityLaunchPreferenceStore.selectRoute(route.preservingWorkoutContext()) else { return }
                    onSelect(route.preservingWorkoutContext())
                }, onCustomize: legacyCustomization)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Back"), action: onCancel) }
            }
        }
    }

    private var legacyCustomization: ((PreparedRoute) -> Void)? {
        guard selectionContext.sharedFinderModes, !selectionContext.selectsForGarminExport,
              [.running, .walking, .hiking].contains(activity) else { return nil }
        return { route in
            guard draft.belongsToCurrentPresentation else { return }
            preparePlanner()
            guard draft.planner?.prepareCustomization(route) == true else { return }
            draft.selectMode(.generate)
            track("route_library_tab", mode: .generate)
        }
    }

    private var legacyFindAction: some View {
        Button { showsRouteSearch = true } label: {
            Label(String(localized: "route.find.search", defaultValue: "Search routes"), systemImage: "magnifyingglass").outboundTapTarget()
        }.buttonStyle(OutboundButtonStyle(.secondary))
            .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
            .padding(.horizontal, OutboundSpacing.screen).padding(.bottom, OutboundSpacing.compact)
            .accessibilityIdentifier("route.find.open")
    }

    @ViewBuilder private var modeControl: some View {
        if dynamicTypeSize >= .xxxLarge {
            ScrollView(.horizontal) {
                HStack(spacing: OutboundSpacing.compact) {
                    ForEach(RouteSelectionMode.allCases) { mode in
                        Button { selectMode(mode) } label: { Text(mode.title).outboundTapTarget() }
                            .buttonStyle(OutboundButtonStyle(.choice(isSelected: draft.routeMode == mode)))
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        } else {
            Picker(String(localized: "record.setup.route", defaultValue: "Route"), selection: Binding(
                get: { draft.routeMode }, set: { selectMode($0) }
            )) {
                ForEach(RouteSelectionMode.allCases) { mode in Text(mode.title).tag(mode) }
            }.pickerStyle(.segmented)
        }
    }

    private func preparePlanner() { draft.preparePlanner(activity: activity, distanceM: distanceM, preferences: preferences, store: store) }
    private func selectMode(_ mode: RouteSelectionMode) {
        guard mode != draft.routeMode else { return }
        if mode == .generate { preparePlanner() }
        draft.selectMode(mode)
        track("route_library_tab", mode: mode)
    }
    private func track(_ change: String, mode: RouteSelectionMode) {
        Task { await analytics?.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string(change), .selectionType: .string(mode.rawValue)
        ])) }
    }
}

/// Social owns a private browsing draft; saving never changes the launch dock.
struct SocialRouteFinderView: View {
    @StateObject private var draft = CommunityRouteSelectionDraft(initialSelection: nil, usesLaunchPreferences: false)
    let importRequestID: Int
    let isActive: Bool
    @State private var showsLibrary = false
    @State private var handledImportRequestID = 0
    var body: some View {
        UnifiedRouteSelectionHost(draft: draft, activity: .running, distanceM: nil,
            onSelect: { _ in }, onCancel: {}, isActive: isActive)
            .environment(\.routeSelectionContext, RouteSelectionContext(updatesToday: false, savesToLibrary: true, sharedFinderModes: true))
            .sheet(isPresented: $showsLibrary) { NavigationStack { CommunityRouteLibraryView(importRequestID: importRequestID) } }
            .onAppear { presentImportIfNeeded() }
            .onChange(of: importRequestID) { _, _ in presentImportIfNeeded() }
            .onChange(of: isActive) { _, active in
                if active { draft.planner?.activateRequests(); draft.planner?.session.resumeRequests(); presentImportIfNeeded() }
                else { draft.planner?.suspendRequests() }
            }
    }
    private func presentImportIfNeeded() {
        guard isActive, importRequestID > handledImportRequestID else { return }
        handledImportRequestID = importRequestID; showsLibrary = true
    }

}
