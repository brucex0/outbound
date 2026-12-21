import Combine
import CoreLocation
import MapKit
import SwiftUI

#if DEBUG
struct DebugCommunityRouteLibraryHarness: View {
    @StateObject private var store = CommunityRouteStore(initialDiscovered: [HarvestHalfMarathonSimulation.communityRoute])
    @StateObject private var measurementPreferences = MeasurementPreferences()
    @StateObject private var finder: RouteFinderStore

    init() {
        let finder = RouteFinderStore()
        finder.search = { request in
            let route = RouteFindSummary.community(HarvestHalfMarathonSimulation.communityRoute)
            let matchesName = request.q.map { route.name.localizedStandardContains($0) } ?? true
            let appears = matchesName && request.savedOnly != true && request.raceOnly != true
            return .init(routes: appears ? [route] : [], nextCursor: nil)
        }
        _finder = StateObject(wrappedValue: finder)
    }

    var body: some View {
        NavigationStack { RouteFindView(entry: .debug, showsClose: false, finder: finder) }
            .environmentObject(store)
            .environmentObject(measurementPreferences)
            .preferredColorScheme(.light)
    }
}
#endif

struct SharedRouteImportPreview: View {
    @ObservedObject var importCoordinator: GPXShareImportCoordinator
    let draft: RouteImportDraft
    let isCurrentAccount: () -> Bool
    let close: () -> Void
    let use: (PreparedRoute) -> Bool

    var body: some View {
        RouteImportPreview(
            draft: draft, isCurrentAccount: isCurrentAccount,
            onClose: close,
            onSaved: { _ in importCoordinator.finishPreview(id: draft.id) },
            onUse: use
        )
        .overlay(alignment: .top) {
            GPXShareFeedbackToast(feedback: importCoordinator.feedback)
                .allowsHitTesting(false)
        }
    }
}

struct GPXShareFeedbackToast: View {
    let feedback: GPXShareImportCoordinator.Feedback?

    var body: some View {
        if let feedback {
            RouteToast(
                message: feedback.message,
                systemImage: feedback.isSuccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
            )
            .padding(.horizontal, OutboundSpacing.screen)
            .accessibilityIdentifier("route.share.feedback")
        }
    }
}

struct SavedMapsRoutePreview: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @State private var showsTip: Bool
    @State private var distanceM: Double?
    let route: PreparedRoute
    let close: () -> Void
    let use: () -> Void

    init(route: PreparedRoute, showsTip: Bool, close: @escaping () -> Void, use: @escaping () -> Void) {
        self.route = route
        _showsTip = State(initialValue: showsTip)
        self.close = close
        self.use = use
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: OutboundSpacing.section) {
                    RoutePreviewMap(route: route)
                        .frame(height: 280)
                        .clipShape(RoundedRectangle(cornerRadius: OutboundRadius.card))
                    VStack(spacing: OutboundSpacing.compact) {
                        Text(route.name)
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        if let distanceM {
                            Text(measurementPreferences.unitSystem.distanceString(meters: distanceM, fractionDigits: 1))
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .multilineTextAlignment(.center)
                    Button(action: use) {
                        Text("route.planner.use_short")
                            .outboundTapTarget()
                    }
                    .buttonStyle(OutboundButtonStyle(.primary))
                    .accessibilityIdentifier("route.share.saved.use")

                    if showsTip { shareTip }
                }
                .padding(OutboundSpacing.screen)
            }
            .navigationTitle(RouteImportText.saved)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(RouteImportText.close, action: close)
                        .accessibilityIdentifier("route.share.saved.close")
                }
            }
            .task {
                let meters = await Task.detached(priority: .userInitiated) { route.canonicalDistanceM }.value
                guard !Task.isCancelled else { return }
                distanceM = meters
            }
        }
    }

    private var shareTip: some View {
        HStack(alignment: .top, spacing: OutboundSpacing.standard) {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text("share_faster_title", tableName: "RouteImport")
                    .font(.subheadline.weight(.semibold))
                Text("share_faster_detail", tableName: "RouteImport")
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                showsTip = false
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(OutboundIconButtonStyle())
            .accessibilityLabel(Text("share_faster_dismiss", tableName: "RouteImport"))
            .accessibilityIdentifier("route.share.saved.dismiss_tip")
        }
        .padding(OutboundSpacing.standard)
        .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.card))
    }
}

private struct PreparedRoutePreview: View {
    @Environment(\.routeSelectionContext) private var selectionContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var store: CommunityRouteStore
    let route: PreparedRoute
    let onUse: ((PreparedRoute) -> Void)?
    private let onLaunch: ((PreparedRoute) -> Bool)?
    private let close: (() -> Void)?
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @State private var reversed = false
    @State private var distanceM: Double?
    @State private var showsDeleteConfirmation = false
    @State private var isDeleting = false
    @State private var feedbackMessage: String?

    init(
        route: PreparedRoute,
        onLaunch: ((PreparedRoute) -> Bool)? = nil,
        close: (() -> Void)? = nil,
        onUse: ((PreparedRoute) -> Void)?
    ) {
        self.route = route
        self.onUse = onUse
        self.onLaunch = onLaunch
        self.close = close
        _reversed = State(initialValue: route.direction == .reverse)
    }

