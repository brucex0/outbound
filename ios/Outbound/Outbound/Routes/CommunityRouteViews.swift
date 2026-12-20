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

struct RoutePreviewMap: View {
    private let showsEndpoints: Bool
    @StateObject private var geometry: RoutePreviewGeometry
    @State private var position: MapCameraPosition = .automatic

    init(points: [RouteCoordinate], showsEndpoints: Bool = false) {
        self.init(segments: [points], waypoints: [], showsEndpoints: showsEndpoints, preservesFullPath: false)
    }

    init(route: PreparedRoute, showsEndpoints: Bool = false) {
        self.init(segments: route.directedSegments, waypoints: route.waypoints ?? [],
                  showsEndpoints: showsEndpoints, preservesFullPath: route.segmentStarts != nil)
    }

    private init(segments: [[RouteCoordinate]], waypoints: [GPXRouteWaypoint],
                 showsEndpoints: Bool, preservesFullPath: Bool) {
        self.showsEndpoints = showsEndpoints
        _geometry = StateObject(wrappedValue: RoutePreviewGeometry(
            segments: segments, waypoints: waypoints, preservesFullPath: preservesFullPath
        ))
    }

    var body: some View {
        Map(position: $position) {
            ForEach(geometry.segments.indices, id: \.self) { index in
                MapPolyline(coordinates: geometry.segments[index])
                    .stroke(.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            ForEach(geometry.waypoints.indices, id: \.self) { index in
                let waypoint = geometry.waypoints[index]
                Annotation(waypoint.name ?? RouteImportText.stop(index + 1),
                           coordinate: waypoint.coordinate.locationCoordinate) {
                    Text((index + 1).formatted())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(.orange, in: Circle())
                }
            }
            if showsEndpoints, let start = geometry.start {
                Annotation(
                    geometry.endpointsOverlap
                        ? String(localized: "route.guidance.map.start_finish", defaultValue: "Route start and finish")
                        : String(localized: "route.guidance.map.start", defaultValue: "Route start"),
                    coordinate: start
                ) {
                    Image(systemName: geometry.endpointsOverlap ? "flag.checkered" : "flag.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(geometry.endpointsOverlap ? Color.orange : Color.green, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            if showsEndpoints,
               !geometry.endpointsOverlap,
               let finish = geometry.finish {
                Annotation(
                    String(localized: "route.guidance.map.finish", defaultValue: "Route finish"),
                    coordinate: finish
                ) {
                    Image(systemName: "flag.checkered")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.orange, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
        }
            .mapStyle(.standard(elevation: .realistic))
            .accessibilityLabel(String(localized: "route.library.map.accessibility_label", defaultValue: "Route preview map"))
            .onAppear { position = .rect(geometry.mapRect) }
    }
}

private final class RoutePreviewGeometry: ObservableObject {
    let segments: [[CLLocationCoordinate2D]]
    let waypoints: [GPXRouteWaypoint]
    let mapRect: MKMapRect
    let start: CLLocationCoordinate2D?
    let finish: CLLocationCoordinate2D?
    let endpointsOverlap: Bool

    init(segments: [[RouteCoordinate]], waypoints: [GPXRouteWaypoint], preservesFullPath: Bool) {
        self.segments = segments.filter { $0.count > 1 }.map {
            RouteWorkingGeometry.displayPoints($0, preservesFullPath: preservesFullPath).map(\.locationCoordinate)
        }
        self.waypoints = Array(waypoints.prefix(64))
        start = segments.first?.first?.locationCoordinate
        finish = segments.last?.last?.locationCoordinate
        let coordinates = self.segments.flatMap { $0 } + [start, finish].compactMap { $0 }

        let bounds = (coordinates + self.waypoints.map { $0.coordinate.locationCoordinate }).reduce(MKMapRect.null) { partial, coordinate in
            let mapPoint = MKMapPoint(coordinate)
            return partial.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        mapRect = bounds.isNull
            ? .world
            : bounds.insetBy(dx: -2_000, dy: -2_000)

        if let first = segments.first?.first, let last = segments.last?.last {
            endpointsOverlap = RouteWorkingGeometry.endpointsOverlap([first, last])
        } else {
            endpointsOverlap = false
        }
    }
}

struct RouteToast: View { let message: String; var systemImage = "exclamationmark.circle.fill"; var body: some View { Label(message, systemImage: systemImage).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 10).background(.regularMaterial, in: Capsule()).shadow(radius: 8).padding(.top, 8) } }
