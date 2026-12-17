import MapKit
import SwiftUI

/// Shared native search path for both the map-first finder and legacy library.
struct RouteFindView: View {
    enum Filter: String, Identifiable {
        case all, saved, races
        var id: Self { self }
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    @EnvironmentObject private var routes: CommunityRouteStore
    @StateObject private var finder = RouteFinderStore()
    @State private var query = ""
    @State private var savedOnly: Bool
    @State private var raceOnly: Bool
    @State private var places: [LoopPlanningPlace] = []
    @State private var placesFailed = false
    var onSelectPlace: ((LoopPlanningPlace) -> Void)? = nil
    var onManageSaved: (() -> Void)? = nil
    let near: RouteFindRequest.Near?
    let onUse: (PreparedRoute) -> Void
    var onCustomize: ((PreparedRoute) -> Void)? = nil
    init(filter: Filter = .all, near: RouteFindRequest.Near?, finder: RouteFinderStore? = nil,
         onSelectPlace: ((LoopPlanningPlace) -> Void)? = nil, onManageSaved: (() -> Void)? = nil,
         onUse: @escaping (PreparedRoute) -> Void, onCustomize: ((PreparedRoute) -> Void)? = nil) {
        _finder = StateObject(wrappedValue: finder ?? RouteFinderStore())
        _savedOnly = State(initialValue: filter == .saved); _raceOnly = State(initialValue: filter == .races)
        self.onSelectPlace = onSelectPlace; self.onManageSaved = onManageSaved
        self.near = near; self.onUse = onUse; self.onCustomize = onCustomize
    }
    private var request: RouteFindRequest {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(q: text.isEmpty ? nil : text, savedOnly: savedOnly ? true : nil,
            raceOnly: raceOnly ? true : nil, near: text.isEmpty && !savedOnly && !raceOnly ? near : nil)
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ViewThatFits(in: .horizontal) {
                        HStack { filters }
                        VStack(alignment: .leading) { filters }
                    }.buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                }
                if savedOnly, let onManageSaved {
                    Section {
                        Button(String(localized: "route.finder.manage", defaultValue: "Route library")) {
                            dismiss(); onManageSaved()
                        }.accessibilityIdentifier("loop.library")
                    }
                }
                if finder.failed {
                    Section {
                        Text(String(localized: "route.find.failed", defaultValue: "Routes couldn’t be loaded. Your available saved routes are still shown."))
                        Button(String(localized: "Retry")) { load(force: true) }
                    }
                }
                Section {
                    ForEach(finder.items) { item in
                        NavigationLink {
                            RouteFindPreview(item: item, finder: finder, onUse: { route in
                                onUse(route.preservingWorkoutContext()); dismiss()
                            }, onCustomize: onCustomize.map { action in { route in action(route); dismiss() } })
                        } label: {
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                HStack {
                                    Text(item.summary.name).outboundTextStyle(.sectionHeading)
                                    if item.summary.isSaved { Image(systemName: "bookmark.fill").accessibilityLabel(String(localized: "route.discovery.saved", defaultValue: "Saved")) }
                                }
                                RouteFindMetadata(summary: item.summary)
                            }.padding(.vertical, OutboundSpacing.compact).outboundTapTarget()
                        }
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("route.find.result")
                    }
                    if finder.loading { ProgressView().frame(maxWidth: .infinity) }
                    else if finder.items.isEmpty && !finder.failed {
                        Text(String(localized: "route.find.empty", defaultValue: "No routes found. Try another name or filter.")).foregroundStyle(.secondary)
                    }
                    if let cursor = finder.nextCursor, !finder.loading {
                        Button(String(localized: "route.find.more", defaultValue: "More results")) {
                            var next = request; next.cursor = cursor
                            finder.load(next, local: routes.locallyAvailableFinderSavedRoutes, append: true)
                        }
                    }
                }
                if onSelectPlace != nil, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !savedOnly, !raceOnly {
                    Section(String(localized: "route.find.places", defaultValue: "Places")) {
                        ForEach(places) { place in
                            Button { track("place_selected"); onSelectPlace?(place); dismiss() } label: {
                                Text(place.name).outboundTapTarget()
                            }
                            .listRowSeparator(.hidden)
                            .accessibilityIdentifier("route.find.place")
                        }
                        if placesFailed {
                            Text(String(localized: "route.find.places_failed", defaultValue: "Places couldn’t be loaded. Try searching again.")).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "route.mode.find", defaultValue: "Find"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                prompt: onSelectPlace == nil ? String(localized: "route.find.search", defaultValue: "Search routes") : String(localized: "route.find.search_routes_places", defaultValue: "Search routes or places"))
            .onSubmit(of: .search) {
                load()
                track("search_submitted")
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Close")) { dismiss() } } }
            .task(id: request) {
                finder.cancel()
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard !Task.isCancelled else { return }
                load()
            }
            .task(id: request) {
                places = []; placesFailed = false
                guard onSelectPlace != nil, let text = request.q, !savedOnly, !raceOnly else { return }
                do {
                    try await Task.sleep(for: .milliseconds(300))
                    let result = try await MapKitLoopPlaceSearch().search(text, near: near.map { .init(latitude: $0.latitude, longitude: $0.longitude) })
                    try Task.checkCancellation()
                    places = result
                } catch {
                    guard !Task.isCancelled, !(error is CancellationError) else { return }
                    placesFailed = true
                    ActivityDiagnosticLog.error(.sync, "route_find_places_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
            .onChange(of: savedOnly) { _, _ in track("saved_filter") }
            .onChange(of: raceOnly) { _, _ in track("race_filter") }
            .onDisappear { finder.cancel() }
        }
    }
    @ViewBuilder private var filters: some View {
        Button { savedOnly.toggle() } label: {
            Label(String(localized: "route.discovery.saved", defaultValue: "Saved"), systemImage: savedOnly ? "checkmark" : "bookmark").outboundTapTarget()
        }.buttonStyle(OutboundButtonStyle(.choice(isSelected: savedOnly))).accessibilityIdentifier("route.find.filter.saved")
        Button { raceOnly.toggle() } label: {
            Label(String(localized: "route.find.races", defaultValue: "Race courses"), systemImage: raceOnly ? "checkmark" : "flag.checkered").outboundTapTarget()
        }.buttonStyle(OutboundButtonStyle(.choice(isSelected: raceOnly))).accessibilityIdentifier("route.find.filter.races")
    }
    private func load(force: Bool = false) {
        finder.load(request, local: routes.locallyAvailableFinderSavedRoutes, force: force)
    }
    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("route_find"), .result: .string(result)])) }
    }
}

