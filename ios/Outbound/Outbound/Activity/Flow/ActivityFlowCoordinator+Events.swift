import SwiftUI
import PhotosUI
import CoreLocation

/// Lifecycle adapters keep side effects out of the SwiftUI presentation host.
extension ActivityFlowCoordinator {
    func handleLiveSnapshot(_ snapshot: ActiveSessionSnapshot) {
        self.guide.ingest(snapshot)
        self.dependencies.liveShareStore.ingest(snapshot)
        if self.dependencies.liveGroupStore.ingest(snapshot) {
            self.track(.init(.liveLocationStreamStarted, properties: [
                .sourceType: .string("group_run"), .selectionType: .string(snapshot.isSimulated ? "one_second_simulated" : "one_second_gps")
            ]))
        }
        self.updateLiveActivity(
            snapshot: snapshot,
            state: self.recorder.state,
            intent: self.activeIntent ?? self.setup.plannedIntent
        )
        self.finishAtGoalIfNeeded(snapshot)
        self.trackGoalProgressIfNeeded(snapshot)
    }

    func handleRecorderState(_ state: RecordingState) {
        switch state {
        case .active:
            self.sessionController.beginRecording()
        case .paused:
            self.sessionController.pause()
        case .idle:
            GroupCoachStore.shared.requestedEventID = nil
            if self.liveVoiceMessages.retainsEventState { self.liveVoiceMessages.suspendEvent() }
            else { self.liveVoiceMessages.stop() }
            if self.previousRecorderState != .idle, let eventID = (self.activeIntent ?? self.setup.plannedIntent)?.activityEvent?.id {
                Task { do { _ = try await APIClient.shared.endLiveVoiceParticipation(eventID: eventID) } catch { ActivityDiagnosticLog.error(.sync, "Live voice end failed error=\(ActivityDiagnosticLog.errorCategory(error))") } }
            }
            if self.review.pendingActivity != nil {
                self.sessionController.beginReview()
            } else if !self.isCountingDown {
                switch self.sessionController.phase {
                case .review, .saving, .postSave:
                    break
                default:
                    self.sessionController.prepare(intent: self.setup.plannedIntent)
                }
            }
        }
        if self.dependencies.phoneWorkoutCoordinator.watchOwnsHealthKitPersistence {
            if self.previousRecorderState == .active, state == .paused {
                self.dependencies.phoneWorkoutCoordinator.requestPause(autoTriggered: self.recorder.autoPaused)
            } else if self.previousRecorderState == .paused, state == .active {
                self.dependencies.phoneWorkoutCoordinator.requestResume()
            }
        }
        self.guide.handleRecordingStateTransition(
            from: self.previousRecorderState,
            to: state,
            autoPaused: self.recorder.autoPaused,
            snapshot: self.recorder.liveSnapshot
        )
        self.trackRecordingStateTransition(to: state)
        self.workoutPresence.sync(with: state)
        if state == .idle { self.applyTrustedContactDefault() }
    }

    func handleWatchRecordingTransition(from oldState: RecordingState, to newState: RecordingState) {
        // @Published emits before the recorder finishes its mutation. Observe the
        // settled SwiftUI state change so metrics/metadata are ready for adoption.
        guard oldState == .idle, newState != .idle,
              self.recorder.recordingSessionMetadata?.origin == .appleWatch,
              self.dependencies.phoneWorkoutCoordinator.origin == .appleWatch,
              !self.showCamera, self.review.pendingActivity == nil else { return }
        ActivityDiagnosticLog.notice(.lifecycle, "Watch-first live presentation adopted source=recorder_transition")
        self.adoptWatchInitiatedSessionIfNeeded()
    }

    func handleWatchFinishRequest() {
        if self.dependencies.phoneWorkoutCoordinator.watchFinishedBeforePhoneStart {
            self.cancelStartCountdown(returnToSetup: true, preserveWatchSession: true)
            return
        }
        guard self.recorder.state != .idle, self.review.pendingActivity == nil else { return }
        self.finishRecording(recoveredAfterFinish: false, initiatedByWatch: true)
    }

    func handleWatchFinalMetrics(_ metrics: PlainstrideFinalWorkoutMetrics?) {
        guard let metrics, let current = self.review.pendingActivity else { return }
        self.review.indoorDraft.measuredEnergy = metrics.activeEnergyKilocalories.map { Int($0.rounded()) }
        self.review.pendingActivity = PendingFinishedActivity(
            id: current.id,
            summary: self.recorder.reconcilingFinalHeartRateMetrics(metrics, into: current.summary),
            photos: current.photos,
            reflection: current.reflection,
            recognitionPreviews: current.recognitionPreviews,
            guidanceReport: current.guidanceReport
        )
    }

