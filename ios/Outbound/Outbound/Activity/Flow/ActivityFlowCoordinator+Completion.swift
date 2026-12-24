import SwiftUI
import PhotosUI
import CoreLocation
import MapKit

extension ActivityFlowCoordinator {
    func savePendingActivity(
        _ activity: PendingFinishedActivity,
        photos: [(UIImage, PhotoMetadata)],
        reflection: FinishReflection,
        sessionEffortRating: Int?,
        completionQuality: String? = nil,
        journal: ActivityJournalEntry? = nil
    ) async -> Bool {
        guard self.review.pendingActivity?.id == activity.id else {
            ActivityDiagnosticLog.error(.persistence, "Post-run save rejected reason=pending_activity_changed")
            return false
        }
        guard self.sessionController.beginSaving() else {
            ActivityDiagnosticLog.error(.persistence, "Post-run save rejected reason=invalid_phase phase=\(String(describing: self.sessionController.phase))")
            return false
        }
        // Persist the best result already available; never wait for the network.
        let rawSummary = self.review.pendingActivity.flatMap {
            $0.id == activity.id ? $0.summary : nil
        } ?? activity.summary
        let correctedSummary = self.review.indoorDraft.effectiveSummary(rawSummary, type: self.activeIntent?.resolvedActivityType ?? .running)
        let resolvedActivity = PendingFinishedActivity(
            id: activity.id,
            summary: correctedSummary,
            photos: activity.photos,
            reflection: activity.reflection,
            recognitionPreviews: activity.recognitionPreviews,
            guidanceReport: activity.guidanceReport
        )
        let eligibility = ActivitySaveEligibility.evaluate(
            durationSecs: resolvedActivity.summary.durationSecs,
            distanceM: resolvedActivity.summary.distanceM
        )
        guard eligibility == .eligible else {
            ActivityDiagnosticLog.notice(
                .persistence,
                "Post-run save blocked eligibility=too_short duration=\(ActivityDiagnosticLog.durationBucket(seconds: resolvedActivity.summary.durationSecs)) distance=\(ActivityDiagnosticLog.distanceBucket(meters: resolvedActivity.summary.distanceM))"
            )
            self.sessionController.saveFailed()
            return false
        }

        let priorActivities = self.dependencies.activityStore.activities
        let activityStore = self.dependencies.activityStore
        let saveAccount = ActivityAccountBoundary.current
        let streakBaseline = activityStore.currentAccountStatistics
        let hasCompleteLocalStreakHistory = AuthStore.currentUserId == nil
            && activityStore.hasLoadedActivities && activityStore.activityAccountContext == saveAccount
        let previewProgress = self.dependencies.goalStore.previewProgress(with: resolvedActivity.summary, activities: priorActivities)
        let savedActivityType = self.activeIntent?.resolvedActivityType ?? .running
        let savedSport = SportType(activityType: savedActivityType)
        let effectiveRecognitions = self.recorder.isIndoor ? self.dependencies.recognitionStore.previewPostRunRecognition(
            summary: resolvedActivity.summary, activityType: savedActivityType,
            priorActivities: priorActivities, goalProgress: previewProgress
        ) : resolvedActivity.recognitionPreviews
        let watchEnergy = self.dependencies.phoneWorkoutCoordinator.finalMetrics?.activeEnergyKilocalories.map { Int($0.rounded()) }
        self.review.indoorDraft.measuredEnergy = watchEnergy ?? self.review.indoorDraft.measuredEnergy
        let energyKilocalories = self.recorder.isIndoor
            ? self.review.indoorDraft.energy(summary: resolvedActivity.summary, type: savedActivityType, weight: self.dependencies.onboardingStore.latestWeightKilograms)
            : WorkoutCalorieEstimator.estimate(for: resolvedActivity.summary, activityType: savedActivityType,
                weightKilograms: self.dependencies.onboardingStore.latestWeightKilograms).kilocalories
        let followedRoute = (self.recorder.isIndoor ? nil : self.activeIntent?.preparedRoute).map { route in
            FollowedRouteMetadata(
                route: route,
                finalProgress: resolvedActivity.summary.routeGuidance?.progressFraction ?? 0,
                arrived: resolvedActivity.summary.routeGuidance?.hasArrived ?? false
            )
        }

        ActivityDiagnosticLog.notice(
            .persistence,
            "Post-run save requested type=\(savedActivityType.rawValue) duration=\(ActivityDiagnosticLog.durationBucket(seconds: resolvedActivity.summary.durationSecs)) distance=\(ActivityDiagnosticLog.distanceBucket(meters: resolvedActivity.summary.distanceM)) photos=\(ActivityDiagnosticLog.countBucket(photos.count)) recovered=\(self.didRestoreSession)"
        )
        let savedActivity: SavedActivity
        do {
            savedActivity = try await self.dependencies.activityStore.save(
                summary: resolvedActivity.summary,
                photos: photos,
                activityType: savedActivityType,
                reflection: reflection,
                goal: self.activeIntent?.activityGoal,
                energyKilocalories: energyKilocalories,
                title: self.savedActivityTitle(for: savedActivityType, recordingOrigin: resolvedActivity.summary.sessionMetadata?.origin),
                source: .outboundRecorded,
                gear: savedActivityType == .running ? self.dependencies.gearStore.attachment(for: self.setup.selectedSessionShoe) : nil,
                manualEdits: self.recorder.isIndoor && !self.review.indoorDraft.corrections.editedFields.isEmpty
                    ? ActivityManualEdits(editedAt: Date(), editedFields: self.review.indoorDraft.corrections.editedFields) : nil,
                indoor: self.recorder.isIndoor ? ActivityIndoorMetadata(isIndoor: true,
                    mode: IndoorEquipmentType(activityType: savedActivityType)?.rawValue,
                    workoutLocation: self.recorder.indoorWorkoutLocation, correctedTotals: self.review.indoorDraft.corrections) : nil,
                heartRateZones: resolvedActivity.summary.heartRateZones,
                recordingSession: self.resolvedRecordingSession(for: resolvedActivity.summary),
                // The recording session owns attribution; unrelated Social state may change.
                activityEventID: self.activeIntent?.activityEvent?.id,
                followedRoute: followedRoute,
                recognitionBadgeIDs: effectiveRecognitions.map(\.badgeID),
                companionType: self.isCompanionContextEligible ? self.setup.companionType : nil,
                dogs: DogOutingSettings.load(owner: ActivityAccountBoundary.context.owner).primaryDog.map { [$0] } ?? [],
                sessionEffortRating: sessionEffortRating,
                performedWorkoutReference: self.activeIntent?.workoutReference?.performedWorkoutReference,
                plannedWorkoutCompletionQuality: completionQuality,
                equipmentPhoto: self.review.indoorDraft.equipmentPhoto.map {
                    (photo: $0, tryOnAcknowledgement: !self.dependencies.connectivityStore.isOffline)
                },
                journal: journal
            )
        } catch {
            ActivityDiagnosticLog.error(
                .persistence,
                "Post-run save failed error=\(ActivityDiagnosticLog.errorCategory(error))"
            )
            self.sessionController.saveFailed()
            return false
        }
        if savedActivity.sessionEffortRating != nil {
            self.track(.init(.featureExposed, properties: [.feature: .string("session_effort_saved")]))
        }
        if savedActivity.performedWorkoutReference != nil {
            self.track(.init(.featureExposed, properties: [.feature: .string("performed_workout_saved")]))
        }
        if DogOutings.isRecordedOuting(savedActivity) {
            DogOutingReminderScheduler.shared.reschedule(activities: self.dependencies.activityStore.activities,
                                                        allowScheduling: true)
        }
        AppReviewRequestPolicy.recordSuccessfulSave(id: savedActivity.id)
        ActivityDiagnosticLog.notice(.persistence, "Post-run save completed local_state=durable")
        var savedProperties = self.outcomeProperties(for: resolvedActivity.summary)
        savedProperties[.movingTimeMethod] = .string(self.recorder.isIndoor ? "indoor_active_duration" : "gps_observations_v2")
        savedProperties[.elapsedDurationBucket] = .string(ProductAnalyticsBucket.duration(seconds: max(resolvedActivity.summary.durationSecs, Int(resolvedActivity.summary.endedAt.timeIntervalSince(resolvedActivity.summary.startedAt)))))
        savedProperties[.activityType] = .string(savedActivityType.rawValue)
        savedProperties[.goalType] = .string(self.analyticsGoalType)
        savedProperties[.photoCountBucket] = .string(ProductAnalyticsBucket.count(photos.count))
        savedProperties[.musicEnabled] = .boolean(self.musicWasConfigured)
        savedProperties[.routeSelected] = .boolean(!self.recorder.isIndoor && self.activeIntent?.preparedRoute != nil)
        savedProperties[.shoeSelected] = .boolean(self.setup.selectedSessionShoe != nil)
        savedProperties[.groupRunEnabled] = .boolean(self.activityStartedWithGroupRun)
        savedProperties[.indoor] = .boolean(self.recorder.isIndoor)
        savedProperties[.dogCompanionEnabled] = .boolean(self.activeIntent?.resolvedActivityType.ineligibleForCompanion != true && self.setup.companionType != nil)
        self.track(.init(.activitySaved, properties: savedProperties))
        if let followedRoute {
            self.track(.init(.routeGuidanceCompleted, properties: [
                .sourceType: .string(followedRoute.source.rawValue),
                .direction: .string(followedRoute.direction.rawValue),
                .progressPercent: .integer(self.coarseRouteProgressPercent(followedRoute.finalProgress)),
                .result: .string(followedRoute.arrived ? "arrived" : "partial")
            ]))
        }
        _ = self.dependencies.socialStore.consumeRecordingActivityEventID()

        // Snapshot confirmation before clearing the completed coordinator below.
        // Ownership alone is not proof of a successful same-session Watch save.
        let watchSaveConfirmed = self.dependencies.phoneWorkoutCoordinator.hasConfirmedWatchHealthSave(for: savedActivity.recordingSession)
        Task {
            if watchSaveConfirmed {
                ActivityDiagnosticLog.notice(.healthKit, "Health workout write-back skipped result=watch_save_confirmed")
                self.track(.init(.healthWorkoutWriteBack, properties: [
                    .sourceType: .string("apple_watch"), .result: .string("skipped_confirmed_save")
                ]))
                return
            }
            do {
                try await HealthKitService().saveWorkout(
                    savedActivity,
                    sport: savedSport,
                    energyKilocalories: energyKilocalories.map(Double.init)
                )
                self.track(.init(.healthWorkoutWriteBack, properties: [
                    .sourceType: .string("iphone"), .result: .string("success")
                ]))
            } catch {
                let category = ActivityDiagnosticLog.errorCategory(error)
                ActivityDiagnosticLog.error(.healthKit, "Post-run Health workout write-back failed error=\(category)")
                self.track(.init(.healthWorkoutWriteBack, properties: [
                    .sourceType: .string("iphone"), .result: .string("failure"),
                    .errorCategory: .string(category)
                ]))
            }
        }

        // The existing activity outbox atomically reconciles the retained receipt on upload.
        // A separate best-effort completion would lose offline saves or duplicate their receipt.

        _ = self.dependencies.recognitionStore.recordSavedActivity(
            savedActivity,
            priorActivities: priorActivities,
            goalProgress: previewProgress
        )
        self.dependencies.goalStore.refresh(
            activities: self.dependencies.activityStore.activities,
            phase: DailyMotivationEngine.phase(for: self.dependencies.activityStore.activities)
        )
        if PostWorkoutStretchEligibility.isEligible(savedActivity.activityType), savedActivity.source.kind == .outbound {
            self.review.postSaveStretchContext = PostSavedStretchContext(activityType: savedActivity.activityType)
        }
        let completedEvent = (self.activeIntent ?? self.setup.plannedIntent)?.activityEvent
        self.postSaveCoachEvent = nil
        self.review.prepareWeeklyStreakRecap(
            account: saveAccount,
            saved: savedActivity,
            baseline: streakBaseline,
            priorLocalActivities: hasCompleteLocalStreakHistory ? priorActivities : nil,
            savedLocalActivities: activityStore.repositorySnapshot.activities
        )
        self.review.weighInPrompt = PostWorkoutWeighInPrompt(account: saveAccount, type: savedActivity.activityType)
        self.review.postSaveCelebrationActivity = savedActivity
        if let completedEvent, ["owner", "organizer"].contains(completedEvent.role) {
            let savedAccountID = AuthStore.currentUserId
            Task { @MainActor [weak self] in
                guard await GroupCoachStore.shared.authorizeContinuation(eventID: completedEvent.id),
                      let self, AuthStore.currentUserId == savedAccountID,
                      self.review.postSaveCelebrationActivity?.id == savedActivity.id,
                      GroupCoachStore.shared.snapshot?.activityEventId == completedEvent.id,
                      !GroupCoachStore.shared.terminal else { return }
                self.postSaveCoachEvent = completedEvent
            }
        }
        // The store owns enrichment after review is dismissed or the app is offline.
        Task { await self.dependencies.activityStore.correctElevationIfNeeded(for: savedActivity.id) }
        self.clearPending(recoveryReason: .saved)
        self.sessionController.completeSave(withPostSaveFlow: true)
        return true
    }

