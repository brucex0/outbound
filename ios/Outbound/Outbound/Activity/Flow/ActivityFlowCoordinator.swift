import SwiftUI
import PhotosUI
import CoreLocation
import MapKit

import Combine

/// Immutable entry request. After composition, child models own editable state.
struct ActivityFlowLaunch: Identifiable {
    let id: UUID
    let intent: SessionIntent?
    let startImmediately: Bool
    let initialGoalMode: SessionGoalMode
    var dogOutingSport: DogOutingSport? = nil
    // An explicit route setup is solo until the person deliberately joins an event.
    var includesSelectedEvent = true
}

/// The app owns one flow for its entire lifetime; views only observe it.
@MainActor
final class ActivityFlowStore: ObservableObject {
    static let shared = ActivityFlowStore()
    private(set) var coordinator: ActivityFlowCoordinator?
    @Published private(set) var launch: ActivityFlowLaunch?
    let actionRailHints = TodayActionRailHintStore()
    private let actionRailPreference = TodayActionRailPreferenceStore()
    var isActionRailExpanded: Bool { actionRailPreference.isExpanded(accountID: AuthStore.currentUserId) }
    func toggleActionRail() {
        actionRailPreference.toggle(accountID: AuthStore.currentUserId)
        objectWillChange.send()
    }
    var isActionRailTemporarilyHidden: Bool {
        guard let coordinator else { return false }
        // Activity options keeps Today's rail in place behind the native modal.
        // Other setup sheets and camera presentations retain their existing hiding policy.
        let hidesRailForSetupSheet = coordinator.setup.setupSheet.map { $0 != .options } ?? false
        return coordinator.showCamera || hidesRailForSetupSheet
            || coordinator.setup.isPreActivityCameraPresented
            || coordinator.setup.isPreActivityPhotoPreviewPresented
    }
    var interruptedStartToastMessage: String? {
        guard let coordinator, coordinator.host.isEmbeddedInToday, coordinator.setupToastIsInterruptedStart else { return nil }
        return coordinator.setupToastMessage
    }
    var shouldShowActionRailLabels: Bool { actionRailHints.shouldShowLabels(accountID: AuthStore.currentUserId) }
    func recordActionRailRunStarted() {
        actionRailHints.recordRunStarted(accountID: AuthStore.currentUserId)
        objectWillChange.send()
    }
    private(set) var groupRouteSelection = TodayGroupRouteSelection()
    private var groupRouteDeadlineTask: Task<Void, Never>?
    private var groupRouteTask: Task<Void, Never>?
    private var coordinatorObservation: AnyCancellable?
    private var pendingImmediateStartID: UUID?
    private var launchAccountContext = ActivityAccountBoundary.current
#if DEBUG
    let routeTestMode = RouteTestModeStore()
    private var testModeObservation: AnyCancellable?
#endif

    private init() {
#if DEBUG
        testModeObservation = routeTestMode.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
#endif
    }

    /// Idle drafts belong to one authentication lifetime. Keep any real in-flight
    /// recording/recovery/review intact; its existing owner must finish it first.
    func activateAccountIfNeeded() {
        let context = ActivityAccountBoundary.current
        guard launchAccountContext != context, !hasUnfinishedSession else { return }
        launchAccountContext = context
        groupRouteTask?.cancel(); groupRouteTask = nil; groupRouteDeadlineTask?.cancel(); groupRouteDeadlineTask = nil; groupRouteSelection.reset()
        clearLaunch()
        coordinator?.invalidateIdleSetupForAccountChange()
#if DEBUG
        setRouteTestMode(false)
#endif
    }

    func beginLaunch(intent: SessionIntent?, startImmediately: Bool = false, initialGoalMode: SessionGoalMode? = nil, dogOutingSport: DogOutingSport? = nil) {
        activateAccountIfNeeded()
        prepareCurrentLaunchIfNeeded()
        if hasUnfinishedSession {
            coordinator?.attachActivityEventIfRecording(intent?.activityEvent)
            if launch == nil {
                launch = ActivityFlowLaunch(id: UUID(), intent: currentIntent, startImmediately: false, initialGoalMode: goalMode)
            }
            coordinator?.track(.init(.activityRecordingEntry, properties: [
                .entrySource: .string(startImmediately ? "group_activity" : "app"),
                .result: .string("reused_existing")
            ]))
            return
        }
        let mode: SessionGoalMode
        if let initialGoalMode { mode = initialGoalMode }
        else if intent != nil { mode = .planned }
        else {
            let preferences = ActivityLaunchPreferenceStore(userID: AuthStore.currentUserId)
            mode = preferences.draft(for: preferences.lastManualSport ?? .run).selectedMode
        }
        launch = ActivityFlowLaunch(id: UUID(), intent: intent, startImmediately: startImmediately, initialGoalMode: mode, dogOutingSport: dogOutingSport,
            includesSelectedEvent: intent?.startsStandaloneRouteSetup != true)
        pendingImmediateStartID = startImmediately ? launch?.id : nil
        prepareCurrentLaunchIfNeeded()
        activateLaunchIfVisible()
    }