    func handleAppearance() {
        self.dependencies.phoneWorkoutCoordinator.bind(recorder: self.recorder)
#if DEBUG && targetEnvironment(simulator)
        if self.dependencies.phoneWorkoutCoordinator.configureWatchFirstFlowUITest() {
            self.setup.plannedIntent = SessionIntent(id: "watch-fixture-unrelated-plan", sport: .bike,
                title: "Unrelated cycling prescription", detail: "", guideLine: "", startLabel: "Start",
                targetDistanceMeters: 25_000,
                activityEvent: ActivityEventLaunchContext(id: "watch-fixture-unrelated-event",
                    title: "Unrelated cycling event", role: "participant", attendanceMode: "remote",
                    organizerName: "Fixture runner"))
            self.setup.selectedGoalMode = .planned
        }
#endif
        self.restoreInterruptedPhotosIfNeeded()
        self.restoreInterruptedSessionIfNeeded()
        self.reportInterruptedStartIfNeeded()
#if DEBUG
        self.configureRequestedGroupRecoveryTestIfNeeded()
        self.configureRequestedRunSimulationIfNeeded()
#endif
        switch self.recorder.state {
        case .active:
            self.sessionController.beginRecording()
        case .paused:
            self.sessionController.beginRecording()
            self.sessionController.pause()
        case .idle:
            if self.review.pendingActivity != nil { self.sessionController.beginReview() }
        }
        self.workoutPresence.sync(with: self.recorder.state)
        if self.recorder.state == .idle {
            self.applyTrustedContactDefault()
            // Warm the GPS fix and refresh the cached authorization
            // snapshot for the next outdoor start.
            self.recorder.locationManager.requestCurrentLocation()
            self.recorder.locationManager.refreshForForeground()
        } else if self.dependencies.phoneWorkoutCoordinator.origin == .appleWatch {
            self.adoptWatchInitiatedSessionIfNeeded()
        }
    }

    func prepareServices() async {
        if self.dependencies.safetyContactStore.sharesWithTrustedContactsByDefault, !self.dependencies.socialStore.hasLoadedConnections {
            await self.dependencies.socialStore.refreshConnections()
            self.applyTrustedContactDefault()
        }
        await self.dependencies.musicStore.refresh()
        await self.dependencies.musicStore.loadQuickPicks()
        await self.dependencies.guideCatalog.refreshServerCatalog()
        self.guide.setSpeechEnabled(self.voiceGuideSpeechEnabled)
        self.setup.applyWorkoutMusicSuggestion()
        self.guide.speechEventHandler = { [musicStore = self.dependencies.musicStore] event in
            Task { await musicStore.handleGuideSpeechEvent(event) }
        }
        self.guide.guidanceEventHandler = { [weak self] event in
            self?.trackGuidanceEvent(event)
        }
    }

    func prepareCoaching() {
        LiveCoachPreparationStore.shared.eventHandler = { [weak self] source, result in
            self?.track(.init(.liveGuidancePreparationResult, properties: [.sourceType: .string(source), .result: .string(result)]))
        }
        if let request = self.coachingPreparationRequest {
            LiveCoachPreparationStore.shared.prepare(request, contextVersion: self.dependencies.personalizationStore.snapshot.modelVersion)
        }
    }

    func handleHostDisappearance(launchID: UUID) {
        guard lastLaunchID == launchID else { return }
        if startProtection.generation != nil {
            FeedbackDiagnosticHistory.shared.record(.startHostDisappeared)
            ActivityDiagnosticLog.notice(.lifecycle, "Workout start retained reason=host_disappeared")
            return
        }
        cancelLocationWait()
    }

    func reportInterruptedStartIfNeeded() {
        guard let account = AuthStore.currentUserId, checkedPendingStartAccount != account else { return }
        checkedPendingStartAccount = account
        // A live in-process start owns this marker. Only a cold/retained return
        // without a committed start may consume an earlier interrupted intent.
        guard startProtection.generation == nil else { return }
        let marker = PendingActivityStartMarker(accountID: account, consumeExisting: true)
        guard marker.exists else { return }
        marker.clear()
        if recorder.recoveredSession || recorder.state != .idle || review.pendingActivity != nil {
            FeedbackDiagnosticHistory.shared.record(.startRecoveryPrecedence)
            return
        }
        FeedbackDiagnosticHistory.shared.record(.startInterrupted)
        track(.init(.activityRecoveryPresentation, properties: [.result: .string("interrupted_start"), .sourceType: .string("pending_start")]))
        showSetupToast(String(localized: "record.start.interrupted", defaultValue: "Recording didn’t start. Try again.", table: "ActivityStart"), isInterruptedStart: true)
    }

