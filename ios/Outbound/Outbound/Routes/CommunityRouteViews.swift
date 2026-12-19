import CoreLocation
import Combine
import MapKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

enum CommunityRouteLibraryMode: Equatable { case discover, mine }

struct CommunityRouteLibraryView: View {
#if DEBUG
    @StateObject private var stabilityDiagnostics = StartupUIStabilityDiagnostics("route_picker")
#endif
    @Environment(\.routeSelectionContext) private var selectionContext
    @State private var usesDefaultStart = true
    @FocusState private var isSearchFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var store: CommunityRouteStore
    @EnvironmentObject private var authStore: AuthStore
    @StateObject private var locator = RouteDiscoveryLocator()
    @StateObject private var publicRoutes = PublicRoutesSession()
    @State private var showsPublicRoutes = false
#if DEBUG
    @ObservedObject private var activityFlow = ActivityFlowStore.shared
#endif
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    var allowsPlanner = true
    var plannerActivity: ActivityType = .running
    var plannerDistanceM: Double? = nil
    @State private var query = ""
    @State private var myRoutesOnly = false
    @State private var nearbyActive = false
    @State private var discoveryReady = false
    @State private var committedDiscoveryQuery = ""
    @State private var hasLoadedInitialRoutes = false
    @State private var discoveryTask: Task<Void, Never>?
    @State private var importsFile = false
    @State private var importedRoute: PreparedRoute?
    @StateObject private var selectionDraft: CommunityRouteSelectionDraft
    private var selectedRoute: PreparedRoute? { selectionDraft.selectedRoute }
    private var preparingRouteID: String? { selectionDraft.preparingRouteID }
    private var initialSelection: PreparedRoute? { selectionDraft.initialSelection }
    let mode: CommunityRouteLibraryMode
    private let onSelect: ((PreparedRoute?) -> Void)?
    private let onClose: (() -> Void)?
    private var embedded: Bool
    private var unifiedLibraryMode: CommunityRouteLibraryMode?
    private var onGenerate: (() -> Void)?
    private let importRequestID: Int

    init(
        mode: CommunityRouteLibraryMode = .discover,
        embedded: Bool = false,
        importRequestID: Int = 0
    ) {
        self.mode = mode
        self.embedded = embedded
        self.importRequestID = importRequestID
        _myRoutesOnly = State(initialValue: mode == .mine)
        _selectionDraft = StateObject(wrappedValue: CommunityRouteSelectionDraft(initialSelection: nil))
        onSelect = nil
        onClose = nil
    }

    init(selection: PreparedRoute?, onClose: (() -> Void)? = nil, onSelect: @escaping (PreparedRoute?) -> Void) {
        mode = .discover
        _selectionDraft = StateObject(wrappedValue: CommunityRouteSelectionDraft(initialSelection: selection))
        self.onSelect = onSelect
        self.onClose = onClose
        embedded = false
        importRequestID = 0
    }

    init(draft: CommunityRouteSelectionDraft, onClose: @escaping () -> Void, onSelect: @escaping (PreparedRoute?) -> Void) {
        mode = .discover
        _selectionDraft = StateObject(wrappedValue: draft)
        self.onSelect = onSelect
        self.onClose = onClose
        embedded = false
        importRequestID = 0
    }

    func planningContext(activity: ActivityType, distanceM: Double?) -> Self {
        var copy = self; copy.plannerActivity = activity; copy.plannerDistanceM = distanceM; return copy
    }

    func savedRoutesOnly() -> Self { var copy = self; copy.allowsPlanner = false; copy._myRoutesOnly = State(initialValue: true); return copy }

    func unifiedMode(_ mode: CommunityRouteLibraryMode, onGenerate: @escaping () -> Void) -> Self {
        var copy = self
        copy.embedded = true; copy.unifiedLibraryMode = mode; copy.onGenerate = onGenerate
        copy._myRoutesOnly = State(initialValue: mode == .mine)
        return copy
    }

    private var routes: [CommunityRoute] {
        let storedRoutes = myRoutesOnly ? store.mine : store.discovered
        if myRoutesOnly {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return term.isEmpty ? storedRoutes : storedRoutes.filter {
                $0.name.localizedCaseInsensitiveContains(term)
                    || $0.owner.displayName.localizedCaseInsensitiveContains(term)
            }
        }
        return discoveryReady ? storedRoutes : []
    }