    func finishPostSaveCelebration() {
        self.postSaveCoachEvent = nil
        self.showsPostSaveCoach = false
        self.review.postSaveCelebrationActivity = nil
        self.review.clearWeeklyStreakRecap()
        self.review.postSaveStretchContext = nil
        self.sessionController.completeSave(withPostSaveFlow: false)
        self.host.onPostSaveCompleted?()
        self.host.onCloseRequest?(false)
    }

    func finishPostSaveStretch() {
        self.postSaveCoachEvent = nil
        self.showsPostSaveCoach = false
        self.review.postSaveStretchContext = nil
        self.review.postSaveCelebrationActivity = nil
        self.review.clearWeeklyStreakRecap()
        self.sessionController.completeSave(withPostSaveFlow: false)
        self.host.onPostSaveCompleted?()
        self.host.onCloseRequest?(false)
    }

    func discardPendingActivity() {
        if let pendingActivity = self.review.pendingActivity {
            WatchWorkoutImportSuppression.remember(self.resolvedRecordingSession(for: pendingActivity.summary))
            var properties = self.outcomeProperties(for: pendingActivity.summary)
            properties[.photoCountBucket] = .string(ProductAnalyticsBucket.count(pendingActivity.photos.count))
            self.track(.init(.activityDiscarded, properties: properties))
            ActivityDiagnosticLog.notice(
                .lifecycle,
                "Post-run activity discarded duration=\(ActivityDiagnosticLog.durationBucket(seconds: pendingActivity.summary.durationSecs)) distance=\(ActivityDiagnosticLog.distanceBucket(meters: pendingActivity.summary.distanceM))"
            )
        }
        let resolvesRecordingEvent = self.activeIntent?.activityEvent?.id == self.dependencies.socialStore.recordingActivityEventID
        let consumedActivityEventID = self.dependencies.socialStore.consumeRecordingActivityEventID()
        let activityEventID = resolvesRecordingEvent ? consumedActivityEventID : nil
        self.liveActivityManager.end()
        self.dependencies.liveShareStore.end()
        self.dependencies.liveGroupStore.finishActivity()
        self.clearPending(recoveryReason: .discarded)
        self.sessionController.reset()
        self.host.onCloseRequest?(false)
        if let activityEventID {
            Task {
                _ = await self.dependencies.socialStore.markActivityEventWithoutRecording(id: activityEventID)
            }
        }
    }