    func handleScenePhase(_ newPhase: ScenePhase) {
        if newPhase == .active {
            self.dependencies.guideCatalog.refreshInstalledVoices()
            self.workoutPresence.sync(with: self.recorder.state)
            self.refreshLocationForForeground()
            Task { await ActivityEventParticipationSync.shared.flush() }
            if self.recorder.recoveredSession, self.recorder.state != .idle,
               self.dependencies.liveGroupStore.activeSession == nil, let sessionID = self.recorder.recordingLiveGroupSessionID {
                Task {
                    await self.dependencies.liveGroupStore.restoreSession(
                        sessionID: sessionID, intent: self.activeIntent, snapshot: self.recorder.liveSnapshot
                    )
                }
            }
        }
        guard newPhase == .active, self.recorder.state == .active else { return }
        Task { await self.dependencies.musicStore.retryPendingWorkoutPlaybackIfNeeded() }
    }

    func handleLivePageChange(_ newPage: SessionPage) {
        guard self.showCamera else { return }
        self.preferredSessionPageRawValue = newPage.rawValue
        self.track(.init(.liveWorkoutPageSelected, properties: [
            .selectionType: .string(newPage.rawValue),
            .sourceType: .string("page_selection")
        ]))
    }

    func handlePlannedIntentChange(_ intent: SessionIntent?) {
        self.setup.applyWorkoutMusicSuggestion()
        self.launchCoordinator.prepare(intent: intent)
        self.sessionController.prepare(intent: intent)
    }

    func handleMusicConnectionChange(from oldState: MusicConnectionState, to newState: MusicConnectionState) {
        guard oldState == .connecting, newState != .connecting else { return }
        self.track(.init(.musicAuthorizationCompleted, properties: [
            .result: .string(newState == .connected ? "granted" : "not_granted")
        ]))
    }

    func handleLocationAuthorization(_ status: CLAuthorizationStatus) {
        let granted = status == .authorizedAlways || status == .authorizedWhenInUse
        if self.recorder.state != .idle, granted != self.isLocationPermissionGranted, !self.setup.isIndoorSession {
            self.track(.init(.activityLocationPermissionChanged, properties: [
                .result: .string(granted ? "restored" : "unavailable")
            ]))
        }
        self.isLocationPermissionGranted = granted
        if self.isLocationPermissionGranted, self.isLocationPermissionModalPresented {
            self.isLocationPermissionModalPresented = false
        }
        self.retryBlockedStartIfNeeded()
    }

    func importPreActivityPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        let account = ActivityAccountBoundary.current
        let importingSetup = setup
        Task {
            let photo = await ActivityPhotoImporter.importItem(item, downsample: false)
            // An old picker/import must never add its photo to a new account or launch.
            guard account == ActivityAccountBoundary.current, self.setup === importingSetup,
                  importingSetup.selectedPreActivityPhotoItem == item else { return }
            guard let photo else {
                ActivityDiagnosticLog.error(.persistence, "Pre-activity photo import failed: unavailable image")
                return
            }
            await MainActor.run {
                guard account == ActivityAccountBoundary.current, self.setup === importingSetup,
                      importingSetup.selectedPreActivityPhotoItem == item else { return }
                let metadata = PhotoMetadata(
                    takenAt: photo.takenAt ?? Date(),
                    paceAtShot: nil,
                    hrAtShot: nil,
                    distAtShot: 0,
                    coordinate: photo.coordinate,
                    captureContext: .preActivity,
                    isImported: true
                )
                self.replacePreActivityPhoto(with: photo.image, metadata: metadata)
                self.setup.selectedPreActivityPhotoItem = nil
            }
        }
    }

    func selectCuratedWorkout(_ workout: StandaloneWorkout) {
        let selectedRoute = self.setup.plannedIntent?.preparedRoute
        self.setup.curatedWorkoutIntent = workout.intent
        if let selectedRoute {
            self.setup.intentBeforeSelectedRoute = workout.intent
            self.setup.plannedIntent = self.setup.routeIntent(selectedRoute, appliedTo: workout.intent)
        } else {
            self.setup.plannedIntent = workout.intent
            self.setup.intentBeforeSelectedRoute = nil
            self.setup.selectedRouteDistanceMeters = nil
        }
        self.setup.selectedWorkoutChoice = .sport(workout.sport)
        self.setup.selectedGoalMode = .curated
        self.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("curated_workout"),
            .selectionType: .string(workout.sport.rawValue),
        ]))
    }

    func joinGroupFromInvite() {
        let invite = self.setup.groupInviteText
        self.setup.groupInviteText = ""
        self.track(.init(.groupRunJoinAttempted))
        Task {
            await self.dependencies.liveGroupStore.joinGroup(invite: invite)
            if self.dependencies.liveGroupStore.isSharing {
                self.track(.init(.groupRunJoined, properties: [
                    .participantCountBucket: .string(ProductAnalyticsBucket.count(self.dependencies.liveGroupStore.participants.count))
                ]))
            }
        }
    }
}
