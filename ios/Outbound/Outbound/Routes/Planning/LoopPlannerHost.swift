import CoreLocation
import MapKit
import SwiftUI

/// Composition root: callers receive a selected canonical route, or cancellation.
/// No workout ownership or workout mutations live inside this host.
struct LoopPlannerHost: View {
    @Environment(\.routeSelectionContext) private var selectionContext
    @EnvironmentObject private var routeStore: CommunityRouteStore
    @ObservedObject var activityFlow: ActivityFlowStore = .shared
    @ObservedObject var presentation: LoopPlanningPresentation
    private var session: LoopPlanningSession { presentation.session }
    let finderActions: RouteFinderActions
    let onSelect: (PreparedRoute) -> Void
    let onSavedSelection: (PreparedRoute?) -> Void
    let onCancel: () -> Void
    var embedded = false
    var body: some View {
        LoopPlannerScreen(activityFlow: activityFlow, presentation: presentation, session: session, finderActions: finderActions, onUse: { candidate, number in
            guard session.canUse(candidate) else { return false }
            guard !selectionContext.isEmbeddedBrowser || !activityFlow.hasUnfinishedSession else {
                session.showToast(String(localized: "route.find.finish_current", defaultValue: "Finish your current activity before using another route."))
                return false
            }
            let name = session.candidateTitle(candidate, number: number)
            var route = session.savedRoute(for: candidate) ?? session.restoredRoute.flatMap { $0.id == candidate.id ? $0.preservingWorkoutContext() : nil }
                ?? candidate.preparedRoute(named: name, activity: session.activity)
            route.plannerTargetDistanceM = session.distanceM
            guard route.isUsableForGuidance else { return false }
            if selectionContext.updatesToday {
                guard ActivityLaunchPreferenceStore.selectRoute(route) else { return false }
            }
            onSelect(route); return true
        }, onSave: { candidate, number in
            guard let route = session.authoredRouteToSave(candidate, named: session.candidateTitle(candidate, number: number)) else { return false }
            guard routeStore.saveImported(route) else {
                ActivityDiagnosticLog.error(.persistence, "route_finder_explicit_save_failed category=local_storage")
                return false
            }
            session.markAuthoredRouteSaved(candidate)
            return true
        }, onSavedSelection: { route in
            guard !selectionContext.isEmbeddedBrowser || !activityFlow.hasUnfinishedSession else {
                session.showToast(String(localized: "route.find.finish_current", defaultValue: "Finish your current activity before using another route.")); return
            }
            guard !selectionContext.updatesToday || ActivityLaunchPreferenceStore.selectRoute(route) else {
                session.showToast(String(localized: "route.planner.save_failed", defaultValue: "Route could not be saved on this device. Try again.")); return
            }
            // Selection policy belongs to this opening; canonical caches remain unchanged.
            onSavedSelection(route?.preservingWorkoutContext())
        }, onCancel: onCancel, embedded: embedded)
    }
}

private extension LoopPlanningSession {
    func candidateTitle(_ candidate: LoopPlanningCandidate, number: Int) -> String {
        // Reopening a committed selection must keep its canonical name, even if
        // its previous comparison position differs from this sole preview.
        if candidates.count == 1, let restoredRoute, restoredRoute.id == candidate.id {
            return restoredRoute.name
        }
        if candidate.provenance?.canonical == true, let name = candidate.name { return name }
        let numbered = candidate.shape == "loop" || candidate.shape == nil
            ? String(format: String(localized: "route.planner.route_number", defaultValue: "Loop %d"), number)
            : String(format: String(localized: "route.planner.generic_number", defaultValue: "Route %d"), number)
        if mapFirstEnabled && (showingNearby || showingSaved), let name = candidate.name { return name }
        guard candidate.source == .generated else { return candidate.name ?? numbered }
        // Generated snapshots have no authored/renameable title. Their stored
        // slot label belongs to an older comparison, not the current map order.
        var title = numbered
        var suffix = 2
        while candidates.contains(where: {
            $0.source != .generated && $0.name?.localizedCaseInsensitiveCompare(title) == .orderedSame
        }) {
            title = String(format: String(localized: "route.planner.duplicate_numbered_name", defaultValue: "%@ (%d)"), numbered, suffix)
            suffix += 1
        }
        return title
    }
}

private struct LoopPlannerScreen: View {
    @Environment(\.routeSelectionContext) private var selectionContext
    @ObservedObject var activityFlow: ActivityFlowStore
    @Environment(\.outboundTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.analyticsManager) private var analytics
    @ObservedObject var presentation: LoopPlanningPresentation
    @ObservedObject var session: LoopPlanningSession
    @State private var nearbyCamera: MapCameraPosition?
    @State private var nearbySelectedIndex = 0
    @State private var nearbySnapshotRevision: UUID?
    @ScaledMetric(relativeTo: .title3) private var cardHeaderHeight: CGFloat = 48
    @State private var cardPagingPhase: ScrollPhase = .idle
    @State private var cardScrollTargetID: String?
    @State private var cardTargetDeck: [LoopPlanningCardIdentity] = []
    @State private var pendingCardTargetID: String?
    @State private var alignedCardDeck: [LoopPlanningCardIdentity] = []
    @State private var alignedCardID: String?
    @State private var settledCardID: String?
    @State private var summaryHeights: [String: CGFloat] = [:]
    @State private var shapeDraft = "loop"
    private var selectedIndex: Int {
        get { presentation.selectedIndex }
        nonmutating set { presentation.selectedIndex = newValue }
    }
    @State private var viewportHeight = 600.0
    @State private var camera: MapCameraPosition = .automatic
    @GestureState private var startDragActive = false
    @State private var draggedStart: CLLocationCoordinate2D?
    @State private var startDragOrigin: CGPoint?
    @Environment(\.scenePhase) private var scenePhase
    @State private var needsInputFit = true
    @State private var startResultsHeight: CGFloat = 44
    @FocusState private var placeSearchFocused: Bool
    @FocusState private var startSearchFocused: Bool
    @State private var searchAreaCenter: CLLocationCoordinate2D?
    @State private var routeSearchFilter: RouteFindView.Filter?
    @State private var query = ""
    @State private var startQuery = ""
    @State private var distanceDraft = ""
    @State private var climbingDraft = false
    @State private var nearbyRadiusDraft: NearbyRouteRadius = .tenKilometers
#if DEBUG
    @State private var testModeDraft = false
#endif
    @State private var waypointDraft: [LoopPlanningPlace] = []
    @State private var saving = false
    @State private var waypointPlacementEditor: LoopPlanningPresentation.WaypointEditor?
    @State private var showingWaypointName: UUID?
    @State private var waypointMarkerSize = CGSize(width: 44, height: 44)
    let finderActions: RouteFinderActions
    let onSave: (LoopPlanningCandidate, Int) async -> Bool
    let onUse: (LoopPlanningCandidate, Int) async -> Bool
    let onSavedSelection: (PreparedRoute?) -> Void
    let onCancel: () -> Void
    let embedded: Bool
    init(activityFlow: ActivityFlowStore, presentation: LoopPlanningPresentation, session: LoopPlanningSession,
         finderActions: RouteFinderActions, onUse: @escaping (LoopPlanningCandidate, Int) async -> Bool,
         onSave: @escaping (LoopPlanningCandidate, Int) async -> Bool,
         onSavedSelection: @escaping (PreparedRoute?) -> Void, onCancel: @escaping () -> Void, embedded: Bool) {
        self.embedded = embedded
        self.finderActions = finderActions
        self.activityFlow = activityFlow
        self.presentation = presentation; self.session = session
        self.onSave = onSave; self.onUse = onUse; self.onSavedSelection = onSavedSelection; self.onCancel = onCancel
        if let start = session.start {
            _camera = State(initialValue: .region(.init(center: start.locationCoordinate, latitudinalMeters: 1500, longitudinalMeters: 1500)))
        }
    }
    var body: some View {
        Group {
            if embedded { plannerContent }
            else { NavigationStack { plannerContent } }
        }
    }
    private var plannerMapContent: some View {
            map
                .safeAreaInset(edge: .top) {
                    if session.mapFirstEnabled && !sharedMapPlacement {
                        mapFirstTopControls.overlay(alignment: .top) {
                            if let toast = session.toast {
                                GeometryReader { controls in
                                    RouteToast(message: toast)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity)
                                        .padding(.horizontal, OutboundSpacing.compact)
                                        .offset(y: controls.size.height)
                                }.allowsHitTesting(false)
                            }
                        }
                    } else if !session.mapFirstEnabled { mapControls }
                }
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 0) {
                        if sharedMapPlacement {
                            if compactFind || sharedCreate { mapRouteCreditRow }
                            placementControls
                        } else {
                            if compactFind { findMapControls }
                            else if sharedCreate { mapRouteCreditRow }
                            else if session.mapFirstEnabled && !selectionContext.sharedFinderModes { mapControls }
                            comparison
                        }
                    }
                }
                .onGeometryChange(for: Double.self) { Double($0.size.height) } action: { viewportHeight = $0 }
                .overlay {
                    if !session.choosingStart && (session.locating || session.busy || session.nearbyLoading) {
                        ProgressView(session.locating
                            ? String(localized: "route.planner.locating", defaultValue: "Finding your location…")
                            : String(localized: "route.planner.searching", defaultValue: "Finding loops…"))
                            .font(.subheadline).multilineTextAlignment(.center)
                            .padding(OutboundSpacing.standard)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                            .padding(.horizontal, OutboundSpacing.screen)
                            .allowsHitTesting(false)
                    }
                }
                .navigationTitle(embedded ? String(localized: "record.setup.route", defaultValue: "Route") : String(localized: "route.planner.title", defaultValue: "Find a route"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !embedded { ToolbarItem(placement: .topBarLeading) {
                        Button(String(localized: "Back")) { presentation.cancel(); onCancel() }
                    } }
                }
                .overlay(alignment: .top) {
                    if !session.mapFirstEnabled, let toast = session.toast { RouteToast(message: toast) }
                }
                .outboundInputBoundary(isActive: presentation.sheet == nil)
                .sheet(item: $presentation.sheet) { sheet in
                    sheetContent(sheet)
                        // A nested sheet is its own appearance boundary. Reapply
                        // the retained planner's resolved app mode and palette.
                        .environment(\.outboundTheme, theme)
                        .preferredColorScheme(colorScheme)
                        .tint(editorTint(for: sheet))
                }
                .onChange(of: finderActions.savedRouteRequest) { _, request in
                    guard request > 0, session.current else { return }
                    if !session.showingNearby { session.showNearby() }
                    openRouteSearch(.saved)
                }
                .sheet(item: $routeSearchFilter) { filter in
                    NavigationStack {
                        RouteFindView(filter: filter, entry: finderActions.entry,
                            nearbyRadius: session.nearbyRadius, finder: presentation.routeFinder,
                            initialSelection: presentation.attachedRoute, onShowPlaceOnMap: { place in
                                session.showNearby(); session.setStart(place.coordinate, label: place.name)
                                searchAreaCenter = nil
                            }, onUse: { route in
                                guard session.current else { return }
                                onSavedSelection(route.preservingWorkoutContext())
                            })
                    }
                    .environment(\.outboundTheme, theme).preferredColorScheme(colorScheme).tint(theme.accentColor)
                }
                .onChange(of: session.waypoints.map(\.id)) { _, _ in
                    showingWaypointName = nil; needsInputFit = true; fitCandidates()
                }
                .onChange(of: session.start) { _, _ in
                    if session.showingNearby, nearbySnapshotRevision == session.nearbyIntentRevision, let nearbyCamera {
                        camera = nearbyCamera; needsInputFit = false
                    } else { needsInputFit = true; fitCandidates() }
                }
                .onChange(of: session.distanceM) { _, _ in needsInputFit = true }
    }
    private var instrumentedPlannerContent: some View {
        plannerMapContent
                .onChange(of: session.generation) { _, generation in
                    guard let generation else { return }
                    Task { await analytics?.track(.init(.activityConfigurationChanged, properties: [
                        .changeType: .string("loop_planner_generate"), .activityType: .string(session.activity.rawValue),
                        .entrySource: .string(generation.trigger.rawValue)])) }
                }
                .onChange(of: session.placeSearchState) { _, state in
                    let result: String
                    switch state {
                    case .ready: result = "results"
                    case .empty: result = "empty"
                    case .failed: result = "failure"
                    case .selectionFailed: result = "selection_failure"
                    default: return
                    }
                    Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_place_search"), .result: .string(result)])) }
                }
                .onChange(of: session.locationSourceResult) { _, result in
                    guard let result else { return }
                    Task { await analytics?.track(.init(.featureExposed, properties: [
                        .feature: .string("loop_planner_location"), .result: .string(result)])) }
                }
                .onChange(of: session.cacheEvent) { _, event in
                    guard let event else { return }
                    Task { await analytics?.track(.init(.featureExposed, properties: [
                        .feature: .string("loop_planner_cache"), .result: .string(event.result)])) }
                }
                .onChange(of: session.comparisonRestoreEvent) { _, event in
                    guard let event else { return }
                    Task { await analytics?.track(.init(.featureExposed, properties: [
                        .feature: .string("loop_planner_selection"), .result: .string(event.result)])) }
                }
                .onChange(of: session.hybridEvent) { _, event in
                    guard let event else { return }
                    Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_hybrid"), .result: .string(event.result)])) }
                }
    }
    private var plannerContent: some View {
        instrumentedPlannerContent
                .onChange(of: session.candidates.map(\.points)) { _, _ in
                    selectedIndex = session.showingSaved ? min(selectedIndex, max(0, session.candidates.count - 1)) : initialCardIndex
                    if session.mapFirstEnabled { prepareCardDeck(cardDeckIdentity) }
                    if needsInputFit && !session.busy { fitCandidates() }
                }
                .onChange(of: session.showingNearby) { _, nearby in
                    if nearby, nearbySnapshotRevision == session.nearbyIntentRevision, let nearbyCamera { camera = nearbyCamera; needsInputFit = false }
                }
                .onChange(of: session.nearbyIntentRevision) { _, _ in
                    nearbyCamera = nil; nearbySelectedIndex = 0; nearbySnapshotRevision = nil
                    guard session.showingNearby || session.nearbyLoading else { return }
                    needsInputFit = true
                    fitCandidates()
                }
                .onChange(of: startSearchFocused) { _, focused in
                    if !focused, presentation.sheet?.id != "location" { session.clearSearch() }
                    else if session.mapFirstEnabled && focused && !startQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        session.queryChanged(startQuery)
                    }
                }
                .onChange(of: presentation.sheet?.id) { old, new in
                    if new == nil, old == "location" || old == "via" { session.clearSearch() }
                }
                .onChange(of: session.busy) { wasBusy, busy in
                    if busy { needsInputFit = true }
                    if wasBusy && !busy && needsInputFit && !session.choosingStart {
                        fitCandidates(); needsInputFit = false
                    }
                }