    func refreshLaunch(intent: SessionIntent?) {
        guard let launch else { beginLaunch(intent: intent); return }
        prepareCurrentLaunchIfNeeded()
        guard !hasUnfinishedSession else { return }
        self.launch = ActivityFlowLaunch(id: launch.id, intent: intent, startImmediately: launch.startImmediately, initialGoalMode: launch.initialGoalMode, dogOutingSport: launch.dogOutingSport,
            includesSelectedEvent: launch.includesSelectedEvent)
        coordinator?.refreshPrescribedIntent(intent, for: launch.id)
    }

    func clearLaunch() {
        pendingImmediateStartID = nil
        launch = nil
    }

    private func prepareCurrentLaunchIfNeeded() {
        guard let coordinator, let launch else { return }
        let isNewLaunch = coordinator.lastLaunchID != launch.id
        coordinator.receiveLaunch(id: launch.id, intent: launch.intent, startImmediately: launch.startImmediately, activateImmediately: false)
        if isNewLaunch, let sport = launch.dogOutingSport, !coordinator.hasUnfinishedSession {
            coordinator.selectWorkoutChoice(.sport(sport.sport), trackChange: false, usePlannedRunDefault: false)
            coordinator.setup.hasEditedLaunchConfiguration = true
            coordinator.setup.companionType = .dog
        }
    }

    /// Initial/standalone dependency composition only; resolved UI actions have
    /// already prepared canonical state without round-tripping through a view.
    func receiveHostedLaunch(id: UUID, intent: SessionIntent?, startImmediately: Bool) {
        if launch == nil {
            launch = ActivityFlowLaunch(id: id, intent: intent, startImmediately: startImmediately, initialGoalMode: coordinator?.setup.selectedGoalMode ?? .freestyle,
                includesSelectedEvent: intent?.startsStandaloneRouteSetup != true)
            pendingImmediateStartID = startImmediately ? id : nil
        }
        guard launch?.id == id else { return } // Ignore an obsolete host callback.
        prepareCurrentLaunchIfNeeded()
        activateLaunchIfVisible()
    }

    func refreshHostedPrescription(_ intent: SessionIntent?, for id: UUID) {
        guard let launch, launch.id == id, launch.intent != intent else { return }
        refreshLaunch(intent: intent)
    }

    func activateLaunchIfVisible() {
        guard let coordinator, let launch, pendingImmediateStartID == launch.id,
              coordinator.lastLaunchID == launch.id, coordinator.host.isVisible else { return }
        pendingImmediateStartID = nil
        guard !coordinator.hasUnfinishedSession else { return }
        coordinator.ensureLocationReadyThenStart()
    }

    // Projections only: setup owns edits; the recorder owns a committed session.
    var sessionState: ActivitySessionPortalState { coordinator?.sessionController.phase.portalState ?? .idle }
    var elapsedSeconds: Int { coordinator?.recorder.elapsedSeconds ?? 0 }
    var isFullscreenVisible: Bool { coordinator?.showsEmbeddedLiveSurface ?? false }

    /// Host visibility is external navigation context, updated during rendering.
    /// Invalidate projections after that update without storing a second value.
    func presentationDidChange() { objectWillChange.send() }
    var currentIntent: SessionIntent? {
        guard let coordinator else { return launch?.intent }
        return coordinator.hasUnfinishedSession
            ? coordinator.activeIntent ?? coordinator.setup.plannedIntent
            : coordinator.setup.plannedIntent
    }
    var route: PreparedRoute? { currentIntent?.preparedRoute }
    var sport: SportType? { currentIntent?.sport }
    var goalMode: SessionGoalMode { coordinator?.liveGoalMode ?? launch?.initialGoalMode ?? .freestyle }
    var preActivityPhoto: UIImage? { coordinator?.preActivityPhoto }
    var liveOptions: LiveWorkoutSessionOptions? { coordinator?.recorder.liveWorkoutOptions }

    func startActivity() {
        guard let coordinator, coordinator.host.isEmbeddedInToday,
              coordinator.host.isVisible, !coordinator.showCamera else { return }
        pendingImmediateStartID = nil
        coordinator.ensureLocationReadyThenStart()
    }
    func openPhoto() { coordinator?.openPhotoFromToday() }
    func openRoutePlanner() { coordinator?.openRoutePlannerFromToday() }
    func removeRoute() { coordinator?.removeRouteFromToday() }
    func openGroupRun() { coordinator?.openGroupRunFromToday() }
#if DEBUG
    func setRouteTestMode(_ enabled: Bool, tracksChange: Bool = false, analyticsManager: AnalyticsManager? = nil) {
        guard routeTestMode.isEnabled != enabled else { return }
        routeTestMode.setEnabled(enabled)
        guard tracksChange else { return } // Save/discard/remove are resets, not explicit toggles.
        let event = ProductAnalyticsEvent(.activityConfigurationChanged, properties: [
            .changeType: .string("route_test_mode"),
            .selectionType: .string(enabled ? "enabled" : "disabled")
        ])
        let manager = analyticsManager ?? coordinator?.analyticsManager
        Task { await manager?.track(event) }
    }
#endif

    var hasUnfinishedSession: Bool { coordinator?.hasUnfinishedSession == true }

