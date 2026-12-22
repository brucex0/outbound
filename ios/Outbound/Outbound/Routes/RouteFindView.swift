import SwiftUI

/// One search and Saved list. Each entry supplies its route action, navigation and Files permissions.
struct RouteFindView: View {
    enum Filter: String, Identifiable, CaseIterable {
        case all, saved, races
        var id: Self { self }
        var title: String {
            switch self {
            case .all: String(localized: "route.find.all", defaultValue: "All")
            case .saved: String(localized: "route.discovery.saved", defaultValue: "Saved")
            case .races: String(localized: "route.find.races", defaultValue: "Race courses")
            }
        }
        var analyticsResult: String {
            switch self {
            case .all: "all_filter"
            case .saved: "saved_filter"
            case .races: "race_filter"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    @EnvironmentObject private var routes: CommunityRouteStore
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var preferences: MeasurementPreferences
    @StateObject private var finder: RouteFinderStore
    @State private var query = ""
    @FocusState private var queryFocused: Bool
    @Namespace private var listSpace
    @State private var routeQueryFrame = CGRect.null
    @State private var filter: Filter
    @State private var destination: LoopPlanningPlace?
    @State private var destinationPicker: DestinationPickerOpening?
    @State private var mapDestination: (LoopPlanningPlace, ActivityAccountContext)?
    @State private var importRequest = 0
    @State private var loadedSavedMembershipRevision: Int?
    @State private var promptCopyConfirmation: UUID?
#if DEBUG
    @ObservedObject private var activityFlow = ActivityFlowStore.shared
#endif
    let entry: RouteFinderEntry
    let showsClose: Bool
    let onExplore: (() -> Void)?
    let nearbyRadius: NearbyRouteRadius
    let initialSelection: PreparedRoute?
    let onShowPlaceOnMap: ((LoopPlanningPlace) -> Void)?
    let onUse: ((PreparedRoute) -> Void)?

    init(filter: Filter = .all, entry: RouteFinderEntry, showsClose: Bool = true,
         onExplore: (() -> Void)? = nil, nearbyRadius: NearbyRouteRadius = .tenKilometers,
         finder: RouteFinderStore? = nil, initialSelection: PreparedRoute? = nil,
         onShowPlaceOnMap: ((LoopPlanningPlace) -> Void)? = nil, onUse: ((PreparedRoute) -> Void)? = nil) {
        _finder = StateObject(wrappedValue: finder ?? RouteFinderStore())
        _filter = State(initialValue: filter)
        self.entry = entry; self.showsClose = showsClose; self.onExplore = onExplore
        self.nearbyRadius = nearbyRadius; self.initialSelection = initialSelection
        self.onShowPlaceOnMap = onShowPlaceOnMap; self.onUse = onUse
    }

    private var request: RouteFindRequest {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(q: text.isEmpty ? nil : text, savedOnly: filter == .saved ? true : nil,
            raceOnly: filter == .races ? true : nil,
            near: destination.map { .init(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                                          radiusKm: nearbyRadius.rawValue / 1_000) })
    }

    private var resultsMatchSearch: Bool { finder.matchesResults(for: request) }

    private var orderedItems: [RouteFindItem] {
        guard resultsMatchSearch else { return [] }
        guard filter == .saved, destination == nil else { return finder.items }
        let privateIDs = Set(routes.imported.map(\.id))
        let privateItems = finder.items.filter { $0.local.map { privateIDs.contains($0.id) } == true }
        let remaining = finder.items.filter { $0.local.map { privateIDs.contains($0.id) } != true }
        return privateItems + remaining
    }

    var body: some View {
        List {
#if DEBUG
            if !showsClose {
                Section {
                    Toggle(String(localized: "route.library.test_mode", defaultValue: "Test Mode"), isOn: Binding(
                        get: { activityFlow.routeTestMode.isEnabled },
                        set: { activityFlow.setRouteTestMode($0, tracksChange: true, analyticsManager: analytics) }
                    ))
                }
            }
#endif
            Section {
                routeQueryControl
                destinationControl
                if request.q != nil, destination != nil {
                    Button {
                        query = ""
                        clearDestination()
                        queryFocused = false
                    } label: {
                        Text(String(localized: "route.find.reset_search", defaultValue: "Clear search and location"))
                            .outboundTapTarget()
                    }
                    .buttonStyle(OutboundButtonStyle(.quiet))
                    .accessibilityIdentifier("route.find.reset")
                }
                OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact) {
                    ForEach(Filter.allCases) { scope in
                        OutboundGoalPresetButton(title: scope.title, isSelected: filter == scope) { filter = scope }
                            .accessibilityIdentifier("route.find.filter.\(scope.rawValue)")
                    }
                }
            }.listRowSeparator(.hidden)

            if !showsClose {
                Section {
                    if entry.importAnalyticsFeature != nil {
                        Button { importRequest += 1 } label: {
                            Label(String(localized: "route.library.action.import", defaultValue: "Import GPX or GeoJSON"),
                                  systemImage: "square.and.arrow.down").outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                        .accessibilityIdentifier("route.import.open")
                    }
                    if entry == .myRoutes {
                        ExternalRoutePlanningHint {
                            promptCopyConfirmation = UUID()
                            AccessibilityNotification.Announcement(ExternalRoutePlanningHint.copiedMessage).post()
                        }
                    }
                    if let onExplore {
                        Button(action: onExplore) {
                            Label(String(localized: "route.library.title.explore", defaultValue: "Explore Routes"),
                                  systemImage: "map").outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                    }
                }.listRowSeparator(.hidden)
            }
            if resultsMatchSearch, finder.failed {
                Section {
                    Text(String(localized: "route.find.failed", defaultValue: "Routes couldn’t be loaded. Your available saved routes are still shown."))
                    Button(String(localized: "Retry")) { load(force: true) }
                }
            }
            Section {
                ForEach(orderedItems) { item in
                    NavigationLink {
                        RouteFindPreview(item: item, finder: finder,
                            initialDirection: initialSelection.flatMap {
                                $0.id == item.summary.id && $0.source.rawValue == item.summary.source ? $0.direction : nil
                            },
                            onUse: onUse.map { action in { route in action(route.preservingWorkoutContext()); dismiss() } })
                    } label: {
                        let local = item.local.map { route in routes.imported.contains { $0.id == route.id } } == true
                        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                            HStack {
                                Text(item.summary.name).outboundTextStyle(.sectionHeading)
                                if item.summary.isSaved && !local {
                                    Image(systemName: "bookmark.fill")
                                        .accessibilityLabel(String(localized: "route.discovery.saved", defaultValue: "Saved"))
                                }
                            }
                            RouteFindMetadata(summary: item.summary)
                            if local {
                                Text(RouteFinderStrings.onDevice)
                                    .outboundTextStyle(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, OutboundSpacing.compact).outboundTapTarget()
                    }
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("route.find.result")
                }
                if !resultsMatchSearch || finder.loading { ProgressView().frame(maxWidth: .infinity) }
                else if finder.items.isEmpty { emptyResults }
                if resultsMatchSearch, let cursor = finder.nextCursor, !finder.loading {
                    Button(String(localized: "route.find.more", defaultValue: "More results")) {
                        var next = request; next.cursor = cursor
                        finder.load(next, local: routes.locallyAvailableFinderSavedRoutes, append: true)
                    }
                }
            }
        }
        .navigationTitle(showsClose ? String(localized: "route.mode.find", defaultValue: "Find")
                                    : (entry.libraryTitle ?? String(localized: "route.discovery.saved", defaultValue: "Saved")))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .outboundDismissKeyboardOnOutsideTap(isEnabled: queryFocused, excludingFrame: routeQueryFrame) {
            queryFocused = false
        }
        .coordinateSpace(name: listSpace)
        .toolbar {
            if showsClose {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Close")) { dismiss() } }
            }
        }
        .sheet(item: $destinationPicker, onDismiss: openDestinationOnMap) { opening in
            RouteFindDestinationPicker(destination: destination, onSelect: { place in
                guard opening.account == ActivityAccountBoundary.current else { return }
                destination = place
                load()
                track("near_selected")
                destinationPicker = nil
            }, onShowOnMap: onShowPlaceOnMap == nil ? nil : { place in
                guard opening.account == ActivityAccountBoundary.current else { return }
                mapDestination = (place, opening.account)
                destinationPicker = nil
            })
        }
        .task(id: query) {
            if !resultsMatchSearch {
                finder.cancel()
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            load()
        }
        .onChange(of: filter) { _, scope in
            load()
            track(scope.analyticsResult)
        }
        .onChange(of: authStore.user?.id) { _, _ in
            destinationPicker = nil
            destination = nil
            mapDestination = nil
            load()
        }
        .onChange(of: routes.imported) { _, _ in finder.updateLocal(routes.locallyAvailableFinderSavedRoutes) }
        .onChange(of: routes.savedMembershipRevision) { _, _ in load() }
        .onDisappear { finder.cancel() }
        .overlay(alignment: .top) {
            if promptCopyConfirmation != nil {
                RouteToast(message: ExternalRoutePlanningHint.copiedMessage, systemImage: "checkmark.circle.fill")
                    .padding(.horizontal, OutboundSpacing.screen)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .task(id: promptCopyConfirmation) {
            guard promptCopyConfirmation != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
            promptCopyConfirmation = nil
        }
        .modifier(RouteFileImport(entry: entry, requestID: importRequest) {
            destination = nil
            query = ""
            filter = .saved
            load()
        })
    }

    private var routeQueryControl: some View {
        HStack(spacing: OutboundSpacing.compact) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "route.find.query_prompt", defaultValue: "Route or event name"), text: $query)
                .textFieldStyle(.plain)
                .outboundInputFocus($queryFocused)
                .autocorrectionDisabled()
                .frame(minHeight: 44)
                .submitLabel(.search)
                .onSubmit(submitSearch)
                .accessibilityIdentifier("route.find.query")
            if !query.isEmpty {
                Button {
                    query = ""
                    load()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .outboundTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "route.find.query_clear", defaultValue: "Clear route search"))
                .accessibilityIdentifier("route.find.query.clear")
            }
        }
        // Clearing the inline field keeps it ready for replacement text.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(listSpace)) } action: { routeQueryFrame = $0 }
    }

    private var destinationControl: some View {
        HStack(spacing: OutboundSpacing.compact) {
            Button {
                queryFocused = false
                destinationPicker = DestinationPickerOpening()
            } label: {
                HStack(spacing: OutboundSpacing.compact) {
                    Image(systemName: "mappin")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        if let destination {
                            Text(String(localized: "route.find.near_place", defaultValue: "Near: \(destination.name)"))
                                .outboundTextStyle(.sectionHeading)
                            if let address = destination.address {
                                Text(address).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                            }
                            Text(searchRadiusLabel)
                                .outboundTextStyle(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(String(localized: "route.find.near", defaultValue: "Near"))
                                .outboundTextStyle(.sectionHeading)
                            Text(String(localized: "route.find.near_prompt", defaultValue: "City, hotel, or address"))
                                .outboundTextStyle(.supporting)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .outboundTextStyle(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, OutboundSpacing.compact)
                .outboundTapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("route.find.near")
            if destination != nil {
                Button(action: clearDestination) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(OutboundIconButtonStyle(.secondary))
                .accessibilityLabel(String(localized: "route.find.near_clear", defaultValue: "Clear destination"))
                .accessibilityIdentifier("route.find.near.clear")
            }
        }
    }

    private var searchRadiusLabel: String {
        let units = preferences.unitSystem
        let distance = units.distanceString(meters: nearbyRadius.rawValue, fractionDigits: units == .metric ? 0 : 1)
        return String(localized: "route.find.within_radius", defaultValue: "Within \(distance)")
    }

    @ViewBuilder private var emptyResults: some View {
        if !finder.failed {
            Text(emptyTitle).foregroundStyle(.secondary)
        }
        if filter == .saved, entry.importAnalyticsFeature != nil, showsClose {
            Button { importRequest += 1 } label: {
                Label(RouteFinderStrings.importLabel, systemImage: "square.and.arrow.down").outboundTapTarget()
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .accessibilityIdentifier("route.import.empty_saved")
            .listRowSeparator(.hidden)
        }
    }

    private var emptyTitle: String {
        if destination != nil {
            return String(localized: "route.find.near_empty", defaultValue: "No matching routes near this place.")
        }
        if filter == .saved && request.q == nil {
            return String(localized: "route.library.empty.saved.title", defaultValue: "No saved routes")
        }
        return String(localized: "route.find.empty", defaultValue: "No routes found. Try another name or filter.")
    }

    private func openDestinationOnMap() {
        guard let (place, account) = mapDestination else { return }
        mapDestination = nil
        guard account == ActivityAccountBoundary.current, let onShowPlaceOnMap else { return }
        track("place_selected")
        onShowPlaceOnMap(place)
        dismiss()
    }

    private struct DestinationPickerOpening: Identifiable {
        let id = UUID()
        let account = ActivityAccountBoundary.current
    }

    private func load(force: Bool = false) {
        let revision = routes.savedMembershipRevision
        let membershipChanged = loadedSavedMembershipRevision.map { $0 != revision } ?? false
        loadedSavedMembershipRevision = revision
        if membershipChanged { finder.invalidateBookmarks() }
        finder.load(request, local: routes.locallyAvailableFinderSavedRoutes, force: force || membershipChanged)
    }

    private func submitSearch() {
        queryFocused = false
        load()
        track("search_submitted")
    }

    private func clearDestination() {
        destination = nil
        load()
        track("near_cleared")
    }

    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("route_find"), .result: .string(result)])) }
    }
}

private struct ExternalRoutePlanningHint: View {
    @Environment(\.analyticsManager) private var analytics
    @State private var isExpanded = false
    let onPromptCopied: () -> Void

    static var copiedMessage: String {
        String(localized: "route.external_plan.copied", defaultValue: "Prompt copied")
    }

    private var prompt: String {
        String(localized: "route.external_plan.prompt", defaultValue: "Plan a [distance] running loop from [start location] along mapped paths. If you can verify the route on a map, give me a downloadable GPX track. Otherwise, suggest stops I can check in a map app.")
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(String(localized: "route.external_plan.ai", defaultValue: "Your AI tool"))
                        .outboundTextStyle(.sectionHeading)
                        .accessibilityAddTraits(.isHeader)
                    Text(String(localized: "route.external_plan.ai_steps", defaultValue: "Paste the prompt into your AI tool and replace the brackets. Save the GPX to Files, then import it here."))
                        .outboundTextStyle(.supporting)
                        .foregroundStyle(.secondary)
                    Button(action: copyPrompt) {
                        Label(String(localized: "route.external_plan.copy", defaultValue: "Copy prompt"), systemImage: "document.on.document")
                            .outboundTapTarget()
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .accessibilityIdentifier("route.external_plan.copy")
                }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(String(localized: "route.external_plan.maps", defaultValue: "Google Maps and Apple Maps"))
                        .outboundTextStyle(.sectionHeading)
                        .accessibilityAddTraits(.isHeader)
                    Text(String(localized: "route.external_plan.maps_steps", defaultValue: "In Google Maps, share directions. In Apple Maps, share a place or directions. Choose Plainstride in the share sheet (look under More). Enter a start point if asked, then preview and save."))
                        .outboundTextStyle(.supporting)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, OutboundSpacing.compact)
        } label: {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text(String(localized: "route.external_plan.title", defaultValue: "Plan in another app"))
                    .outboundTextStyle(.sectionHeading)
                Text(String(localized: "route.external_plan.subtitle", defaultValue: "Bring in a route from AI, Google Maps, or Apple Maps."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .outboundTapTarget()
            .accessibilityIdentifier("route.external_plan.open")
        }
        .onChange(of: isExpanded) { _, expanded in
            if expanded { track("opened") }
        }
    }

    private func copyPrompt() {
        UIPasteboard.general.string = prompt
        onPromptCopied()
        track("prompt_copied")
    }

    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("external_route_planning"), .result: .string(result)
        ])) }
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
    @EnvironmentObject private var preferences: MeasurementPreferences
    let item: RouteFindItem
    @ObservedObject var finder: RouteFinderStore
    let initialDirection: RouteDirection?
    let onUse: ((PreparedRoute) -> Void)?
    @State private var detail: RouteFindSummary?
    @State private var route: PreparedRoute?
    @State private var loading = false
    @State private var failed = false
    @State private var toast: String?
    @State private var removingSavedRace = false
    @State private var savingBookmark = false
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
        guard let local = item.local, local.source != .community else { return nil }
        return routes.imported.first { $0.id == local.id }
    }
    private var busy: Bool { removingCommunity || removingSavedRace || savingBookmark }
    private var name: String { privateRoute?.name ?? summary.name }
    private var useTitle: String {
        if let title = context.garminActionTitle { return title }
        if onUse != nil { return String(localized: "route.planner.use_short", defaultValue: "Use") }
        if summary.source == "community" {
            return String(localized: "route.library.action.start", defaultValue: "Start Route Guidance")
        }
        return String(localized: "route.import.action.use", defaultValue: "Use for Route Guidance")
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.section) {
                if let route {
                    RoutePreviewMap(route: route, showsEndpoints: true)
                        .id(route.direction)
                        .frame(minHeight: 240).clipShape(RoundedRectangle(cornerRadius: OutboundRadius.control))
                } else if loading { ProgressView().frame(maxWidth: .infinity, minHeight: 160) }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(name).outboundTextStyle(.title)
                    RouteFindMetadata(summary: summary)
                    if privateRoute != nil {
                        Text(RouteFinderStrings.onDevice).outboundTextStyle(.caption).foregroundStyle(.secondary)
                        if let attribution = route?.attribution {
                            Text(attribution).outboundTextStyle(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if route?.hasSegmentGaps == true {
                        Text(RouteImportText.guidanceGap).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    }
                    if onUse == nil, let community {
                        communityDetails(community)
                    }
                    if let race = summary.race {
                        Text(String(localized: "route.find.race_source", defaultValue: "Race course")).outboundTextStyle(.caption).foregroundStyle(.secondary)
                        Text(accessTitle(race.access)).outboundTextStyle(.supporting)
                        if let attribution = race.attribution { Text(attribution).outboundTextStyle(.caption).foregroundStyle(.secondary) }
                        if let url = URL(string: race.sourceUrl), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                            let title = String(localized: "route.find.organizer", defaultValue: "Organizer’s course map")
                            if !summary.eligibleRaceGeometry {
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
                if context.selectsForGarminExport || privateRoute != nil || (community != nil && onUse != nil),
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
                if onUse == nil, privateRoute?.source == .imported {
                    RouteGPXExportButton(route: route?.withName(name), isCurrentAccount: {
                        previewIsVisible && account == ActivityAccountBoundary.current
                    }) {
                        toast = RouteImportText.exportFailed
                    }
                }
                if onUse == nil, let community {
                    GarminExportButton(kind: "course", sourceID: community.id, reverse: route?.direction == .reverse) { toast = $0 }
                }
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
        .alert(RouteFinderStrings.rename, isPresented: $showsRename) {
            TextField(RouteFinderStrings.name, text: $newName)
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
    @ViewBuilder private func communityDetails(_ community: CommunityRoute) -> some View {
        Text(String(format: String(localized: "route.library.detail.creator_format", defaultValue: "Created by %@"),
                    locale: .autoupdatingCurrent, community.owner.displayName))
            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
        if let elevation = community.elevationGainM {
            Label(preferences.unitSystem.elevationString(meters: elevation), systemImage: "mountain.2")
                .outboundTextStyle(.supporting).foregroundStyle(.secondary)
        }
        Text(String(format: String(localized: "route.library.detail.stats_format", defaultValue: "Saves: %1$lld · Completions: %2$lld"),
                    locale: .autoupdatingCurrent, community.bookmarkCount, community.completionCount))
            .outboundTextStyle(.caption).foregroundStyle(.secondary)
        if let description = community.description {
            Text(description).outboundTextStyle(.body)
        }
    }

    @ViewBuilder private var actions: some View {
        if summary.source != "race_course" || canUse {
            Button(useTitle) {
                guard account == ActivityAccountBoundary.current, canUse, let route else { return }
                guard !context.isEmbeddedBrowser || !ActivityFlowStore.shared.hasUnfinishedSession else {
                    toast = String(localized: "route.find.finish_current", defaultValue: "Finish your current activity before using another route.")
                    return
                }
                if let onUse { onUse(route) }
                else if !routes.launch(route) {
                    toast = routes.errorMessage
                    routes.errorMessage = nil
                    return
                }
                track("used")
            }.buttonStyle(OutboundButtonStyle(.primary)).disabled(!canUse || busy)
                .accessibilityIdentifier("route.find.use")
        }
        if onUse == nil, let community, !community.isOwnedByCurrentUser, !community.isBookmarked {
            Button(RouteFinderStrings.save) {
                guard !busy, account == ActivityAccountBoundary.current else { return }
                savingBookmark = true
                Task { await saveCommunityBookmark() }
            }
                .buttonStyle(OutboundButtonStyle(.secondary))
                .disabled(busy)
        }
        if !context.selectsForGarminExport, summary.source == "race_course", summary.isSaved {
            Button(String(localized: "route.find.remove_saved", defaultValue: "Remove from Saved")) {
                guard account == ActivityAccountBoundary.current, !removingSavedRace else { return }
                removingSavedRace = true
            }.buttonStyle(OutboundButtonStyle(.secondary)).disabled(loading || busy)
                .accessibilityIdentifier("route.find.remove_saved")
        }
        if !managementItems.isEmpty {
            StableActionMenu(accessibilityLabel: RouteFinderStrings.manage,
                             accessibilityIdentifier: "route.find.manage_saved", preservesItemOrder: true,
                             items: managementItems, onAction: { action in
                guard account == ActivityAccountBoundary.current, !busy else { return }
                if action == "rename" { newName = name; showsRename = true }
                else { showsRemoveConfirmation = true }
            }) {
                Label(RouteFinderStrings.manage, systemImage: "ellipsis").outboundTapTarget()
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .disabled(busy)
        }
    }

    private var managementItems: [StableLaunchMenuItem] {
        guard !context.selectsForGarminExport else { return [] }
        if privateRoute != nil {
            return [.init(id: "rename", title: RouteFinderStrings.rename, symbol: "pencil"),
                    .init(id: "delete_private", title: removalAction, symbol: "trash", destructive: true)]
        }
        guard let community else { return [] }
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
        return RouteFinderStrings.removeFromSaved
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
            toast = routes.errorMessage ?? RouteFinderStrings.saveFailed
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
            guard try await finder.removeSavedRace(summary), account == ActivityAccountBoundary.current else { return }
            routes.recordSavedRaceChange()
            guard !Task.isCancelled else { return }
            var updated = summary; updated.isSaved = false; detail = updated
            track("unsaved")
            toast = String(localized: "route.find.unsave_success", defaultValue: "Route removed from Saved")
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), account == ActivityAccountBoundary.current else { return }
            ActivityDiagnosticLog.error(.sync, "route_find_remove_saved_race_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            toast = String(localized: "route.find.remove_failed", defaultValue: "Route couldn’t be removed from Saved. Try again.")
        }
    }
    private func saveCommunityBookmark() async {
        defer { savingBookmark = false }
        guard account == ActivityAccountBoundary.current, let community else { return }
        let result = await ActivityAccountBoundary.$operation.withValue(account) {
            await routes.setBookmarked(community, bookmarked: true)
        }
        guard account == ActivityAccountBoundary.current, !Task.isCancelled else { return }
        if result == true {
            var updated = community
            updated.isBookmarked = true
            self.community = updated
            finder.cancel()
            finder.updateSaved(summary.identity, saved: true)
            trackMutation(.routeBookmarkChanged, result: "saved")
        } else {
            if previewIsVisible { toast = routes.errorMessage ?? RouteFinderStrings.saveFailed }
            routes.errorMessage = nil
            trackMutation(.routeBookmarkChanged, result: "failed")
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
                let cached = routes.mine.first { $0.id == summary.id } ?? routes.discovered.first { $0.id == summary.id }
                community = cached
                route = item.local
                if let local = item.local ?? cached?.prepared, cached != nil {
                    prepared = local
                } else {
                    let fetched = try await APIClient.shared.fetchCommunityRoute(id: summary.id)
                    guard account == ActivityAccountBoundary.current, !Task.isCancelled else { return }
                    community = fetched
                    prepared = item.local ?? fetched.prepared
                }
            } else { prepared = privateRoute ?? item.local }

            guard account == ActivityAccountBoundary.current, !Task.isCancelled else { return }
            route = prepared.map { route in initialDirection.map { route.withDirection($0) } ?? route }
            loading = false; track("previewed")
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