private struct RouteFindMetadata: View {
    @EnvironmentObject private var preferences: MeasurementPreferences
    let summary: RouteFindSummary
    var body: some View {
        Text([
            summary.distanceM.map { preferences.unitSystem.distanceString(meters: $0, fractionDigits: 1) },
            summary.race.map { "\($0.city) · \($0.year.formatted(.number.grouping(.never)))" }
        ].compactMap { $0 }.joined(separator: " · "))
        .outboundTextStyle(.supporting).foregroundStyle(.secondary)
    }
}

private struct RouteFindPreview: View {
    @Environment(\.routeSelectionContext) private var context
    @Environment(\.analyticsManager) private var analytics
    let item: RouteFindItem
    @ObservedObject var finder: RouteFinderStore
    let onUse: (PreparedRoute) -> Void
    let onCustomize: ((PreparedRoute) -> Void)?
    @State private var detail: RouteFindSummary?
    @State private var route: PreparedRoute?
    @State private var loading = false
    @State private var failed = false
    @State private var toast: String?
    @State private var removingSavedRace = false
    @State private var account = ActivityAccountBoundary.current
    private var summary: RouteFindSummary { detail ?? item.summary }
    private var canUse: Bool {
        route?.isUsableForGuidance == true && (summary.source != "race_course" || summary.eligibleRaceGeometry)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.section) {
                if let route {
                    RoutePreviewMap(points: route.directedPoints, showsEndpoints: true)
                        .frame(minHeight: 240).clipShape(RoundedRectangle(cornerRadius: OutboundRadius.control))
                } else if loading { ProgressView().frame(maxWidth: .infinity, minHeight: 160) }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(summary.name).outboundTextStyle(.title)
                    RouteFindMetadata(summary: summary)
                    if let race = summary.race {
                        Text(String(localized: "route.find.race_source", defaultValue: "Race course")).outboundTextStyle(.caption).foregroundStyle(.secondary)
                        Text(accessTitle(race.access)).outboundTextStyle(.supporting)
                        if let attribution = race.attribution { Text(attribution).outboundTextStyle(.caption).foregroundStyle(.secondary) }
                        if let url = URL(string: race.sourceUrl), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                            Link(String(localized: "route.find.organizer", defaultValue: "Organizer’s course map"), destination: url)
                                .outboundTapTarget()
                                .accessibilityIdentifier("route.find.organizer")
                        }
                        if !canUse && !loading {
                            Text(String(localized: "route.find.link_only", defaultValue: "Navigation requires a verified public course with route geometry.")).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                        }
                    }
                    if failed {
                        Text(String(localized: "route.find.detail_failed", defaultValue: "Route details couldn’t be loaded."))
                        Button(String(localized: "Retry")) { Task { await load() } }.disabled(removingSavedRace)
                    }
                }
                if context.selectsForGarminExport, let route, canUse {
                    Toggle(String(localized: "community.routes.reverse", defaultValue: "Follow in reverse"), isOn: Binding(
                        get: { route.direction == .reverse },
                        set: { reversed in self.route = route.withDirection(reversed ? .reverse : .forward) }
                    )).accessibilityIdentifier("route.find.reverse")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: OutboundSpacing.compact) { actions }
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) { actions }
                }.buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
            }.padding(OutboundSpacing.screen)
        }
        .navigationTitle(String(localized: "route.find.preview", defaultValue: "Route preview"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) { if let toast { RouteToast(message: toast) } }
        .task { await load() }
        .task(id: removingSavedRace) {
            guard removingSavedRace else { return }
            await removeSavedRace()
        }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(for: .seconds(4)); toast = nil }
            catch { /* Dismissed preview or replaced transient feedback. */ }
        }
    }
    @ViewBuilder private var actions: some View {
        Button(context.garminActionTitle ?? String(localized: "route.planner.use_short", defaultValue: "Use")) {
                guard account == ActivityAccountBoundary.current, canUse, let route else { return }
                guard !context.isEmbeddedBrowser || !ActivityFlowStore.shared.hasUnfinishedSession else {
                    toast = String(localized: "route.find.finish_current", defaultValue: "Finish your current activity before using another route.")
                    return
                }
                track("used"); onUse(route)
            }.buttonStyle(OutboundButtonStyle(.primary)).disabled(!canUse || removingSavedRace)
                .accessibilityIdentifier("route.find.use")
        if let onCustomize, let route, canUse {
            Button(String(localized: "route.finder.customize", defaultValue: "Customize")) {
                guard account == ActivityAccountBoundary.current else { return }
                track("customized"); onCustomize(route)
            }.buttonStyle(OutboundButtonStyle(.secondary)).disabled(removingSavedRace).accessibilityIdentifier("route.find.customize")
        }
        if summary.source == "race_course", summary.isSaved {
            Button(String(localized: "route.find.remove_saved", defaultValue: "Remove from Saved")) {
                guard account == ActivityAccountBoundary.current, !removingSavedRace else { return }
                removingSavedRace = true
            }.buttonStyle(OutboundButtonStyle(.secondary)).disabled(loading || removingSavedRace)
                .accessibilityIdentifier("route.find.remove_saved")
        }
    }
    private func removeSavedRace() async {
        defer { removingSavedRace = false }
        guard account == ActivityAccountBoundary.current else { return }
        do {
            guard try await finder.removeSavedRace(summary), account == ActivityAccountBoundary.current, !Task.isCancelled else { return }
            var updated = summary; updated.isSaved = false; detail = updated
            track("unsaved")
            toast = String(localized: "route.find.unsave_success", defaultValue: "Route removed from Saved")
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), account == ActivityAccountBoundary.current else { return }
            ActivityDiagnosticLog.error(.sync, "route_find_remove_saved_race_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            toast = String(localized: "route.find.remove_failed", defaultValue: "Route couldn’t be removed from Saved. Try again.")
        }
    }
    private func load() async {
        loading = true; failed = false
        do {
            let prepared: PreparedRoute?
            if summary.source == "race_course", let race = summary.race {
                let fetched = try await APIClient.shared.fetchRaceCourse(id: summary.id, revisionID: race.revisionId)
                guard fetched.id == summary.id, fetched.source == "race_course", fetched.race?.revisionId == race.revisionId else { throw RouteImportError.invalid }
                guard account == ActivityAccountBoundary.current, !Task.isCancelled else { return }
                detail = fetched; prepared = fetched.previewRace
            } else if let local = item.local { prepared = local }
            else if summary.source == "community" { prepared = try await APIClient.shared.fetchCommunityRoute(id: summary.id).prepared }
            else { prepared = nil } // Public trails retain their original Nearby adapter.
            guard account == ActivityAccountBoundary.current, !Task.isCancelled else { return }
            route = prepared; loading = false; track("previewed")
        } catch {
            guard !(error is CancellationError), !Task.isCancelled, account == ActivityAccountBoundary.current else { return }
            loading = false; failed = true
            ActivityDiagnosticLog.error(.sync, "route_find_detail_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
    }
    private func accessTitle(_ access: String) -> String {
        switch access {
        case "verified_public": String(localized: "route.find.access.public", defaultValue: "Verified public course")
        case "race_day_only": String(localized: "route.find.access.race_day", defaultValue: "Race-day access only")
        default: String(localized: "route.find.access.unknown", defaultValue: "Public access unverified")
        }
    }
    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("route_find"), .result: .string(result)])) }
    }
}
