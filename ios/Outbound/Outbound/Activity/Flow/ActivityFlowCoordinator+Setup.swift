import SwiftUI
import PhotosUI
import CoreLocation
import MapKit

extension ActivityFlowCoordinator {
    func prepareSetupSurface() {
        // The embedded setup can appear behind an immediate start from Social.
        // Preparing it again would reset the preflight or countdown already underway.
        guard !hasUnfinishedSession else { return }
        self.dependencies.guideCatalog.refreshInstalledVoices()
        self.launchCoordinator.prepare(intent: self.setup.plannedIntent)
        self.sessionController.prepare(intent: self.setup.plannedIntent)
        self.applyLearnedGoalModeIfNeeded()
        self.applySmartGoalDefaultIfNeeded()
        self.setup.applyDefaultSessionShoeIfNeeded()
        self.trackSetupAndFeatureExposureIfNeeded()
    }

    /// Today presents sport and goal independently; the prescription remains
    /// available when a runner overrides only this activity's launch target.
    var hasUsablePlannedRun: Bool {
        setup.plannedWorkoutIntent?.resolvedActivityType == .running
            && !dependencies.trainingPlanStore.shouldBlockPlannedLaunch(for: setup.plannedWorkoutIntent)
    }

    var todayWorkoutChoice: LaunchWorkoutChoice {
        host.isEmbeddedInToday && setup.selectedWorkoutChoice == .planned
            && setup.plannedWorkoutIntent?.resolvedActivityType == .running
            ? .sport(.run) : setup.selectedWorkoutChoice
    }

    var todayWorkoutChoices: [LaunchWorkoutChoice] {
        let hasPrescription = setup.plannedWorkoutIntent != nil
            && !dependencies.trainingPlanStore.shouldBlockPlannedLaunch(for: setup.plannedWorkoutIntent)
        return hasPrescription || dependencies.trainingPlanStore.activePlan == nil ? LaunchWorkoutChoice.allCases
            : LaunchWorkoutChoice.supportedManualSports.map(LaunchWorkoutChoice.sport)
    }

    var availableLaunchGoalModes: [SessionGoalMode] {
        let manualOrder: [SessionGoalMode] = [.freestyle, .distance, .time, .calories, .curated, .race]
        guard host.isEmbeddedInToday, todayWorkoutChoice == .sport(.run) else {
            return manualOrder.filter { setup.availableManualGoalModes.contains($0) }
        }
        let permittedManual = setup.selectedWorkoutChoice == .planned
            ? manualOrder.filter { $0 != .race && $0 != .curated } : manualOrder
        return (hasUsablePlannedRun ? [.planned] : []) + permittedManual
    }

    var usesEmbeddedPlannedContent: Bool {
        self.host.isEmbeddedInToday && self.setup.selectedWorkoutChoice == .planned
    }

    var showsEnableLocationChip: Bool {
#if DEBUG
        if self.isRunSimulationEnabled { return false }
#endif
        return !self.isLocationPermissionGranted && !self.setup.isIndoorSession
    }

    var showsLaunchGoalCard: Bool {
        guard !self.usesEmbeddedPlannedContent else { return false }
        switch self.setup.selectedGoalMode {
        case .freestyle:
            return false
        case .distance, .time, .calories:
            return !self.setup.currentActivityGoal.isFreestyle
        case .planned, .curated, .race:
            return true
        }
    }

    var isSetupPauseAtGoalAvailable: Bool {
        pauseAtGoalTarget(mode: setup.selectedGoalMode, intent: setup.plannedIntent) != nil
    }

    func pauseAtGoalTarget(mode: SessionGoalMode, intent: SessionIntent?) -> ActivityGoal? {
        guard let intent, intent.raceIntent == nil else { return nil }
        switch mode {
        case .distance, .time, .calories:
            return intent.activityGoal.isFreestyle ? nil : intent.activityGoal
        case .planned, .curated:
            return intent.workoutPauseAtGoalTarget
        case .freestyle, .race:
            return nil
        }
    }

    var livePauseAtGoalTarget: ActivityGoal? {
        pauseAtGoalTarget(mode: liveGoalMode, intent: activeIntent ?? setup.plannedIntent)
    }

    func pauseAtGoalCompletionRatio(distanceMeters: Double, durationSeconds: Int) -> Double? {
        guard let target = livePauseAtGoalTarget else { return nil }
        switch target {
        case .distanceMeters(let meters): return meters > 0 ? distanceMeters / meters : nil
        case .timeSeconds(let seconds): return seconds > 0 ? Double(durationSeconds) / Double(seconds) : nil
        case .calories(let calories):
            return calories > 0 ? estimatedLiveEnergyKilocalories(distanceMeters: distanceMeters, durationSeconds: durationSeconds).map { $0 / Double(calories) } : nil
        case .freestyle: return nil
        }
    }

    func savedActivityTitle(for savedActivityType: ActivityType, recordingOrigin: ActivityRecordingSessionMetadata.Origin?) -> String? {
        if let intent = self.activeIntent, intent.workoutReference != nil { return intent.title }
        // Event titles must win over the generic running fallback. The
        // fallback used to turn a run whose live title was correct into e.g.
        // “Monday evening run” when it was saved.
        // Watch-owned recordings are independent of an idle Today event draft.
        let event = recordingOrigin == .appleWatch
            ? self.activeIntent?.activityEvent
            : self.activeIntent?.activityEvent ?? self.setup.plannedIntent?.activityEvent
        if let eventTitle = event?.title {
            return eventTitle
        }
        if self.isCompanionContextEligible, self.isFreestyleSession {
            return self.setup.companionType?.defaultFreestyleTitle(for: savedActivityType)
        }
        return self.activeIntent?.preparedRoute == nil && savedActivityType == .running
            ? nil
            : self.activeIntent?.title
    }

    var isFreestyleSession: Bool {
        guard let intent = self.activeIntent ?? self.setup.plannedIntent else { return true }
        return intent.preparedRoute == nil
            && intent.workoutSteps.isEmpty
            && intent.raceIntent == nil
            && intent.workoutReference == nil
            && intent.activityEvent == nil
    }