    private var importedRoutes: [PreparedRoute] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? store.imported : store.imported.filter { $0.name.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        List {
#if DEBUG
            if selectionContext.updatesToday { Section {
                Toggle(String(localized: "route.library.test_mode", defaultValue: "Test Mode"), isOn: Binding(
                    get: { activityFlow.routeTestMode.isEnabled },
                    set: { activityFlow.setRouteTestMode($0, tracksChange: true, analyticsManager: analyticsManager) }
                ))
            } }
#endif
            Section {
                if unifiedLibraryMode == nil { Picker(String(localized: "route.library.title.explore", defaultValue: "Explore Routes"), selection: Binding(
                    get: { myRoutesOnly }, set: { setMyRoutesOnly($0) }
                )) {
                    Text(String(localized: "route.discovery.nearby", defaultValue: "Nearby")).tag(false)
                    Text(String(localized: "route.discovery.saved", defaultValue: "Saved")).tag(true)
                }
                .pickerStyle(.segmented) }
                    HStack(spacing: 6) {
                        TextField(
                            String(localized: "route.library.search.prompt", defaultValue: "Route or location"),
                            text: Binding(
                                get: { query },
                                set: { newValue in
                                    let wasNotEmpty = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    query = newValue
                                    if wasNotEmpty && newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        clearSearch()
                                    }
                                }
                            )
                        )
                        .outboundInputFocus($isSearchFocused)
                        .submitLabel(.search)
                        .inputSubmissionAnalytics(.routes)
                        .onSubmit { submitSearch() }
                        if !query.isEmpty {
                            Button {
                                clearSearch()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "route.library.action.clear_search", defaultValue: "Clear search"))
                        }
                        Button {
                            submitSearch()
                        } label: {
                            Image(systemName: "arrow.right.circle.fill")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Search"))
                    }
                    .frame(minHeight: 44)
            }
            if !myRoutesOnly {
                Section {
                    if publicRoutes.enabled && nearbyActive && [.running, .walking, .hiking].contains(plannerActivity) {
                        Button { showsPublicRoutes = true } label: {
                            Label(String(localized: "route.public.title", defaultValue: "Public routes"), systemImage: "map")
                                .outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.primary))
                        .accessibilityIdentifier("route.public.entry")
                    }
                    Button {
                        usesDefaultStart = false
                        resetDiscovery()
                    } label: {
                        Label(
                            String(localized: "route.library.action.find_nearby", defaultValue: "Find routes near me"),
                            systemImage: "location.fill"
                        )
                    }
                    .buttonStyle(RouteLibraryActionButtonStyle())
                    if allowsPlanner { Button {
                        if let onGenerate { onGenerate(); return }
                        selectionDraft.openPlanner(activity: plannerActivity, distanceM: plannerDistanceM, preferences: measurementPreferences, store: store, authStore: authStore, analytics: analyticsManager) { route in
                            if let onSelect { if let route { selectionDraft.chooseImportedRoute(route) }; onSelect(route) }
                            else if let route { store.launch(route) }
                        }
                    } label: {
                        Label(String(localized: "route.entry.generate", defaultValue: "Generate a route"), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }.buttonStyle(RouteLibraryActionButtonStyle()) }
                    if !selectionContext.selectsForGarminExport { importRouteButton }
                }
            }
            if myRoutesOnly && !selectionContext.selectsForGarminExport {
                Section { importRouteButton }
            }
            if myRoutesOnly && !importedRoutes.isEmpty {
                Section(String(localized: "route.planner.local_routes", defaultValue: "Routes on this device")) {
                    ForEach(importedRoutes) { route in
                        importedRouteDestination(route: route) { ImportedRouteRow(route: route) }
                        .swipeActions {
                            Button(role: .destructive) {
                                store.deleteImported(route)
                            } label: {
                                Label(
                                    String(localized: "route.library.action.delete", defaultValue: "Delete"),
                                    systemImage: "trash"
                                )
                            }
                        }
                    }
                }
            }
            Section {
                if store.isLoading && routes.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(String(localized: "route.library.loading", defaultValue: "Loading routes"))
                } else if routes.isEmpty && (!myRoutesOnly || importedRoutes.isEmpty) {
                    ContentUnavailableView(
                        myRoutesOnly
                            ? String(localized: "route.library.empty.saved.title", defaultValue: "No saved routes")
                            : String(localized: "route.library.empty.community.title", defaultValue: "No routes found"),
                        systemImage: "map",
                        description: Text(
                            emptyRoutesMessage
                        )
                    )
                } else {
                    ForEach(routes) { route in
                        communityRouteDestination(route: route) { CommunityRouteRow(route: route) }
                    }
                }
            }
        }
        .navigationTitle(
            embedded
                ? (unifiedLibraryMode == nil ? "" : String(localized: "record.setup.route", defaultValue: "Route"))
                : (onSelect == nil
                ? (myRoutesOnly
                    ? String(localized: "library.my_routes", defaultValue: "My Routes")
                    : String(localized: "route.library.title.explore", defaultValue: "Explore Routes"))
                : String(localized: "route.library.title.select", defaultValue: "Select Route"))
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onSelect != nil && !embedded {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "route.library.action.close", defaultValue: "Close")) { closeSelection() }
                }
            }
        }
        .onChange(of: unifiedLibraryMode) { _, mode in
            guard let mode else { return }
            setMyRoutesOnly(mode == .mine, track: false)
        }
        .onDisappear {
            // A preview may cover this view, but it must not keep finding location.
            discoveryTask?.cancel(); locator.cancel()
        }
        .task(id: authStore.user?.id) { await publicRoutes.refreshCapability() }
        .onChange(of: authStore.user?.id) { _, _ in
            publicRoutes.reset(); showsPublicRoutes = false
        }
        .navigationDestination(isPresented: $showsPublicRoutes) {
            PublicRoutesView(session: publicRoutes, location: discoveryLocation, activity: plannerActivity) { route in
                guard publicRoutes.enabled else { return }
                if onSelect != nil {
                    selectionDraft.chooseImportedRoute(route.preservingWorkoutContext())
                    applySelection()
                } else { _ = store.launch(route.preservingWorkoutContext()) }
            }
        }
        .onChange(of: importRequestID) { _, _ in
            importsFile = true
        }
        .onAppear {
#if DEBUG
            stabilityDiagnostics.record("appeared selected=\(selectedRoute != nil) preparing=\(preparingRouteID != nil)")
#endif
            if hasLoadedInitialRoutes {
                // A preview may have interrupted an initial request. Resume that
                // same intent on Back without resetting a submitted search.
                if !myRoutesOnly && !discoveryReady {
                    if !committedDiscoveryQuery.isEmpty { submitSearch() }
                    else if nearbyActive { requestDiscoveryLocation() }
                }
                return
            }
            hasLoadedInitialRoutes = true
            if myRoutesOnly {
                guard store.beginAutomaticMineLoadIfNeeded() else { return }
                discoveryTask = Task { _ = await store.refreshMine() }
            } else {
                resetDiscovery()
            }
        }