    private var selectionKey: String { "group.recording.selection.\(AuthStore.currentUserId ?? "signed-out")" }
    private var completedKey: String { "group.recording.completed.\(AuthStore.currentUserId ?? "signed-out")" }
    var selectedEvent: ActivityEventLaunchContext? {
        guard let data = UserDefaults.standard.data(forKey: selectionKey) else { return nil }
        do { return try JSONDecoder().decode(ActivityEventLaunchContext.self, from: data) }
        catch {
            ActivityDiagnosticLog.error(.persistence, "Group recording selection decode failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            UserDefaults.standard.removeObject(forKey: selectionKey)
            return nil
        }
    }
    /// The launch may deliberately be solo while the durable RSVP/Join choice
    /// remains available for future launches. All current-setup UI shares this policy.
    var currentSetupSelectedEvent: ActivityEventLaunchContext? {
        launch?.includesSelectedEvent == false ? nil : selectedEvent
    }
    func selectedEventForStart(in events: [ActivityEventDTO]) -> ActivityEventLaunchContext? {
        guard let selected = currentSetupSelectedEvent,
              (events + (coordinator?.dependencies.liveGroupStore.selectedRoomEvent.map { [$0] } ?? [])).contains(where: { event in
                  event.id == selected.id
                    && !(event.kind == "adhoc" ? hasCompletedEvent(event.id) : hasSavedEvent(event.id))
                    && event.closedAt == nil && event.currentUserOutcome == nil
                    && (event.kind != "adhoc" || (event.endsAt ?? .distantPast) > Date())
                    && ["scheduled", "active"].contains(event.status ?? "scheduled")
                    && (event.currentUserGoing == true || event.canParticipate == true)
                    && (Calendar.current.isDateInToday(event.startsAt) || event.status == "active")
              }) else { return nil }
        return selected
    }
    func clearEventSelection(for eventID: String) {
        objectWillChange.send()
        if selectedEvent?.id == eventID {
            restoreSoloRoute()
            UserDefaults.standard.removeObject(forKey: selectionKey)
        }
        UserDefaults.standard.set(false, forKey: joinChoiceKey(eventID))
        if let coordinator, coordinator.recorder.state == .idle,
           var intent = coordinator.setup.plannedIntent, intent.activityEvent?.id == eventID {
            intent.activityEvent = nil
            coordinator.setup.plannedIntent = intent
        }
    }

    func hasCompletedEvent(_ id: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: completedKey) ?? []).contains(id)
    }
    func hasSavedEvent(_ id: String) -> Bool {
        // Old scheduled-event markers were written at Finish, before Save or
        // Discard. Only the account's durable activity rows prove a local save.
        return coordinator?.dependencies.activityStore.hasSavedActivity(forEventID: id) == true
    }
    func finishEventRecording(_ id: String?) {
        guard let id else { return }
        objectWillChange.send()
        let liveEvent = coordinator?.dependencies.liveGroupStore.currentEvent
        let liveSession = coordinator?.dependencies.liveGroupStore.activeSession
        let isAdhoc = liveEvent?.id == id && liveEvent?.kind == "adhoc"
            || liveSession?.activityEventId == id && (liveSession?.eventKind == "adhoc" || liveSession?.directInvite == true)
            || coordinator?.dependencies.socialStore.state.upcomingRuns.contains(where: { $0.id == id && $0.kind == "adhoc" }) == true
        if isAdhoc {
            // Keep the existing room suppression independent of scheduled saves.
            var completed = Set(UserDefaults.standard.stringArray(forKey: completedKey) ?? [])
            completed.insert(id)
            UserDefaults.standard.set(Array(completed), forKey: completedKey)
        }
        if selectedEvent?.id == id {
            restoreSoloRoute()
            UserDefaults.standard.removeObject(forKey: selectionKey)
        }
    }
    private func joinChoiceKey(_ id: String) -> String { "\(selectionKey).join_choice.\(id)" }
    private func shareDefaultKey(_ id: String) -> String { "\(selectionKey).share_default_applied.\(id)" }

    func applyParticipationDefault(_ event: ActivityEventDTO) {
        guard launch?.includesSelectedEvent != false, !hasUnfinishedSession, event.currentUserGoing == true, selectedEvent == nil,
              UserDefaults.standard.object(forKey: joinChoiceKey(event.id)) == nil else { return }
        setJoined(event, joined: true, entrySource: "today_rsvp_default")
    }

    func rememberLocationSharingChoice(for eventID: String) {
        UserDefaults.standard.set(true, forKey: shareDefaultKey(eventID))
    }

    func setJoined(_ event: ActivityEventDTO, joined: Bool, entrySource: String = "today") {
        guard !hasUnfinishedSession else { return }
        objectWillChange.send()
        UserDefaults.standard.set(joined, forKey: joinChoiceKey(event.id))
        let context = ActivityEventLaunchContext(id: event.id, title: event.title,
            role: event.currentUserRole ?? "participant", attendanceMode: event.currentUserAttendanceMode, organizerName: event.creator.displayName)
        if joined {
            // Passive RSVP defaults are fenced above; an explicit Join deliberately
            // hands this same launch and current route back to event ownership.
            launch?.includesSelectedEvent = true
            if groupRouteSelection.eventID != nil, groupRouteSelection.eventID != event.id { restoreSoloRoute() }
            do { UserDefaults.standard.set(try JSONEncoder().encode(context), forKey: selectionKey) }
            catch {
                ActivityDiagnosticLog.error(.persistence, "Group recording selection encode failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                return
            }
        } else {
            restoreSoloRoute()
            UserDefaults.standard.removeObject(forKey: selectionKey)
            if coordinator?.dependencies.liveGroupStore.activeSession?.activityEventId == event.id {
                coordinator?.dependencies.liveGroupStore.leave()
            }
        }
        if var intent = coordinator?.setup.plannedIntent {
            // A cancelled countdown may already have copied the selection into setup.
            // Clear that copy so unchecking really starts solo; start reapplies a checked event.
            intent.activityEvent = joined && event.kind == "adhoc" ? context : nil
            coordinator?.setup.plannedIntent = intent
        }
        if joined { ensureGroupRoute(for: event) }
        coordinator?.track(.init(.groupActivityRecordingSelectionChanged, properties: [
            .selectionType: .string(joined ? "joined" : "solo"), .entrySource: .string(entrySource)
        ]))
    }

    var hasEventRouteScope: Bool { groupRouteSelection.eventID != nil }
    var isLoadingGroupRoute: Bool { groupRouteSelection.isLoading }
    var eventRouteIsGroupLinked: Bool { groupRouteSelection.isGroupLinked }
    private var eventRouteAnalyticsType: String { eventRouteIsGroupLinked ? "today_group_route" : "today_activity_route" }

    private func supportsScheduledRoute(_ event: ActivityEventDTO) -> Bool {
        event.kind != "adhoc" && (event.activityType == nil || event.activityType == "running")
    }
    var blocksTodayStartForGroupRoute: Bool {
        guard let coordinator, let selected = selectedEventForStart(in: coordinator.dependencies.socialStore.state.upcomingRuns),
              coordinator.dependencies.socialStore.state.upcomingRuns.contains(where: { $0.id == selected.id && supportsScheduledRoute($0) }) else { return false }
        if groupRouteSelection.eventID == selected.id { return groupRouteSelection.awaitsAutomaticSelection }
        return route == nil && currentIntent?.routeName == nil
    }
    var offersGroupRoute: Bool { groupRouteSelection.offersGroupRoute(currentRoute: route) }
    func routeDisplayName(_ route: PreparedRoute) -> String {
        guard let group = groupRouteSelection.groupRoute,
              TodayGroupRouteSelection.sameSelection(group, route) else { return route.name }
        return String.localizedStringWithFormat(
            eventRouteIsGroupLinked
                ? String(localized: "today.group.route.selected", defaultValue: "Group route: %@", table: "TodayGroupRoute")
                : String(localized: "today.activity.route.selected", defaultValue: "Activity route: %@", table: "TodayGroupRoute"),
            route.name)
    }

    func ensureGroupRoute(for event: ActivityEventDTO) {
        guard launch?.includesSelectedEvent != false, !hasUnfinishedSession, selectedEvent?.id == event.id, supportsScheduledRoute(event),
              coordinator != nil, groupRouteSelection.eventID != event.id else { return }
        if groupRouteSelection.eventID != nil { restoreSoloRoute() }
        let request = groupRouteSelection.begin(
            eventID: event.id, currentRoute: route, routeName: currentIntent?.routeName, isGroupLinked: event.group != nil
        )
        fetchGroupRoute(eventID: event.id, request: request)
    }
    func canRetryGroupRoute(for eventID: String) -> Bool {
        !hasUnfinishedSession && selectedEvent?.id == eventID && groupRouteSelection.canRetry(for: eventID)
    }
    func retryGroupRoute(for eventID: String) {
        guard canRetryGroupRoute(for: eventID) else { return }
        let request = groupRouteSelection.retry()
        coordinator?.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string(eventRouteAnalyticsType), .selectionType: .string("retry")
        ]))
        fetchGroupRoute(eventID: eventID, request: request)
    }
    private func fetchGroupRoute(eventID: String, request: UUID) {
        groupRouteTask?.cancel(); groupRouteDeadlineTask?.cancel()
        objectWillChange.send()
        let account = ActivityAccountBoundary.current
        groupRouteTask = Task { [weak self] in
            guard let self, let coordinator else { return }
            let detail = await coordinator.dependencies.socialStore.activityEventDetail(id: eventID)
            guard !Task.isCancelled, account == ActivityAccountBoundary.current,
                  selectedEvent?.id == eventID, groupRouteSelection.requestID == request else { return }
            groupRouteDeadlineTask?.cancel(); groupRouteDeadlineTask = nil
            objectWillChange.send()
            guard let detail else {
                groupRouteSelection.fail(request: request)
                return
            }
            let selected = groupRouteSelection.receive(detail.route, request: request, currentRoute: route)
            let appliesAutomatically = selected != nil && !hasUnfinishedSession
            if let selected, appliesAutomatically { coordinator.applyRoute(selected.preservingWorkoutContext(), persistsSelection: false, userInitiated: false) }
            if groupRouteSelection.groupRoute != nil { coordinator.track(.init(.activityConfigurationChanged, properties: [.changeType: .string(eventRouteAnalyticsType), .selectionType: .string(appliesAutomatically ? "automatic" : "available")])) }
        }
        groupRouteDeadlineTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, account == ActivityAccountBoundary.current, selectedEvent?.id == eventID,
                  groupRouteSelection.requestID == request, groupRouteSelection.isLoading else { return }
            objectWillChange.send()
            groupRouteSelection.fail(request: request)
            groupRouteTask?.cancel(); groupRouteTask = nil
            ActivityDiagnosticLog.error(.sync, "today_group_route_load_failed category=deadline")
        }
    }
    func useGroupRoute() {
        guard !hasUnfinishedSession, selectedEvent?.id == groupRouteSelection.eventID,
              let route = groupRouteSelection.groupRoute else { return }
        coordinator?.applyRoute(route.preservingWorkoutContext(), persistsSelection: false)
        coordinator?.track(.init(.activityConfigurationChanged, properties: [.changeType: .string(eventRouteAnalyticsType), .selectionType: .string("explicit")]))
        objectWillChange.send()
    }
    func reconcileGroupRouteEligibility() {
        guard !hasUnfinishedSession, let id = groupRouteSelection.eventID,
              let coordinator else { return }
        if selectedEventForStart(in: coordinator.dependencies.socialStore.state.upcomingRuns)?.id != id {
            clearEventSelection(for: id)
        }
    }
    func releaseGroupRouteScopeForExternalLaunch() {
        groupRouteTask?.cancel(); groupRouteTask = nil
        groupRouteDeadlineTask?.cancel(); groupRouteDeadlineTask = nil
        groupRouteSelection.reset()
    }
    func groupRouteRecordingStarted() {
        groupRouteTask?.cancel(); groupRouteTask = nil
        groupRouteDeadlineTask?.cancel(); groupRouteDeadlineTask = nil
        groupRouteSelection.cancelPending()
    }
    func groupRouteWasEdited() { groupRouteSelection.userChangedRoute() }
    private func restoreSoloRoute() {
        guard groupRouteSelection.eventID != nil else { return }
        groupRouteTask?.cancel(); groupRouteTask = nil
        groupRouteDeadlineTask?.cancel(); groupRouteDeadlineTask = nil
        let previous = groupRouteSelection.previousRoute
        let previousName = groupRouteSelection.previousRouteName
        let analyticsType = eventRouteAnalyticsType
        groupRouteSelection.reset()
        let unchanged = previous == route && previousName == currentIntent?.routeName
        guard !unchanged else { return }
        // Apply through the existing route adapter, preserving current workout edits.
        coordinator?.applyRoute(previous, persistsSelection: false, userInitiated: false)
        if previous == nil, let previousName, let intent = coordinator?.setup.plannedIntent {
            coordinator?.setup.plannedIntent = intent.replacingRouteSelection(route: nil, name: previousName)
        }
        coordinator?.track(.init(.activityConfigurationChanged, properties: [.changeType: .string(analyticsType), .selectionType: .string("restored")]))
    }

    func resolve(initialIntent: SessionIntent?, dependencies: ActivityFlowDependencies, preferences: ActivityFlowPreferences, host: ActivityFlowHost, reduceMotion: Bool, analyticsManager: AnalyticsManager?) -> ActivityFlowCoordinator {
        if let coordinator { return coordinator }
        let coordinator = ActivityFlowCoordinator(owner: self, initialIntent: initialIntent, dependencies: dependencies, preferences: preferences, host: host, reduceMotion: reduceMotion, analyticsManager: analyticsManager)
        self.coordinator = coordinator
        // The adapter may resolve during view evaluation. Deliver invalidations
        // after the mutation, without publishing changes from a SwiftUI body.
        coordinatorObservation = coordinator.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
        Task { @MainActor [weak self] in self?.objectWillChange.send() }
        return coordinator
    }
}