    var body: some View {
        ScrollView {
        VStack(spacing: 20) {
            RoutePreviewMap(route: route.withDirection(reversed ? .reverse : .forward)).id(reversed).frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 18))
            VStack(spacing: 5) {
                Text(route.name).font(.title2.bold())
                if selectionContext.updatesToday {
                    Text(
                        route.source == .generated
                        ? String(localized: "route.planner.private_route", defaultValue: "Planned routes stay private on this device.")
                        : String(localized: "route.import.preview.privacy", defaultValue: "Imported routes stay private on this device until you complete and save your own activity.")
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                }
            }
            if let distanceM {
                Text(measurementPreferences.unitSystem.distanceString(meters: distanceM, fractionDigits: 1))
                    .font(.subheadline.weight(.semibold))
            }
            Toggle(String(localized: "community.routes.reverse", defaultValue: "Follow in reverse"), isOn: $reversed)
            if let attribution = route.attribution { Text(attribution).font(.caption).foregroundStyle(.secondary) }
            if route.hasSegmentGaps {
                Text(RouteImportText.guidanceGap).outboundTextStyle(.supporting).foregroundStyle(.secondary)
            } else {
                Button(action: {
                    let directed = route.withDirection(reversed ? .reverse : .forward)
                    if let onUse { onUse(directed) }
                    else if !(onLaunch?(directed) ?? store.launch(directed)) { feedbackMessage = store.errorMessage; store.errorMessage = nil }
                }) {
                    Label(
                        onUse == nil && !selectionContext.sharedFinderModes
                            ? String(localized: "route.import.action.use", defaultValue: "Use for Route Guidance")
                            : (selectionContext.garminActionTitle
                                ?? String(localized: "route.planner.use_short", defaultValue: "Use")),
                        systemImage: routeActivitySystemImage(route.activityType)
                    )
                        .outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.primary))
            }
            Button(role: .destructive) { showsDeleteConfirmation = true } label: {
                if isDeleting {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(
                            route.source == .generated ? String(localized: "route.planner.deleting", defaultValue: "Deleting route") : String(localized: "route.import.delete.in_progress", defaultValue: "Deleting imported route")
                        )
                } else {
                    Label(
                        route.source == .generated ? String(localized: "route.planner.delete", defaultValue: "Delete route") : String(localized: "route.import.action.delete", defaultValue: "Delete Imported Route"),
                        systemImage: "trash"
                    )
                }
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .frame(maxWidth: .infinity)
            .disabled(isDeleting)
        }
        .padding()
        }
        .task(id: route.id) {
            distanceM = await Task.detached(priority: .userInitiated) {
                route.canonicalDistanceM
            }.value
        }
        .navigationTitle(String(localized: "route.import.preview.title", defaultValue: "Preview Route"))
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(isDeleting)
        .confirmationDialog(
            route.source == .generated ? String(localized: "route.planner.delete_confirm", defaultValue: "Delete route from this device?") : String(localized: "route.import.delete.confirmation_title", defaultValue: "Delete imported route?"),
            isPresented: $showsDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                route.source == .generated ? String(localized: "route.planner.delete", defaultValue: "Delete route") : String(localized: "route.import.action.delete", defaultValue: "Delete Imported Route"),
                role: .destructive
            ) {
                Task { await deleteRoute() }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(
                String(
                    localized: "route.import.delete.confirmation_message",
                    defaultValue: "This route will be permanently removed from this device."
                )
            )
        }
        .overlay(alignment: .top) {
            if let feedbackMessage {
                RouteToast(message: feedbackMessage)
                    .onTapGesture { self.feedbackMessage = nil }
            }
        }
        .task(id: feedbackMessage) {
            guard feedbackMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(2.5)) }
            catch { return } // A replacement message or dismissed preview cancels its timeout.
            feedbackMessage = nil
        }
    }

    @MainActor
    private func deleteRoute() async {
        isDeleting = true
        await Task.yield()
        guard store.deleteImported(route) else {
            isDeleting = false
            feedbackMessage = route.source == .generated
                ? String(localized: "route.planner.delete_failed", defaultValue: "Route could not be deleted. Try again.")
                : (store.errorMessage ?? String(localized: "route.import.delete.error", defaultValue: "Imported route could not be deleted. Try again."))
            store.errorMessage = nil
            trackDeletion(result: "failed")
            return
        }
        trackDeletion(result: "deleted")
        if let close { close() } else { dismiss() }
    }

    private func trackDeletion(result: String) {
        guard let analyticsManager else { return }
        Task {
            await analyticsManager.track(
                .init(.routeImportDeleted, properties: [.result: .string(result)])
            )
        }
    }
}

private func routeActivitySystemImage(_ activityType: ActivityType?) -> String {
    activityType.map { SportType(activityType: $0).systemImage } ?? "map.fill"
}

extension RoutePreviewMap {
    init(route: PreparedRoute, showsEndpoints: Bool = false) {
        self.init(segments: route.directedSegments, waypoints: route.waypoints ?? [],
                  showsEndpoints: showsEndpoints, preservesFullPath: route.segmentStarts != nil)
    }
}

struct RouteToast: View { let message: String; var systemImage = "exclamationmark.circle.fill"; var body: some View { Label(message, systemImage: systemImage).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 10).background(.regularMaterial, in: Capsule()).shadow(radius: 8).padding(.top, 8) } }