#if DEBUG && targetEnvironment(simulator)
                .onReceive(NotificationCenter.default.publisher(for: TodayPrescriptionRefreshProbe.notification)) { _ in
                    requestDeferredFixtureLocationIfNeeded()
                }
#endif
                .task { await startPresentation() }
#if DEBUG
        .background {
            if ProcessInfo.processInfo.arguments.contains("-OutboundDebugPlannerFrameProbe") {
                LoopPlannerFrameProbe(presentation: presentation).frame(width: 1, height: 1)
            }
        }
#endif
    }
    private func startPresentation() async {
        presentation.startIfNeeded()
        if !session.candidates.isEmpty {
            fitCandidates()
            await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_selection"), .result: .string("restored")]))
            if session.restoredRoute?.plannerTargetDistanceM != nil {
                await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_selection"), .result: .string("distance_restored")]))
            }
        }
        await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("loop_planner"), .result: .string("compact_comparison")]))
    }
#if DEBUG && targetEnvironment(simulator)
    private func requestDeferredFixtureLocationIfNeeded() {
        guard ProcessInfo.processInfo.arguments.contains("-OutboundUITestDeferredPlannerLocation") else { return }
        guard session.start == nil, !session.locating else { return }
        session.requestLocation(trigger: .initialLocation)
    }