@MainActor
final class ActivityFlowCoordinator: ObservableObject {
    let locationNotice = LiveLocationSharingNotice()
    unowned let owner: ActivityFlowStore
    let dependencies: ActivityFlowDependencies
    let routePlannerPresenter = StableSheetPresenter()
    let curatedWorkoutPresenter = StandaloneWorkoutPresenter()
    let preferences: ActivityFlowPreferences
    var host: ActivityFlowHost
    var analyticsManager: AnalyticsManager?
    var reduceMotion: Bool

    @Published private(set) var setup: ActivitySetupViewModel
    let live = LiveActivityViewModel()
    let review = ActivityReviewViewModel()
    let countdown = ActivityCountdownViewModel()
    let startProtection = ActivityStartProtection()
    var pendingStartMarker: PendingActivityStartMarker?
    var checkedPendingStartAccount: String?
    let recorder: ActivityRecorder
    let launchCoordinator = ActivityLaunchCoordinator()
    let sessionController = ActivitySessionController()
    let guide = VirtualGuide()
    private let personalVoiceMessages = LiveVoiceMessageStore()
    var liveVoiceMessages: LiveVoiceMessageStore {
        if let event = (activeIntent ?? setup.plannedIntent)?.activityEvent {
            return GroupCoachStore.shared.voice(for: event.id)
        }
        return personalVoiceMessages
    }
    @Published var postSaveCoachEvent: ActivityEventLaunchContext?
    @Published var showsPostSaveCoach = false
    let liveActivityManager = SessionLiveActivityManager()
    let workoutPresence = WorkoutPresenceController()
    private(set) var launchPreferenceStore: ActivityLaunchPreferenceStore
    @Published var showCamera = false
    @Published var activeIntent: SessionIntent? = nil
    @Published var isAssistantPresented = false
    @Published var isStartingActivity = false
    @Published var didSeedLiveRunForUITest = false
    @Published var didRestoreSession = false
    @Published var didAutoStopAtGoal = false
    @Published var setupToastMessage: String? = nil
    @Published var setupToastIsInterruptedStart = false
    @Published var setupToastTask: Task<Void, Never>? = nil
    @Published var didTrackSetupView = false
    @Published var exposedFeatures: Set<String> = []
    @Published var reachedGoalThresholds: Set<Int> = []
    @Published var previousRecorderState: RecordingState = .idle
    @Published var activityStartedWithGroupRun = false
    @Published var didTrackRecoveryPresentation = false
    @Published var didRestoreSessionPhotos = false
    @Published var isWaitingForLocation = false
    @Published var isLocationPermissionGranted = false
    @Published var isLocationPermissionModalPresented = false
#if DEBUG
    @Published var didConfigureRequestedGroupRecoveryTest = false
#endif
#if DEBUG
    @Published var didConfigureRequestedRunSimulation = false
#endif

