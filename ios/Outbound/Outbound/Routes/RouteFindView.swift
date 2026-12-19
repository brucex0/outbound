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
    @State private var importRequest = 0
    var onSelectPlace: ((LoopPlanningPlace) -> Void)? = nil
    var onManageSaved: (() -> Void)? = nil
    let near: RouteFindRequest.Near?
    let usesSocialSaved: Bool
    let onUse: (PreparedRoute) -> Void
    var onCustomize: ((PreparedRoute) -> Void)? = nil
    init(filter: Filter = .all, near: RouteFindRequest.Near?, finder: RouteFinderStore? = nil,
         onSelectPlace: ((LoopPlanningPlace) -> Void)? = nil, onManageSaved: (() -> Void)? = nil, usesSocialSaved: Bool = false,
         onUse: @escaping (PreparedRoute) -> Void, onCustomize: ((PreparedRoute) -> Void)? = nil) {
        _finder = StateObject(wrappedValue: finder ?? RouteFinderStore())
        _savedOnly = State(initialValue: filter == .saved); _raceOnly = State(initialValue: filter == .races)
        self.onSelectPlace = onSelectPlace; self.onManageSaved = onManageSaved
        self.near = near; self.usesSocialSaved = usesSocialSaved; self.onUse = onUse; self.onCustomize = onCustomize
    }
    private var request: RouteFindRequest {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(q: text.isEmpty ? nil : text, savedOnly: savedOnly ? true : nil,
            raceOnly: raceOnly ? true : nil, near: text.isEmpty && !savedOnly && !raceOnly ? near : nil)
    }
    var body: some View {
        if usesSocialSaved {
            navigation
                .modifier(SocialRouteFileImport(requestID: importRequest) { query = "" })
        } else {
            navigation
        }
    }

    private var orderedItems: [RouteFindItem] {
        guard usesSocialSaved, savedOnly else { return finder.items }
        let privateIDs = Set(routes.imported.map(\.id))
        let privateItems = finder.items.filter { $0.local.map { privateIDs.contains($0.id) } == true }
        let remaining = finder.items.filter { $0.local.map { privateIDs.contains($0.id) } != true }
        return privateItems + remaining
    }

    private var navigation: some View {
        NavigationStack {
            List {
                Section {
                    if usesSocialSaved {
                        OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact) {
                            socialFilter(.all, title: String(localized: "route.find.all", defaultValue: "All"))
                            socialFilter(.saved, title: String(localized: "route.discovery.saved", defaultValue: "Saved"))
                            socialFilter(.races, title: String(localized: "route.find.races", defaultValue: "Race courses"))
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack { filters }
                            VStack(alignment: .leading) { filters }
                        }.buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    }
                }.listRowSeparator(.hidden)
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
                    ForEach(orderedItems) { item in
                        NavigationLink {
                            RouteFindPreview(item: item, finder: finder, usesSocialSaved: usesSocialSaved, onUse: { route in
                                onUse(route.preservingWorkoutContext()); dismiss()
                            }, onCustomize: onCustomize.map { action in { route in action(route); dismiss() } })
                        } label: {
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                HStack {
                                    Text(item.summary.name).outboundTextStyle(.sectionHeading)
                                    if item.summary.isSaved && !isPrivate(item) {
                                        Image(systemName: "bookmark.fill")
                                            .accessibilityLabel(String(localized: "route.discovery.saved", defaultValue: "Saved"))
                                    }
                                }
                                RouteFindMetadata(summary: item.summary)
                                if isPrivate(item) {
                                    Text(SocialRouteStrings.onDevice)
                                        .outboundTextStyle(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, OutboundSpacing.compact).outboundTapTarget()
                        }
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("route.find.result")
                    }
                    if finder.loading { ProgressView().frame(maxWidth: .infinity) }
                    else if finder.items.isEmpty {
                        if usesSocialSaved && savedOnly {
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                if !finder.failed {
                                    Text(request.q == nil
                                         ? String(localized: "route.library.empty.saved.title", defaultValue: "No saved routes")
                                         : String(localized: "route.find.empty", defaultValue: "No routes found. Try another name or filter."))
                                        .foregroundStyle(.secondary)
                                }
                                Button { importRequest += 1 } label: {
                                    Label(SocialRouteStrings.importLabel, systemImage: "square.and.arrow.down").outboundTapTarget()
                                }
                                .buttonStyle(OutboundButtonStyle(.secondary))
                                .accessibilityIdentifier("route.import.empty_saved")
                            }.listRowSeparator(.hidden)
                        } else if !finder.failed {
                            Text(String(localized: "route.find.empty", defaultValue: "No routes found. Try another name or filter.")).foregroundStyle(.secondary)
                        }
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
            .onChange(of: savedOnly) { _, _ in if !usesSocialSaved { track("saved_filter") } }
            .onChange(of: raceOnly) { _, _ in if !usesSocialSaved { track("race_filter") } }
            .onChange(of: routes.imported) { _, _ in
                if usesSocialSaved { finder.updateLocal(routes.locallyAvailableFinderSavedRoutes) }
            }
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

    private func socialFilter(_ filter: Filter, title: String) -> some View {
        OutboundGoalPresetButton(title: title, isSelected: savedOnly == (filter == .saved) && raceOnly == (filter == .races)) {
            selectSocialFilter(filter)
        }
        .accessibilityIdentifier("route.find.filter.\(filter.rawValue)")
    }

    private func isPrivate(_ item: RouteFindItem) -> Bool {
        guard usesSocialSaved, let local = item.local, local.source != .community else { return false }
        return routes.imported.contains { $0.id == local.id }
    }

    private func selectSocialFilter(_ filter: Filter) {
        guard savedOnly != (filter == .saved) || raceOnly != (filter == .races) else { return }
        savedOnly = filter == .saved
        raceOnly = filter == .races
        switch filter {
        case .all: track("all_filter")
        case .saved: track("saved_filter")
        case .races: track("race_filter")
        }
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
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var routes: CommunityRouteStore
    let item: RouteFindItem
    @ObservedObject var finder: RouteFinderStore
    let usesSocialSaved: Bool
    let onUse: (PreparedRoute) -> Void
    let onCustomize: ((PreparedRoute) -> Void)?
    @State private var detail: RouteFindSummary?
    @State private var route: PreparedRoute?
    @State private var loading = false
    @State private var failed = false
    @State private var toast: String?
    @State private var removingSavedRace = false
    @State private var community: CommunityRoute?
    @State private var removingCommunity = false
    @State private var previewIsVisible = false
    @State private var showsRemoveConfirmation = false
    @State private var showsRename = false
    @State private var newName = ""
    @State private var account = ActivityAccountBoundary.current
    private var summary: RouteFindSummary { detail ?? item.summary }
    private var canUse: Bool {
        route?.isUsableForGuidance == true && (summary.source != "race_course" || summary.eligibleRaceGeometry)
    }
    private var privateRoute: PreparedRoute? {
        guard usesSocialSaved, let local = item.local, local.source != .community else { return nil }
        return routes.imported.first { $0.id == local.id }
    }
    private var busy: Bool { removingCommunity || removingSavedRace }
    private var name: String { privateRoute?.name ?? summary.name }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.section) {
                if let route {
                    RoutePreviewMap(points: route.directedPoints, showsEndpoints: true)
                        .frame(minHeight: 240).clipShape(RoundedRectangle(cornerRadius: OutboundRadius.control))
                } else if loading { ProgressView().frame(maxWidth: .infinity, minHeight: 160) }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(name).outboundTextStyle(.title)
                    RouteFindMetadata(summary: summary)
                    if privateRoute != nil {
                        Text(SocialRouteStrings.onDevice).outboundTextStyle(.caption).foregroundStyle(.secondary)
                        if let attribution = route?.attribution {
                            Text(attribution).outboundTextStyle(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let race = summary.race {
                        Text(String(localized: "route.find.race_source", defaultValue: "Race course")).outboundTextStyle(.caption).foregroundStyle(.secondary)
                        Text(accessTitle(race.access)).outboundTextStyle(.supporting)
                        if let attribution = race.attribution { Text(attribution).outboundTextStyle(.caption).foregroundStyle(.secondary) }
                        if let url = URL(string: race.sourceUrl), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                            let title = String(localized: "route.find.organizer", defaultValue: "Organizer’s course map")
                            if usesSocialSaved && !summary.eligibleRaceGeometry {
                                Link(destination: url) { Text(title).outboundTapTarget() }
                                    .buttonStyle(OutboundButtonStyle(.primary))
                                    .accessibilityIdentifier("route.find.organizer")
                            } else {
                                Link(title, destination: url)
                                    .outboundTapTarget()
                                    .accessibilityIdentifier("route.find.organizer")
                            }
                        }
                        if !canUse && !loading {
                            Text(String(localized: "route.find.link_only", defaultValue: "Navigation requires a verified public course with route geometry.")).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                        }
                    }
                    if failed {
                        Text(String(localized: "route.find.detail_failed", defaultValue: "Route details couldn’t be loaded."))
                        Button(String(localized: "Retry")) { Task { await load() } }.disabled(busy)
                    }
                }
                if context.selectsForGarminExport || privateRoute != nil || (usesSocialSaved && community != nil),
                   let route, canUse {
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
        .onAppear { previewIsVisible = true }
        .onDisappear { previewIsVisible = false }
        .alert(SocialRouteStrings.rename, isPresented: $showsRename) {
            TextField(SocialRouteStrings.name, text: $newName)
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Save")) { renamePrivateRoute() }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmationDialog(removalTitle, isPresented: $showsRemoveConfirmation, titleVisibility: .visible) {
            Button(removalAction, role: .destructive) {
                if privateRoute != nil { deletePrivateRoute() }
                else { confirmCommunityRemoval() }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            if privateRoute == nil && community?.isOwnedByCurrentUser == true {
                Text(String(localized: "route.library.remove_published.confirmation_message",
                            defaultValue: "This route will disappear from My Routes and the community. Your original activity will not be deleted."))
            }
        }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(for: .seconds(4)); toast = nil }
            catch { /* Dismissed preview or replaced transient feedback. */ }
        }
    }
    @ViewBuilder private var actions: some View {
        if !usesSocialSaved || summary.source != "race_course" || canUse {
            Button(context.garminActionTitle ?? String(localized: "route.planner.use_short", defaultValue: "Use")) {
                guard account == ActivityAccountBoundary.current, canUse, let route else { return }
                guard !context.isEmbeddedBrowser || !ActivityFlowStore.shared.hasUnfinishedSession else {
                    toast = String(localized: "route.find.finish_current", defaultValue: "Finish your current activity before using another route.")
                    return
                }
                track("used"); onUse(route)
            }.buttonStyle(OutboundButtonStyle(.primary)).disabled(!canUse || busy)
                .accessibilityIdentifier("route.find.use")
        }
        if let onCustomize, let route, canUse {
            Button(String(localized: "route.finder.customize", defaultValue: "Customize")) {
                guard account == ActivityAccountBoundary.current else { return }
                track("customized"); onCustomize(route)
            }.buttonStyle(OutboundButtonStyle(.secondary)).disabled(busy).accessibilityIdentifier("route.find.customize")
        }
        if summary.source == "race_course", summary.isSaved {
            Button(String(localized: "route.find.remove_saved", defaultValue: "Remove from Saved")) {
                guard account == ActivityAccountBoundary.current, !removingSavedRace else { return }
                removingSavedRace = true
            }.buttonStyle(OutboundButtonStyle(.secondary)).disabled(loading || busy)
                .accessibilityIdentifier("route.find.remove_saved")
        }
        if !managementItems.isEmpty {
            StableActionMenu(accessibilityLabel: SocialRouteStrings.manage,
                             accessibilityIdentifier: "route.find.manage_saved", preservesItemOrder: true,
                             items: managementItems, onAction: { action in
                guard account == ActivityAccountBoundary.current, !busy else { return }
                if action == "rename" { newName = name; showsRename = true }
                else { showsRemoveConfirmation = true }
            }) {
                Label(SocialRouteStrings.manage, systemImage: "ellipsis").outboundTapTarget()
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .disabled(busy)
        }
    }

    private var managementItems: [StableLaunchMenuItem] {
        if privateRoute != nil {
            return [.init(id: "rename", title: SocialRouteStrings.rename, symbol: "pencil"),
                    .init(id: "delete_private", title: removalAction, symbol: "trash", destructive: true)]
        }
        guard usesSocialSaved, let community else { return [] }
        if community.isOwnedByCurrentUser {
            return [.init(id: "remove_publication", title: removalAction, symbol: "trash", destructive: true)]
        }
        if community.isBookmarked {
            return [.init(id: "remove_bookmark", title: removalAction, symbol: "bookmark.slash", destructive: true)]
        }
        return []
    }

    private var removalAction: String {
        if privateRoute != nil { return String(localized: "route.library.action.delete", defaultValue: "Delete") }
        if community?.isOwnedByCurrentUser == true {
            return String(localized: "route.library.remove_published.action", defaultValue: "Remove Published Route")
        }
        return String(localized: "route.find.remove_saved", defaultValue: "Remove from Saved")
    }

    private var removalTitle: String {
        if privateRoute != nil {
            return String(localized: "route.planner.delete_confirm", defaultValue: "Delete route from this device?")
        }
        if community?.isOwnedByCurrentUser == true {
            return String(localized: "route.library.remove_published.confirmation_title", defaultValue: "Remove published route?")
        }
        return SocialRouteStrings.removeFromSaved
    }

    private func renamePrivateRoute() {
        guard account == ActivityAccountBoundary.current, let privateRoute else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != privateRoute.name else { return }
        if routes.renameImported(privateRoute, name: trimmed) {
            if let updated = self.privateRoute { route = updated.withDirection(route?.direction ?? updated.direction) }
            finder.updateLocal(routes.locallyAvailableFinderSavedRoutes)
            track("renamed")
        } else {
            ActivityDiagnosticLog.error(.sync, "route_find_rename_private_failed")
            toast = routes.errorMessage ?? SocialRouteStrings.saveFailed
            routes.errorMessage = nil
            track("rename_failed")
        }
    }

    private func deletePrivateRoute() {
        guard account == ActivityAccountBoundary.current, let privateRoute else { return }
        if routes.deleteImported(privateRoute) {
            finder.updateLocal(routes.locallyAvailableFinderSavedRoutes)
            trackMutation(.routeImportDeleted, result: "deleted")
            dismiss()
        } else {
            ActivityDiagnosticLog.error(.sync, "route_find_delete_private_failed")
            showRemoveFailure()
            trackMutation(.routeImportDeleted, result: "failed")
        }
    }

    private func confirmCommunityRemoval() {
        guard !busy, account == ActivityAccountBoundary.current else { return }
        removingCommunity = true
        // A confirmed remote mutation must reconcile Saved even when the preview closes.
        Task { await removeCommunity() }
    }

    private func removeCommunity() async {
        defer { removingCommunity = false }
        guard account == ActivityAccountBoundary.current, let community else { return }
        let isPublication = community.isOwnedByCurrentUser
        let removed = await ActivityAccountBoundary.$operation.withValue(account) {
            if isPublication { return await routes.removePublishedRoute(community) }
            return await routes.setBookmarked(community, bookmarked: false) == false
        }
        guard account == ActivityAccountBoundary.current else { return }
        let event: ProductEventName = isPublication ? .routePublicationRemoved : .routeBookmarkChanged
        if removed {
            finder.removeSavedCommunity(summary.identity, removedPublication: isPublication, local: routes.locallyAvailableFinderSavedRoutes)
            trackMutation(event, result: "removed")
            if previewIsVisible { dismiss() }
        } else {
            if previewIsVisible { showRemoveFailure() }
            else { routes.errorMessage = nil }
            trackMutation(event, result: "failed")
        }
    }

    private func showRemoveFailure() {
        toast = routes.errorMessage ?? String(localized: "route.find.remove_failed", defaultValue: "Route couldn’t be removed from Saved. Try again.")
        routes.errorMessage = nil
    }

    private func trackMutation(_ name: ProductEventName, result: String) {
        Task { await analytics?.track(.init(name, properties: [.result: .string(result)])) }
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
            } else if summary.source == "community" {
                let cached = routes.mine.first { $0.id == summary.id }
                if usesSocialSaved {
                    community = cached
                    route = item.local
                }
                if let local = item.local, !usesSocialSaved || !summary.isSaved || cached != nil {
                    prepared = local
                } else {
                    let fetched = try await APIClient.shared.fetchCommunityRoute(id: summary.id)
                    guard account == ActivityAccountBoundary.current, !Task.isCancelled else { return }
                    if usesSocialSaved { community = fetched }
                    prepared = item.local ?? fetched.prepared
                }
            } else { prepared = privateRoute ?? item.local }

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