#endif
    private var formattedTargetDistance: String? {
        session.distanceM.map { session.units.distanceString(meters: $0, fractionDigits: 1) }
    }
    private var distanceButton: some View {
        let title = String(localized: "route.planner.distance", defaultValue: "Distance")
        let distance = formattedTargetDistance
        return Button { openDistanceEditor() } label: {
            compactControlLabel { Text(distance ?? title) }
        }
        .accessibilityLabel(title)
        .accessibilityValue(distance ?? "")
        .accessibilityIdentifier("loop.distance")
    }
    private var startSearch: some View {
        HStack(spacing: 0) {
            Button { openStartSearch() } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).outboundTapTarget()
            }.accessibilityLabel(String(localized: "route.planner.search_places", defaultValue: "Search places"))
            TextField(session.start == nil
                      ? String(localized: "route.planner.search_start", defaultValue: "Search for a start")
                      : session.startLabel, text: $startQuery)
                .textFieldStyle(.plain).outboundInputFocus($startSearchFocused).autocorrectionDisabled()
                .keyboardType(session.mapFirstEnabled ? .webSearch : .default)
                .frame(minHeight: 44).contentShape(Rectangle())
                .submitLabel(.search).onSubmit { openStartSearch() }
                .onChange(of: startQuery) { _, value in
                    guard startSearchFocused else { return }; session.queryChanged(value)
                }
                .accessibilityLabel(String(localized: "route.planner.start", defaultValue: "Start"))
                .accessibilityIdentifier("loop.start")
            Button { useMyLocation() } label: {
                Image(systemName: "location.fill").foregroundStyle(theme.accentColor).outboundTapTarget()
            }.disabled(session.mapFirstEnabled && session.locating)
                .accessibilityLabel(String(localized: "route.planner.my_location", defaultValue: "My location"))
                .accessibilityIdentifier("loop.my_location")
        }
        .buttonStyle(.plain)
        .background {
            if !(session.mapFirstEnabled && selectionContext.sharedFinderModes) {
                RoundedRectangle(cornerRadius: OutboundRadius.control).fill(.thinMaterial)
            }
        }
    }
    @ViewBuilder private var optionsButton: some View {
        if session.mapFirstEnabled { optionsActionButton.buttonStyle(OutboundIconButtonStyle(.secondary)) }
        else { optionsActionButton }
    }
    private var optionsActionButton: some View {
        Button {
            openOptionsEditor()
        } label: {
            if session.mapFirstEnabled { Image(systemName: "slider.horizontal.3") }
            else { compactControlLabel { Image(systemName: "slider.horizontal.3") } }
        }
            .accessibilityLabel(String(localized: "route.planner.options", defaultValue: "Route options")).accessibilityIdentifier("loop.options")
    }
    private var mapFirstCloseButton: some View {
        Button { presentation.cancel(); onCancel() } label: {
            Image(systemName: "xmark")
        }.buttonStyle(OutboundIconButtonStyle(.secondary))
            .accessibilityLabel(String(localized: "Close")).accessibilityIdentifier("loop.close")
    }
    private var mapFirstTitle: String {
        session.showingSaved ? String(localized: "route.discovery.saved", defaultValue: "Saved") : session.showingNearby
            ? String(localized: "route.planner.return_nearby", defaultValue: "Nearby routes")
            : String(localized: "route.planner.generated_routes", defaultValue: "Generated routes")
    }
    private var currentMode: RouteSelectionMode { session.showingSaved ? .saved : session.showingNearby ? .nearby : .generate }
    private func selectFinderMode(_ mode: RouteSelectionMode) {
        startSearchFocused = false; waypointPlacementEditor = nil; searchAreaCenter = nil
        if session.showingNearby, mode != .nearby {
            nearbyCamera = camera; nearbySelectedIndex = selectedIndex; nearbySnapshotRevision = session.nearbyIntentRevision
        }
        switch mode {
        case .nearby: returnToNearby()
        case .saved: openRouteSearch(.saved)
        case .generate:
            session.showCreate()
            if session.candidates.isEmpty { needsInputFit = true; fitCandidates() }
        }
        Task { await analytics?.track(.init(.activityConfigurationChanged, properties: [.changeType: .string("route_finder_mode"), .selectionType: .string(mode.rawValue)])) }
    }
    private func openDistanceEditor() {
        startSearchFocused = false; distanceDraft = session.distanceText; presentation.sheet = .distance
    }
    private func openOptionsEditor() {
        startSearchFocused = false; climbingDraft = session.lessClimbing; shapeDraft = session.routeShape; waypointDraft = session.waypoints
        nearbyRadiusDraft = session.nearbyRadius
#if DEBUG
        testModeDraft = activityFlow.routeTestMode.isEnabled
#endif
        presentation.sheet = .options
    }
    private func finderModeTitle(_ mode: RouteSelectionMode) -> String {
        mode == .generate ? String(localized: "route.mode.create", defaultValue: "Create") : mode.title
    }
    @ViewBuilder private var mapFirstTitleLabel: some View {
        if selectionContext.sharedFinderModes {
            RouteFinderModeControl(isCreating: Binding(
                get: { currentMode == .generate },
                set: { selectFinderMode($0 ? .generate : .nearby) }
            ), onImport: finderActions.entry.importAnalyticsFeature == nil ? nil : {
                startSearchFocused = false
                finderActions.onImport()
            })
            .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
        } else if selectionContext.selectsForGarminExport {
            Menu {
                Button(String(localized: "route.planner.return_nearby", defaultValue: "Nearby routes")) { returnToNearby() }
                    .accessibilityIdentifier("loop.mode.nearby")
                Button(String(localized: "route.discovery.saved", defaultValue: "Saved")) {
                    openRouteSearch(.saved)
                    Task { await analytics?.track(.init(.activityConfigurationChanged, properties: [.changeType: .string("route_finder_mode"), .selectionType: .string("saved")])) }
                }.accessibilityIdentifier("loop.mode.saved")
            } label: {
                HStack(spacing: OutboundSpacing.compact) { titleText; Image(systemName: "chevron.down").font(.caption) }
                    .padding(OutboundSpacing.compact)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control)).outboundTapTarget()
            }.accessibilityIdentifier("loop.route_mode")
        } else {
            titleText.padding(OutboundSpacing.compact)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
        }
    }
    private var sharedFinderHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: OutboundSpacing.compact) {
                if !selectionContext.isEmbeddedBrowser { sharedFinderCloseButton }
                mapFirstTitleLabel.fixedSize()
                Spacer(minLength: 0)
                if currentMode == .generate {
                    distanceButton.fixedSize()
                    sharedFinderOptionsButton
                }
            }

            VStack(spacing: OutboundSpacing.compact) {
                HStack(spacing: OutboundSpacing.compact) {
                    if !selectionContext.isEmbeddedBrowser { sharedFinderCloseButton }
                    ViewThatFits(in: .horizontal) {
                        mapFirstTitleLabel.fixedSize()
                        ScrollView(.horizontal) {
                            mapFirstTitleLabel.fixedSize()
                        }
                        .scrollIndicators(.hidden)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if currentMode == .generate { sharedFinderOptionsButton }
                }

                if currentMode == .generate {
                    distanceButton.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }
    // Bound only the icon-only actions so the native mode control keeps room
    // to scroll at the largest text sizes and still scales its titles fully.
    private var sharedFinderCloseButton: some View {
        mapFirstCloseButton.dynamicTypeSize(...DynamicTypeSize.xxxLarge).fixedSize()
    }
    private var sharedFinderOptionsButton: some View {
        optionsButton.dynamicTypeSize(...DynamicTypeSize.xxxLarge).fixedSize()
    }
    private var sharedCreateSearch: some View {
        VStack(spacing: OutboundSpacing.compact) {
            // One retained field/layout keeps native focus while narrow widths
            // move only the Generate action onto a second row.
            LoopPlannerControlsLayout(spacing: OutboundSpacing.compact, layoutDirection: layoutDirection,
                rowSpacing: OutboundSpacing.compact, minimumSearchWidth: dynamicTypeSize.isAccessibilitySize ? 260 : 220) {
                startSearch
                    .padding(.horizontal, OutboundSpacing.compact)
                    .padding(.vertical, OutboundSpacing.compact)
                    .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                generateButton
            }
            startSearchResults
                .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
        }
        .disabled(startDragActive)
    }
    private var titleText: some View {
        Text(mapFirstTitle).outboundTextStyle(.sectionHeading)
            .accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
    }

    private var mapFirstTopControls: some View {
        VStack(spacing: OutboundSpacing.compact) {
        if selectionContext.sharedFinderModes {
            sharedFinderHeader
            if currentMode == .generate {
                sharedCreateSearch
            } else {
                routeSearchButton
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: OutboundSpacing.compact) {
                if !selectionContext.isEmbeddedBrowser { mapFirstCloseButton.fixedSize() }
                if selectionContext.sharedFinderModes { Spacer(minLength: 0) }
                else if selectionContext.selectsForGarminExport {
                    mapFirstTitleLabel.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    mapFirstTitleLabel.frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                }
                if !(selectionContext.sharedFinderModes && session.showingSaved) { distanceButton.fixedSize(); optionsButton }
            }
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                HStack(spacing: OutboundSpacing.compact) {
                    if !selectionContext.isEmbeddedBrowser { mapFirstCloseButton.fixedSize() }
                    if !selectionContext.sharedFinderModes { mapFirstTitleLabel.frame(maxWidth: .infinity, alignment: .leading) }
                }
                HStack(spacing: OutboundSpacing.compact) {
                    Spacer(minLength: 0)
                    if !(selectionContext.sharedFinderModes && session.showingSaved) { distanceButton; optionsButton }
                }
            }
        }
        }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, OutboundSpacing.screen)
        .padding(.vertical, OutboundSpacing.compact)
    }
    private var routeSearchButton: some View {
        Button { openRouteSearch(.all) } label: {
            Label(String(localized: "route.find.search", defaultValue: "Search routes"), systemImage: "magnifyingglass").outboundTapTarget()
        }.accessibilityIdentifier("route.find.open")
    }
    private var compactFind: Bool { session.mapFirstEnabled && selectionContext.sharedFinderModes && currentMode != .generate }
    private var sharedCreate: Bool { session.mapFirstEnabled && selectionContext.sharedFinderModes && currentMode == .generate }
    private var findMapControls: some View {
        HStack(spacing: OutboundSpacing.compact) {
            if let center = searchAreaCenter {
                Button(String(localized: "route.find.search_area", defaultValue: "Search this area")) {
                    session.showNearby()
                    session.setStart(.init(latitude: center.latitude, longitude: center.longitude))
                    searchAreaCenter = nil
                    Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("route_find"), .result: .string("area_searched")])) }
                }.buttonStyle(OutboundButtonStyle(.secondary)).accessibilityIdentifier("route.find.search_area")
                    .layoutPriority(1)
            }
            mapRouteCredit
            Spacer(minLength: 0)
            Button { searchAreaCenter = nil; useMyLocation() } label: { Image(systemName: "location.fill") }
                .buttonStyle(OutboundIconButtonStyle(.secondary))
                .accessibilityLabel(String(localized: "route.planner.my_location", defaultValue: "My location"))
                .accessibilityIdentifier("loop.my_location").disabled(session.locating)
        }.padding(.horizontal, OutboundSpacing.screen).padding(.bottom, OutboundSpacing.compact)
    }
    private var mapRouteCreditRow: some View {
        mapRouteCredit.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, OutboundSpacing.screen)
    }
    @ViewBuilder private var mapRouteCredit: some View {
        if let credit = mapRouteAttribution, let terms = URL(string: "https://www.openstreetmap.org/copyright") {
            Link(destination: terms) {
                Text(credit)
                    .font(.caption2).underline().foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, OutboundSpacing.compact)
                    .padding(.vertical, OutboundSpacing.compact / 2)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                    .outboundTapTarget()
            }.buttonStyle(.plain)
                .accessibilityIdentifier("loop.map_attribution")
                .environment(\.openURL, OpenURLAction { _ in
                    Task { await analytics?.track(.init(.featureExposed, properties: [
                        .feature: .string(sharedCreate ? "loop_planner" : "route_find"),
                        .result: .string("map_attribution_opened")])) }
                    return .systemAction
                })
        }
    }
    private var osmCredit: String {
        String(localized: "route.find.osm_attribution", defaultValue: "© OpenStreetMap contributors")
    }
    private var mapRouteAttribution: String? {
        if sharedCreate {
            // Create draws the full comparison. Combine their credits in one link.
            let credits = session.candidates.compactMap { mapRouteAttribution(for: $0) }
            guard !credits.isEmpty else { return nil }
            var seen = Set<String>()
            let providers = credits.flatMap { $0.components(separatedBy: " | ") }
                .flatMap { $0.components(separatedBy: " · ") }
                .filter { credit in
                    let normalized = credit.lowercased()
                    return credit != osmCredit && normalized != "© openstreetmap contributors"
                        && normalized != "openstreetmap contributors" && normalized != "data from openstreetmap"
                        && seen.insert(credit).inserted
                }
            return (providers + [osmCredit]).joined(separator: " · ")
        }
        guard session.candidates.indices.contains(selectedIndex) else { return nil }
        return mapRouteAttribution(for: session.candidates[selectedIndex])
    }
    private func mapRouteAttribution(for candidate: LoopPlanningCandidate) -> String? {
        guard candidate.points.count > 1 else { return nil }
        let credit: String
        switch candidate.provenance?.provider {
        case "osm":
            return osmCredit
        case "ors", "trailrouter", "waymarked":
            credit = candidate.provenance?.attribution ?? ""
        default:
            // Older OpenRouteService snapshots can carry credit without typed provenance.
            credit = candidate.attribution
            guard credit.localizedCaseInsensitiveContains("OpenStreetMap")
                || credit.localizedCaseInsensitiveContains("openrouteservice") else { return nil }
        }
        if credit.localizedCaseInsensitiveContains("OpenStreetMap") { return credit }
        return credit.isEmpty ? osmCredit : "\(credit) · \(osmCredit)"
    }
    private func openRouteSearch(_ filter: RouteFindView.Filter) {
        startSearchFocused = false; routeSearchFilter = filter
        Task {
            await analytics?.track(.init(.featureExposed, properties: [.feature: .string("route_find"), .result: .string("opened")]))
            switch filter {
            case .all: break
            case .saved: await analytics?.track(.init(.featureExposed, properties: [.feature: .string("route_find"), .result: .string("saved_filter")]))
            case .races: await analytics?.track(.init(.featureExposed, properties: [.feature: .string("route_find"), .result: .string("race_filter")]))
            }
        }
    }
    // Explicit point selection hides finder chrome; direct pin dragging retains
    // its original map layout and projection throughout the gesture.
    private var placingWaypoint: Bool { waypointPlacementEditor != nil }
    private var sharedMapPlacement: Bool {
        session.mapFirstEnabled && selectionContext.sharedFinderModes && (placingWaypoint || choosingMapStart)
    }
    private var placementControls: some View {
        HStack(spacing: OutboundSpacing.compact) {
            Text(placingWaypoint
                 ? String(localized: "route.finder.tap_waypoint", defaultValue: "Tap the map to add a waypoint.")
                 : String(localized: "route.planner.tap_start", defaultValue: "Tap the map to choose a start."))
                .outboundTextStyle(.supporting).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(String(localized: "Cancel")) {
                if let waypointPlacementEditor { returnToWaypointEditor(waypointPlacementEditor) }
                else { session.cancelChoosingPoint() }
            }.buttonStyle(OutboundButtonStyle(.secondary))
                .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                .accessibilityIdentifier("loop.placement_cancel")
        }
        .padding(OutboundSpacing.compact).background(.regularMaterial)
    }
    private func returnToNearby() {
        session.showNearby()
        if nearbySnapshotRevision == session.nearbyIntentRevision {
            selectedIndex = min(nearbySelectedIndex, max(0, session.candidates.count - 1))
            if let nearbyCamera { camera = nearbyCamera; needsInputFit = false }
        } else {
            needsInputFit = true
            fitCandidates()
        }
    }
    private var generateButton: some View {
        Button {
            startSearchFocused = false
            if session.showingNearby { nearbyCamera = camera; nearbySelectedIndex = selectedIndex; nearbySnapshotRevision = session.nearbyIntentRevision }
            session.generate(reuseExisting: session.showingNearby)
        } label: {
            Image(systemName: "sparkles")
        }.buttonStyle(OutboundIconButtonStyle(.primary))
            .disabled(!session.canGenerate).accessibilityLabel(String(localized: "route.mode.generate", defaultValue: "Generate")).accessibilityIdentifier("loop.generate")
    }
    private var mapControls: some View {
        // A single set of controls keeps TextField focus and its draft when the
        // available width changes. The label fill stays inside its 44 pt target.
        VStack(spacing: 0) {
            LoopPlannerControlsLayout(spacing: OutboundSpacing.compact, layoutDirection: layoutDirection, rowSpacing: session.mapFirstEnabled ? OutboundSpacing.compact : 0) {
                startSearch
                if session.mapFirstEnabled && !(selectionContext.sharedFinderModes && currentMode == .generate) {
                    Button { returnToNearby() } label: { Image(systemName: "map") }
                        .buttonStyle(OutboundIconButtonStyle(.primary))
                        .accessibilityLabel(String(localized: "route.planner.return_nearby", defaultValue: "Nearby routes"))
                        .accessibilityIdentifier("loop.nearby")
                    generateButton.fixedSize(horizontal: true, vertical: false)
                }
                else if !session.mapFirstEnabled { distanceButton.fixedSize(horizontal: true, vertical: false); optionsButton }
            }
            .disabled(startDragActive)
            startSearchResults
        }
        .buttonStyle(.plain)
        .padding(.leading, session.mapFirstEnabled ? OutboundSpacing.standard : OutboundSpacing.compact)
        .padding(.trailing, session.mapFirstEnabled ? OutboundSpacing.screen : OutboundSpacing.compact)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading).background { keyboardDismissalBackground.background(.regularMaterial) }
    }
    private var startSearchResultsLimit: CGFloat {
        // Top suggestions retain readable scrolling space without consuming the
        // map corridor above the keyboard, comparison card and legal controls.
        selectionContext.sharedFinderModes ? min(180, max(44, CGFloat(viewportHeight) * 0.22)) : 240
    }
    @ViewBuilder private var startSearchResults: some View {
        if startSearchFocused && !startQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ScrollView {
                placeResults(onChoose: chooseStartPlace)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { startResultsHeight = $0 }
            }
            .scrollDismissesKeyboard(.never)
            .frame(maxHeight: session.mapFirstEnabled ? min(startSearchResultsLimit, max(44, startResultsHeight)) : 240)
        }
    }
    private func openStartSearch() {
        session.cancelChoosingPoint()
        startSearchFocused = false
        query = startQuery
        presentation.sheet = .location
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("loop_planner_start_search"), .result: .string("opened")])) }
        session.search(query)
    }
    private func useMyLocation() {
        startSearchFocused = false; placeSearchFocused = false
        startQuery = ""; query = ""; session.clearSearch(); presentation.sheet = nil
        session.requestLocation()
    }
    private var comparison: some View {
        VStack(alignment: .leading, spacing: 0) {
            if session.mapFirstEnabled && selectionContext.sharedFinderModes && currentMode == .generate {
                comparisonWaypointControls
            }

            if let waypointPlacementEditor {
                HStack {
                    Text(String(localized: "route.finder.tap_waypoint", defaultValue: "Tap the map to add a waypoint.")).outboundTextStyle(.supporting)
                    Button(String(localized: "Cancel")) { returnToWaypointEditor(waypointPlacementEditor) }
                }
            }
            if choosingMapStart {
                HStack {
                    Text(String(localized: "route.planner.tap_start", defaultValue: "Tap the map to choose a start.")).outboundTextStyle(.supporting)
                    Spacer(minLength: 0)
                    Button(String(localized: "Cancel")) { session.cancelChoosingPoint() }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                        .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control)).frame(minHeight: 44)
                }
            }
            if !session.mapFirstEnabled && !choosingMapStart && !session.locating && !session.busy {
                comparisonStatus
            }
            if session.mapFirstEnabled && selectionContext.sharedFinderModes && session.candidates.isEmpty {
                if !session.busy && !session.locating { comparisonStatus }
            } else if !choosingMapStart && (session.mapFirstEnabled || !session.candidates.isEmpty) {
                if session.mapFirstEnabled && session.candidates.isEmpty {
                    HStack { if !session.showingNearby && !(selectionContext.sharedFinderModes && session.showingSaved) { moreRoutesButton }; Spacer(minLength: 0); highlightedUseButton }
                        .frame(height: cardHeaderHeight)
                } else if !session.mapFirstEnabled {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            moreRoutesButton.fixedSize()
                            Spacer(minLength: 0)
                            comparisonNavigation.opacity(session.candidates.isEmpty ? 0 : 1).accessibilityHidden(session.candidates.isEmpty)
                            Spacer(minLength: 0)
                            highlightedUseButton.fixedSize().opacity(session.candidates.isEmpty ? 0 : 1).accessibilityHidden(session.candidates.isEmpty)
                        }
                        VStack(spacing: 0) {
                            comparisonNavigation.opacity(session.candidates.isEmpty ? 0 : 1).accessibilityHidden(session.candidates.isEmpty)
                            HStack { moreRoutesButton; Spacer(minLength: 0); highlightedUseButton.opacity(session.candidates.isEmpty ? 0 : 1).accessibilityHidden(session.candidates.isEmpty) }
                        }
                    }
                }
                comparisonDeck
            }
            if !session.mapFirstEnabled && session.candidates.isEmpty && !session.busy && !session.locating && session.start != nil && !session.choosingStart && !session.locationUnavailable {
                moreRoutesButton
            }
        }.padding(.horizontal, OutboundSpacing.compact).padding(.top, 4)
            .background { keyboardDismissalBackground.background(.regularMaterial) }
    }
    // Keep the controls, status, and pager types out of the comparison stack's
    // tuple to avoid overflowing Swift's metadata resolver when the finder opens.
    private var comparisonWaypointControls: AnyView {
        AnyView(
            ViewThatFits(in: .horizontal) {
                HStack(spacing: OutboundSpacing.compact) {
                    waypointListButton.fixedSize()
                    addWaypointButton
                }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    waypointListButton
                    addWaypointButton
                }
            }
        )
    }
    private var comparisonDeck: AnyView {
        if session.mapFirstEnabled && !session.candidates.isEmpty {
            return AnyView(mapFirstComparisonPages)
        }
        return AnyView(comparisonPages)
    }
    private let waypointLimit = 5
    private var waypointsTitle: String {
        String(localized: "route.planner.waypoints", defaultValue: "Waypoints")
    }
    private var addWaypointTitle: String {
        String(localized: "route.planner.include_place", defaultValue: "Add waypoint")
    }
    private var waypointListButton: some View {
        let count = session.waypoints.count
        return Button { openWaypointEditor() } label: {
            compactControlLabel {
                HStack(spacing: OutboundSpacing.compact) {
                    Text(count == 0 ? waypointsTitle
                         : String(localized: "route.planner.waypoints_summary", defaultValue: "Waypoints · \(count)"))
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
            }
        }.buttonStyle(.plain)
            .accessibilityLabel(waypointsTitle)
            .accessibilityValue(count > 0 ? count.formatted(.number) : "")
            .accessibilityIdentifier("loop.waypoints")
    }
    private var addWaypointButton: some View {
        Button { openWaypointEditor(adding: true) } label: {
            Image(systemName: "plus")
        }.buttonStyle(OutboundIconButtonStyle(.secondary))
            .disabled(session.waypoints.count >= waypointLimit)
            .accessibilityLabel(addWaypointTitle)
            .accessibilityIdentifier("loop.add_waypoint")
    }
    private func openWaypointEditor(adding: Bool = false) {
        guard session.current else { return }
        startSearchFocused = false; waypointDraft = session.waypoints
        if adding { openWaypointPicker(returningTo: .waypoints) }
        else {
            presentation.sheet = .waypoints
            trackIncludedPlaceChange("list_opened")
        }
    }
    private func openWaypointPicker(returningTo editor: LoopPlanningPresentation.WaypointEditor) {
        guard waypointDraft.count < waypointLimit else { return }
        query = ""; session.clearSearch(); presentation.sheet = .via(returningTo: editor)
    }
    private func returnToWaypointEditor(_ editor: LoopPlanningPresentation.WaypointEditor) {
        placeSearchFocused = false; session.clearSearch(); waypointPlacementEditor = nil
        presentation.sheet = editor.sheet
    }
    @ViewBuilder private var comparisonPages: some View {
        if session.candidates.isEmpty {
            ScrollView {
                if !session.busy && !session.locating {
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        comparisonStatus
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.scrollDismissesKeyboard(session.mapFirstEnabled ? .interactively : .automatic)
                .scrollBounceBehavior(session.mapFirstEnabled ? .always : .automatic, axes: .vertical)
                .frame(height: comparisonSummaryHeight)
        } else {
            TabView(selection: Binding(get: { selectedIndex }, set: { selectMapCandidate($0) })) {
                ForEach(Array(session.candidates.enumerated()), id: \.element.id) { index, candidate in
                    candidatePage(candidate, index: index).tag(index)
                }
            }.tabViewStyle(.page(indexDisplayMode: .never)).frame(height: comparisonSummaryHeight)
            .onChange(of: selectedIndex) { _, _ in
                Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_comparison"), .result: .string("browsed")])) }
            }
        }
    }

    private var cardDeckIdentity: [LoopPlanningCardIdentity] { session.candidates.map(LoopPlanningCardIdentity.init) }
    private var initialCardIndex: Int {
        if session.showingSaved {
            if let id = cardScrollTargetID, let index = session.candidates.firstIndex(where: { $0.id == id }) {
                return index
            }
            return min(selectedIndex, max(0, session.candidates.count - 1))
        }
        return session.mapFirstEnabled && session.showingNearby && nearbySnapshotRevision == session.nearbyIntentRevision
            ? min(nearbySelectedIndex, max(0, session.candidates.count - 1)) : 0
    }
    private var usesAccessibleGarminCard: Bool { selectionContext.selectsForGarminExport && dynamicTypeSize.isAccessibilitySize }
    private var mapFirstCardHeight: CGFloat {
        (compactFind && dynamicTypeSize.isAccessibilitySize) || usesAccessibleGarminCard ? max(210, min(340, CGFloat(viewportHeight) * 0.34)) : comparisonSummaryHeight + cardHeaderHeight
    }
    private var mapFirstComparisonPages: some View {
        let deck = cardDeckIdentity
        let pages = session.candidates.enumerated().map { index, candidate in
            (index: index, candidate: candidate, id: LoopPlanningCardPageIdentity(deck: deck, candidateID: candidate.id))
        }
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(pages, id: \.id) { page in
                    let index = page.index
                    let candidate = page.candidate
                    VStack(spacing: 0) {
                        if compactFind {
                            compactFindCard(candidate, index: index, deck: deck)
                        } else if usesAccessibleGarminCard {
                            accessibleGarminCard(candidate, index: index, deck: deck)
                        } else {
                            mapFirstComparisonHeader(candidate, index: index, deck: deck)
                                .frame(height: cardHeaderHeight)
                            candidatePage(candidate, index: index, createDeck: sharedCreate ? deck : nil)
                                .environment(\.isScrollEnabled, true)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .containerRelativeFrame(.horizontal)
                    .frame(height: mapFirstCardHeight)
                    .id(page.id)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(!isSettledCard(candidate, index: index, deck: deck))
                    .onGeometryChange(for: Bool.self) { geometry in
                        // Verify the actual page frame, independent of RTL content offsets.
                        abs(geometry.frame(in: .named("loop.cards.viewport")).minX) < 0.5
                    } action: { aligned in
                        guard deck == cardDeckIdentity else { return }
                        prepareCardDeck(deck)
                        if aligned { alignedCardDeck = deck; alignedCardID = candidate.id; settleCard(candidate.id, deck: deck) }
                        else if alignedCardID == candidate.id { alignedCardID = nil }
                    }
                }
            }.scrollTargetLayout()
        }
        .coordinateSpace(name: "loop.cards.viewport")
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding<LoopPlanningCardPageIdentity?>(get: {
            let id = cardTargetDeck == deck ? cardScrollTargetID
                : deck.indices.contains(initialCardIndex) ? deck[initialCardIndex].id : nil
            return id.map { LoopPlanningCardPageIdentity(deck: deck, candidateID: $0) }
        }, set: { target in
            guard deck == cardDeckIdentity, let target, target.deck == deck else { return }
            prepareCardDeck(deck)
            // A replacement scroll view may report a prefetched reused route before
            // its requested initial page aligns. That observation cannot choose it.
            guard pendingCardTargetID == nil || pendingCardTargetID == target.candidateID else { return }
            cardScrollTargetID = target.candidateID
        }))
        .scrollIndicators(.hidden)
        .scrollDisabled(session.busy || session.locating || session.nearbyLoading)
        .onScrollPhaseChange { _, phase in
            guard deck == cardDeckIdentity else { return }
            cardPagingPhase = phase
            // Direct user paging can supersede initial positioning. Native prefetch cannot.
            if phase == .interacting { pendingCardTargetID = nil }
            if phase == .idle, let alignedCardID { settleCard(alignedCardID, deck: deck) }
        }
        .onChange(of: cardScrollTargetID) { _, target in
            if let target { settleCard(target, deck: deck) }
        }
        .onChange(of: selectedIndex) { _, index in
            guard deck == cardDeckIdentity, cardTargetDeck == deck, session.candidates.indices.contains(index) else { return }
            let id = session.candidates[index].id
            guard pendingCardTargetID == nil || pendingCardTargetID == id else { return }
            if cardScrollTargetID != id { settledCardID = nil; cardScrollTargetID = id }
        }
        .onAppear {
            prepareCardDeck(deck)
            if let cardScrollTargetID { settleCard(cardScrollTargetID, deck: deck) }
        }
        .frame(height: mapFirstCardHeight)
        .id(deck)
        .accessibilityIdentifier("loop.cards")
    }
    private func prepareCardDeck(_ deck: [LoopPlanningCardIdentity]) {
        guard deck == cardDeckIdentity, cardTargetDeck != deck else { return }
        cardTargetDeck = deck
        cardPagingPhase = .idle
        alignedCardDeck = []; alignedCardID = nil; settledCardID = nil
        let target = deck.indices.contains(initialCardIndex) ? deck[initialCardIndex].id : nil
        pendingCardTargetID = target
        cardScrollTargetID = target
        selectedIndex = initialCardIndex
    }
    private func settleCard(_ id: String, deck: [LoopPlanningCardIdentity]) {
        guard cardTargetDeck == deck, pendingCardTargetID == nil || pendingCardTargetID == id,
              cardPagingPhase == .idle, alignedCardDeck == deck, alignedCardID == id, cardScrollTargetID == id,
              deck == cardDeckIdentity, let index = session.candidates.firstIndex(where: { $0.id == id }) else { return }
        pendingCardTargetID = nil
        settledCardID = id
        guard index != selectedIndex else { return }
        selectedIndex = index
        if isNearbyMap && session.resultsCurrent && !session.locating && !session.nearbyLoading { fitCandidates() }
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_comparison"), .result: .string("browsed")])) }
    }
    private func isSettledCard(_ candidate: LoopPlanningCandidate, index: Int, deck: [LoopPlanningCardIdentity]) -> Bool {
        alignedCardDeck == deck && settledLoopPlanningCard(index: index, candidateID: candidate.id, selectedIndex: selectedIndex,
            idle: cardPagingPhase == .idle, targetID: cardScrollTargetID, alignedID: alignedCardID, settledID: settledCardID,
            renderedDeck: deck, currentDeck: cardDeckIdentity)
    }
    private func mapFirstComparisonHeader(_ candidate: LoopPlanningCandidate, index: Int, deck: [LoopPlanningCardIdentity]) -> some View {
        let settled = isSettledCard(candidate, index: index, deck: deck)
        return HStack(spacing: OutboundSpacing.compact) {
            Text(candidateTitle(candidate, number: index + 1))
                .font(.title3.weight(.semibold)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(settled ? "loop.card_title" : "loop.card_title.inactive.\(index)")
                .accessibilityHidden(!settled)
            if !compactFind || deck.count > 1 {
                Text(String(format: String(localized: "route.planner.position_compact", defaultValue: "%d/%d"), index + 1, deck.count))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).fixedSize()
                    .accessibilityLabel(String(format: String(localized: "route.planner.position", defaultValue: "%d of %d"), index + 1, deck.count))
                    // Reserve shared identifiers for the physically settled page.
                    .accessibilityIdentifier(settled ? "loop.position" : "loop.position.inactive.\(index)")
                    .accessibilityHidden(!settled)
                    .contentShape(Rectangle())
                    .simultaneousGesture(dismissSearchKeyboardOnTap)
                    .simultaneousGesture(dismissSearchKeyboardOnDrag)
            }
            mapFirstComparisonAction(candidate, index: index, deck: deck)
        }
    }
    @ViewBuilder private func mapFirstComparisonAction(_ candidate: LoopPlanningCandidate, index: Int, deck: [LoopPlanningCardIdentity]) -> some View {
        let settled = isSettledCard(candidate, index: index, deck: deck)
        if session.nearbyFailed && !session.resultsCurrent && !session.busy {
            Button(String(localized: "Retry")) {
                guard isSettledCard(candidate, index: index, deck: deck) else { return }
                session.loadNearby()
            }.buttonStyle(OutboundButtonStyle(.primary))
                .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control)).frame(minHeight: 44)
                .disabled(!settled || session.nearbyLoading || session.busy || session.locating)
                .accessibilityIdentifier(settled ? "loop.retry_nearby" : "loop.retry_nearby.inactive.\(index)")
                .accessibilityHidden(!settled)
        } else {
            useButton(candidate, mayUse: { isSettledCard(candidate, index: index, deck: deck) })
                .accessibilityIdentifier(settled ? "loop.use_route" : "loop.use_route.inactive.\(index)")
                .accessibilityHidden(!settled)
        }
    }
    private func cardElevation(_ candidate: LoopPlanningCandidate, deck: [LoopPlanningCardIdentity]) -> (geometry: RouteElevationProfile.Geometry?, reversed: Bool) {
        // The departing card keeps its profile until the next page settles.
        // Prefetched cards do not project geometry before selection.
        guard cardTargetDeck == deck, settledCardID == candidate.id else { return (nil, false) }
        let prepared = session.savedRoute(for: candidate)
            ?? session.restoredRoute.flatMap { $0.id == candidate.id ? $0 : nil }
        // Prepared routes retain original segment boundaries lost in candidate points.
        let geometry: RouteElevationProfile.Geometry = prepared.map { .prepared($0.withDirection(.forward)) }
            ?? .candidate(candidate.points)
        return (geometry, prepared?.direction == .reverse)
    }
    private func compactFindCard(_ candidate: LoopPlanningCandidate, index: Int, deck: [LoopPlanningCardIdentity]) -> some View {
        let route = cardElevation(candidate, deck: deck)
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        Text(candidateTitle(candidate, number: index + 1)).outboundTextStyle(.sectionHeading)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("loop.card_title")
                        if deck.count > 1 {
                            Text(String(format: String(localized: "route.planner.position", defaultValue: "%d of %d"), index + 1, deck.count))
                                .outboundTextStyle(.caption).accessibilityIdentifier("loop.position")
                        }
                        mapFirstComparisonAction(candidate, index: index, deck: deck)
                    }
                } else { mapFirstComparisonHeader(candidate, index: index, deck: deck) }
                RouteElevationProfileReader(geometry: route.geometry, isCurrent: { session.current }) { elevation in
                    compactFindMetrics(candidate, elevation: elevation, reversed: route.reversed)
                }
                if session.showingSaved && !usesAccessibleGarminCard {
                    savedDirectionControl(candidate)
                        .disabled(!isSettledCard(candidate, index: index, deck: deck))
                }
                candidateContext(candidate)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityIdentifier("loop.candidate.\(index)")
    }
    private func compactFindMetrics(_ candidate: LoopPlanningCandidate, elevation: RouteElevationProfile.Preview?, reversed: Bool) -> some View {
        let fallbackClimb = elevation?.climbM(reversed: reversed)
        return VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: OutboundSpacing.standard) {
                    candidateMetrics(candidate, fallbackClimb: fallbackClimb)
                }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    candidateMetrics(candidate, fallbackClimb: fallbackClimb)
                }
            }
            cardElevationChart(elevation, reversed: reversed)
        }
    }
    @ViewBuilder private func cardElevationChart(_ elevation: RouteElevationProfile.Preview?, reversed: Bool) -> some View {
        if let profile = elevation?.profile {
            RouteElevationProfileChart(profile: profile, units: session.units, surface: .plannerCard, reversed: reversed)
        }
    }
    private func createCardMetrics(_ candidate: LoopPlanningCandidate, index: Int, deck: [LoopPlanningCardIdentity]) -> some View {
        let route = cardElevation(candidate, deck: deck)
        return RouteElevationProfileReader(geometry: route.geometry, isCurrent: { session.current }) { elevation in
            let climb = elevation?.climbM(reversed: route.reversed)
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                HStack(spacing: OutboundSpacing.compact) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: OutboundSpacing.standard) {
                            candidateMetrics(candidate, fallbackClimb: climb)
                        }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                            candidateMetrics(candidate, fallbackClimb: climb)
                        }
                    }
                    Spacer(minLength: 0)
                    if session.canSaveAuthoredRoute(candidate), !selectionContext.selectsForGarminExport {
                        Button { saveAuthoredRoute(candidate, index: index, deck: deck) } label: {
                            Image(systemName: "bookmark")
                        }.buttonStyle(OutboundIconButtonStyle(.secondary))
                            .disabled(saving || !isSettledCard(candidate, index: index, deck: deck))
                            .accessibilityLabel(String(localized: "route.planner.save_route", defaultValue: "Save route"))
                            .accessibilityIdentifier("loop.save_route")
                    }
                }.frame(minHeight: 44)
                cardElevationChart(elevation, reversed: route.reversed)
            }
        }
    }
    private func accessibleGarminCard(_ candidate: LoopPlanningCandidate, index: Int, deck: [LoopPlanningCardIdentity]) -> some View {
        let settled = isSettledCard(candidate, index: index, deck: deck)
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                Text(candidateTitle(candidate, number: index + 1))
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("loop.card_title")
                Text(String(format: String(localized: "route.planner.position", defaultValue: "%d of %d"), index + 1, deck.count))
                    .font(.caption).foregroundStyle(.secondary)
                if session.showingSaved { savedDirectionControl(candidate) }
                useButton(candidate, mayUse: { isSettledCard(candidate, index: index, deck: deck) })
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(settled ? "loop.use_route" : "loop.use_route.inactive.\(index)")
                candidateSummary(candidate, number: index + 1, createDeck: sharedCreate ? deck : nil)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.scrollIndicators(.visible).scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("loop.garmin_accessible_card")
    }
    private func savedDirectionControl(_ candidate: LoopPlanningCandidate) -> some View {
        Toggle(String(localized: "community.routes.reverse", defaultValue: "Follow in reverse"), isOn: Binding(
            get: { session.savedRoute(for: candidate)?.direction == .reverse },
            set: { reversed in
                if (session.savedRoute(for: candidate)?.direction == .reverse) != reversed { session.reverseSaved(candidate) }
            }
        )).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("loop.saved_reverse")
    }
    private func candidatePage(_ candidate: LoopPlanningCandidate, index: Int, createDeck: [LoopPlanningCardIdentity]? = nil) -> some View {
        ScrollView(.vertical) {
            candidateSummary(candidate, number: index + 1, createDeck: createDeck)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if abs((summaryHeights[candidate.id] ?? 0) - height) > 0.5 {
                        summaryHeights[candidate.id] = height
                    }
                }
                .frame(minHeight: session.mapFirstEnabled ? comparisonSummaryHeight : nil, alignment: .top)
                .contentShape(Rectangle())
                .simultaneousGesture(dismissSearchKeyboardOnTap)
        }.scrollIndicators(.hidden)
            .scrollDismissesKeyboard(session.mapFirstEnabled ? .interactively : .automatic)
            .scrollBounceBehavior(session.mapFirstEnabled ? .always : .automatic, axes: .vertical)
            .simultaneousGesture(dismissSearchKeyboardOnDrag)
            .accessibilityIdentifier("loop.candidate.\(index)")
    }
    private var keyboardDismissalBackground: some View {
        // Only the surface behind controls owns these gestures. Buttons,
        // fields and horizontal paging retain their own hit testing.
        Color.clear
            .contentShape(Rectangle())
            .gesture(dismissSearchKeyboardOnTap)
            .simultaneousGesture(dismissSearchKeyboardOnDrag)
            .allowsHitTesting(session.mapFirstEnabled && startSearchFocused)
    }
    private var dismissSearchKeyboardOnTap: some Gesture {
        TapGesture().onEnded {
            if session.mapFirstEnabled && startSearchFocused { startSearchFocused = false }
        }
    }
    private var dismissSearchKeyboardOnDrag: some Gesture {
        // Native interactive dismissal can snap back when the panel is shorter
        // than the keyboard. A deliberate downward drag still finishes editing.
        DragGesture(minimumDistance: 24, coordinateSpace: .global).onEnded { drag in
            guard session.mapFirstEnabled, startSearchFocused,
                  drag.translation.height > max(24, abs(drag.translation.width)) else { return }
            startSearchFocused = false
        }
    }
    private var comparisonStatus: AnyView { AnyView(comparisonStatusContent) }

    @ViewBuilder private var comparisonStatusContent: some View {
        if session.showingSaved {
            if session.savedLoading { ProgressView() }
            else if session.savedFailed {
                Button(String(localized: "Retry")) { openRouteSearch(.saved) }.outboundTapTarget()
            } else if session.candidates.isEmpty {
                Text(String(localized: "route.finder.saved_empty", defaultValue: "No saved routes yet.")).font(.footnote).foregroundStyle(.secondary)
            }
        } else if session.mapFirstEnabled && session.showingNearby && !session.nearbyLoading && session.candidates.isEmpty && session.start != nil && !session.locationUnavailable {
            Text(session.nearbyFailed
                 ? String(localized: "route.planner.nearby_failed", defaultValue: "Nearby routes couldn’t be loaded.")
                 : String(localized: "route.planner.nearby_empty", defaultValue: "No nearby routes. Generate a route from this start."))
                .font(.footnote).foregroundStyle(.secondary)
            if session.nearbyFailed {
                Button(String(localized: "Retry")) { session.loadNearby() }.outboundTapTarget()
            }
        } else if session.locationUnavailable {
            Text(String(localized: "route.planner.location_unavailable", defaultValue: "Choose a start on the map or enable location access in Settings.")).font(.footnote)
            Button(String(localized: "route.planner.choose_start", defaultValue: "Choose a start")) { query = ""; presentation.sheet = .location }
        } else if session.generationUnavailable && (!session.resultsCurrent || session.candidates.isEmpty) {
            Text(session.generationFailureMessage).font(.footnote).foregroundStyle(.secondary)
        } else if !session.supported {
            Text(String(localized: "route.planner.unsupported", defaultValue: "Loop planning is not available for this activity yet.")).font(.footnote)
        } else if selectionContext.sharedFinderModes && currentMode == .generate && !session.searched {
            Text(String(localized: "route.finder.create_help", defaultValue: "Choose a start, distance and waypoints, then generate your route.")).outboundTextStyle(.supporting).foregroundStyle(.secondary)
        } else if session.searched && session.candidates.isEmpty {
            Text(String(localized: "route.planner.no_results", defaultValue: "No loops found from this start within ±10%. Move the start onto a nearby road or path, or change the distance or waypoint.")).font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var comparisonSummaryHeight: CGFloat {
        if session.mapFirstEnabled {
            if compactFind { return dynamicTypeSize.isAccessibilitySize ? 200 : 125 + OutboundSpacing.compact }
            // Keep the standard Create chart in view while optional metadata scrolls.
            let minimum: CGFloat = sharedCreate ? 44 + OutboundSpacing.compact + RouteElevationProfileChart.compactBaseHeight : 120
            let limit = min(dynamicTypeSize.isAccessibilitySize ? 220 : 144, max(minimum, CGFloat(viewportHeight) * 0.30))
            // Editing gives unused summary space back to the map above the
            // native keyboard; normal comparison retains its stable footprint.
            if startSearchFocused, session.candidates.indices.contains(selectedIndex),
               let measured = summaryHeights[session.candidates[selectedIndex].id] {
                return min(limit, max(44, measured))
            }
            return limit
        }
        let contentHeight = session.candidates.indices.contains(selectedIndex)
            ? summaryHeights[session.candidates[selectedIndex].id] ?? 112 : 112
        return min(max(44, contentHeight), max(80, CGFloat(viewportHeight * 0.28)))
    }
    private var comparisonNavigation: some View {
        HStack(spacing: 0) {
            Button { selectCandidate(-1) } label: { Image(systemName: "chevron.left").outboundTapTarget() }
                .accessibilityLabel(String(localized: "route.planner.previous", defaultValue: "Previous route"))
                .disabled(selectedIndex == 0 || (session.mapFirstEnabled && session.busy))
            Text(String(format: String(localized: "route.planner.position", defaultValue: "%d of %d"), max(1, selectedIndex + 1), max(1, session.candidates.count)))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).fixedSize()
                .contentShape(Rectangle())
                .simultaneousGesture(dismissSearchKeyboardOnTap)
                .simultaneousGesture(dismissSearchKeyboardOnDrag)
            Button { selectCandidate(1) } label: { Image(systemName: "chevron.right").outboundTapTarget() }
                .accessibilityLabel(String(localized: "route.planner.next", defaultValue: "Next route"))
                .disabled(selectedIndex >= session.candidates.count - 1 || (session.mapFirstEnabled && session.busy))
        }
    }
    private var moreRoutesButton: some View {
        Button { session.generate() } label: {
            compactControlLabel {
                Text((session.resultsCurrent || session.busy || session.locating) && !session.candidates.isEmpty
                     ? String(localized: "route.planner.new_routes", defaultValue: "More routes")
                     : (selectionContext.sharedFinderModes && !session.searched
                        ? String(localized: "route.mode.generate", defaultValue: "Generate")
                        : String(localized: "route.planner.retry", defaultValue: "Try again")))
            }
        }.buttonStyle(.plain).disabled(!session.canGenerate)
            .accessibilityLabel(!session.candidates.isEmpty
                ? String(localized: "route.planner.new_routes", defaultValue: "More routes")
                : (selectionContext.sharedFinderModes && !session.searched
                    ? String(localized: "route.mode.generate", defaultValue: "Generate")
                    : String(localized: "route.planner.retry", defaultValue: "Try again")))
    }
    private func compactControlLabel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .foregroundStyle(Color.primary)
            .padding(.horizontal, OutboundSpacing.compact).padding(.vertical, 6)
            .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
            .outboundTapTarget()
    }
    @ViewBuilder private func sheetContent(_ sheet: LoopPlanningPresentation.Sheet) -> some View {
        NavigationStack {
            ScrollView { editor(sheet).padding(OutboundSpacing.screen) }
                .navigationTitle(editorTitle(sheet))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(isDraftEditor(sheet) ? String(localized: "Cancel") : String(localized: "Close")) {
                            if case .via(let editor) = sheet { returnToWaypointEditor(editor) }
                            else { placeSearchFocused = false; session.clearSearch(); presentation.sheet = nil }
                        }
                    }
                    if isDraftEditor(sheet) {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(localized: "Done")) { applyEditor(sheet) }
                                .disabled(sheet.id == "distance" && !session.validDistanceText(distanceDraft))
                        }
                    }
                }
        }
        .overlay(alignment: .top) { if let toast = session.toast { RouteToast(message: toast) } }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .interactiveDismissDisabled(requiresWaypointPickerClose(sheet))
        .startupUIStabilityDiagnostics("loop_inputs")
    }
    private func requiresWaypointPickerClose(_ sheet: LoopPlanningPresentation.Sheet) -> Bool {
        // Close returns to the ordered draft. The system dismissal skips it.
        if case .via(returningTo: .waypoints) = sheet { return true }
        return false
    }
    private func editorTint(for sheet: LoopPlanningPresentation.Sheet) -> Color {
        switch sheet {
        case .waypoints, .via(returningTo: .waypoints): .primary
        default: theme.accentColor
        }
    }
    private func editorTitle(_ sheet: LoopPlanningPresentation.Sheet) -> String {
        switch sheet {
        case .distance: String(localized: "route.planner.distance", defaultValue: "Distance")
        case .location: String(localized: "route.planner.start", defaultValue: "Start")
        case .waypoints: waypointsTitle
        case .nearbyTrails: String(localized: "route.planner.nearby_trails", defaultValue: "Nearby trails")
        case .via: String(localized: "route.planner.via", defaultValue: "Waypoint")
        default: String(localized: "route.planner.options", defaultValue: "Route options")
        }
    }
    @ViewBuilder private func editor(_ sheet: LoopPlanningPresentation.Sheet) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            switch sheet {
            case .distance:
                HStack {
                    TextField(session.units.distanceUnit, text: $distanceDraft).outboundInputFocus().keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        .accessibilityLabel(String(localized: "route.planner.distance", defaultValue: "Distance"))
                    Text(session.units.distanceUnit)
                }
                OutboundGoalPresetFlow(horizontalSpacing: 8, verticalSpacing: 4) {
                    distancePresets
                }
            case .location:
                ViewThatFits(in: .horizontal) {
                    HStack { locationActions }
                    VStack(alignment: .leading) { locationActions }
                }.buttonStyle(OutboundButtonStyle(.secondary)).buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                placeResults(onChoose: chooseStartPlace)
            case .via(let editor):
                if selectionContext.sharedFinderModes {
                    Button(String(localized: "route.planner.move_start", defaultValue: "Choose on map")) {
                        placeSearchFocused = false; session.clearSearch()
                        waypointPlacementEditor = editor; presentation.sheet = nil
                    }.buttonStyle(OutboundButtonStyle(.secondary)).accessibilityIdentifier("loop.waypoint_map")
                }
                waypointSearch
                Text(String(localized: "route.planner.waypoint_help", defaultValue: "Choose a place for your route to pass through."))
                    .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                placeResults { place in
                    selectWaypoint(named: place.name, coordinate: place.coordinate, returningTo: editor)
                }
                includedPlaceControl
                ForEach(session.recommendations) { place in
                    Button {
                        selectWaypoint(named: place.name, coordinate: place.coordinate, returningTo: editor)
                    } label: { Label(place.name, systemImage: "leaf").outboundTapTarget() }
                }
            case .waypoints:
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    if waypointDraft.isEmpty {
                        Text(String(localized: "route.planner.waypoints_empty", defaultValue: "No waypoints yet."))
                            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    }
                    waypointDraftControls(returningTo: .waypoints, addButtonID: "loop.waypoints.add")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .nearbyTrails:
                Text(String(localized: "route.planner.trails_help", defaultValue: "Established trails use their own start and distance. Your workout goal stays the same."))
                    .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                if session.loadingTrails { ProgressView() }
                else if session.nearbyTrails.isEmpty { Text(String(localized: "route.planner.no_trails", defaultValue: "No mapped trails found nearby.")) }
                ForEach(session.nearbyTrails) { trail in
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        Text(trail.section == true ? String(format: String(localized: "route.planner.trail_section", defaultValue: "Section of %@"), trail.name ?? "") : (trail.name ?? "")).font(.headline)
                        Text(session.units.distanceString(meters: trail.distanceM, fractionDigits: 2))
                        Text(String(format: String(localized: "route.planner.trail_access", defaultValue: "Start is %@ away"), session.units.distanceString(meters: trail.accessOffsetM, fractionDigits: 2))).font(.caption).foregroundStyle(.secondary)
                        Text(trail.attribution).font(.caption).foregroundStyle(.secondary)
                        Button { session.adopt(trail); presentation.sheet = nil; selectedIndex = 0
                            Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_trails"), .result: .string("adopted")])) }
                        } label: { Text(String(localized: "route.planner.adopt_trail", defaultValue: "Adopt start + distance")).outboundTapTarget() }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                    }
                }
            case .options:
                if session.mapFirstEnabled {
                    let title = String(localized: "route.planner.nearby_radius", defaultValue: "Nearby radius")
                    LabeledContent(title) {
                        Picker(title, selection: $nearbyRadiusDraft) {
                            ForEach(NearbyRouteRadius.allCases, id: \.self) { radius in
                                Text(session.units.distanceString(meters: radius.rawValue, fractionDigits: session.units == .metric ? 0 : 1)).tag(radius)
                            }
                        }
                        .pickerStyle(.menu).labelsHidden().accessibilityIdentifier("loop.nearby_radius")
                    }
                }
                if session.hybridEnabled {
                    Picker(String(localized: "route.planner.shape", defaultValue: "Route shape"), selection: $shapeDraft) {
                        Text(String(localized: "route.planner.shape_loop", defaultValue: "Loop")).tag("loop")
                        Text(String(localized: "route.planner.shape_outback", defaultValue: "Allow out-and-back")).tag("outback_allowed")
                    }.pickerStyle(.menu)
                }
                if session.enrichmentEnabled {
                    Button { session.loadNearbyTrails(); presentation.sheet = .nearbyTrails
                        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_trails"), .result: .string("opened")])) }
                    } label: { Text(String(localized: "route.planner.nearby_trails", defaultValue: "Nearby trails")).outboundTapTarget() }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                }
                Toggle(String(localized: "route.planner.less_climbing", defaultValue: "Less climbing"), isOn: $climbingDraft).accessibilityIdentifier("loop.less_climbing")
                waypointDraftControls(returningTo: .options, addButtonID: "loop.options.add_waypoint")