    private var observations = Set<AnyCancellable>()
    private var setupObservation: AnyCancellable?
    private var launchPreferenceObservation: AnyCancellable?
    private(set) var lastLaunchID: UUID?
    private var needsAccountSetupReset = false

    var hasUnfinishedSession: Bool {
        sessionController.phase != .setup || recorder.state != .idle
            || isStartingActivity || isWaitingForLocation || isCountingDown
            || review.pendingActivity != nil || review.postSaveCelebrationActivity != nil
            || review.postSaveStretchContext != nil
    }

    func attachActivityEventIfRecording(_ event: ActivityEventLaunchContext?) {
        guard let event, recorder.state != .idle, review.pendingActivity == nil,
              activeIntent?.activityEvent == nil else { return }
        var intent = activeIntent ?? setup.plannedIntent ?? .freestyleRun
        intent.activityEvent = event
        activeIntent = intent
        recorder.attachActivityEvent(event)
        dependencies.socialStore.prepareToRecord(activityEventID: event.id)
        activityStartedWithGroupRun = true
        ActivityEventParticipationSync.shared.enqueueStart(eventID: event.id)
        Task { await ActivityEventParticipationSync.shared.flush() }
        track(.init(.groupActivityRecordingSelectionChanged, properties: [
            .selectionType: .string("joined"), .entrySource: .string("group_activity")
        ]))
    }

