import SwiftUI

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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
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
            .navigationTitle(String(localized: "record.setup.route", defaultValue: "Route"))
            .navigationBarTitleDisplayMode(.inline)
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