    func clearPending(recoveryReason: ActiveSessionClearReason) {
        let retainsPlannedCard = host.isEmbeddedInToday && recoveryReason == .saved && setup.selectedWorkoutChoice == .planned
        self.cancelStartCountdown(returnToSetup: true)
        self.review.elevationCorrectionTask?.cancel()
        self.review.elevationCorrectionTask = nil
        self.review.pendingActivity = nil
        self.live.isLiveWorkoutPanelExpanded = false
        self.live.capturedPhotos = []
        self.live.isCapturingSessionPhoto = false
        self.clearSessionRecoveryArtifacts(reason: recoveryReason)
        self.activeIntent = nil
        self.sessionController.reset()
        self.setup.plannedIntent = nil
        self.setup.curatedWorkoutIntent = nil
        self.setup.selectedWorkoutChoice = retainsPlannedCard ? .planned : .sport(.run)
        self.setup.manualActivityGoal = .freestyle
        self.didAutoStopAtGoal = false
        self.launchPreferenceStore.resetTransientSetup()
        self.setup.selectedGoalMode = retainsPlannedCard ? .planned : .freestyle
        self.setup.selectedSessionShoeID = nil
        self.setup.didApplyDefaultSessionShoe = false
        self.setup.isIndoorSession = false
        self.setup.companionType = nil
        self.activityStartedWithGroupRun = false
        self.setup.intentBeforeSelectedRoute = nil
        self.setup.selectedRouteDistanceMeters = nil
        self.setup.selectedGuidanceChallenge = .off
        self.dependencies.phoneWorkoutCoordinator.clearCompletedSession()
        self.recorder.clearCompletedSession()
        if !retainsPlannedCard {
            self.selectWorkoutChoice(.sport(self.launchPreferenceStore.lastManualSport ?? .run), trackChange: false)
        }
#if DEBUG
        self.routeTestMode = false
#endif
    }