    var canStartRecording: Bool {
        (sessionController.phase == .setup || sessionController.phase == .preflighting)
            && !(host.isEmbeddedInToday && owner.blocksTodayStartForGroupRoute)
            && recorder.state == .idle && review.pendingActivity == nil
            && review.postSaveCelebrationActivity == nil && review.postSaveStretchContext == nil
    }

    fileprivate func invalidateIdleSetupForAccountChange() {
        guard !hasUnfinishedSession else { return }
        dismissRouteLibrary()
        curatedWorkoutPresenter.sheet.dismiss()
        setup.setupSheet = nil
        setup.isPreActivityCameraPresented = false
        setup.isPreActivityPhotoPreviewPresented = false
        removePreActivityPhoto()
        setupToastTask?.cancel()
        setupToastTask = nil
        setupToastMessage = nil
        showCamera = false
        live.capturedPhotos = []
        needsAccountSetupReset = true
    }

    func receiveLaunch(id: UUID, intent: SessionIntent?, startImmediately: Bool, activateImmediately: Bool = true) {
        guard lastLaunchID != id else { return }
        if (!host.isEmbeddedInToday || intent?.startsStandaloneRouteSetup == true), !hasUnfinishedSession {
            owner.releaseGroupRouteScopeForExternalLaunch()
        }
        let scopedRouteIntent = owner.hasEventRouteScope ? setup.plannedIntent : nil
        let retainsRouteScope = owner.hasEventRouteScope
        let isFirstLaunch = lastLaunchID == nil
#if DEBUG
        StartupUIStabilityDiagnostics.emit("ui_stability component=activity_flow event=launch_received first=\(isFirstLaunch) unfinished=\(hasUnfinishedSession)")
#endif
        lastLaunchID = id
        // Only this app-owned recorder may restore the journal, once per process.
        restoreInterruptedPhotosIfNeeded()
        restoreInterruptedSessionIfNeeded()
        let entrySource = startImmediately ? "group_activity" : "app"
        guard !hasUnfinishedSession else {
            track(.init(.activityRecordingEntry, properties: [
                .entrySource: .string(entrySource), .result: .string("reused_existing")
            ]))
            ActivityDiagnosticLog.notice(.lifecycle, "Recording entry reused existing app session")
            return
        }
        if !isFirstLaunch || needsAccountSetupReset {
#if DEBUG
            StartupUIStabilityDiagnostics.emit("ui_stability component=activity_flow event=setup_replaced")
#endif
            dismissRouteLibrary()
            cancelStartCountdown(returnToSetup: true)
            cancelLocationWait()
            needsAccountSetupReset = false
            launchPreferenceStore = ActivityLaunchPreferenceStore(userID: AuthStore.currentUserId)
            setup = ActivitySetupViewModel(dependencies: dependencies, preferences: preferences, launchPreferenceStore: launchPreferenceStore, shouldRestoreLaunchDefaults: intent == nil)
            observeSetup()
            observeLaunchPreferences()
            setup.plannedIntent = intent ?? .freestyleRun
            setup.plannedWorkoutIntent = intent
            setup.selectedGoalMode = intent == nil ? .freestyle : .planned
            setup.selectedWorkoutChoice = intent == nil ? .sport(.run) : .planned
            setup.selectedRouteDistanceMeters = intent?.preparedRoute.map(Self.calculatePreparedRouteDistance)
            activeIntent = nil
            showCamera = false
            live.capturedPhotos = []
            live.isCapturingSessionPhoto = false
            live.isLiveWorkoutPanelExpanded = false
            didTrackSetupView = false
            exposedFeatures = []
            reachedGoalThresholds = []
            didAutoStopAtGoal = false
            sessionController.prepare(intent: setup.plannedIntent)
            launchCoordinator.prepare(intent: setup.plannedIntent)
        }
        track(.init(.activityRecordingEntry, properties: [
            .entrySource: .string(entrySource), .result: .string("prepared")
        ]))
        prepareSetupSurface()
        if retainsRouteScope {
            applyRoute(scopedRouteIntent?.preparedRoute, persistsSelection: false, userInitiated: false)
            if let intent = setup.plannedIntent {
                setup.plannedIntent = intent.replacingRouteSelection(route: scopedRouteIntent?.preparedRoute, name: scopedRouteIntent?.routeName)
            }
        }
        if startImmediately && activateImmediately { ensureLocationReadyThenStart() }
    }