#if DEBUG
        .onDisappear { stabilityDiagnostics.record("disappeared") }
#if targetEnvironment(simulator)
        .onReceive(NotificationCenter.default.publisher(for: TodayPrescriptionRefreshProbe.notification)) { _ in
            guard ProcessInfo.processInfo.arguments.contains("-OutboundUITestRoutePlannerRefresh") else { return }
            Task { await store.refreshDiscovery() }
        }
#endif
        .onChange(of: selectedRoute) { _, selection in
            stabilityDiagnostics.record("selection_changed selected=\(selection != nil)")
        }
        .onChange(of: preparingRouteID) { _, preparing in
            stabilityDiagnostics.record("preparation_changed preparing=\(preparing != nil)")
        }
        .onChange(of: initialSelection) { _, selection in
            stabilityDiagnostics.record("initial_selection_changed selected=\(selection != nil)")
        }
        .onReceive(store.objectWillChange) { _ in
            stabilityDiagnostics.record("store_published selected=\(selectedRoute != nil) preparing=\(preparingRouteID != nil)")
        }
#endif
        .background { StableSheetPresentationHost(presenter: selectionDraft.plannerPresenter).frame(width: 0, height: 0) }
        .refreshable { await refreshVisibleRoutes() }
        .onChange(of: locator.location) { _, location in
            guard let location, nearbyActive else { return }
            refreshNearby(location)
        }
        .outboundInputBoundary(isActive: !importsFile)
        .fileImporter(isPresented: $importsFile, allowedContentTypes: [.xml, .json, .data]) { result in
            do {
                let url = try result.get(); guard url.startAccessingSecurityScopedResource() else { throw RouteImportError.invalid }; defer { url.stopAccessingSecurityScopedResource() }
                if let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                   fileSize > RouteFileImporter.maximumFileBytes {
                    throw RouteImportError.tooLarge
                }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let data = try file.read(upToCount: RouteFileImporter.maximumFileBytes + 1) ?? Data()
                let route = try RouteFileImporter.parse(data: data, filename: url.lastPathComponent)
                guard store.saveImported(route) else { return }
                importedRoute = route
            } catch { store.errorMessage = error.localizedDescription }
        }
        .navigationDestination(item: $importedRoute) { route in
            if onSelect == nil {
                PreparedRoutePreview(route: route, onUse: nil)
            } else {
                PreparedRoutePreview(route: routeForSelectionPreview(route)) { directed in
                    selectionDraft.chooseImportedRoute(directed.preservingWorkoutContext())
                    importedRoute = nil
                    applySelection()
                }
            }
        }
        .overlay(alignment: .top) {
            if let message = store.errorMessage {
                RouteToast(message: message)
                    .onTapGesture { store.errorMessage = nil }
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(4))
                        guard store.errorMessage == message else { return }
                        withAnimation { store.errorMessage = nil }
                    }
            }
        }
    }

    private var importRouteButton: some View {
        Button { importsFile = true } label: {
            Label(String(localized: "route.library.action.import", defaultValue: "Import GPX or GeoJSON"),
                  systemImage: "square.and.arrow.down")
        }
        .buttonStyle(RouteLibraryActionButtonStyle())
    }

    private var emptyRoutesMessage: String {
        if myRoutesOnly {
            return String(localized: "route.library.empty.saved.description", defaultValue: "Publish a route from one of your activities or save a community route.")
        }
        if selectionContext.selectsForGarminExport {
            return String(localized: "connections.flow.garmin_no_nearby_routes", defaultValue: "Search for another location or open Saved.")
        }
        return String(localized: "route.discovery.empty", defaultValue: "Search for a location, enable location access, import a route, or generate one.")
    }

    private func closeSelection() {
        selectionDraft.cancel()
        if let onClose { onClose() }
        else { dismiss() }
    }

    private func applySelection() {
        guard let onSelect, selectionDraft.canConfirm else { return }
        let route = selectedRoute
        guard !selectionContext.isEmbeddedBrowser || !ActivityFlowStore.shared.hasUnfinishedSession else {
            store.errorMessage = String(localized: "route.find.finish_current", defaultValue: "Finish your current activity before using another route.")
            return
        }
        guard !selectionContext.updatesToday || ActivityLaunchPreferenceStore.selectRoute(route) else {
            store.errorMessage = String(localized: "route.planner.save_failed", defaultValue: "Route could not be saved on this device. Try again."); return
        }
        selectionDraft.cancel()
        // The presenter that accepts the selection owns dismissing its picker.
        onSelect(route)
    }

    private func refreshVisibleRoutes() async {
        // Refresh belongs to the same cancellable request owner as search and
        // location changes. An obsolete response must not replace a new intent.
        discoveryTask?.cancel()
        let refresh = Task {
            let source: String
            let succeeded: Bool

            if myRoutesOnly {
                source = "mine"
                succeeded = await store.refreshMine()
            } else if !committedDiscoveryQuery.isEmpty {
                source = "search"
                succeeded = await store.search(committedDiscoveryQuery)
            } else if nearbyActive, let location = discoveryLocation {
                source = "nearby"
                succeeded = await store.refreshNearby(location: location)
            } else {
                resetDiscovery()
                return
            }
            guard !Task.isCancelled else { return }
            // Failed refreshes retain useful content for the current intent.
            // New search/location intents clear readiness before requesting, so
            // this never exposes retained rows from a different origin.
            if !myRoutesOnly && succeeded { discoveryReady = true }

            await analyticsManager?.track(.init(.routeLibraryRefreshed, properties: [
                .sourceType: .string(source),
                .result: .string(succeeded ? "success" : "failed"),
            ]))
        }
        discoveryTask = refresh
        await refresh.value
    }

    private func submitSearch() {
        isSearchFocused = false
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !myRoutesOnly else { return }
        guard !trimmed.isEmpty else { resetDiscovery(); return }
        nearbyActive = false
        committedDiscoveryQuery = trimmed
        discoveryReady = false
        discoveryTask?.cancel()
        discoveryTask = Task {
            let succeeded = await store.search(trimmed)
            guard !Task.isCancelled else { return }
            discoveryReady = succeeded
            await analyticsManager?.track(.init(.routeLibraryRefreshed, properties: [
                .sourceType: .string("search"),
                .result: .string(succeeded ? "success" : "failed"),
            ]))
        }
    }

    private func refreshNearby(_ location: CLLocation) {
        discoveryReady = false
        discoveryTask?.cancel()
        discoveryTask = Task {
            let succeeded = await store.refreshNearby(location: location)
            guard !Task.isCancelled else { return }
            discoveryReady = succeeded
            await analyticsManager?.track(.init(.routeLibraryRefreshed, properties: [
                .sourceType: .string("nearby"),
                .result: .string(succeeded ? "success" : "failed"),
            ]))
        }
    }

    private var discoveryLocation: CLLocation? {
        if usesDefaultStart, let point = selectionContext.defaultStart?.coordinate {
            return CLLocation(latitude: point.latitude, longitude: point.longitude)
        }
        return locator.location
    }
    private func requestDiscoveryLocation() {
        if usesDefaultStart, let location = discoveryLocation { refreshNearby(location) }
        else { locator.requestLocation(); if let location = locator.location { refreshNearby(location) } }
    }

    private func resetDiscovery() {
        nearbyActive = true
        committedDiscoveryQuery = ""
        discoveryReady = false
        query = ""
        discoveryTask?.cancel()
        requestDiscoveryLocation()
    }

    private func clearSearch() {
        if myRoutesOnly {
            query = ""
        } else {
            resetDiscovery()
        }
    }

    private func setMyRoutesOnly(_ enabled: Bool, track: Bool = true) {
        guard myRoutesOnly != enabled else { return }
        myRoutesOnly = enabled
        query = ""
        discoveryTask?.cancel()
        if track { Task { await analyticsManager?.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("route_library_tab"), .selectionType: .string(enabled ? "saved" : "nearby")
        ])) } }
        if enabled {
            nearbyActive = false; locator.cancel()
            discoveryTask = Task { _ = await store.refreshMine() }
        } else { resetDiscovery() }
    }

    private func routeForSelectionPreview(_ route: PreparedRoute) -> PreparedRoute {
        guard let selectedRoute, selectedRoute.id == route.id else { return route }
        // Keep cached canonical geometry and metadata; the attachment owns direction.
        return route.withDirection(selectedRoute.direction)
    }

    @ViewBuilder
    private func importedRouteDestination<Row: View>(route: PreparedRoute, @ViewBuilder row: () -> Row) -> some View {
        if onSelect != nil {
            NavigationLink {
                PreparedRoutePreview(route: routeForSelectionPreview(route)) { directed in
                    selectionDraft.chooseImportedRoute(directed.preservingWorkoutContext())
                    applySelection()
                }
            } label: { row() }
        } else if route.source != .community {
            NavigationLink { PreparedRoutePreview(route: route, onUse: nil) } label: { row() }
        }
    }

    @ViewBuilder
    private func communityRouteDestination<Row: View>(route: CommunityRoute, @ViewBuilder row: () -> Row) -> some View {
        if onSelect != nil {
            NavigationLink {
                CommunityRouteDetailView(route: route, initialDirection: selectedRoute?.id == route.id ? selectedRoute?.direction ?? .forward : .forward) { prepared in
                    selectionDraft.chooseImportedRoute(prepared.preservingWorkoutContext())
                    applySelection()
                }
            } label: { row() }
        } else {
            NavigationLink { CommunityRouteDetailView(route: route) } label: { row() }
        }
    }
}