    func clearSessionRecoveryArtifacts(reason: ActiveSessionClearReason) {
        pendingStartMarker?.clear()
        recorder.pendingStartMarker?.clear()
        ActiveSessionJournal.clear(reason: reason)
        let photosCleared = ActiveSessionPhotoJournal.clear()
        ActivityDiagnosticLog.notice(
            .recovery,
            "Recovery photo artifacts cleared reason=\(reason.rawValue) result=\(photosCleared ? "success" : "failure")"
        )
    }

    func resolvedRecordingSession(for summary: ActivitySummary) -> ActivityRecordingSessionMetadata? {
        let currentMetadata = self.dependencies.phoneWorkoutCoordinator.recordingMetadata()
        guard let metadata = summary.sessionMetadata else { return nil }
        // A newer Watch session must never supply ownership or save confirmation
        // for a previously completed phone recording.
        guard let currentMetadata, currentMetadata.sessionUUID == metadata.sessionUUID else {
            return metadata
        }
        return ActivityRecordingSessionMetadata(
            sessionUUID: metadata.sessionUUID,
            origin: currentMetadata.origin,
            recordingDevice: currentMetadata.recordingDevice,
            healthKitOwnership: currentMetadata.healthKitOwnership,
            healthKitWorkoutExternalReference: currentMetadata.healthKitWorkoutExternalReference
                ?? metadata.healthKitWorkoutExternalReference,
            preservesPhoneRoute: metadata.preservesPhoneRoute ?? currentMetadata.preservesPhoneRoute
        )
    }
}
