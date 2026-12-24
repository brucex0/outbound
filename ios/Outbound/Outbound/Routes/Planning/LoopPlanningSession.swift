import CoreLocation
import Combine
import Foundation

/// The only mutable owner for a planner presentation. All asynchronous writers
/// verify account, input revision, cancellation and presentation lifetime.
@MainActor final class LoopPlanningSession: ObservableObject {
    @Published private(set) var showingSaved = false
    @Published private(set) var savedLoading = false
    @Published private(set) var savedFailed = false
    private var savedTask: Task<Void, Never>?
    private var savedRevision = UUID()
    private var reversedSavedIDs = Set<String>()
    private var savedRoutesByID: [String: PreparedRoute] = [:]
    func savedRoute(for candidate: LoopPlanningCandidate) -> PreparedRoute? {
        showingSaved ? savedRoutesByID[candidate.id] : nil
    }
    func showSaved(initial: [PreparedRoute] = [], load: @escaping () async throws -> [PreparedRoute]) {
        guard current, mapFirstEnabled else { return }
        suspendRequests(preserveNearby: true)
        stopLocation()
        // A retry refreshes the visible deck. Keep the user's direction and
        // current cards usable until the new list arrives.
        retainCreateInputs()
        let enteringSaved = !showingSaved
        showingSaved = true; showingNearby = false; savedLoading = true; savedFailed = false
        if enteringSaved {
            restoredRoute = nil; candidates = []; resultsCurrent = false
            reversedSavedIDs = []
            updateSavedCandidates(initial)
        }
        savedTask?.cancel(); savedRevision = UUID(); let token = savedRevision
        savedTask = Task { [weak self] in
            guard let self else { return }
            var routes: [PreparedRoute]
            do { routes = try await load() }
            catch is CancellationError { return }
            catch {
                guard current, savedRevision == token, showingSaved, !Task.isCancelled else { return }
                savedFailed = true
                routes = (error as? CommunityRouteStore.FinderSavedReadFailure)?.routes ?? []
                ActivityDiagnosticLog.error(.sync, "route_finder_saved_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                showToast(String(localized: "route.finder.saved_failed", defaultValue: "Some saved routes couldn’t be loaded. Try again while online."))
            }
            guard current, savedRevision == token, showingSaved, !Task.isCancelled else { return }
            updateSavedCandidates(routes)
            savedLoading = false
        }
    }
    private func updateSavedCandidates(_ snapshots: [PreparedRoute]) {
        let priorIDs = candidates.map(\.id)
        var routes = snapshots.map { route in
            if reversedSavedIDs.contains(route.id), let existing = savedRoutesByID[route.id] {
                return route.withDirection(existing.direction)
            }
            return route
        }
        let priorOrder = Dictionary(uniqueKeysWithValues: priorIDs.enumerated().map { ($0.element, $0.offset) })
        routes = routes.enumerated().sorted {
            (priorOrder[$0.element.id] ?? (priorIDs.count + $0.offset)) < (priorOrder[$1.element.id] ?? (priorIDs.count + $1.offset))
        }.map(\.element)
        var seen = Set<String>()
        routes = routes.filter { $0.isUsableForGuidance && $0.quality?.restricted != true && seen.insert($0.id).inserted }
        savedRoutesByID = Dictionary(uniqueKeysWithValues: routes.map { ($0.id, $0) })
        candidates = routes.map { route in
            let points = route.directedPoints.map { LoopPlanningCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
            let origin = LoopPlanningRequest.Coordinate(points[0])
            let length = zip(points, points.dropFirst()).reduce(0.0) { $0 + CLLocation(latitude: $1.0.latitude, longitude: $1.0.longitude).distance(from: CLLocation(latitude: $1.1.latitude, longitude: $1.1.longitude)) }
            return LoopPlanningCandidate(id: route.id, name: route.name, points: points, distanceM: length,
                elevationGainM: route.directedElevationGainM, deviationFraction: 0, requestedStart: origin,
                snappedStart: origin, attribution: route.attribution ?? "", source: LoopPlanningSource(rawValue: route.source.rawValue) ?? .imported,
                elevationLossM: route.direction == .forward ? route.elevationLossM : route.elevationGainM,
                quality: route.quality, provenance: route.provenance, shape: route.routeShape, saved: true, canonicalDirection: route.direction)
        }
        resultsCurrent = !candidates.isEmpty; searched = true
    }
    func reverseSaved(_ candidate: LoopPlanningCandidate) {
        guard current, showingSaved, let route = savedRoutesByID[candidate.id],
              let index = candidates.firstIndex(where: { $0.id == candidate.id }) else { return }
        let reversed = route.withDirection(route.direction == .forward ? .reverse : .forward)
        reversedSavedIDs.insert(route.id)
        savedRoutesByID[route.id] = reversed
        let points = reversed.directedPoints.map { LoopPlanningCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
        candidates[index] = .init(id: candidate.id, name: candidate.name, points: points,
            distanceM: candidate.distanceM, elevationGainM: candidate.elevationLossM,
            deviationFraction: 0, requestedStart: .init(points[0]), snappedStart: .init(points[0]),
            attribution: candidate.attribution, source: candidate.source,
            elevationLossM: candidate.elevationGainM, quality: candidate.quality,
            provenance: candidate.provenance, shape: candidate.shape, saved: true,
            canonicalDirection: reversed.direction)
    }
    private func cancelSavedRead() {
        savedTask?.cancel(); savedTask = nil; savedRevision = UUID(); savedLoading = false
    }
    private func leaveSaved() { showingSaved = false; cancelSavedRead() }
    @Published private(set) var mapFirstEnabled = false
    @Published private(set) var showingNearby = true
    @Published private(set) var nearbyLoading = false
    @Published private(set) var nearbyRadius: NearbyRouteRadius = .tenKilometers
    @Published private(set) var nearbyFailed = false
    private var nearbyCandidates: [LoopPlanningCandidate] = []
    private var nearbyAttachment: PreparedRoute?
    private var nearbyDiscoveryLoaded = false
    private var refreshingLocationPreview = false
    private var locationPreviewWasUsable = false
    private var discoveryTask: Task<Void, Never>?
    private var discoveryRevision = UUID()
    @Published private(set) var nearbyIntentRevision = UUID()
    private var sharedCreateDrafts = false
    // Explicit Save belongs to the exact successful Generate geometry, never
    // cache fallback, a restored attachment or a merely edited input draft.
    private var authoredGeometry: [String: [LoopPlanningCoordinate]] = [:]
    private var savedAuthoredGeometry: [[LoopPlanningCoordinate]] = []
    private var customizationBaseline: [LoopPlanningCoordinate]?
    private var customizationAttribution: String?
    private var customizationProvenance: RoutePlanningProvenance?

    func canSaveAuthoredRoute(_ candidate: LoopPlanningCandidate) -> Bool {
        canUse(candidate) && !showingNearby && !showingSaved
            && authoredGeometry[candidate.id] == candidate.points
            && candidate.provenance?.canonical != true
            && !sameGeometry(candidate.points, customizationBaseline)
            && !savedAuthoredGeometry.contains(where: { sameGeometry(candidate.points, $0) })
    }
    private func sameGeometry(_ points: [LoopPlanningCoordinate], _ other: [LoopPlanningCoordinate]?) -> Bool {
        guard let other, points.count == other.count else { return false }
        func matches(_ ordered: [LoopPlanningCoordinate]) -> Bool {
            zip(points, ordered).allSatisfy {
                abs($0.0.latitude - $0.1.latitude) < 0.0000001 && abs($0.0.longitude - $0.1.longitude) < 0.0000001
            }
        }
        // Elevation metadata or reversing an existing course does not author geometry.
        return matches(other) || matches(Array(other.reversed()))
    }
    func authoredRouteToSave(_ candidate: LoopPlanningCandidate, named name: String) -> PreparedRoute? {
        guard canSaveAuthoredRoute(candidate) else { return nil }
        let id = UUID().uuidString
        let provenance = customizationProvenance ?? candidate.provenance
        return PreparedRoute(id: id, name: name,
            points: candidate.points.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) },
            source: .generated, activityType: activity, routeShape: candidate.shape,
            attribution: [candidate.attribution, customizationAttribution].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
            quality: candidate.quality, provenance: provenance.map { .init(provider: $0.provider, trailId: $0.trailId,
                trailName: $0.trailName, trailURL: $0.trailURL, attribution: $0.attribution, canonical: false) },
            elevationGainM: candidate.elevationGainM, elevationLossM: candidate.elevationLossM)
    }
    func registerSavedGeometry(_ routes: [PreparedRoute]) {
        savedAuthoredGeometry = routes.map { route in
            route.directedPoints.map { .init(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
        }
    }
    func markAuthoredRouteSaved(_ candidate: LoopPlanningCandidate) {
        guard canSaveAuthoredRoute(candidate) else { return }
        savedAuthoredGeometry.append(candidate.points)
        objectWillChange.send()
    }
    /// Legacy Find can seed the existing generator while retaining its UI and
    /// waiting for explicit Generate after every draft input edit.
    func enableExplicitCreateDraft() { sharedCreateDrafts = true }
    func enableMapFirst(sharedCreateDrafts: Bool = false) {
        guard current, !mapFirstEnabled else { return }
        mapFirstEnabled = true; self.sharedCreateDrafts = sharedCreateDrafts
        // Attachments are already-existing, offline-capable Nearby previews.
        showingNearby = true
        nearbyAttachment = restoredRoute
        if restoredRoute != nil { nearbyCandidates = candidates; comparisonRestorationPending = false }
    }
    private var nearbyInputs: (start: LoopPlanningCoordinate?, label: String, distance: Double)?
    private struct CreateInputs {
        let start: LoopPlanningCoordinate?
        let label: String
        let distance: Double
        let waypoints: [LoopPlanningPlace]
        let lessClimbing: Bool
        let shape: String
        let candidates: [LoopPlanningCandidate]
        let resultsCurrent: Bool
        let searched: Bool
        let nextPageToken: String?
        let continuationExhausted: Bool
        let authoredGeometry: [String: [LoopPlanningCoordinate]]
    }
    private var createInputs: CreateInputs?
    private func retainCreateInputs() {
        guard mapFirstEnabled, !showingNearby, !showingSaved else { return }
        createInputs = .init(start: start, label: startLabel, distance: committedDistanceM,
            waypoints: waypoints, lessClimbing: lessClimbing, shape: routeShape,
            candidates: candidates, resultsCurrent: resultsCurrent && !busy && !locating,
            searched: searched, nextPageToken: nextPageToken, continuationExhausted: continuationExhausted,
            authoredGeometry: authoredGeometry)
    }
    func showNearby() {
        guard current, mapFirstEnabled else { return }
        retainCreateInputs()
        leaveSaved()
        suspendRequests(preserveNearby: true)
        if let inputs = nearbyInputs {
            start = inputs.start; startLabel = inputs.label; committedDistanceM = inputs.distance
            distanceText = String(format: "%.1f", units.distanceValue(meters: inputs.distance))
            waypoints = []; locationUnavailable = false; nearbyInputs = nil
        }
        showingNearby = true; restoredRoute = nearbyAttachment; candidates = nearbyCandidates; resultsCurrent = !candidates.isEmpty
        if !nearbyDiscoveryLoaded && !nearbyLoading {
            if !candidates.isEmpty { resultsCurrent = false; refreshingLocationPreview = true }
            loadNearby()
        }
    }
    /// Create is independent of the selected route and its workout attachment.
    func showCreate() {
        guard current, showingNearby || showingSaved else { return }
        if nearbyInputs == nil { nearbyInputs = (start, startLabel, committedDistanceM) }
        leaveSaved(); suspendRequests(preserveNearby: true)
        showingNearby = false
        invalidate(preserveNearby: true)
        if let draft = createInputs {
            start = draft.start; startLabel = draft.label; committedDistanceM = draft.distance
            distanceText = String(format: "%.1f", units.distanceValue(meters: draft.distance))
            waypoints = draft.waypoints; lessClimbing = draft.lessClimbing; routeShape = draft.shape
            candidates = draft.candidates; resultsCurrent = draft.resultsCurrent; searched = draft.searched
            nextPageToken = draft.nextPageToken; continuationExhausted = draft.continuationExhausted
            authoredGeometry = draft.authoredGeometry
        }
    }
    func customize(_ candidate: LoopPlanningCandidate) {
        guard current, supported, canUse(candidate), let origin = candidate.points.first,
              candidate.distanceM.isFinite else { return }
        showCreate()
        customizationBaseline = candidate.points
        customizationAttribution = candidate.attribution; customizationProvenance = candidate.provenance
        // A new source must never expose a retained variation as this draft's preview.
        invalidate(preserveNearby: true)
        stopLocation(); waypoints = []; start = origin; locationUnavailable = false
        committedDistanceM = min(50000, max(1000, candidate.distanceM))
        distanceText = String(format: "%.1f", units.distanceValue(meters: committedDistanceM))
        startLabel = String(localized: "route.planner.map_start", defaultValue: "Map location")
        retainCreateInputs(); loadRecommendations()
    }
    /// A named route supplies a Create draft, never a generated replacement or bookmark.
    func customizeRoute(_ route: PreparedRoute) {
        guard current, supported, route.isUsableForGuidance, let first = route.points.first else { return }
        showCreate(); invalidate(preserveNearby: true); stopLocation()
        customizationBaseline = route.directedPoints.map { .init(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
        customizationAttribution = route.attribution; customizationProvenance = route.provenance
        start = .init(latitude: first.latitude, longitude: first.longitude, altitude: first.altitude)
        waypoints = []; locationUnavailable = false
        let length = zip(route.points, route.points.dropFirst()).reduce(0.0) {
            $0 + CLLocation(latitude: $1.0.latitude, longitude: $1.0.longitude).distance(from: CLLocation(latitude: $1.1.latitude, longitude: $1.1.longitude))
        }
        committedDistanceM = min(50000, max(1000, length))
        distanceText = String(format: "%.1f", units.distanceValue(meters: committedDistanceM))
        startLabel = String(localized: "route.planner.map_start", defaultValue: "Map location")
        retainCreateInputs(); loadRecommendations()
    }
    private func refreshForIntent(trigger: GenerationTrigger = .explicit) {
        if sharedCreateDrafts && !mapFirstEnabled { return }
        if mapFirstEnabled {
            if !sharedCreateDrafts {
                if !refreshingLocationPreview { showingNearby = true }
                loadNearby()
            } else if showingNearby { loadNearby() }
            // Shared Create edits stay private until explicit Generate.
        } else { generate(trigger: trigger, reuseExisting: true) }
    }
    func loadNearby() {
        guard current, mapFirstEnabled, !busy, !locating, let start, let distanceM else { return }
        discoveryTask?.cancel(); discoveryRevision = UUID(); let token = discoveryRevision
        if !resultsCurrent && !candidates.isEmpty { refreshingLocationPreview = true }
        nearbyLoading = true; nearbyFailed = false
        let request = LoopPlanningRequest(start: .init(start), waypoints: [], targetDistanceM: distanceM,
            activityType: LoopPlanningActivity(rawValue: activity.rawValue) ?? .running, variationSeed: 0, preference: "balanced", shape: nil)
        let radius = nearbyRadius
        discoveryTask = Task { [weak self] in
            guard let self else { return }
            do {
                let found = try await repository.nearby(request).filter { LoopPlanningRanking.matchesNearby($0, request: request, radius: radius) }
                guard current, discoveryRevision == token, !Task.isCancelled else { return }
                nearbyCandidates = found; nearbyDiscoveryLoaded = true; nearbyAttachment = nil; nearbyLoading = false
                if showingNearby || refreshingLocationPreview {
                    refreshingLocationPreview = false; showingNearby = true; restoredRoute = nil
                    candidates = found; resultsCurrent = true; searched = true
                }
                hybridEvent = .init(result: found.isEmpty ? "nearby_empty" : "nearby_results")
            } catch {
                guard current, discoveryRevision == token, !Task.isCancelled else { return }
                nearbyLoading = false; nearbyFailed = true
                if refreshingLocationPreview {
                    refreshingLocationPreview = false
                    showToast(String(localized: "route.planner.nearby_failed", defaultValue: "Nearby routes couldn’t be loaded."))
                }
                ActivityDiagnosticLog.error(.sync, "map_first_nearby_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                hybridEvent = .init(result: "nearby_failure")
            }
        }
    }
    enum GenerationTrigger: String {
        case initialLocation = "initial_location", myLocation = "my_location"
        case confirmedStart = "confirmed_start", confirmedVia = "confirmed_via", explicit = "explicit"
    }
    struct Generation: Equatable {
        let id = UUID()
        let trigger: GenerationTrigger
    }
    @Published private(set) var generation: Generation?
    @Published private(set) var distanceText: String { didSet { invalidate() } }
    @Published private(set) var enrichmentEnabled = false
    @Published private(set) var hybridEnabled = false
    private var nextPageToken: String?
    @Published private(set) var continuationExhausted = false
    @Published private(set) var routeShape = "loop"
    @Published private(set) var nearbyTrails: [LoopPlanningTrail] = []
    @Published private(set) var loadingTrails = false
    private var nearbyTask: Task<Void, Never>?
    private var capabilitiesTask: Task<Void, Never>?
    @Published private(set) var lessClimbing = false
    @Published private(set) var startLabel = String(localized: "route.planner.my_location", defaultValue: "My location")
    @Published private(set) var start: LoopPlanningCoordinate?
    @Published private(set) var waypoints: [LoopPlanningPlace] = []
    @Published private(set) var candidates: [LoopPlanningCandidate] = []
    enum PlaceSearchState: Equatable {
        case idle, loading, ready, empty, failed, resolving(UUID), selectionFailed(UUID)

        var isResolving: Bool {
            if case .resolving = self { return true }
            return false
        }
    }
    @Published private(set) var placeSearchState = PlaceSearchState.idle
    @Published private(set) var places: [LoopPlanningPlaceMatch] = []
    @Published private(set) var recommendations: [LoopPlanningPlace] = []
    @Published private(set) var busy = false
    @Published private(set) var resultsCurrent = false
    @Published private(set) var choosingStart = false
    @Published private(set) var locating = false
    @Published private(set) var locationUnavailable = false
    @Published private(set) var rateLimited = false
    @Published private(set) var generationUnavailable = false
    @Published private(set) var searched = false
    @Published var toast: String?
    let activity: ActivityType
    private var committedDistanceM: Double
    private let repository: any LoopPlanningRepository
    private let isCurrentAccount: () -> Bool
    private let location: any LoopPlanningLocationProvider
    private let placeSearch: any LoopPlanningPlaceSearch
    let units: MeasurementUnitSystem
    private var locationTask: Task<Void, Never>?
    private var revision = UUID()
    private var searchRevision = UUID()
    private var submittedQuery: String?
    private var recommendationRevision = UUID()
    private var task: Task<Void, Never>?
    private var retainedCandidatesUsable = false
    private var placeTask: Task<Void, Never>?
    private var recommendationTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var active = true
    private var requestingLocation = false
    private var locationRevision = UUID()
    private let cache: (any LoopPlanningCache)?
    private let account: ActivityAccountContext
    private var recentResults: [LoopPlanningCacheEntry] = []
    struct CacheEvent: Equatable {
        let id = UUID()
        let result: String
    }
    @Published private(set) var hybridEvent: CacheEvent?
    @Published private(set) var cacheEvent: CacheEvent?

    init(activity: ActivityType, distanceM: Double?, units: MeasurementUnitSystem,
         repository: any LoopPlanningRepository,
         placeSearch: any LoopPlanningPlaceSearch,
         location: any LoopPlanningLocationProvider, cache: (any LoopPlanningCache)? = nil,
         account: ActivityAccountContext = ActivityAccountBoundary.current, isCurrentAccount: @escaping () -> Bool) {
        self.activity = activity; self.repository = repository; self.units = units
        self.cache = cache; self.account = account
        committedDistanceM = distanceM ?? units.distanceMeters(from: units == .metric ? 5 : 3)
        self.placeSearch = placeSearch; self.location = location; self.isCurrentAccount = isCurrentAccount
        start = location.cachedLocation()
        distanceText = distanceM.map { String(format: "%.1f", units.distanceValue(meters: $0)) } ?? (units == .metric ? "5" : "3")
        loadCapabilities()
    }
    private var capabilitiesLoaded = false
    private func loadCapabilities() {
        capabilitiesTask = Task { [weak self] in
            guard let self, current, !Task.isCancelled else { return }
            let enabled = await repository.hybridEnabled()
            guard current, !Task.isCancelled else { return }
            let enriched = await repository.enrichmentEnabled()
            guard current, !Task.isCancelled else { return }; hybridEnabled = enabled; enrichmentEnabled = enriched; capabilitiesLoaded = true
            hybridEvent = .init(result: enriched ? "enrichment_enabled" : "provider_only")
        }
    }
    /// Suspend visible work without invalidating the intent or usable previews.
    func suspendRequests(preserveNearby: Bool = false) {
        if refreshingLocationPreview {
            if locating { resultsCurrent = locationPreviewWasUsable }
            refreshingLocationPreview = false
        }
        // Cancellation restores the valid comparison retained by More. Its
        // normal busy/Use behavior stays unchanged while the request is active.
        if retainedCandidatesUsable && !candidates.isEmpty { resultsCurrent = true }
        retainedCandidatesUsable = false
        revision = UUID(); task?.cancel(); task = nil
        capabilitiesTask?.cancel(); nearbyTask?.cancel(); recommendationTask?.cancel()
        if !preserveNearby { cancelNearby() }
        recommendationRevision = UUID(); stopLocation(); clearSearch()
        busy = false; loadingTrails = false; choosingStart = false
    }
    func resumeRequests() {
        guard current else { return }
        if !capabilitiesLoaded { loadCapabilities() }
        if comparisonRestorationPending { restoreAlternatives(); return }
        if restoredRoute != nil || resultsCurrent { return }
        if start != nil { refreshForIntent() }
        else if !locationUnavailable { beginInitialLocation() }
    }
    var current: Bool { active && isCurrentAccount() }
    var supported: Bool { [.running, .walking, .hiking].contains(activity) }
    var distanceM: Double? {
        committedDistanceM.isFinite && (1000...50000).contains(committedDistanceM) ? committedDistanceM : nil
    }
    func validDistanceText(_ text: String) -> Bool {
        (text == distanceText && distanceM != nil) || parsedDistance(text) != nil
    }
    private func parsedDistance(_ text: String) -> Double? {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite, (1000...50000).contains(units.distanceMeters(from: value)) else { return nil }
        return units.distanceMeters(from: value)
    }
    var canGenerate: Bool { current && supported && start != nil && distanceM != nil && !busy && !locating && !choosingStart && !locationUnavailable && !comparisonRestorationPending }
    private func cancelNearby() {
        discoveryTask?.cancel(); discoveryTask = nil; discoveryRevision = UUID(); nearbyLoading = false
    }
    func invalidate(clearCandidates: Bool = true, preserveNearby: Bool = false) {
        if clearCandidates && showingSaved { leaveSaved() }
        retainedCandidatesUsable = false
        if clearCandidates { refreshingLocationPreview = false }
        if !preserveNearby { cancelNearby(); nearbyFailed = false }
        if mapFirstEnabled && (!sharedCreateDrafts || showingNearby) && clearCandidates && !preserveNearby {
            nearbyIntentRevision = UUID(); nearbyCandidates = []; nearbyAttachment = nil; nearbyDiscoveryLoaded = false
        }
        if clearCandidates { authoredGeometry = [:]; candidates = []; nextPageToken = nil; continuationExhausted = false }
        nearbyTask?.cancel(); nearbyTrails = []; loadingTrails = false
        restoredRoute = nil; comparisonRestorationPending = false; revision = UUID(); task?.cancel(); task = nil
        resultsCurrent = false; busy = false; searched = false; generationUnavailable = false; rateLimited = false
    }
    func canUse(_ candidate: LoopPlanningCandidate) -> Bool {
        guard current, resultsCurrent, !(mapFirstEnabled && busy), !choosingStart, !locating, !refreshingLocationPreview,
              candidates.contains(where: { $0.id == candidate.id && (!mapFirstEnabled || $0.points == candidate.points) }) else { return false }
        if mapFirstEnabled && (showingNearby || showingSaved) { return true }
        // An explicit restored attachment is independent of the workout goal.
        if restoredRoute?.id == candidate.id { return true }
        guard let start, let distanceM else { return false }
        return LoopPlanningRanking.matchesIntent(candidate, request: .init(
            start: .init(start), waypoints: waypoints.map { .init($0.coordinate) },
            targetDistanceM: distanceM, activityType: LoopPlanningActivity(rawValue: activity.rawValue) ?? .running,
            variationSeed: 0, preference: lessClimbing ? "less_climbing" : "balanced", shape: hybridEnabled && routeShape == "outback_allowed" ? routeShape : nil))
    }
    /// Map placement is a draft: keep the committed start and usable results.
    /// Late GPS must not replace the point being adjusted.
    func beginChoosingPoint() {
        guard current else { return }
        if refreshingLocationPreview && locating {
            refreshingLocationPreview = false; resultsCurrent = locationPreviewWasUsable
        }
        stopLocation(); clearSearch(); choosingStart = true
    }
    func cancelChoosingPoint() {
        guard current else { return }
        let needsGeneration = choosingStart && !resultsCurrent
        choosingStart = false
        if needsGeneration { refreshForIntent(trigger: .confirmedStart) }
    }
    private func stopLocation() {
        requestingLocation = false; locating = false; locationRevision = UUID()
        location.cancel(); locationTask?.cancel(); locationTask = nil
    }
    func setStart(_ point: LoopPlanningCoordinate, trigger: GenerationTrigger = .confirmedStart, label: String? = nil) {
        guard current else { return }
        if refreshingLocationPreview {
            invalidate(clearCandidates: false, preserveNearby: true)
            nearbyIntentRevision = UUID(); nearbyCandidates = []; nearbyAttachment = nil; nearbyDiscoveryLoaded = false
        } else { invalidate() }
        startLabel = label ?? ((trigger == .initialLocation || trigger == .myLocation) ? String(localized: "route.planner.my_location", defaultValue: "My location") : String(localized: "route.planner.map_start", defaultValue: "Map location"))
        switch trigger {
        case .initialLocation, .myLocation: break // GPS context is independent of an in-flight place query.
        default: clearSearch()
        }
        stopLocation(); choosingStart = false; locationUnavailable = false; start = point
        loadRecommendations(); refreshForIntent(trigger: trigger)
    }
    /// The opening captures a valid shared fix synchronously, before its first map render.
    func beginInitialLocation() {
        guard current else { return }
        if let point = location.cachedLocation() {
            locationSourceResult = "cached"
            setStart(point, trigger: .initialLocation)
        } else { requestLocation(trigger: .initialLocation) }
    }
    @Published private(set) var locationSourceResult: String?
    func requestLocation(trigger: GenerationTrigger = .myLocation) {
        guard current, !(mapFirstEnabled && requestingLocation) else { return }
        stopLocation()
        let retainPreview = mapFirstEnabled && !candidates.isEmpty
        locationPreviewWasUsable = resultsCurrent
        refreshingLocationPreview = retainPreview
        invalidate(clearCandidates: !retainPreview)
        choosingStart = false; requestingLocation = true; locating = true; locationUnavailable = false
        if let point = location.cachedLocation() {
            locationSourceResult = "cached"
            setStart(point, trigger: trigger); return
        }
        let token = locationRevision
        locationTask = Task { [weak self] in
            guard let self, current, requestingLocation, !Task.isCancelled else { return }
            do {
                let point = try await location.locate()
                guard current, requestingLocation, locationRevision == token, !Task.isCancelled else { return }; locationSourceResult = "fresh"; setStart(point, trigger: trigger)
            } catch {
                guard current, requestingLocation, locationRevision == token, !Task.isCancelled, !(error is CancellationError) else { return }
                requestingLocation = false; locating = false
                if refreshingLocationPreview, start != nil {
                    refreshingLocationPreview = false; resultsCurrent = locationPreviewWasUsable
                } else { locationUnavailable = true }
                ActivityDiagnosticLog.error(.lifecycle, "route_planner_location_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                showToast(String(localized: "route.planner.location_unavailable", defaultValue: "Choose a start on the map or enable location access in Settings."))
            }
        }
    }
    func applyDistance(_ text: String) {
        guard current, let meters = text == distanceText ? distanceM : parsedDistance(text) else { return }
        // Rounded display units must never change an untouched workout target.
        committedDistanceM = meters
        distanceText = text
        if choosingStart { invalidate() }
        else { refreshForIntent() }
    }
    /// Commit the options draft once. Local picker edits never mutate intent.
    func applyOptions(waypoints: [LoopPlanningPlace], lessClimbing: Bool, shape: String, nearbyRadius: NearbyRouteRadius? = nil) {
        guard current, waypoints.count <= 5,
              waypoints.allSatisfy({ LoopPlanningCacheEntry.validCoordinate(.init($0.coordinate)) }) else { return }
        let newShape = hybridEnabled ? shape : routeShape
        if self.waypoints != waypoints || self.lessClimbing != lessClimbing || routeShape != newShape {
            invalidate(preserveNearby: mapFirstEnabled)
            self.waypoints = waypoints; self.lessClimbing = lessClimbing; routeShape = newShape
            if mapFirstEnabled && (!sharedCreateDrafts || showingNearby) {
                restoredRoute = nearbyAttachment; showingNearby = true
                candidates = nearbyCandidates; resultsCurrent = true
            } else { refreshForIntent(trigger: .confirmedVia) }
        }
        if mapFirstEnabled, let nearbyRadius, nearbyRadius != self.nearbyRadius {
            applyNearbyRadius(nearbyRadius)
        }
    }
    private func applyNearbyRadius(_ radius: NearbyRouteRadius) {
        self.nearbyRadius = radius
        hybridEvent = .init(result: "nearby_radius_changed")
        cancelNearby(); nearbyFailed = false; nearbyDiscoveryLoaded = false
        // The explicit attachment can still preview at any distance.
        if nearbyAttachment != nil, restoredRoute != nil, resultsCurrent { return }
        if nearbyAttachment == nil { nearbyCandidates = [] }
        nearbyIntentRevision = UUID()
        guard showingNearby || refreshingLocationPreview else { return }
        resultsCurrent = false
        loadNearby()
    }
    func generate(trigger: GenerationTrigger = .explicit, reuseExisting: Bool = false) {
        guard canGenerate, let start, let distanceM else { return }
        if sharedCreateDrafts && showingNearby && nearbyInputs == nil { nearbyInputs = (start, startLabel, committedDistanceM) }
        if mapFirstEnabled { cancelSavedRead(); cancelNearby() }
        if mapFirstEnabled && (showingNearby || showingSaved) {
            searched = false
            nextPageToken = nil; continuationExhausted = false
        }
        if hybridEnabled, !reuseExisting, searched, continuationExhausted {
            hybridEvent = .init(result: "exhausted")
            showToast(String(localized: "route.planner.no_more_routes", defaultValue: "No more routes for these options. Change the start, distance or route shape.")); return
        }
        refreshingLocationPreview = false
        authoredGeometry = [:]
        let request = LoopPlanningRequest(start: .init(start), waypoints: waypoints.map { .init($0.coordinate) }, targetDistanceM: distanceM, activityType: LoopPlanningActivity(rawValue: activity.rawValue) ?? .running, variationSeed: Int.random(in: 0...1000000), preference: lessClimbing ? "less_climbing" : "balanced", shape: hybridEnabled && routeShape == "outback_allowed" ? routeShape : nil, pageToken: reuseExisting ? nil : nextPageToken)
        // Map-first keeps its prior deck read-only until settlement. Legacy More
        // retains only same-intent geometry; committed edits already invalidate it.
        if !mapFirstEnabled { candidates = candidates.filter { LoopPlanningRanking.matchesIntent($0, request: request) } }
        // Cancellation can restore the previously usable deck without publishing
        // intermediate cache results or changing the displayed source.
        let retainsUsableCandidates = resultsCurrent && !candidates.isEmpty
        let retainedAttachment = restoredRoute
        invalidate(clearCandidates: false, preserveNearby: mapFirstEnabled); let token = revision; busy = true
        retainedCandidatesUsable = retainsUsableCandidates
        if mapFirstEnabled {
            restoredRoute = retainedAttachment
            hybridEvent = .init(result: "generation_preview_retained")
        }
        task = Task { [weak self] in
            guard let self else { return }
            var entries = recentResults
            var expired = entries.contains { !$0.fresh(at: Date()) }
            if let cache {
                do {
                    let saved = try await cache.load(account: account)
                    entries += saved.entries; expired = expired || saved.discardedExpired
                }
                catch is CancellationError { return }
                catch {
                    guard current, revision == token, !Task.isCancelled else { return }
                    cacheEvent = .init(result: "error")
                    ActivityDiagnosticLog.error(.sync, "route_cache_read_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
            guard current, revision == token, !Task.isCancelled else { return }
            let fallback = LoopPlanningCacheEntry.matching(entries, request: request, enrichmentEnabled: enrichmentEnabled).filter { !self.mapFirstEnabled || $0.source == .generated }
            if (reuseExisting || mapFirstEnabled), !fallback.isEmpty {
                if !mapFirstEnabled { candidates = fallback; resultsCurrent = true }
                cacheEvent = .init(result: "hit")
            }
            if fallback.isEmpty || !reuseExisting { cacheEvent = .init(result: reuseExisting ? (expired ? "expired" : "miss") : "bypass") }
            await fetch(request, token: token, fallback: fallback, reuseExisting: reuseExisting, trigger: trigger)
        }
    }
    private func fetch(_ request: LoopPlanningRequest, token: UUID, fallback: [LoopPlanningCandidate], reuseExisting: Bool, trigger: GenerationTrigger) async {
        var nearby: [LoopPlanningCandidate] = []
        do {
            do {
                if !mapFirstEnabled { nearby = try await repository.existing(request) }
                guard current, revision == token, !Task.isCancelled else { return }
            } catch {
                guard current, revision == token, !Task.isCancelled else { return }
                ActivityDiagnosticLog.error(.sync, "route_planner_existing_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
            let available = LoopPlanningRanking.select(nearby + fallback, request: request, enrichmentEnabled: enrichmentEnabled)
            if !mapFirstEnabled && reuseExisting && !available.isEmpty {
                candidates = available; resultsCurrent = true
            }
            if reuseExisting && available.count == 3 {
                presentGenerated(available); resultsCurrent = true; searched = true; busy = false; return
            }
            generation = Generation(trigger: trigger)
            let page = try await repository.generatePage(request)
            let result = page.candidates
            guard current, revision == token, !Task.isCancelled else { return }
            if request.pageToken != nil { hybridEvent = .init(result: "continued") }
            nextPageToken = page.nextPageToken; continuationExhausted = hybridEnabled && page.nextPageToken == nil
            let settled = LoopPlanningRanking.select(nearby + result + (reuseExisting || result.isEmpty ? fallback : []), request: request, enrichmentEnabled: enrichmentEnabled)
            if !mapFirstEnabled { candidates = settled }
            let successful = result.filter { LoopPlanningRanking.matchesIntent($0, request: request) }.map { LoopPlanningCacheEntry(storedAt: Date(), request: request, route: $0) }.filter(\.valid)
            recentResults.removeAll { old in successful.contains { $0.route.id == old.route.id } }
            recentResults = Array((recentResults.filter { $0.fresh(at: Date()) } + successful).suffix(30))
            if !successful.isEmpty, let cache {
                do { try await cache.store(successful.map(\.route), request: request, account: account) }
                catch is CancellationError { return }
                catch {
                    guard current, revision == token, !Task.isCancelled else { return }
                    cacheEvent = .init(result: "error")
                    ActivityDiagnosticLog.error(.sync, "route_cache_write_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                }
                guard current, revision == token, !Task.isCancelled else { return }
            }
            // Only provider-returned generated versions from this successful
            // explicit request can be authored. Prior/cache alternatives cannot.
            for candidate in result where candidate.source == .generated && candidate.saved != true {
                authoredGeometry[candidate.id] = candidate.points
            }
            presentGenerated(settled); resultsCurrent = true; searched = true; busy = false
        } catch {
            guard current, revision == token, !Task.isCancelled else { return }
            let fallbackCandidates = LoopPlanningRanking.select(nearby + fallback, request: request, enrichmentEnabled: enrichmentEnabled)
            if !(mapFirstEnabled && showingSaved && fallbackCandidates.isEmpty) { presentGenerated(fallbackCandidates) }
            resultsCurrent = !candidates.isEmpty; busy = false; searched = false; generationUnavailable = true
            if hybridEnabled { hybridEvent = .init(result: "failure") }
            ActivityDiagnosticLog.error(.sync, "route_planner_generate_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            if case let APIError.http(statusCode, _, _) = error {
                if statusCode == 429 { rateLimited = true }
                if statusCode == 409, hybridEnabled { nextPageToken = nil; continuationExhausted = true; hybridEvent = .init(result: "expired") }
            }
            showToast(fallback.isEmpty ? generationFailureMessage : String(localized: "route.planner.cached_fallback", defaultValue: "Couldn’t load new routes. Showing saved suggestions."))
        }
    }
    /// Publish one settled deck, including validated cache fallback after failure.
    /// Until then map-first retains the prior source, selection and geometry.
    private func presentGenerated(_ settled: [LoopPlanningCandidate]) {
        if mapFirstEnabled { leaveSaved(); showingNearby = false; restoredRoute = nil }
        candidates = settled
    }
    var generationFailureMessage: String {
        rateLimited
            ? String(localized: "route.planner.rate_limited", defaultValue: "Please wait a minute before finding more loops, or choose a saved route.")
            : String(localized: "route.planner.unavailable", defaultValue: "Loop generation is unavailable. Try again later, or choose an existing route.")
    }
    func queryChanged(_ query: String) {
        // SwiftUI may publish the exact submitted text after the keyboard action.
        guard query != submittedQuery else { return }
        search(query, debounce: true)
    }
    func search(_ query: String, debounce: Bool = false) {
        guard current else { return }
        clearSearch()
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        submittedQuery = query; placeSearchState = .loading
        let token = searchRevision
        placeTask = Task { [weak self] in
            guard let self else { return }
            do {
                if debounce { try await Task.sleep(for: .milliseconds(300)) }
                guard current, searchRevision == token, !Task.isCancelled else { return }
                ActivityDiagnosticLog.notice(.sync, "route_planner_place_search state=started")
                let response = try await placeSearch.search(query)
                guard current, searchRevision == token, !Task.isCancelled else { return }
                places = response; placeSearchState = response.isEmpty ? .empty : .ready
                ActivityDiagnosticLog.notice(.sync, "route_planner_place_search state=completed result_bucket=\(ActivityDiagnosticLog.countBucket(response.count))")
            } catch {
                guard current, searchRevision == token, !Task.isCancelled, !(error is CancellationError) else { return }
                placeSearchState = .failed
                ActivityDiagnosticLog.error(.sync, "route_planner_place_search_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }
    func selectPlace(_ id: UUID, onResolved: @escaping (LoopPlanningPlace) -> Void) {
        guard current, let match = places.first(where: { $0.id == id }) else { return }
        switch placeSearchState {
        case .ready, .selectionFailed: break
        default: return
        }
        let token = searchRevision
        placeSearchState = .resolving(id)
        placeTask = Task { [weak self] in
            do {
                let place = try await match.resolve()
                guard let self, current, searchRevision == token, !Task.isCancelled else { return }
                placeTask = nil
                clearSearch()
                onResolved(place)
            } catch {
                guard let self, current, searchRevision == token, !Task.isCancelled, !(error is CancellationError) else { return }
                placeSearchState = .selectionFailed(id)
                ActivityDiagnosticLog.error(.sync, "route_planner_place_resolution_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }
    private(set) var restoredRoute: PreparedRoute?
    private var comparisonRestorationPending = false
    func restoreSelection(_ route: PreparedRoute, defaultStart: LoopPlanningPlace? = nil) {
        guard current, route.isUsableForGuidance, let first = route.directedPoints.first else { return }
        if let target = route.plannerTargetDistanceM, target.isFinite, (1000...50000).contains(target) {
            committedDistanceM = target
            distanceText = String(format: "%.1f", units.distanceValue(meters: target))
        }
        // distanceText invalidates prior previews; install this attachment afterward.
        restoredRoute = route
        let points = route.directedPoints.map { LoopPlanningCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
        let distance = zip(points, points.dropFirst()).reduce(0.0) { $0 + LoopPlanningCacheEntry.distance(.init($1.0), .init($1.1)) }
        let gain = route.directedElevationGainM
        let origin = LoopPlanningRequest.Coordinate(.init(latitude: first.latitude, longitude: first.longitude))
        // An event meetup owns Find's search center even while its existing
        // attachment is previewed independently of start/distance matching.
        start = defaultStart?.coordinate ?? points.first; startLabel = defaultStart?.name ?? route.name
        candidates = [.init(id: route.id, name: route.name, points: points, distanceM: distance, elevationGainM: gain,
                            deviationFraction: 0, requestedStart: origin, snappedStart: origin,
                            attribution: route.attribution ?? "", source: LoopPlanningSource(rawValue: route.source.rawValue) ?? .imported, elevationLossM: route.direction == .forward ? route.elevationLossM : route.elevationGainM, quality: route.quality, provenance: route.provenance, shape: route.routeShape, saved: true)]
        resultsCurrent = true
        comparisonRestorationPending = cache != nil && route.source == .generated
    }
    /// Restore the comparison from the selected route's original private intent.
    /// This reads only: reopening never generates, adopts, or extends cache expiry.
    func restoreAlternatives() {
        guard current, comparisonRestorationPending, !busy, let cache, let selected = restoredRoute, selected.source == .generated else { return }
        let token = revision
        busy = true
        task = Task { [weak self] in
            guard let self else { return }
            // Capability discovery owns whether cached shape/enrichment is applicable.
            await capabilitiesTask?.value
            guard current, revision == token, !Task.isCancelled else { return }
            do {
                let saved = try await cache.load(account: account)
                guard current, revision == token, !Task.isCancelled else { return }
                // A completed read (including an expired/missing context) is
                // settled; suspension before this point keeps it resumable.
                comparisonRestorationPending = false
                defer { busy = false; task = nil }
                guard let entry = saved.entries.reversed().first(where: {
                    $0.route.id == selected.id && $0.fresh(at: Date()) && $0.valid
                        && $0.policyVersion == "hybrid-repetition-utility-v5"
                        && $0.request.activityType.rawValue == activity.rawValue
                        && ($0.request.shape == nil || hybridEnabled)
                }), let distanceM else {
                    cacheEvent = .init(result: saved.discardedExpired ? "expired" : "miss")
                    return
                }
                let original = entry.request
                let request = LoopPlanningRequest(start: original.start, waypoints: original.waypoints,
                    targetDistanceM: distanceM, activityType: original.activityType, variationSeed: 0,
                    preference: original.preference, shape: original.shape)
                let matches = LoopPlanningCacheEntry.matching(saved.entries, request: request, enrichmentEnabled: enrichmentEnabled)
                // Restore the exact ordered coordinates, never nearby substitutes.
                // Cache intent stores coordinates only, so use the existing generic label.
                start = .init(latitude: original.start.latitude, longitude: original.start.longitude)
                waypoints = original.waypoints.map { point in
                    .init(id: UUID(), name: String(localized: "route.planner.via", defaultValue: "Waypoint"),
                          coordinate: .init(latitude: point.latitude, longitude: point.longitude))
                }
                lessClimbing = original.preference == "less_climbing"
                routeShape = original.shape ?? "loop"
                // The selected canonical direction stays first and remains explicitly usable,
                // even when a changed host target excludes it from automatic matching.
                candidates = Array(candidates.prefix(1)) + matches.filter { $0.id != selected.id }
                resultsCurrent = true
                cacheEvent = .init(result: matches.isEmpty ? "miss" : "hit")
                comparisonRestoreEvent = .init(result: candidates.count > 1 ? "alternatives_restored" : "selected_only")
            } catch {
                guard current, revision == token, !Task.isCancelled, !(error is CancellationError) else { return }
                busy = false; comparisonRestorationPending = false; task = nil; cacheEvent = .init(result: "error")
                ActivityDiagnosticLog.error(.sync, "route_cache_restore_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }
    @Published private(set) var comparisonRestoreEvent: CacheEvent?
    func loadNearbyTrails() {
        guard current, enrichmentEnabled, let start else { return }
        nearbyTask?.cancel(); let token = revision; loadingTrails = true; nearbyTrails = []
        nearbyTask = Task { [weak self] in
            guard let self else { return }
            do {
                let trails = try await repository.nearbyTrails(start: start, activity: LoopPlanningActivity(rawValue: activity.rawValue) ?? .running)
                guard current, revision == token, !Task.isCancelled else { return }
                nearbyTrails = trails; loadingTrails = false
            } catch {
                guard current, revision == token, !Task.isCancelled else { return }; loadingTrails = false
                hybridEvent = .init(result: "trails_failed")
                ActivityDiagnosticLog.error(.sync, "route_planner_trails_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                showToast(String(localized: "route.planner.trails_failed", defaultValue: "Nearby trails could not be loaded. Try again."))
            }
        }
    }
    func adopt(_ trail: LoopPlanningTrail) {
        guard current, enrichmentEnabled, trail.points.count >= 3, trail.points.count <= 100000,
              trail.points.allSatisfy({ LoopPlanningCacheEntry.validCoordinate(.init($0)) }), trail.quality?.restricted != true else { return }
        invalidate(); waypoints = []; stopLocation()
        committedDistanceM = trail.distanceM
        distanceText = String(format: "%.1f", units.distanceValue(meters: trail.distanceM))
        let name = trail.section == true ? String(format: String(localized: "route.planner.trail_section", defaultValue: "Section of %@"), trail.name ?? "") : (trail.name ?? "")
        let route = PreparedRoute(id: trail.id, name: name, points: trail.points.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }, source: .generated, activityType: activity, routeShape: trail.shape, attribution: trail.attribution, preservesWorkoutContext: true, quality: trail.quality, provenance: trail.provenance, elevationGainM: trail.elevationGainM, elevationLossM: trail.elevationLossM)
        restoreSelection(route)
    }
    private func loadRecommendations() {
        recommendationTask?.cancel(); recommendationRevision = UUID(); let token = recommendationRevision
        recommendations = []; guard let start else { return }
        recommendationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await placeSearch.parks(near: start)
                guard current, recommendationRevision == token, !Task.isCancelled else { return }
                recommendations = response
            } catch {
                guard current, recommendationRevision == token, !Task.isCancelled else { return }
                ActivityDiagnosticLog.error(.sync, "route_planner_recommendations_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }
    func clearSearch() {
        if placeSearchState == .loading { ActivityDiagnosticLog.notice(.sync, "route_planner_place_search state=cancelled") }
        searchRevision = UUID()
        placeTask?.cancel(); placeTask = nil
        places = []; submittedQuery = nil; placeSearchState = .idle
    }
    func showToast(_ message: String) {
        toastTask?.cancel(); toast = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4)) // Expected cancellation when feedback is replaced or dismissed.
            guard !Task.isCancelled else { return }; self?.toast = nil
        }
    }
    func cancel() { guard active else { return }; leaveSaved(); active = false; capabilitiesTask?.cancel(); nearbyTask?.cancel(); stopLocation(); invalidate(); candidates = []; recentResults = []; choosingStart = false; start = nil; waypoints = []; recommendations = []; clearSearch(); recommendationTask?.cancel(); toastTask?.cancel() }
    deinit { discoveryTask?.cancel(); capabilitiesTask?.cancel(); nearbyTask?.cancel(); locationTask?.cancel(); task?.cancel(); placeTask?.cancel(); recommendationTask?.cancel(); toastTask?.cancel() }
}