    /// Passive Today refreshes update prescription data in the existing draft.
    /// Only receiveLaunch may replace setup for an explicit new entry request.
    func refreshPrescribedIntent(_ intent: SessionIntent?, for launchID: UUID) {
        // Bootstrap resolves the initial choice before presentation. A later passive
        // refresh may update Planned data without replacing an exposed manual fallback.
        let needsContextRefresh = intent == nil && setup.selectedWorkoutChoice == .planned
        guard lastLaunchID == launchID, !hasUnfinishedSession,
              setup.plannedWorkoutIntent != intent || needsContextRefresh else { return }
        let followsPrescription = setup.selectedWorkoutChoice == .planned
        setup.plannedWorkoutIntent = intent
        guard followsPrescription else { return }
        guard let intent else {
            if host.isEmbeddedInToday, setup.plannedIntent?.resolvedActivityType == .running {
                selectWorkoutChoice(.sport(.run), trackChange: false)
                return
            }
            // Removing/changing the prescription is data, not a mode-selection action.
            // Drop stale workout data while retaining Planned and independent route guidance.
            if let selectedRoute = setup.plannedIntent?.preparedRoute {
                let fallback = setup.freestyleFallback(for: setup.plannedIntent?.sport ?? .run)
                setup.intentBeforeSelectedRoute = fallback
                setup.plannedIntent = setup.routeIntent(selectedRoute, appliedTo: fallback)
                setup.selectedRouteDistanceMeters = Self.calculatePreparedRouteDistance(selectedRoute)
            } else {
                setup.plannedIntent = nil
                setup.intentBeforeSelectedRoute = nil
                setup.selectedRouteDistanceMeters = nil
            }
            return
        }

        let selectedRoute = setup.plannedIntent?.preparedRoute
        let previousType = setup.plannedIntent?.resolvedActivityType
        setup.selectedWorkoutChoice = .planned
        setup.selectedGoalMode = .planned
        if let selectedRoute {
            setup.intentBeforeSelectedRoute = intent
            setup.plannedIntent = setup.routeIntent(selectedRoute, appliedTo: intent)
        } else {
            setup.intentBeforeSelectedRoute = nil
            setup.plannedIntent = intent
            setup.selectedRouteDistanceMeters = intent.preparedRoute.map(Self.calculatePreparedRouteDistance)
        }
        reconcileCompanionContextAfterSportChange(
            previousType: previousType, newType: setup.plannedIntent?.resolvedActivityType ?? intent.resolvedActivityType
        )
        ActivityDiagnosticLog.notice(.lifecycle, "Today prescription refreshed in retained activity setup")
    }