    var isCompanionContextEligible: Bool {
        guard self.setup.companionType != nil else { return false }
        let resolvedType = (self.activeIntent ?? self.setup.plannedIntent ?? .freestyleRun).resolvedActivityType
        return ActivityCompanionType.isEligible(for: resolvedType)
    }

    /// Returns whether a manual tap should open Dog settings.
    func toggleCompanionContext() -> Bool {
        guard !hasUnfinishedSession, setup.isCompanionControlAvailable else { return false }
        let isSelected = self.setup.companionType != nil
        let opensSetup = DogOutingSettings.shouldPresentCompanionSetup(account: ActivityAccountBoundary.current,
                                                                     companionIsSelected: isSelected)
        // An already selected outing keeps With dog enabled while adding a replacement profile.
        if isSelected && opensSetup { return true }
        let willEnable = !isSelected
        self.setup.companionType = willEnable ? .dog : nil
        self.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("companion"),
            .selectionType: .string(willEnable ? "dog" : "off")
        ]))
        if willEnable {
            self.trackFeatureExposure("dog_companion")
        }
        return opensSetup
    }

    func reconcileCompanionContextAfterSportChange(previousType: ActivityType?, newType: ActivityType) {
        guard self.setup.companionType != nil, ActivityCompanionType.isEligible(for: newType) == false else { return }
        self.setup.companionType = nil
        self.showSetupToast(String(
            localized: "recording.companion.cleared.message", defaultValue: "With dog is only available for runs, walks, hikes, and rides."
        ))
        self.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("companion"),
            .selectionType: .string("cleared")
        ]))
    }

    func toggleSetupPauseAtGoal() {
        autoStopAtGoalEnabled.toggle()
        track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("auto_stop_at_goal"),
            .selectionType: .string(autoStopAtGoalEnabled ? "enabled" : "disabled"),
            .activityType: .string((setup.plannedIntent ?? .freestyleRun).resolvedActivityType.rawValue)
        ]))
    }

    /// Runs only once the selector has fully dismissed, so native presentations
    /// for the catalog, race planner, weight prompt, or goal editor never overlap.
    func finishLaunchModeSelection() {
        guard let mode = setup.pendingLaunchMode else {
            if setup.restoresPlannedGoalOnEditorCancel {
                setup.restoresPlannedGoalOnEditorCancel = false
                if hasUsablePlannedRun { selectWorkoutChoice(.planned, trackChange: false) }
            }
            return
        }
        setup.pendingLaunchMode = nil
        guard availableLaunchGoalModes.contains(mode) else { return }
        track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("goal_mode"),
            .selectionType: .string(mode.rawValue),
            .entrySource: .string("compact_goal_card")
        ]))
        if mode == .calories, !setup.hasWeightForCalories {
            presentCaloriesWeightPrompt(for: .selectMode(reopenGoalEditor: true))
            return
        }
        let restoresPlanOnCancel = setup.selectedWorkoutChoice == .planned
            && [.distance, .time, .calories].contains(mode)
        selectLaunchMode(mode)
        if [.distance, .time, .calories].contains(mode) {
            setup.restoresPlannedGoalOnEditorCancel = restoresPlanOnCancel
            setup.setupSheet = .goal
        }
    }

    func selectLaunchMode(_ mode: SessionGoalMode) {
        setup.hasEditedLaunchConfiguration = true
        if host.isEmbeddedInToday, todayWorkoutChoice == .sport(.run) {
            if mode == .planned {
                guard hasUsablePlannedRun else { return }
                selectWorkoutChoice(.planned)
                return
            }
            if setup.selectedWorkoutChoice == .planned {
                // Change only this launch; the authoritative schedule is untouched.
                selectWorkoutChoice(.sport(.run), trackChange: false, usePlannedRunDefault: false)
            }
        }
        guard self.setup.selectedWorkoutChoice != .planned else {
            if mode == .planned {
                self.selectWorkoutChoice(.planned)
            }
            return
        }
        if mode == .calories, !self.setup.hasWeightForCalories {
            self.presentCaloriesWeightPrompt(for: .selectMode(reopenGoalEditor: false))
            return
        }
        if mode == .curated {
            self.openCuratedWorkoutPicker()
            return
        }
        if mode == .race {
            guard self.setup.selectedManualSport == .run else { return }
            self.setup.showsRacePlanner = true
            self.track(.init(.planningSurfaceOpened, properties: [
                .sourceType: .string("race"),
                .entrySource: .string("manual_mode_row"),
            ]))
            return
        }
        guard let sport = self.setup.selectedManualSport else { return }
        self.setup.resetCuratedStructureForManualGoalIfNeeded()
        let draft = self.setup.resolvedManualSetupDraft(for: sport)
        self.applyGoal(self.setup.resolvedGoal(for: draft, mode: mode), trackChange: false, rememberSelection: true)
    }

    func selectWorkoutChoice(_ choice: LaunchWorkoutChoice, trackChange: Bool = true, usePlannedRunDefault: Bool = true) {
        if host.isEmbeddedInToday, choice == .sport(.run), usePlannedRunDefault, hasUsablePlannedRun {
            selectWorkoutChoice(.planned, trackChange: trackChange)
            return
        }
        if trackChange { setup.hasEditedLaunchConfiguration = true }
        if trackChange, choice == .sport(.walk) {
            let didRequestPermission = self.recorder.locationManager.requestStepMotionPermissionIfNeeded { result in
                self.track(.init(.motionAuthorizationCompleted, properties: [
                    .result: .string(result.rawValue)
                ]))
            }
            if didRequestPermission {
                self.track(.init(.motionAuthorizationRequested))
            }
        }
        let selectedRoute = self.setup.plannedIntent?.preparedRoute
        let previousResolvedType = self.setup.plannedIntent?.resolvedActivityType
        let nextBaseIntent: SessionIntent
        var restoredManualGoal: ActivityGoal?

        switch choice {
        case .planned:
            guard !self.dependencies.trainingPlanStore.shouldBlockPlannedLaunch(for: self.setup.plannedWorkoutIntent) else {
                if self.host.isEmbeddedInToday {
                    self.restoreRunAfterUnavailablePlan()
                }
                self.showSetupToast(self.dependencies.trainingPlanStore.plannedLaunchBlockedMessage)
                return
            }
            let workoutIntent: SessionIntent
            if let plannedWorkoutIntent = self.setup.plannedWorkoutIntent {
                workoutIntent = plannedWorkoutIntent
            } else if self.dependencies.trainingPlanStore.activePlan != nil {
                workoutIntent = self.dependencies.trainingPlanStore.todaySuggestion?.suggestedSession.intent ?? .freestyleRun
                self.setup.plannedWorkoutIntent = workoutIntent
            } else {
                self.host.onPlanBuilderRequested?()
                return
            }
            self.setup.selectedWorkoutChoice = .planned
            self.setup.selectedGoalMode = .planned
            nextBaseIntent = self.setup.routeFreeIntent(from: workoutIntent)
        case .sport(let sport):
            let draft = self.setup.resolvedManualSetupDraft(for: sport)
            // A Run without a usable prescription is ready to start by feel.
            // Manual targets remain available through the existing goal editor.
            let mode: SessionGoalMode = host.isEmbeddedInToday && sport == .run && usePlannedRunDefault ? .freestyle : draft.selectedMode
            let goal = self.setup.resolvedGoal(for: draft, mode: mode)
            self.setup.selectedWorkoutChoice = choice
            self.setup.selectedGoalMode = mode
            self.setup.manualActivityGoal = goal
            nextBaseIntent = self.setup.freestyleFallback(for: sport)
            restoredManualGoal = goal
        }
        self.reconcileCompanionContextAfterSportChange(
            previousType: previousResolvedType,
            newType: nextBaseIntent.resolvedActivityType
        )

        if let selectedRoute {
            self.setup.intentBeforeSelectedRoute = nextBaseIntent
            self.setup.plannedIntent = self.setup.routeIntent(selectedRoute, appliedTo: nextBaseIntent)
            if self.setup.selectedRouteDistanceMeters == nil {
                self.setup.selectedRouteDistanceMeters = Self.calculatePreparedRouteDistance(selectedRoute)
            }
        } else {
            self.setup.plannedIntent = nextBaseIntent
            self.setup.intentBeforeSelectedRoute = nil
            self.setup.selectedRouteDistanceMeters = nil
        }

        if let restoredManualGoal,
           !self.applyGoal(restoredManualGoal, trackChange: false, rememberSelection: trackChange) {
            self.setup.selectedGoalMode = .freestyle
            self.setup.manualActivityGoal = .freestyle
        }

        if trackChange {
            self.track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("workout_type"),
                .selectionType: .string(choice.analyticsValue)
            ]))
        }
    }

    func restoreRunAfterUnavailablePlan() {
        setup.plannedWorkoutIntent = nil
        selectWorkoutChoice(.sport(.run), trackChange: false)
        track(.init(.featureExposed, properties: [
            .feature: .string("activity_launch_setup"), .result: .string("unavailable_plan_fallback")
        ]))
    }

    func openCuratedWorkoutPicker() {
        guard let sport = self.setup.selectedManualSport else { return }
        self.track(.init(.planningSurfaceOpened, properties: [
            .sourceType: .string("curated_workouts"),
            .entrySource: .string("manual_mode_row"),
        ]))
        let account = ActivityAccountBoundary.current
        curatedWorkoutPresenter.present(sport: sport) { [weak self, weak presentedSetup = setup] workout in
            guard let self, self.setup === presentedSetup, account == ActivityAccountBoundary.current else { return }
            self.selectCuratedWorkout(workout)
        }
    }

    func setAICoachEnabled(_ enabled: Bool) {
        isAICoachEnabled = enabled
        if recorder.state == .active || recorder.state == .paused {
            recorder.updateLiveWorkoutOptions(aiCoach: enabled)
            trackLiveOption("ai_coach", enabled: enabled)
        } else {
            track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("ai_coach"),
                .selectionType: .string(enabled ? "enabled" : "disabled")
            ]))
        }
        guide.setCoachingEnabled(enabled)
    }

    func setVoiceGuideEnabled(_ isEnabled: Bool) {
        if isEnabled, self.isVoiceGuideExplicitlyUnavailable {
            self.track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("voice_guide"),
                .selectionType: .string("unavailable")
            ]))
            self.showSetupToast(String(
                localized: "record.voice_guide.unavailable.message",
                defaultValue: "Voice audio is temporarily unavailable."
            ))
            return
        }
        self.isVoiceGuideEnabled = isEnabled
        self.guide.setSpeechEnabled(self.voiceGuideSpeechEnabled)
        self.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("voice_guide"),
            .selectionType: .string(isEnabled ? "enabled" : "disabled")
        ]))
        guard isEnabled else { return }
        Task { await self.dependencies.guideCatalog.refreshServerCatalog() }
    }

    func handlePreActivityPhotoAction() {
        if self.preActivityPhoto == nil {
            self.track(.init(.photoCaptureAttempted, properties: [.sourceType: .string("pre_activity_camera")]))
            self.setup.isPreActivityCameraPresented = true
        } else {
            self.track(.init(.photoPreviewed, properties: [.sourceType: .string("pre_activity")]))
            self.setup.isPreActivityPhotoPreviewPresented = true
        }
    }

    func openPhotoFromToday() {
        guard self.host.isEmbeddedInToday,
              self.host.isVisible,
              self.review.pendingActivity == nil,
              self.recorder.state == .idle,
              !self.showCamera
        else { return }
        self.handlePreActivityPhotoAction()
    }

    func openRoutePlannerFromToday() {
        guard self.host.isEmbeddedInToday,
              self.host.isVisible,
              self.review.pendingActivity == nil,
              self.recorder.state == .idle,
              !self.showCamera
        else { return }
        self.openRouteLibrary()
    }

    func openGroupRunFromToday() {
        guard self.host.isEmbeddedInToday,
              self.host.isVisible,
              self.review.pendingActivity == nil,
              self.recorder.state == .idle,
              !self.showCamera
        else { return }
        self.trackFeatureExposure("group_run")
        self.setup.setupSheet = .groupRun
    }

    func removeRouteFromToday() {
        guard self.host.isEmbeddedInToday,
              self.host.isVisible,
              self.review.pendingActivity == nil,
              self.recorder.state == .idle,
              !self.showCamera,
              let route = self.setup.plannedIntent?.preparedRoute
        else { return }
        self.removeSelectedRoute(route)
    }

    var canRequestMusicDiscoveryTip: Bool {
        self.host.isVisible
            && !self.showCamera
            && (self.dependencies.musicStore.snapshot.connectionState == .notConnected
                || self.dependencies.musicStore.snapshot.connectionState == .denied
                || self.dependencies.musicStore.needsPlaybackSetup)
    }

    var photoAccessibilityValue: String { self.preActivityPhoto == nil ? String(localized: "record.photo.not_added", defaultValue: "No photo added") : String(localized: "record.photo.added", defaultValue: "Photo added") }

    var liveGoalMode: SessionGoalMode {
        recorder.liveWorkoutOptions?.goalModeRawValue.flatMap(SessionGoalMode.init(rawValue:)) ?? setup.selectedGoalMode
    }

    func finishAtGoalIfNeeded(_ snapshot: ActiveSessionSnapshot) {
        guard (self.recorder.liveWorkoutOptions?.pauseAtGoalEnabled ?? self.autoStopAtGoalEnabled),
              self.recorder.liveWorkoutOptions?.goalPauseHandled != true,
              !self.didAutoStopAtGoal,
              self.recorder.state == .active,
              let ratio = self.pauseAtGoalCompletionRatio(
                distanceMeters: snapshot.distanceMeters,
                durationSeconds: snapshot.elapsedSeconds
              ),
              ratio >= 1
        else { return }

        self.didAutoStopAtGoal = true
        self.recorder.updateLiveWorkoutOptions(goalHandled: true)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let distanceGoal = self.livePauseAtGoalTarget?.targetDistanceMeters
        self.pauseRecording(distanceGoalMeters: distanceGoal)
    }

    func preparedRouteDistance(_ route: PreparedRoute) -> Double {
        if let selectedRoute = self.setup.plannedIntent?.preparedRoute,
           selectedRoute.id == route.id,
           selectedRoute.source == route.source,
           let selectedRouteDistanceMeters = self.setup.selectedRouteDistanceMeters {
            return selectedRouteDistanceMeters
        }
        return Self.calculatePreparedRouteDistance(route)
    }

    nonisolated static func calculatePreparedRouteDistance(_ route: PreparedRoute) -> Double {
        zip(route.points, route.points.dropFirst()).reduce(0) { total, pair in
            let start = CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
            let end = CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude)
            return total + start.distance(from: end)
        }
    }

    func showSetupToast(_ message: String?, isInterruptedStart: Bool = false) {
        guard let message, !message.isEmpty else { return }
        self.setupToastTask?.cancel()
        self.setupToastIsInterruptedStart = isInterruptedStart
        withAnimation { self.setupToastMessage = message }
        self.setupToastTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await MainActor.run { withAnimation { self.setupToastMessage = nil } }
        }
    }

    var preActivityPhoto: UIImage? {
        self.live.capturedPhotos.last(where: { $0.1.captureContext == .preActivity })?.0
    }

    func restoreInterruptedPhotosIfNeeded() {
        guard self.recorder.recoveredSession, !self.didRestoreSessionPhotos else { return }
        self.didRestoreSessionPhotos = true
        let restoredPhotos = ActiveSessionPhotoJournal.load()
        guard !restoredPhotos.isEmpty else { return }
        self.live.capturedPhotos = restoredPhotos
        self.track(.init(.activityPhotoRecovery, properties: [
            .countBucket: .string(ProductAnalyticsBucket.count(restoredPhotos.count)),
            .preRunPhotoAdded: .boolean(
                restoredPhotos.contains { $0.1.captureContext == .preActivity }
            )
        ]))
    }

    func replacePreActivityPhoto(with image: UIImage, metadata: PhotoMetadata? = nil) {
        self.removePreActivityPhoto()
        let coordinate = self.recorder.locationManager.location?.coordinate
        let photo = (
            image,
            metadata ?? PhotoMetadata(
                takenAt: Date(),
                paceAtShot: nil,
                hrAtShot: nil,
                distAtShot: 0,
                coordinate: coordinate,
                captureContext: .preActivity
            )
        )
        self.live.capturedPhotos.append(photo)
        ActiveSessionPhotoJournal.append(photo)
        self.track(.init(.photoCaptured, properties: [
            .sourceType: .string("pre_activity"),
            .locationAttached: .boolean(photo.1.coordinate != nil)
        ]))
    }

    func removePreActivityPhoto() {
        self.live.capturedPhotos.removeAll { $0.1.captureContext == .preActivity }
        ActiveSessionPhotoJournal.removePreActivityPhotos()
    }

    func performActivityOption(_ action: ActivityOptionAction) {
        switch action {
        case .environment(let isIndoor):
            guard setup.isIndoorSession != isIndoor else { return }
            setup.isIndoorSession = isIndoor
            track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("environment"), .selectionType: .string(isIndoor ? "indoor" : "outdoor")
            ]))
        case .aiCoach:
            guard (setup.plannedIntent?.resolvedActivityType ?? .running) == .running else { return }
            setAICoachEnabled(!isAICoachEnabled)
        case .watch(let enabled):
            guard startWatchApp != enabled else { return }
            startWatchApp = enabled
            track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("watch_app"), .selectionType: .string(startWatchApp ? "enabled" : "disabled")
            ]))
        case .challenge(let challenge):
            setup.selectedGuidanceChallenge = challenge
            track(.init(.liveGuidanceChallengeSelected, properties: [.selectionType: .string(challenge.rawValue)]))
        case .pauseAtGoal:
            toggleSetupPauseAtGoal()
        case .shoe(let id):
            guard setup.sessionShoeMenuItems.contains(where: { $0.id == id }) else { return }
            setup.selectedSessionShoeID = id
            track(.init(.shoeSelected, properties: [.selectionType: .string("active_shoe")]))
        case .addShoe:
            dependencies.tooltipCoordinator.dismiss(.shoes, outcome: "opened")
            openAddShoe()
        }
    }

    func openAddShoe() {
        self.track(.init(.shoeSelected, properties: [.selectionType: .string("add_new")]))
        self.setup.isAddShoePresented = true
    }

    func prepareGoalEditor() {
        self.setup.goalEditorSelection = nil
        guard let kind = self.setup.goalEditorKind else { return }
        let currentGoal = self.setup.currentActivityGoal
        if self.setup.goalEditorPresetGoals(for: kind).contains(currentGoal) {
            self.setup.goalEditorSelection = currentGoal
            self.setCustomGoalText("", for: kind)
            return
        }
        switch kind {
        case .distance:
            if let meters = currentGoal.targetDistanceMeters {
                self.setup.customDistanceText = self.dependencies.measurementPreferences.unitSystem.distanceValue(meters: meters)
                    .formatted(.number.locale(.autoupdatingCurrent).precision(.fractionLength(0...2)).grouping(.never))
            } else { self.setup.customDistanceText = "" }
        case .time:
            self.setup.customTimeText = currentGoal.targetDurationSeconds.map { String(max(1, $0 / 60)) } ?? ""
        case .calories:
            self.setup.customCaloriesText = currentGoal.targetCalories.map(String.init) ?? ""
        }
    }

    func presentCaloriesWeightPrompt(
        for action: PendingCaloriesWeightAction,
        afterCurrentPresentation: Bool = false
    ) {
        self.setup.pendingCaloriesWeightAction = action
        self.setup.caloriesWeightText = ""
        self.trackCaloriesWeightPrompt(selection: "presented")
        if afterCurrentPresentation {
            Task { @MainActor in
                await Task.yield()
                self.setup.isCaloriesWeightPromptPresented = true
            }
        } else {
            self.setup.isCaloriesWeightPromptPresented = true
        }
    }

    func savePromptedWeightAndContinue() {
        guard let weightKilograms = self.setup.promptedWeightKilograms else { return }
        self.showSetupToast(String(
            localized: "record.goal.calories.weight_prompt.saving",
            defaultValue: "Saving weight…"
        ))
        Task { @MainActor in
            do {
                let currentProfile = try await APIClient.shared.fetchTrainingProfile()
                let updatedProfile = try await APIClient.shared.updateTrainingProfile(
                    TrainingProfileUpdateDTO(
                        sexAtBirth: currentProfile.sexAtBirth,
                        birthDate: currentProfile.birthDate,
                        heightCentimeters: currentProfile.heightCentimeters,
                        weightKilograms: weightKilograms,
                        primaryMotivation: currentProfile.primaryMotivation,
                        preferredRunGoalType: currentProfile.preferredRunGoalType
                    )
                )
                self.dependencies.onboardingStore.applyTrainingProfile(updatedProfile)
                self.trackCaloriesWeightPrompt(selection: "saved")
                self.resumePendingCaloriesWeightAction()
            } catch {
                self.setup.pendingCaloriesWeightAction = nil
                self.trackCaloriesWeightPrompt(selection: "save_failed")
                self.showSetupToast(String(
                    localized: "record.goal.calories.weight_prompt.save_failed",
                    defaultValue: "Couldn’t save your weight. Try again."
                ))
            }
        }
    }

    func resumePendingCaloriesWeightAction() {
        guard let action = self.setup.pendingCaloriesWeightAction else { return }
        self.setup.pendingCaloriesWeightAction = nil
        switch action {
        case .selectMode(let reopenGoalEditor):
            if host.isEmbeddedInToday, todayWorkoutChoice == .sport(.run) {
                let restoresPlanOnCancel = setup.selectedWorkoutChoice == .planned
                selectLaunchMode(.calories)
                setup.restoresPlannedGoalOnEditorCancel = reopenGoalEditor && restoresPlanOnCancel
            } else if self.setup.selectedWorkoutChoice == .planned {
                self.setup.selectedGoalMode = .calories
            } else {
                self.selectLaunchMode(.calories)
            }
            if reopenGoalEditor {
                self.setup.setupSheet = .goal
            }
        }
    }

    func applyRacePlan(_ race: RaceExecutionIntent) {
        let intent = SessionIntent(
            id: "race-\(Int(race.distanceMeters.rounded()))",
            sport: .run,
            title: String(localized: "race.planner.race_day", defaultValue: "Race day"),
            detail: self.setup.racePlanSummary(race),
            guideLine: RacePlanGuidance.execution(for: race, unitSystem: self.dependencies.measurementPreferences.unitSystem),
            startLabel: String(localized: "race.planner.start_race", defaultValue: "Start race"),
            targetDistanceMeters: race.distanceMeters,
            coachingTarget: race.targetPaceSecondsPerKilometer.map {
                SessionCoachingTarget(
                    phase: .work,
                    pace: SessionPaceTarget(
                        reference: .absolute,
                        targetSecondsPerKilometer: $0,
                        fasterToleranceSeconds: 15,
                        slowerToleranceSeconds: 20
                    ),
                    recognizesTargetLock: true
                )
            } ?? .work,
            raceIntent: race
        )
        if let route = self.setup.plannedIntent?.preparedRoute {
            self.setup.intentBeforeSelectedRoute = intent
            self.setup.plannedIntent = self.setup.routeIntent(route, appliedTo: intent)
        } else {
            self.setup.intentBeforeSelectedRoute = nil
            self.setup.plannedIntent = intent
        }
        self.setup.selectedWorkoutChoice = .sport(.run)
        self.didAutoStopAtGoal = false
        self.setup.selectedGoalMode = .race
        self.setup.selectedGuidanceChallenge = .off
        self.setup.manualActivityGoal = .distanceMeters(race.distanceMeters)
        self.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("race_plan"),
            .goalType: .string("race"),
            .sourceType: .string(race.recommendationSource),
            .pacingStrategy: .string(race.pacingStrategy.rawValue),
            .targetBucket: .string(ProductAnalyticsBucket.distance(meters: race.distanceMeters)),
        ]))
    }

    @discardableResult
    func applyGoal(
        _ goal: ActivityGoal,
        trackChange: Bool = true,
        selectionType: String? = nil,
        rememberSelection: Bool = false
    ) -> Bool {
        let currentIntent = self.setup.plannedIntent ?? .freestyleRun
        if currentIntent.workoutReference?.workoutEditId != nil {
            if goal == currentIntent.activityGoal {
                self.setup.selectedGoalMode = SessionGoalMode(goal: goal)
                return true
            }
            let message = String(localized: "record.goal.edited_workout", defaultValue: "Use Change workout on Today to change this saved workout’s goal.")
            self.showSetupToast(message)
            UIAccessibility.post(notification: .announcement, argument: message)
            self.track(.init(.featureExposed, properties: [.feature: .string("edited_workout_goal_guard"), .result: .string("rejected")]))
            return false
        }
        if trackChange { setup.hasEditedLaunchConfiguration = true }
        if case .calories(let targetCalories) = goal {
            let isEligibleManualSport = self.setup.selectedWorkoutChoice != .planned
                && (currentIntent.sport == .run || currentIntent.sport == .walk)
            guard currentIntent.allowsCalorieGoal || isEligibleManualSport else {
                self.showSetupToast(String(
                    localized: "record.goal.calories.activity_unavailable",
                    defaultValue: "Calorie targets are available for manual runs and walks, plus easy or recovery planned runs."
                ))
                return false
            }
            guard let weightKilograms = self.dependencies.onboardingStore.latestWeightKilograms, weightKilograms > 0 else {
                self.showSetupToast(String(
                    localized: "record.goal.calories.weight_required",
                    defaultValue: "Add your weight in Body Profile to use a calorie target."
                ))
                return false
            }
            let estimate: PlannedCalorieEstimate?
            switch currentIntent.sport {
            case .run:
                let learnedPace = WorkoutCalorieEstimator.resolveLearnedRunPace(
                    activities: self.dependencies.activityStore.activities,
                    calibrationCompleted: self.dependencies.personalizationStore.snapshot.calibration.status == .completed
                )
                estimate = WorkoutCalorieEstimator.plannedRun(
                    targetCalories: targetCalories,
                    weightKilograms: weightKilograms,
                    paceSecondsPerKilometer: learnedPace.secondsPerKilometer
                )
                if estimate == nil {
                    self.showSetupToast(String(
                        localized: "record.goal.calories.pace_required",
                        defaultValue: "Complete calibration or save three runs before using a calorie target."
                    ))
                    return false
                }
            case .walk:
                estimate = WorkoutCalorieEstimator.plannedWalk(
                    targetCalories: targetCalories,
                    weightKilograms: weightKilograms
                )
            case .bike, .hike, .swim, .strength, .mobility:
                estimate = nil
            }
            guard let estimate else { return false }
            self.setup.plannedIntent = currentIntent.replacingCalorieGoal(
                estimate,
                unitSystem: self.dependencies.measurementPreferences.unitSystem
            )
            // Route replacement/removal restores this authored snapshot. Keep it
            // current without replacing its workout metadata with route labels.
            self.setup.intentBeforeSelectedRoute = self.setup.intentBeforeSelectedRoute?.replacingCalorieGoal(
                estimate,
                unitSystem: self.dependencies.measurementPreferences.unitSystem
            )
        } else {
            self.setup.plannedIntent = currentIntent.replacingGoal(goal, unitSystem: self.dependencies.measurementPreferences.unitSystem)
            self.setup.intentBeforeSelectedRoute = self.setup.intentBeforeSelectedRoute?.replacingGoal(
                goal,
                unitSystem: self.dependencies.measurementPreferences.unitSystem
            )
        }
        if let sport = self.setup.selectedManualSport {
            self.launchPreferenceStore.rememberSetup(sport: sport, goal: goal, persistSelection: trackChange || rememberSelection)
            self.setup.manualActivityGoal = goal
        }
        self.setup.selectedGoalMode = SessionGoalMode(goal: goal)
        if trackChange {
            var properties: [ProductPropertyKey: AnalyticsValue] = [
                .changeType: .string("goal"),
                .activityType: .string((self.setup.plannedIntent ?? currentIntent).resolvedActivityType.rawValue),
                .goalType: .string(self.analyticsGoalType),
                .targetBucket: .string(self.analyticsTargetBucket(for: goal)),
                .sourceType: .string(self.setup.selectedWorkoutChoice == .planned ? "planned_override" : "manual")
            ]
            if let selectionType {
                properties[.selectionType] = .string(selectionType)
            }
            self.track(.init(.activityConfigurationChanged, properties: properties))
        }
        return true
    }

    func openRouteLibrary() {
        if let draft = setup.routeSelectionDraft {
            if draft.belongsToCurrentPresentation { return }
            draft.cancel()
        }
        self.trackFeatureExposure("routes")
        let finderEntry: RouteFinderEntry = if owner.hasEventRouteScope { .joinedActivity }
            else if host.isEmbeddedInToday { .today }
            else { .workoutSetup }
        let draft = CommunityRouteSelectionDraft(initialSelection: setup.plannedIntent?.preparedRoute, presenter: routePlannerPresenter, usesLaunchPreferences: !owner.hasEventRouteScope)
        setup.routeSelectionDraft = draft
        draft.openRouteSelection(activity: setup.plannedIntent?.resolvedActivityType ?? .running,
                          distanceM: setup.currentActivityGoal.targetDistanceMeters,
                          preferences: dependencies.measurementPreferences, store: dependencies.communityRouteStore,
                          authStore: dependencies.authStore, analytics: analyticsManager,
                          finderEntry: finderEntry, onCancel: { [weak self] in self?.dismissRouteLibrary(draft) }) { [weak self] route in
            guard let self, self.setup.routeSelectionDraft === draft, draft.belongsToCurrentPresentation else { return }
            self.applyRoute(route)
            self.dismissRouteLibrary(draft)
        }
    }

    func dismissRouteLibrary(_ expectedDraft: CommunityRouteSelectionDraft? = nil) {
        guard let draft = setup.routeSelectionDraft,
              expectedDraft == nil || expectedDraft === draft else { return }
        draft.cancel()
        setup.routeSelectionDraft = nil
    }

    func removeSelectedRoute(_ route: PreparedRoute) {
        self.applyRoute(nil)
        self.track(.init(.routeRemoved, properties: [.sourceType: .string(route.source.rawValue)]))
    }

    func removeNamedRoute() {
        self.applyRoute(nil)
        self.track(.init(.routeRemoved, properties: [.sourceType: .string("named")]))
    }

    func routeDistanceLabel(_ route: PreparedRoute) -> String {
        let meters = self.preparedRouteDistance(route)
        return self.dependencies.measurementPreferences.unitSystem.distanceString(
            meters: meters,
            fractionDigits: 1
        )
    }

    func routeGoalAdvisory(_ route: PreparedRoute) -> String? {
        guard case .distanceMeters(let goalMeters) = self.setup.currentActivityGoal else { return nil }
        let routeMeters = self.preparedRouteDistance(route)
        guard goalMeters.isFinite, goalMeters > 0, routeMeters.isFinite, routeMeters > 0,
              abs(routeMeters - goalMeters) > max(500, routeMeters * 0.1)
        else { return nil }
        let units = self.dependencies.measurementPreferences.unitSystem
        let goal = "\(units.distanceValue(meters: goalMeters).formatted(.number.locale(.autoupdatingCurrent).precision(.fractionLength(0...2)))) \(units.distanceUnit)"

        if goalMeters > routeMeters, route.hasValidCanonicalGeometry,
           RouteWorkingGeometry.endpointsOverlap(route.points) {
            let loopCount = floor(goalMeters / routeMeters)
            // Avoid converting an unrepresentable count supplied by malformed goal data.
            guard loopCount < Double(Int64.max) else { return nil }
            let remaining = goalMeters - loopCount * routeMeters
            if remaining < 0.01 {
                return String(
                    format: String(localized: "record.route.goal_loops", defaultValue: "Complete %lld loops to reach your %@ goal."),
                    locale: .autoupdatingCurrent, Int64(loopCount), goal
                )
            }
            return String(
                format: String(localized: "record.route.goal_loops_remaining", defaultValue: "Complete %lld loops, then about %@ more to reach your %@ goal."),
                locale: .autoupdatingCurrent, Int64(loopCount), self.routeAdvisoryRemainingDistance(remaining), goal
            )
        }
        if goalMeters > routeMeters {
            return String(
                format: String(localized: "record.route.goal_after_route", defaultValue: "After this route, continue about %@ more to reach your %@ goal."),
                locale: .autoupdatingCurrent, self.routeAdvisoryRemainingDistance(goalMeters - routeMeters), goal
            )
        }
        return String(
            format: String(localized: "record.route.goal_before_route_end", defaultValue: "You’ll reach your %@ goal about %@ before the route ends."),
            locale: .autoupdatingCurrent, goal, self.routeAdvisoryRemainingDistance(routeMeters - goalMeters)
        )
    }

    private func routeAdvisoryRemainingDistance(_ meters: Double) -> String {
        let units = self.dependencies.measurementPreferences.unitSystem
        let usesSmallUnit = meters < units.distanceMeters(from: 1)
        let unit: UnitLength = units == .metric
            ? (usesSmallUnit ? .meters : .kilometers)
            : (usesSmallUnit ? .feet : .miles)
        let distance = Measurement(value: meters, unit: UnitLength.meters).converted(to: unit)
        let formatter = MeasurementFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.unitOptions = .providedUnit
        formatter.unitStyle = .short
        formatter.numberFormatter.maximumFractionDigits = usesSmallUnit ? 0 : 2
        // A small positive remainder must never appear as zero distance.
        return formatter.string(from: Measurement(value: max(usesSmallUnit ? 1 : 0.01, distance.value), unit: distance.unit))
    }

    func applyRoute(_ route: PreparedRoute?, persistsSelection: Bool = true, userInitiated: Bool = true) {
        if userInitiated { owner.groupRouteWasEdited() }
        guard !persistsSelection || owner.hasEventRouteScope || ActivityLaunchPreferenceStore.selectRoute(route) else {
            showSetupToast(String(localized: "route.planner.save_failed", defaultValue: "Route could not be saved on this device. Try again.")); return
        }
#if DEBUG
        if route == nil { self.routeTestMode = false }
#endif
        let currentIntent = self.setup.plannedIntent ?? .freestyleRun
        if let route {
            if currentIntent.preparedRoute == nil {
                self.setup.intentBeforeSelectedRoute = currentIntent
            }
            let baseIntent = self.setup.intentBeforeSelectedRoute ?? currentIntent
            let nextIntent = self.setup.routeIntent(route, appliedTo: baseIntent)
            self.setup.plannedIntent = nextIntent
            self.setup.selectedRouteDistanceMeters = Self.calculatePreparedRouteDistance(route)
            self.reconcileCompanionContextAfterSportChange(
                previousType: currentIntent.resolvedActivityType,
                newType: nextIntent.resolvedActivityType
            )
        } else {
            let baseIntent = self.setup.intentBeforeSelectedRoute ?? self.setup.freestyleFallback(for: currentIntent.sport)
            let restoredBase = currentIntent.activityGoal == baseIntent.activityGoal
                ? baseIntent
                : baseIntent.replacingGoal(
                    currentIntent.activityGoal,
                    unitSystem: self.dependencies.measurementPreferences.unitSystem
                )
            self.setup.plannedIntent = SessionIntent(
                id: restoredBase.id,
                sport: restoredBase.sport,
                title: restoredBase.title,
                detail: restoredBase.detail,
                guideLine: restoredBase.guideLine,
                startLabel: restoredBase.startLabel,
                targetDistanceMeters: restoredBase.targetDistanceMeters,
                targetDurationSeconds: restoredBase.targetDurationSeconds,
                targetCalories: restoredBase.targetCalories,
                estimatedDistanceMeters: restoredBase.estimatedDistanceMeters,
                estimatedDurationSeconds: restoredBase.estimatedDurationSeconds,
                allowsCalorieGoal: restoredBase.allowsCalorieGoal,
                routeName: restoredBase.routeName,
                preparedRoute: restoredBase.preparedRoute,
                activityTypeOverride: restoredBase.activityTypeOverride,
                workoutSteps: restoredBase.workoutSteps,
                coachingTarget: restoredBase.coachingTarget,
                workoutReference: restoredBase.workoutReference,
                workoutCues: restoredBase.workoutCues,
                raceIntent: restoredBase.raceIntent,
                activityEvent: restoredBase.activityEvent,
                startedFromWorkoutReminder: restoredBase.startedFromWorkoutReminder
            )
            self.setup.intentBeforeSelectedRoute = nil
            self.setup.selectedRouteDistanceMeters = nil
            return
        }
        guard let route else { return }
        self.track(.init(.routeSelected, properties: [
            .sourceType: .string(route.source.rawValue),
            .distanceBucket: .string(ProductAnalyticsBucket.distance(meters: self.preparedRouteDistance(route))),
            .goalType: .string(self.analyticsGoalType),
            .targetBucket: .string(self.analyticsTargetBucket(for: self.setup.currentActivityGoal))
        ]))
    }

    func updateRouteDirection(_ direction: RouteDirection, for route: PreparedRoute) {
        guard direction != route.direction else { return }
        let directedRoute = route.withDirection(direction)
        owner.groupRouteWasEdited()
        guard owner.hasEventRouteScope || ActivityLaunchPreferenceStore.selectRoute(directedRoute) else {
            showSetupToast(String(localized: "route.planner.save_failed", defaultValue: "Route could not be saved on this device. Try again.")); return
        }
        let currentIntent = self.setup.plannedIntent ?? .freestyleRun
        self.setup.plannedIntent = SessionIntent(
            id: currentIntent.id,
            sport: currentIntent.sport,
            title: currentIntent.title,
            detail: currentIntent.detail,
            guideLine: currentIntent.guideLine,
            startLabel: currentIntent.startLabel,
            targetDistanceMeters: currentIntent.targetDistanceMeters,
            targetDurationSeconds: currentIntent.targetDurationSeconds,
            targetCalories: currentIntent.targetCalories,
            estimatedDistanceMeters: currentIntent.estimatedDistanceMeters,
            estimatedDurationSeconds: currentIntent.estimatedDurationSeconds,
            allowsCalorieGoal: currentIntent.allowsCalorieGoal,
            routeName: directedRoute.name,
            preparedRoute: directedRoute,
            activityTypeOverride: directedRoute.activityType ?? currentIntent.activityTypeOverride,
            workoutSteps: currentIntent.workoutSteps,
            coachingTarget: currentIntent.coachingTarget,
            workoutReference: currentIntent.workoutReference,
            workoutCues: currentIntent.workoutCues,
            raceIntent: currentIntent.raceIntent,
            activityEvent: currentIntent.activityEvent,
            startedFromWorkoutReminder: currentIntent.startedFromWorkoutReminder
        )
        self.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("route_direction"),
            .selectionType: .string(direction.rawValue)
        ]))
    }

    func applySmartGoalDefaultIfNeeded() {
        guard self.setup.shouldRestoreLaunchDefaults, !self.setup.didApplySmartGoalDefault else { return }
        self.setup.didApplySmartGoalDefault = true
        guard let sport = self.setup.selectedManualSport,
              !(host.isEmbeddedInToday && sport == .run),
              !self.launchPreferenceStore.hasSavedSetup(for: sport),
              self.launchPreferenceStore.preferredGoalMode(for: sport) == nil,
              self.setup.currentActivityGoal.isFreestyle,
              let preferredGoal = SmartGoalPreference.preferredFrequentCustomGoal(from: self.dependencies.activityStore.activities) else {
            return
        }
        self.applyGoal(preferredGoal, trackChange: false)
    }

    func applyLearnedGoalModeIfNeeded() {
        guard self.setup.shouldRestoreLaunchDefaults, !self.setup.didApplySmartGoalDefault,
              !self.setup.hasEditedLaunchConfiguration, self.setup.selectedWorkoutChoice != .planned else { return }
        let sport = self.launchPreferenceStore.lastManualSport ?? self.setup.selectedManualSport ?? .run
        self.selectWorkoutChoice(.sport(sport), trackChange: false)
        // Resolve once for this setup; later preference refreshes never reselect its mode.
        if self.launchPreferenceStore.hasSavedSetup(for: sport) {
            self.track(.init(.featureExposed, properties: [.feature: .string("activity_launch_setup"), .result: .string("restored")]))
        }
    }

    func recordStartedGoalMode() {
        guard let sport = self.setup.selectedManualSport, self.setup.selectedGoalMode.isLearnableManualMode else { return }
        let changes = self.launchPreferenceStore.recordStarted(
            sport: sport,
            mode: self.setup.selectedGoalMode,
            goal: self.setup.manualActivityGoal
        )

        if changes.didChangeSport {
            self.track(.init(.preferenceChanged, properties: [
                .changeType: .string("activity_sport_default"),
                .selectionType: .string(sport.rawValue)
            ]))
        }
        if changes.didChangeTarget {
            self.track(.init(.preferenceChanged, properties: [
                .changeType: .string("activity_target_default"),
                .selectionType: .string(self.setup.selectedGoalMode.rawValue)
            ]))
        }
        if changes.didLearnGoalMode {
            self.track(.init(.preferenceChanged, properties: [
                .changeType: .string("activity_goal_mode_default"),
                .selectionType: .string(self.setup.selectedGoalMode.rawValue)
            ]))
            self.showSetupToast(
                String(
                    format: String(localized: "record.goal.default_learned.format", defaultValue: "%@ is now your default"),
                    locale: .autoupdatingCurrent,
                    self.setup.selectedGoalMode.title
                )
            )
        }
    }

    var startSetupCardCornerRadius: CGFloat { 20 }
}