#if DEBUG
                if selectionContext.updatesToday {
                    Toggle(String(localized: "route.library.test_mode", defaultValue: "Test Mode"), isOn: $testModeDraft)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("loop.test_mode")
                }
#endif
            default: EmptyView()
            }
        }
    }
    private func isDraftEditor(_ sheet: LoopPlanningPresentation.Sheet) -> Bool {
        switch sheet {
        case .distance, .options, .waypoints: true
        default: false
        }
    }
    private func applyEditor(_ sheet: LoopPlanningPresentation.Sheet) {
        presentation.sheet = nil
        switch sheet {
        case .distance:
            session.applyDistance(distanceDraft)
        case .waypoints:
            session.applyOptions(waypoints: waypointDraft, lessClimbing: session.lessClimbing, shape: session.routeShape)
            trackIncludedPlaceChange("applied")
        case .options:
#if DEBUG
            // Like the route options, this opt-in stays local until Done. The
            // shared session owner still controls simulation when a route is used.
            if selectionContext.updatesToday, session.current, activityFlow.routeTestMode.isEnabled != testModeDraft {
                activityFlow.setRouteTestMode(testModeDraft, tracksChange: true, analyticsManager: analytics)
            }
#endif
            let result = shapeDraft == "outback_allowed" ? "outback_allowed" : "loop"
            Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_shape"), .result: .string(result)])) }
            session.applyOptions(waypoints: waypointDraft, lessClimbing: climbingDraft, shape: shapeDraft, nearbyRadius: nearbyRadiusDraft)
            trackIncludedPlaceChange("applied")
        default:
            break
        }
    }
    private var waypointSearch: some View {
        HStack(spacing: OutboundSpacing.compact) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(String(localized: "route.planner.search_places", defaultValue: "Search places"), text: $query)
                .textFieldStyle(.plain).outboundInputFocus($placeSearchFocused).autocorrectionDisabled()
                .frame(minHeight: 44)
                .submitLabel(.search).onSubmit { submitPlaceSearch() }
                .onChange(of: query) { _, value in session.queryChanged(value) }
                .accessibilityIdentifier("loop.place.search")
            if !query.isEmpty {
                Button { query = ""; session.clearSearch(); placeSearchFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).outboundTapTarget()
                }.accessibilityLabel(String(localized: "Clear search"))
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, OutboundSpacing.compact)
        .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
    }
    @ViewBuilder private func waypointDraftControls(returningTo editor: LoopPlanningPresentation.WaypointEditor, addButtonID: String) -> some View {
        includedPlaceControl
        Button {
            openWaypointPicker(returningTo: editor)
        } label: {
            Text(addWaypointTitle).outboundTapTarget()
        }
        .disabled(waypointDraft.count >= waypointLimit)
        .buttonStyle(OutboundButtonStyle(.secondary))
        .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
        .accessibilityIdentifier(addButtonID)
        if waypointDraft.count >= waypointLimit {
            Text(String(localized: "route.planner.waypoint_limit", defaultValue: "You can add up to 5 waypoints. Remove one to add another."))
                .outboundTextStyle(.supporting)
        }
    }
    @ViewBuilder private var includedPlaceControl: some View {
        ForEach(Array(waypointDraft.enumerated()), id: \.element.id) { index, place in
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text("\(index + 1). \(place.name)")
                    .outboundTextStyle(.body).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("loop.included_place")
                HStack(spacing: OutboundSpacing.compact) {
                    Button { moveDraftWaypoint(place.id, by: -1); trackIncludedPlaceChange("moved_up") } label: {
                        Image(systemName: "arrow.up").outboundTapTarget()
                    }.disabled(index == 0)
                    .accessibilityLabel(String(format: String(localized: "route.planner.move_waypoint_up", defaultValue: "Move waypoint %d, %@, earlier"), index + 1, place.name))
                    Button { moveDraftWaypoint(place.id, by: 1); trackIncludedPlaceChange("moved_down") } label: {
                        Image(systemName: "arrow.down").outboundTapTarget()
                    }.disabled(index == waypointDraft.count - 1)
                    .accessibilityLabel(String(format: String(localized: "route.planner.move_waypoint_down", defaultValue: "Move waypoint %d, %@, later"), index + 1, place.name))
                    Button(role: .destructive) { waypointDraft.removeAll { $0.id == place.id }; trackIncludedPlaceChange("removed") } label: {
                        Image(systemName: "xmark").outboundTapTarget()
                    }.accessibilityLabel(String(format: String(localized: "route.planner.remove_place", defaultValue: "Remove %@"), place.name))
                    .accessibilityIdentifier("loop.included_place.remove")
                }.buttonStyle(OutboundButtonStyle(.secondary))
            }
        }
    }

    private func moveDraftWaypoint(_ id: UUID, by offset: Int) {
        guard let index = waypointDraft.firstIndex(where: { $0.id == id }), waypointDraft.indices.contains(index + offset) else { return }
        waypointDraft.swapAt(index, index + offset)
    }
    private func trackIncludedPlaceChange(_ result: String) {
        let count = result == "viewed" ? session.waypoints.count : waypointDraft.count
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("loop_planner_included_place"), .result: .string(result)]))
            await analytics?.track(.init(.featureExposed, properties: [.feature: .string("loop_planner_waypoint_count"), .result: .string("count_\(count)")])) }
    }
    private var distancePresets: some View {
        ForEach([3,5,10], id: \.self) { value in
            OutboundGoalPresetButton(title: "\(value) \(session.units.distanceUnit)") {
                distanceDraft = String(value)
            }
        }
    }
    @ViewBuilder private var locationActions: some View {
        Button { useMyLocation() } label: {
            Label(String(localized: "route.planner.my_location", defaultValue: "My location"), systemImage: "location").outboundTapTarget()
        }
        Button { moveStart() } label: {
            Text(String(localized: "route.planner.move_start", defaultValue: "Choose on map")).outboundTapTarget()
        }
    }
    private func submitPlaceSearch() {
        placeSearchFocused = false
        session.search(query)
    }
    private func chooseStartPlace(_ place: LoopPlanningPlace) {
        startSearchFocused = false; placeSearchFocused = false
        session.clearSearch(); query = ""
        presentation.sheet = nil; startQuery = ""; session.setStart(place.coordinate, label: place.name)
    }
    private func selectWaypoint(named name: String, coordinate: LoopPlanningCoordinate,
                                returningTo editor: LoopPlanningPresentation.WaypointEditor) {
        guard session.current, waypointDraft.count < waypointLimit else { return }
        waypointDraft.append(.init(id: UUID(), name: name, coordinate: coordinate))
        query = ""; returnToWaypointEditor(editor)
        trackIncludedPlaceChange("selected")
    }
    private func moveStart() {
        startSearchFocused = false; startQuery = ""; showingWaypointName = nil
        session.beginChoosingPoint(); presentation.sheet = nil
        centerOnStart()
        if !selectionContext.sharedFinderModes {
            session.showToast(String(localized: "route.planner.tap_start", defaultValue: "Tap the map to choose a start."))
        }
        trackStartInteraction("map_opened")
    }
    private func cancelStartDrag() {
        guard draggedStart != nil else { return }
        draggedStart = nil; startDragOrigin = nil; session.cancelChoosingPoint()
        trackStartInteraction("cancelled")
    }
    private func trackStartInteraction(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("loop_planner_start_drag"), .result: .string(result)])) }
    }
    private func centerOnStart() {
        guard let start = session.start else { return }
        camera = .region(.init(center: start.locationCoordinate, latitudinalMeters: 1500, longitudinalMeters: 1500))
    }
    private func fitCandidates() {
        guard !session.choosingStart else { return }
        if session.mapFirstEnabled && !session.resultsCurrent && !session.candidates.isEmpty { return }
        if isNearbyMap && (!session.resultsCurrent || session.locating || session.nearbyLoading) { return }
        let geometry = session.resultsCurrent ? (isNearbyMap
            ? session.candidates.indices.contains(selectedIndex) ? session.candidates[selectedIndex].points : []
            : session.candidates.flatMap(\.points)) : []
        let context = isNearbyMap ? [] : [session.start].compactMap { $0 } + session.waypoints.map(\.coordinate)
        let points = (geometry + context).map { MKMapPoint($0.locationCoordinate) }
        guard let first = points.first else { return }
        if selectionContext.sharedFinderModes, geometry.isEmpty, let start = session.start,
           context.allSatisfy({ abs($0.latitude - start.latitude) < 0.00001 && abs($0.longitude - start.longitude) < 0.00001 }) {
            centerOnStart(); return
        }
        let rect = points.dropFirst().reduce(MKMapRect(origin: first, size: MKMapSize(width: 1, height: 1))) {
            $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 1, height: 1)))
        }
        // A single point still needs a useful neighborhood; map safe-area insets
        // reserve the top controls and bottom comparison panel before fitting.
        let minimum = MKMapPointsPerMeterAtLatitude(session.start?.latitude ?? 0) * 750
        camera = .rect(rect.insetBy(dx: -max(rect.width * 0.2, minimum), dy: -max(rect.height * 0.2, minimum)))
    }
    private var choosingMapStart: Bool { session.choosingStart && !startDragActive && draggedStart == nil }
    private var map: some View {
        MapReader { proxy in
            Map(position: $camera, interactionModes: startDragActive ? [] : .all) {
                ForEach(Array(session.waypoints.enumerated()), id: \.element.id) { index, place in
                    Annotation(String(localized: "route.planner.via", defaultValue: "Waypoint"), coordinate: place.coordinate.locationCoordinate, anchor: .bottom) {
                        waypointMarker(place, number: index + 1)
                    }.annotationTitles(.hidden)
                }
                // Native overlay levels remain ordered when SwiftUI reconciles an
                // existing selection; reordering stable ForEach IDs alone does not.
                ForEach(session.candidates.indices.filter { !isNearbyMap && $0 != selectedIndex }, id: \.self) { index in
                    let coordinates = displayPoints(session.candidates[index])
                    MapPolyline(coordinates: coordinates)
                        .stroke(OutboundPalette.routeCasing, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        .mapOverlayLevel(level: .aboveRoads)
                    MapPolyline(coordinates: coordinates)
                        .stroke(routeColor(index).opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .mapOverlayLevel(level: .aboveRoads)
                }
                if session.candidates.indices.contains(selectedIndex) {
                    let coordinates = displayPoints(session.candidates[selectedIndex])
                    MapPolyline(coordinates: coordinates)
                        .stroke(OutboundPalette.routeCasing, style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                        .mapOverlayLevel(level: .aboveLabels)
                    MapPolyline(coordinates: coordinates)
                        .stroke(routeColor(selectedIndex), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                        .mapOverlayLevel(level: .aboveLabels)
                }
                ForEach(mapMarkerIndices, id: \.self) { index in
                    let candidate = session.candidates[index]
                    if let midpoint = candidate.points.dropFirst(candidate.points.count / 2).first {
                        Annotation("\(index + 1)", coordinate: midpoint.locationCoordinate) {
                            Button { guard session.resultsCurrent else { return }; selectMapCandidate(index) } label: {
                                if isNearbyMap {
                                    Image(systemName: "circle.fill").font(.caption).foregroundStyle(OutboundPalette.alternativeRoute)
                                        .outboundTapTarget()
                                } else {
                                    Text("\(index + 1)").font(.headline).padding(10).background(.regularMaterial, in: Circle())
                                        .overlay(Circle().stroke(routeColor(index), lineWidth: 3)).outboundTapTarget()
                                }
                            }.accessibilityLabel(candidateTitle(candidate, number: index + 1))
                                .accessibilityIdentifier(isNearbyMap ? "loop.nearby_marker.\(index)" : "loop.route_marker.\(index)")
                        }.annotationTitles(isNearbyMap ? .hidden : .automatic)
                    }
                }
                // MapKit owns placement from the coordinate, including the first
                // layout/GPS fix. Rendering must never depend on a projection.
                // Keep the start annotation after route annotations and lines.
                if let start = session.start, !(selectionContext.sharedFinderModes && session.showingSaved) {
                    Annotation(String(localized: "route.planner.start", defaultValue: "Start"),
                               coordinate: draggedStart ?? start.locationCoordinate, anchor: .center) {
                        startPin(proxy: proxy)
                    }.annotationTitles(.hidden)
                }
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                guard compactFind else { return }
                guard camera.positionedByUser else { searchAreaCenter = nil; return }
                guard !startDragActive, !sharedMapPlacement, presentation.sheet == nil, routeSearchFilter == nil else { return }
                searchAreaCenter = context.region.center
            }
            .onChange(of: startDragActive) { _, active in
                if !active {
                    cancelStartDrag()
                    if session.current && !session.choosingStart && !session.busy && needsInputFit {
                        fitCandidates(); needsInputFit = false
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { cancelStartDrag() }
            }
            .onDisappear { cancelStartDrag() }
            .accessibilityIdentifier("loop.map")
            .startupUIStabilityDiagnostics("loop_map")
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard !startDragActive, draggedStart == nil,
                      let point = proxy.convert(tap.location, from: .local) else { return }
                if let start = session.start,
                   let pin = proxy.convert(start.locationCoordinate, to: .local),
                   abs(tap.location.x - pin.x) <= 24, abs(tap.location.y - pin.y) <= 24 { return }
                if let waypointPlacementEditor {
                    selectWaypoint(named: String(localized: "route.planner.map_start", defaultValue: "Map location"),
                                   coordinate: .init(latitude: point.latitude, longitude: point.longitude),
                                   returningTo: waypointPlacementEditor)
                    return
                }
                if session.choosingStart {
                    session.setStart(.init(latitude: point.latitude, longitude: point.longitude))
                    trackStartInteraction("map_selected")
                    return
                }
                // Annotation buttons share the map's simultaneous gesture. A
                // waypoint tap must never also choose a nearby route.
                if session.waypoints.contains(where: { place in
                    guard let pin = proxy.convert(place.coordinate.locationCoordinate, to: .local) else { return false }
                    return abs(tap.location.x - pin.x) <= waypointMarkerSize.width / 2 && tap.location.y >= pin.y - waypointMarkerSize.height && tap.location.y <= pin.y
                }) { return }
                showingWaypointName = nil
                if session.resultsCurrent, let candidate = nearestCandidate(point) {
                    selectMapCandidate(session.candidates.firstIndex(where: { $0.id == candidate.id }) ?? 0)
                    return
                }
                // Numbered/dot annotations own their tap. Only unused map
                // background ends editing, without changing the typed draft.
                if mapMarkerIndices.contains(where: { index in
                    let candidate = session.candidates[index]
                    guard let midpoint = candidate.points.dropFirst(candidate.points.count / 2).first,
                          let pin = proxy.convert(midpoint.locationCoordinate, to: .local) else { return false }
                    return abs(tap.location.x - pin.x) <= 22 && abs(tap.location.y - pin.y) <= 22
                }) { return }
                if session.mapFirstEnabled { startSearchFocused = false }
            })
        }
    }
    private func startPin(proxy: MapProxy) -> some View {
        Image(systemName: "mappin.circle.fill")
            .font(.largeTitle).foregroundStyle(Color.primary)
            .padding(4).background(OutboundPalette.surface, in: Circle())
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            .accessibilityLabel(String(localized: "route.planner.start", defaultValue: "Start"))
            .accessibilityHint(String(localized: "route.planner.drag_start_hint", defaultValue: "Drag to change the start. Double-tap to search for a start."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { session.cancelChoosingPoint(); openStartSearch() }
            .accessibilityIdentifier("loop.start_pin")
            // Capture the map-local origin once, then use only drag translation.
            // Annotation hosting/position changes cannot change this origin or
            // the initial finger offset. Projection is never a render condition.
            .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .updating($startDragActive) { _, active, _ in active = true }
                .onChanged { value in
                    guard session.current, let start = session.start,
                          let origin = startDragOrigin ?? proxy.convert(start.locationCoordinate, to: .local),
                          let point = proxy.convert(CGPoint(x: origin.x + value.translation.width,
                                                            y: origin.y + value.translation.height), from: .local) else { return }
                    if draggedStart == nil {
                        startDragOrigin = origin
                        startSearchFocused = false; placeSearchFocused = false
                        startQuery = ""; query = ""
                        session.beginChoosingPoint(); showingWaypointName = nil
                        trackStartInteraction("started")
                    }
                    draggedStart = point
                }
                .onEnded { value in
                    guard draggedStart != nil, session.current, let origin = startDragOrigin,
                          let point = proxy.convert(CGPoint(x: origin.x + value.translation.width,
                                                            y: origin.y + value.translation.height), from: .local) else { cancelStartDrag(); return }
                    draggedStart = nil; startDragOrigin = nil
                    trackStartInteraction("completed")
                    session.setStart(.init(latitude: point.latitude, longitude: point.longitude))
                })
    }
    private func waypointMarker(_ place: LoopPlanningPlace, number: Int) -> some View {
        Button {
            showingWaypointName = showingWaypointName == place.id ? nil : place.id
            if showingWaypointName != nil { trackIncludedPlaceChange("viewed") }
        } label: {
            Text("\(number)")
                .font(.title)
                .foregroundStyle(Color.primary)
                .padding(4)
                .background(OutboundPalette.surface, in: Circle())
                .outboundTapTarget()
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { waypointMarkerSize = $0 }
        .popover(isPresented: Binding(get: { showingWaypointName == place.id }, set: { if !$0 { showingWaypointName = nil } }), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            ScrollView {
                Text(place.name)
                    .outboundTextStyle(.body)
                    .foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(OutboundSpacing.standard)
            }
            .scrollBounceBehavior(.basedOnSize)
            .presentationCompactAdaptation(.popover)
            .environment(\.outboundTheme, theme)
            .preferredColorScheme(colorScheme)
            .tint(theme.accentColor)
        }
        .accessibilityLabel(String(format: String(localized: "route.planner.numbered_waypoint", defaultValue: "Waypoint %d: %@"), number, place.name))
        .accessibilityIdentifier("loop.waypoint")
        .allowsHitTesting(!session.choosingStart)
    }
    private func candidateSummary(_ candidate: LoopPlanningCandidate, number: Int, createDeck: [LoopPlanningCardIdentity]? = nil) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            if !session.mapFirstEnabled {
                Text(candidateTitle(candidate, number: number)).font(.title3.weight(.semibold))
            }
            if let createDeck {
                createCardMetrics(candidate, index: number - 1, deck: createDeck)
            } else if session.mapFirstEnabled {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: OutboundSpacing.standard) {
                        candidateMetrics(candidate)
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        candidateMetrics(candidate)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: OutboundSpacing.standard) {
                    candidateMetrics(candidate)
                }
            }
            if createDeck == nil, session.canSaveAuthoredRoute(candidate), !selectionContext.selectsForGarminExport {
                Button(String(localized: "Save")) {
                    saveAuthoredRoute(candidate, index: number - 1, deck: cardDeckIdentity)
                }.buttonStyle(OutboundButtonStyle(.secondary))
                    .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    .disabled(saving).accessibilityIdentifier("loop.save_route")
            }
            if session.showingSaved && !usesAccessibleGarminCard { savedDirectionControl(candidate) }
            candidateContext(candidate)
            if createDeck == nil && session.mapFirstEnabled && !candidate.attribution.isEmpty {
                Text(candidate.attribution).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, OutboundSpacing.compact)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func saveAuthoredRoute(_ candidate: LoopPlanningCandidate, index: Int, deck: [LoopPlanningCardIdentity]) {
        guard !saving, session.canSaveAuthoredRoute(candidate), session.candidates.indices.contains(index),
              isSettledCard(candidate, index: index, deck: deck) else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            let accepted = await onSave(candidate, index + 1)
            guard session.current else { return }
            session.showToast(accepted
                ? String(localized: "route.finder.saved", defaultValue: "Route saved.")
                : String(localized: "route.planner.save_failed", defaultValue: "Route could not be saved on this device. Try again."))
            await analytics?.track(.init(.featureExposed, properties: [
                .feature: .string("route_finder_explicit_save"), .result: .string(accepted ? "success" : "failure")]))
        }
    }
    @ViewBuilder private func candidateContext(_ candidate: LoopPlanningCandidate) -> some View {
        if let association = candidate.provenance?.trailName, candidate.name != association {
            Text(association).font(.caption).foregroundStyle(.secondary)
        }
        if session.enrichmentEnabled {
            Text(candidate.quality?.coverage == "complete" && candidate.quality?.mappedCrossings != nil
                 ? String(format: String(localized: "route.planner.mapped_crossings", defaultValue: "Mapped road crossings: %d"), candidate.quality?.mappedCrossings ?? 0)
                 : candidate.quality?.coverage == "partial"
                    ? String(localized: "route.planner.partial_crossings", defaultValue: "Mapped crossing data is partial")
                    : String(localized: "route.planner.unknown_crossings", defaultValue: "Crossing data unavailable"))
                .font(.caption).foregroundStyle(.secondary)
        }
        let offset = startDistance(candidate)
        if offset >= 50 {
            Text(String(format: String(localized: "route.planner.start_distance", defaultValue: "Route starts %@ from your chosen start"), session.units.distanceString(meters: offset, fractionDigits: 2)))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func candidateMetrics(_ candidate: LoopPlanningCandidate, fallbackClimb: Double? = nil) -> some View {
        metric(symbol: "arrow.left.and.right", label: String(localized: "route.planner.distance", defaultValue: "Distance"),
               value: session.units.distanceString(meters: candidate.distanceM, fractionDigits: 2))
        metric(symbol: "mountain.2", label: String(localized: "route.planner.climbing", defaultValue: "Climbing"),
               value: (candidate.elevationGainM ?? fallbackClimb).map { session.units.elevationString(meters: $0) }
                   ?? String(localized: "route.planner.unknown_elevation", defaultValue: "Unavailable"))
    }
    private func metric(symbol: String, label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: OutboundSpacing.compact) {
            Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
        .font(.title3.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
    @ViewBuilder private func placeResults(onChoose: @escaping (LoopPlanningPlace) -> Void) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            if session.placeSearchState == .loading {
                ProgressView(String(localized: "route.planner.searching_places", defaultValue: "Searching places…"))
            } else if session.placeSearchState == .empty {
                Text(String(localized: "route.planner.no_places", defaultValue: "No places found. Try another address.")).foregroundStyle(.secondary)
            } else if session.placeSearchState == .failed {
                Text(String(localized: "route.planner.search_failed", defaultValue: "Places could not be loaded. Try again.")).foregroundStyle(.secondary)
            }
            ForEach(Array(session.places.enumerated()), id: \.element.id) { index, place in
                Button {
                    let searchSheetID = presentation.sheet?.id
                    session.selectPlace(place.id) { resolved in
                        // Resolution can finish before SwiftUI delivers the focus-change callback.
                        guard presentation.sheet?.id == searchSheetID,
                              searchSheetID != nil || startSearchFocused else { return }
                        onChoose(resolved)
                    }
                } label: {
                    RoutePlaceSearchResultLabel(
                        name: place.name,
                        address: place.address,
                        isResolving: session.placeSearchState == .resolving(place.id),
                        selectionFailed: session.placeSearchState == .selectionFailed(place.id)
                    )
                }
                .disabled(session.placeSearchState.isResolving)
                .accessibilityIdentifier("loop.place.\(index)")
            }
        }.font(.body).padding(.vertical, OutboundSpacing.compact)
    }
    @ViewBuilder private var highlightedUseButton: some View {
        if session.candidates.indices.contains(selectedIndex) {
            useButton(session.candidates[selectedIndex])
                .accessibilityIdentifier("loop.use_route")
        } else if session.mapFirstEnabled {
            // Preserve the eventual Use action's measured footprint even before
            // the first route arrives; this placeholder cannot receive focus.
            Button(String(localized: "route.planner.use_short", defaultValue: "Use")) {}
                .buttonStyle(OutboundButtonStyle(.primary))
                .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control)).frame(minHeight: 44)
                .hidden().disabled(true).accessibilityHidden(true)
        }
    }
    private func useButton(_ candidate: LoopPlanningCandidate, mayUse: (() -> Bool)? = nil) -> some View {
        let garminTitle = selectionContext.garminActionTitle
        return Button(action: {
            guard mayUse?() ?? true else { return }
            use(candidate)
        }) {
            Text(garminTitle ?? String(localized: "route.planner.use_short", defaultValue: "Use"))
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: usesAccessibleGarminCard ? .infinity : nil)
        }
        .buttonStyle(OutboundButtonStyle(.primary))
        .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
        .frame(minHeight: 44)
        .disabled(saving || !session.canUse(candidate) || !(mayUse?() ?? true))
        .accessibilityLabel(garminTitle ?? String(localized: "route.planner.use_short", defaultValue: "Use"))
    }
    private func candidateTitle(_ candidate: LoopPlanningCandidate, number: Int) -> String {
        session.candidateTitle(candidate, number: number)
    }
    private func use(_ candidate: LoopPlanningCandidate) {
        guard session.canUse(candidate),
              let index = session.candidates.firstIndex(where: { $0.id == candidate.id }),
              !session.mapFirstEnabled || isSettledCard(candidate, index: index, deck: cardDeckIdentity),
              session.candidates[index].points == candidate.points else { return }
        startSearchFocused = false; placeSearchFocused = false
        guard !saving else { return }
        let chosen = session.candidates[index]
        saving = true
        Task { @MainActor in
            defer { saving = false }
            let accepted = await onUse(chosen, index + 1)
            guard session.current else { return }
            Task { await analytics?.track(.init(.featureExposed, properties: [
                .feature: .string("loop_planner_use"), .entrySource: .string("map"),
                .result: .string(accepted ? "success" : "failure")])) }
            guard accepted else {
                if selectionContext.isEmbeddedBrowser && activityFlow.hasUnfinishedSession { return }
                session.showToast(String(localized: "route.planner.save_failed", defaultValue: "Route could not be saved on this device. Try again.")); return
            }
            if !selectionContext.isEmbeddedBrowser { session.cancel(); presentation.sheet = nil }
        }
    }
    private func startDistance(_ candidate: LoopPlanningCandidate) -> Double {
        CLLocation(latitude: candidate.requestedStart.latitude, longitude: candidate.requestedStart.longitude)
            .distance(from: CLLocation(latitude: candidate.snappedStart.latitude, longitude: candidate.snappedStart.longitude))
    }
    private func displayPoints(_ candidate: LoopPlanningCandidate) -> [CLLocationCoordinate2D] {
        let step = max(1, candidate.points.count / 2000)
        var result = stride(from: 0, to: candidate.points.count, by: step).map { candidate.points[$0].locationCoordinate }
        if let last = candidate.points.last { result.append(last.locationCoordinate) }; return result
    }
    private var isNearbyMap: Bool { session.mapFirstEnabled && (session.showingNearby || session.showingSaved) }
    private var mapMarkerIndices: [Int] {
        isNearbyMap ? Array(session.candidates.indices.filter { $0 != selectedIndex }.prefix(8)) : Array(session.candidates.indices)
    }
    private func selectMapCandidate(_ index: Int) {
        guard !(session.mapFirstEnabled && session.busy), session.candidates.indices.contains(index), index != selectedIndex else { return }
        if session.mapFirstEnabled {
            settledCardID = nil
            if pendingCardTargetID != nil { pendingCardTargetID = session.candidates[index].id }
            withAnimation { cardScrollTargetID = session.candidates[index].id }
        } else { selectedIndex = index }
    }
    private func nearestCandidate(_ point: CLLocationCoordinate2D) -> LoopPlanningCandidate? {
        guard !isNearbyMap else { return nil } // Only visible alternate markers select Nearby routes.
        let origin = MKMapPoint(point)
        return session.candidates.compactMap { candidate -> (LoopPlanningCandidate, Double)? in
            let points = displayPoints(candidate).map(MKMapPoint.init)
            let minimum = zip(points, points.dropFirst()).map { a,b -> Double in
                let dx = b.x-a.x, dy = b.y-a.y, denominator = dx*dx+dy*dy
                let t = denominator > 0 ? min(1,max(0,((origin.x-a.x)*dx+(origin.y-a.y)*dy)/denominator)) : 0
                return origin.distance(to: .init(x: a.x+t*dx, y: a.y+t*dy))
            }.min() ?? .infinity
            return minimum < 100 ? (candidate, minimum) : nil
        }.min(by: { $0.1 < $1.1 })?.0
    }
    private func selectCandidate(_ offset: Int) {
        selectMapCandidate(min(max(0, selectedIndex + offset), session.candidates.count - 1))
    }

    private func routeColor(_ index: Int) -> Color {
        // Semantic map selection stays blue/cyan across app themes; numbers also identify routes.
        index == selectedIndex ? OutboundPalette.selectedRoute : OutboundPalette.alternativeRoute
    }
}

/// One row when search retains at least 140 pt; otherwise search owns the first
/// row and distance/options occupy the leading/trailing edges of the second.
private struct LoopPlannerControlsLayout: Layout {
    let spacing: CGFloat
    let layoutDirection: LayoutDirection
    var rowSpacing: CGFloat = 0
    var minimumSearchWidth: CGFloat = 140

    private func sizes(width: CGFloat, subviews: Subviews) -> (search: CGSize, distance: CGSize, options: CGSize, oneRow: Bool) {
        let distance = subviews[1].sizeThatFits(.unspecified)
        let options = subviews.count == 3 ? subviews[2].sizeThatFits(.unspecified) : .zero
        let searchWidth = width - distance.width - options.width - CGFloat(subviews.count - 1) * spacing
        let oneRow = searchWidth >= minimumSearchWidth
        let search = subviews[0].sizeThatFits(.init(width: oneRow ? searchWidth : width, height: nil))
        return (search, distance, options, oneRow)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard (2...3).contains(subviews.count) else { return .zero }
        let naturalWidth = subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +) + CGFloat(subviews.count - 1) * spacing
        let proposedWidth = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let width = max(0, proposedWidth ?? naturalWidth)
        let measured = sizes(width: width, subviews: subviews)
        let actionsHeight = max(measured.distance.height, measured.options.height)
        return .init(width: width, height: measured.oneRow ? max(measured.search.height, actionsHeight) : measured.search.height + rowSpacing + actionsHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard (2...3).contains(subviews.count) else { return }
        let measured = sizes(width: bounds.width, subviews: subviews)
        let actionsHeight = max(measured.distance.height, measured.options.height)
        let rowHeight = max(measured.search.height, actionsHeight)
        func place(_ index: Int, leading: CGFloat, y: CGFloat, size: CGSize) {
            let x = layoutDirection == .rightToLeft ? bounds.maxX - leading - size.width : bounds.minX + leading
            subviews[index].place(at: .init(x: x, y: bounds.minY + y), anchor: .topLeading, proposal: .init(size))
        }
        place(0, leading: 0, y: measured.oneRow ? (rowHeight - measured.search.height) / 2 : 0, size: measured.search)
        let actionsY = measured.oneRow ? 0 : measured.search.height + rowSpacing
        let actionRowHeight = measured.oneRow ? rowHeight : actionsHeight
        place(1, leading: measured.oneRow ? measured.search.width + spacing : 0,
              y: actionsY + (actionRowHeight - measured.distance.height) / 2, size: measured.distance)
        if subviews.count == 3 {
            place(2, leading: bounds.width - measured.options.width,
                  y: actionsY + (actionRowHeight - measured.options.height) / 2, size: measured.options)
        }
    }
}

private extension LoopPlanningCoordinate {
    var locationCoordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}