    private func observeLaunchPreferences() {
        launchPreferenceObservation = launchPreferenceStore.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    private func observeSetup() {
        setup.onIntentChange = { [weak self, weak observedSetup = setup] intent in
            guard let self, self.setup === observedSetup else { return }
            self.handlePlannedIntentChange(intent)
        }
        setupObservation = setup.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    fileprivate init(owner: ActivityFlowStore, initialIntent: SessionIntent?, dependencies: ActivityFlowDependencies, preferences: ActivityFlowPreferences, host: ActivityFlowHost, reduceMotion: Bool, analyticsManager: AnalyticsManager?) {
        self.owner = owner
        self.dependencies = dependencies
        self.preferences = preferences
        self.host = host
        self.reduceMotion = reduceMotion
        self.analyticsManager = analyticsManager
        recorder = ActivityRecorder.shared
        launchPreferenceStore = ActivityLaunchPreferenceStore(userID: AuthStore.currentUserId)
        setup = ActivitySetupViewModel(dependencies: dependencies, preferences: preferences, launchPreferenceStore: launchPreferenceStore, shouldRestoreLaunchDefaults: initialIntent == nil)
        setup.plannedIntent = initialIntent ?? .freestyleRun
        setup.plannedWorkoutIntent = initialIntent
        setup.selectedGoalMode = initialIntent == nil ? .freestyle : .planned
        setup.selectedWorkoutChoice = initialIntent == nil ? .sport(.run) : .planned
        setup.selectedRouteDistanceMeters = initialIntent?.preparedRoute.map(Self.calculatePreparedRouteDistance)
#if DEBUG && targetEnvironment(simulator)
        configureTodayGroupRouteFixtureIfRequested()
#endif
        observeSetup()
        observe(live)
        observe(review)
        observe(countdown)
        observeLaunchPreferences()
        observe(recorder)
        // @Published delivers in willSet. Defer retries until LocationManager
        // has stored both the delivered fix and its preparation baseline; the
        // coordinator owns this even when SwiftUI has no other reason to render.
        recorder.locationManager.$location
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.retryBlockedStartIfNeeded() }
            .store(in: &observations)
#if DEBUG
        observe(owner.routeTestMode)
#endif
        observe(guide)
        observe(liveVoiceMessages)
        // Location snapshots belong to the coach map/sheet. Only the navigation
        // request changes workout presentation outside those observed subtrees.
        GroupCoachStore.shared.$requestedEventID.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &observations)
        observe(launchCoordinator)
        observe(workoutPresence)
        observe(sessionController)
        observe(liveActivityManager)
        observe(dependencies.activityStore)
        observe(dependencies.guideStore)
        observe(dependencies.guideCatalog)
        observe(dependencies.assistantStore)
        observe(dependencies.checkInStore)
        observe(dependencies.goalStore)
        observe(dependencies.musicStore)
        observe(dependencies.recognitionStore)
        observe(dependencies.measurementPreferences)
        observe(dependencies.gearStore)
        observe(dependencies.liveShareStore)
        observe(dependencies.liveGroupStore)
        observe(dependencies.safetyContactStore)
        observe(dependencies.onboardingStore)
        observe(dependencies.personalizationStore)
        observe(dependencies.trainingPlanStore)
        observe(dependencies.socialStore)
        observe(dependencies.connectivityStore)
        observe(dependencies.communityRouteStore)
        observe(dependencies.weatherStore)
        observe(dependencies.tooltipCoordinator)
        observe(dependencies.phoneWorkoutCoordinator)
        // Resolve the first visible manual selection before SwiftUI renders the dock.
        applyLearnedGoalModeIfNeeded()
        applySmartGoalDefaultIfNeeded()
        setup.applyDefaultSessionShoeIfNeeded()
    }

    private func observe<Object: ObservableObject>(_ object: Object) {
        object.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &observations)
    }

    private func setPreference<Value: Equatable>(_ preference: ActivityFlowPreference<Value>, to value: Value) {
        guard preference.wrappedValue != value else { return }
        objectWillChange.send()
        preference.wrappedValue = value
    }

    var preferredSessionPageRawValue: String {
        get { preferences.preferredSessionPageRawValue.wrappedValue }
        set { setPreference(preferences.preferredSessionPageRawValue, to: newValue) }
    }

    var isVoiceGuideEnabled: Bool {
        get { preferences.isVoiceGuideEnabled.wrappedValue }
        set { setPreference(preferences.isVoiceGuideEnabled, to: newValue) }
    }

    var isAICoachEnabled: Bool {
        get { preferences.isAICoachEnabled.wrappedValue }
        set { setPreference(preferences.isAICoachEnabled, to: newValue) }
    }

    var aiCoachEnabled: Bool {
        if recorder.state == .active || recorder.state == .paused {
            return recorder.liveWorkoutOptions?.aiCoachEnabled ?? isAICoachEnabled
        }
        return isAICoachEnabled
    }

    var autoStopAtGoalEnabled: Bool {
        get { preferences.autoStopAtGoalEnabled.wrappedValue }
        set { setPreference(preferences.autoStopAtGoalEnabled, to: newValue) }
    }

    var startWatchApp: Bool {
        get { preferences.startWatchApp.wrappedValue }
        set { setPreference(preferences.startWatchApp, to: newValue) }
    }
#if DEBUG

    /// Launch policy reads the session opt-in directly, including starts that
    /// occur before a SwiftUI change callback or from a retained hosting root.
    /// Once recording starts, the recorder/journal owns simulation state.
    var isRunSimulationEnabled: Bool {
        let intent = sessionController.phase == .countdown ? activeIntent : setup.plannedIntent
        return routeTestMode && !setup.isIndoorSession && intent?.preparedRoute != nil
    }

    var routeTestMode: Bool {
        get { owner.routeTestMode.isEnabled }
        set { owner.setRouteTestMode(newValue) }
    }
#endif

    func setCustomGoalText(_ value: String, for kind: CustomGoalKind) {
        switch kind {
        case .distance: setup.customDistanceText = value
        case .time: setup.customTimeText = value
        case .calories: setup.customCaloriesText = value
        }
    }
}
