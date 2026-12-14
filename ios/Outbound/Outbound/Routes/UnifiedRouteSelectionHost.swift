import SwiftUI

/// Attachment ownership is supplied by the presenting flow. Event drafts never
/// write Today selection, even in nested Saved or imported-route previews.
struct RouteSelectionContext {
    var updatesToday = true
    var defaultStart: LoopPlanningPlace? = nil
    var selectsForGarminExport = false

    func garminActionTitle(isCourse: Bool) -> String? {
        guard selectsForGarminExport else { return nil }
        return isCourse
            ? String(localized: "connections.flow.garmin_route_select", defaultValue: "Send to Garmin…")
            : String(localized: "connections.flow.garmin_route_unavailable", defaultValue: "Export unavailable")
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.analyticsManager) private var analytics
    let activity: ActivityType
    let distanceM: Double?
    let onSelect: (PreparedRoute?) -> Void
    let onCancel: () -> Void

    @State private var capabilityResolved = false
    @State private var mapFirstEnabled = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !capabilityResolved { ProgressView() }
                else if mapFirstEnabled, let planner = draft.planner {
                    LoopPlannerHost(presentation: planner, onSelect: { onSelect($0) },
                        onSavedSelection: onSelect, onCancel: onCancel, embedded: true)
                } else {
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
            .task {
                guard !capabilityResolved else { return }
                let account = ActivityAccountBoundary.current
                do { mapFirstEnabled = try await APIClient.shared.routePlanningCapabilities().mapFirstRouteFinderEnabled == true }
                catch {
                    if !Task.isCancelled { ActivityDiagnosticLog.error(.sync, "map_first_capabilities_failed category=\(ActivityDiagnosticLog.errorCategory(error))") }
                }
                guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return }
#if DEBUG
                // Verification opt-ins are never stored or compiled into Release.
                mapFirstEnabled = mapFirstEnabled || ProcessInfo.processInfo.arguments.contains("-OutboundDebugMapFirstRouteFinder")
#if OUTBOUND_MAP_FIRST_PHONE_PREVIEW
                // Explicit signed Debug build opt-in also works after a manual phone launch.
                mapFirstEnabled = true
#endif
#endif
                mapFirstEnabled = mapFirstEnabled && [.running, .walking, .hiking].contains(activity)
                if mapFirstEnabled {
                    draft.preparePlanner(activity: activity, distanceM: distanceM, preferences: preferences, store: store)
                    draft.planner?.session.enableMapFirst()
                }
                capabilityResolved = true
                await analytics?.track(.init(.featureExposed, properties: [.feature: .string("map_first_route_finder"), .result: .string(mapFirstEnabled ? "enabled" : "legacy")]))
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Back"), action: onCancel) }
            }
        }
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

/// Keep the explanation on the visible route preview without accepting the route.
struct RouteSelectionAction<Label: View>: View {
    @Environment(\.routeSelectionContext) private var context
    @Environment(\.analyticsManager) private var analytics
    @State private var showsGarminExportUnavailable = false
    let isCourse: Bool
    let action: () -> Void
    let label: Label

    init(isCourse: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.isCourse = isCourse
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button {
            if context.selectsForGarminExport && !isCourse {
                showsGarminExportUnavailable = true
                Task { await analytics?.track(.init(.featureExposed, properties: [
                    .feature: .string("connections_toolbar"), .result: .string("route_not_exportable")
                ])) }
            } else {
                action()
            }
        } label: {
            label
        }
        .background {
            Color.clear
                .alert(String(localized: "connections.flow.garmin_route_unavailable", defaultValue: "Export unavailable"),
                       isPresented: $showsGarminExportUnavailable) {
                    Button(String(localized: "OK"), role: .cancel) {}
                } message: {
                    Text(String(localized: "connections.flow.garmin_route_unsupported", defaultValue: "Choose a community route or one saved to your account to send it to Garmin."))
                }
                .tint(OutboundPalette.primaryText)
        }
    }
}