private struct RouteLibraryActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(configuration.isPressed ? Color.accentColor.opacity(0.16) : .clear)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct ImportedRouteRow: View {
    let route: PreparedRoute

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.and.arrow.down")
                .foregroundStyle(.orange)
                .frame(width: 34, height: 34)
                .background(.orange.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(route.name).font(.headline)
                Text(String(localized: "route.library.imported.device_private", defaultValue: "Private on this device"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CommunityRouteRow: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let route: CommunityRoute
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: route.routeShape == "loop" ? "arrow.triangle.2.circlepath" : "point.topleft.down.to.point.bottomright.curvepath")
                .foregroundStyle(.orange).frame(width: 34, height: 34).background(.orange.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(route.name).font(.headline)
                Text(
                    String(
                        format: String(
                            localized: "route.library.row.summary_format",
                            defaultValue: "%1$@ · by %2$@"
                        ),
                        locale: .autoupdatingCurrent,
                        measurementPreferences.unitSystem.distanceString(meters: route.distanceM, fractionDigits: 1),
                        route.owner.displayName
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(String(format: String(localized: "route.library.detail.stats_format", defaultValue: "Saves: %1$lld · Completions: %2$lld"), locale: .autoupdatingCurrent, route.bookmarkCount, route.completionCount))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if route.isBookmarked && !route.isOwnedByCurrentUser {
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(.orange)
                    .accessibilityLabel(String(localized: "route.library.accessibility.saved", defaultValue: "Saved to My Routes"))
            }
        }
    }
}

struct CommunityRouteDetailView: View {
    @Environment(\.routeSelectionContext) private var selectionContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var store: CommunityRouteStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let route: CommunityRoute
    private let onUse: ((PreparedRoute) -> Void)?
    @State private var direction: RouteDirection
    @State private var preparedRoute: PreparedRoute?
    @State private var isPreparingRoute = true
    @State private var isBookmarked: Bool
    @State private var isMutatingMembership = false
    @State private var showsRemovePublishedConfirmation = false
    @State private var feedbackMessage: String?
    @State private var garminFeedbackMessage: String?

    init(route: CommunityRoute, initialDirection: RouteDirection = .forward, onUse: ((PreparedRoute) -> Void)? = nil) {
        self.route = route
        self.onUse = onUse
        _direction = State(initialValue: initialDirection)
        _isBookmarked = State(initialValue: route.isBookmarked)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Group {
                    if let preparedRoute {
                        RoutePreviewMap(points: preparedRoute.withDirection(direction).directedPoints).id(direction)
                    } else if isPreparingRoute {
                        ZStack {
                            Color(.secondarySystemBackground)
                            ProgressView()
                                .accessibilityLabel(String(localized: "route.library.detail.loading", defaultValue: "Loading route details"))
                        }
                    } else {
                        ContentUnavailableView {
                            Label(
                                String(localized: "route.library.detail.unavailable.title", defaultValue: "Route unavailable"),
                                systemImage: "wifi.exclamationmark"
                            )
                        } description: {
                            Text(
                                String(
                                    localized: "route.library.detail.unavailable.description",
                                    defaultValue: "Connect to the internet and try loading the route again."
                                )
                            )
                        } actions: {
                            Button(String(localized: "route.library.detail.retry", defaultValue: "Try Again")) {
                                Task { await prepareRoute() }
                            }
                            .buttonStyle(OutboundButtonStyle(.secondary))
                        }
                    }
                }
                .frame(height: 310)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 6) {
                    Text(route.name).font(.title2.bold())
                    Text(
                        String(
                            format: String(
                                localized: "route.library.detail.creator_format",
                                defaultValue: "Created by %@"
                            ),
                            locale: .autoupdatingCurrent,
                            route.owner.displayName
                        )
                    )
                    .foregroundStyle(.secondary)
                    HStack {
                        Label(measurementPreferences.unitSystem.distanceString(meters: route.distanceM, fractionDigits: 1), systemImage: "arrow.left.and.right")
                        if let elevation = route.elevationGainM { Label(measurementPreferences.unitSystem.elevationString(meters: elevation), systemImage: "mountain.2") }
                    }.font(.subheadline.weight(.semibold))
                    Text(
                        String(
                            format: String(
                                localized: "route.library.detail.stats_format",
                                defaultValue: "Saves: %1$lld · Completions: %2$lld"
                            ),
                            locale: .autoupdatingCurrent,
                            route.bookmarkCount,
                            route.completionCount
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let description = route.description { Text(description).padding(.top, 4) }
                }
                if onUse != nil {
                    Toggle(String(localized: "community.routes.reverse", defaultValue: "Follow in reverse"), isOn: Binding(get: { direction == .reverse }, set: { direction = $0 ? .reverse : .forward }))
                }
                Button {
                    guard let preparedRoute else { return }
                    let directed = preparedRoute.withDirection(direction)
                    if let onUse { onUse(directed) }
                    else if !store.launch(directed) { feedbackMessage = store.errorMessage; store.errorMessage = nil }
                } label: {
                    let title = onUse == nil && !selectionContext.sharedFinderModes
                        ? String(localized: "route.library.action.start", defaultValue: "Start Route Guidance")
                        : (selectionContext.garminActionTitle ?? String(localized: "route.planner.use_short", defaultValue: "Use"))
                    Label(
                        title,
                        systemImage: routeActivitySystemImage(ActivityType(rawValue: route.activityType))
                    )
                        .outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.primary))
                .disabled(preparedRoute == nil)
                if !selectionContext.selectsForGarminExport {
                    GarminExportButton(kind: "course", sourceID: route.id, reverse: direction == .reverse) { garminFeedbackMessage = $0 }
                }
                routeMembershipButton
            }.padding()
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await prepareRoute() }
        .confirmationDialog(
            String(
                localized: "route.library.remove_published.confirmation_title",
                defaultValue: "Remove published route?"
            ),
            isPresented: $showsRemovePublishedConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                String(
                    localized: "route.library.remove_published.confirm",
                    defaultValue: "Remove Published Route"
                ),
                role: .destructive
            ) {
                Task { await removePublishedRoute() }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(
                String(
                    localized: "route.library.remove_published.confirmation_message",
                    defaultValue: "This route will disappear from My Routes and the community. Your original activity will not be deleted."
                )
            )
        }
        .overlay(alignment: .top) {
            if let garminFeedbackMessage {
                RouteToast(message: garminFeedbackMessage, systemImage: "arrow.up.right.circle")
            } else if let feedbackMessage {
                RouteToast(message: feedbackMessage)
                    .onTapGesture { self.feedbackMessage = nil }
            }
        }
        .task(id: garminFeedbackMessage) {
            guard garminFeedbackMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(6)); garminFeedbackMessage = nil }
            catch { /* Replaced feedback or dismissed detail. */ }
        }
        .task(id: feedbackMessage) {
            guard feedbackMessage != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            feedbackMessage = nil
        }
    }

    @ViewBuilder
    private var routeMembershipButton: some View {
        if route.isOwnedByCurrentUser {
            Button(role: .destructive) {
                showsRemovePublishedConfirmation = true
            } label: {
                Label(
                    String(
                        localized: "route.library.remove_published.action",
                        defaultValue: "Remove Published Route"
                    ),
                    systemImage: "trash"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .disabled(isMutatingMembership)
        } else if isBookmarked || !selectionContext.sharedFinderModes {
            Button {
                Task { await updateBookmark() }
            } label: {
                if isMutatingMembership {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(
                            String(
                                localized: "route.library.bookmark.updating",
                                defaultValue: "Updating saved route"
                            )
                        )
                } else {
                    Label(
                        isBookmarked
                            ? String(localized: "library.my_routes.remove", defaultValue: "Remove from My Routes")
                            : String(localized: "library.my_routes.save", defaultValue: "Save to My Routes"),
                        systemImage: isBookmarked ? "bookmark.slash" : "bookmark"
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .disabled(isMutatingMembership)
        }
    }

    private func prepareRoute() async {
        isPreparingRoute = true
        store.errorMessage = nil
        preparedRoute = await store.prepare(route)
        isPreparingRoute = false
    }

    private func updateBookmark() async {
        isMutatingMembership = true
        defer { isMutatingMembership = false }
        let requestedState = !isBookmarked
        guard let updatedState = await store.setBookmarked(route, bookmarked: requestedState) else {
            feedbackMessage = store.errorMessage
                ?? String(localized: "Route could not be saved. Try again.")
            store.errorMessage = nil
            track(.init(.routeBookmarkChanged, properties: [.result: .string("failed")]))
            return
        }
        isBookmarked = updatedState
        track(.init(.routeBookmarkChanged, properties: [
            .result: .string(updatedState ? "saved" : "removed"),
        ]))
    }

    private func removePublishedRoute() async {
        isMutatingMembership = true
        defer { isMutatingMembership = false }
        guard await store.removePublishedRoute(route) else {
            feedbackMessage = store.errorMessage
                ?? String(
                    localized: "route.library.remove_published.error",
                    defaultValue: "Published route could not be removed. Try again."
                )
            store.errorMessage = nil
            track(.init(.routePublicationRemoved, properties: [.result: .string("failed")]))
            return
        }
        track(.init(.routePublicationRemoved, properties: [.result: .string("removed")]))
        dismiss()
    }

    private func track(_ event: ProductAnalyticsEvent) {
        guard let analyticsManager else { return }
        Task { await analyticsManager.track(event) }
    }
}

#if DEBUG
struct DebugCommunityRouteLibraryHarness: View {
    @StateObject private var store = CommunityRouteStore(initialDiscovered: [HarvestHalfMarathonSimulation.communityRoute])
    @StateObject private var measurementPreferences = MeasurementPreferences()

    var body: some View {
        NavigationStack {
            CommunityRouteLibraryView()
        }
        .environmentObject(store)
        .environmentObject(measurementPreferences)
        .preferredColorScheme(.light)
    }

}
#endif

struct SharedGPXRoutePreview: View {
    @ObservedObject var importCoordinator: GPXShareImportCoordinator
    let close: () -> Void
    let launch: (PreparedRoute) -> Bool

    var body: some View {
        NavigationStack {
            if let route = importCoordinator.preview {
                PreparedRoutePreview(
                    route: route,
                    onLaunch: launch,
                    close: { if importCoordinator.preview?.id == route.id { close() } },
                    onUse: nil
                )
                .id(route.id)
                .onAppear { importCoordinator.visiblePreviewID = route.id }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "common.close", defaultValue: "Close"), action: close)
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            GPXShareFeedbackToast(feedback: importCoordinator.feedback)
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
            RoutePreviewMap(points: route.withDirection(reversed ? .reverse : .forward).directedPoints).id(reversed).frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 18))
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
            let points = route.points
            distanceM = await Task.detached(priority: .userInitiated) {
                zip(points, points.dropFirst()).reduce(0.0) { $0 + MKMapPoint($1.0.locationCoordinate).distance(to: MKMapPoint($1.1.locationCoordinate)) }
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
        self.showsEndpoints = showsEndpoints
        _geometry = StateObject(wrappedValue: RoutePreviewGeometry(points: points))
    }

    var body: some View {
        Map(position: $position) {
            if geometry.coordinates.count > 1 {
                MapPolyline(coordinates: geometry.coordinates)
                    .stroke(.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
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
    let coordinates: [CLLocationCoordinate2D]
    let mapRect: MKMapRect
    let start: CLLocationCoordinate2D?
    let finish: CLLocationCoordinate2D?
    let endpointsOverlap: Bool

    init(points: [RouteCoordinate]) {
        coordinates = RouteWorkingGeometry.displayPoints(points).map(\.locationCoordinate)
        start = coordinates.first
        finish = coordinates.last

        let bounds = coordinates.reduce(MKMapRect.null) { partial, coordinate in
            let mapPoint = MKMapPoint(coordinate)
            return partial.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        mapRect = bounds.isNull
            ? .world
            : bounds.insetBy(dx: -2_000, dy: -2_000)

        endpointsOverlap = RouteWorkingGeometry.endpointsOverlap(points)
    }
}

struct RouteToast: View { let message: String; var systemImage = "exclamationmark.circle.fill"; var body: some View { Label(message, systemImage: systemImage).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 10).background(.regularMaterial, in: Capsule()).shadow(radius: 8).padding(.top, 8) } }

final class RouteDiscoveryLocator: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var location: CLLocation?
    private let manager = CLLocationManager()
    private var requesting = false
    func cancel() { requesting = false; manager.stopUpdatingLocation() }
    override init() { super.init(); manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyKilometer }
    func requestLocation() {
        requesting = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: break // Search and Saved remain usable without location access.
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if requesting && (manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways) { manager.requestLocation() }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { guard requesting else { return }; requesting = false; location = locations.last }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard (error as? CLError)?.code != .denied else { return }
        Logger(subsystem: "com.plainstride.outbound", category: "Routes").warning("route_discovery_location failed code=\((error as NSError).code)")
    }
}
