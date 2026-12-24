import SwiftUI
import PhotosUI
import CoreLocation
import MapKit

extension ActivityFlowView {
    var activityFullscreenSurface: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()

            if let postSaveCelebrationActivity = model.review.postSaveCelebrationActivity {
                Group {
                    if let postSaveStretchContext = model.review.postSaveStretchContext {
                        PostWorkoutStretchView(
                            context: postSaveStretchContext,
                            activity: postSaveCelebrationActivity,
                            weeklyStreak: model.review.weeklyStreakCelebration,
                            onWeeklyStreakShown: trackWeeklyStreakCelebration,
                            voiceProfileID: model.dependencies.guideCatalog.selectedVoice.id,
                            weighInPrompt: model.review.weighInPrompt,
                            isCoachPresented: model.showsPostSaveCoach,
                            onExit: model.finishPostSaveStretch
                        )
                    } else {
                        PostSaveCelebrationView(
                            activity: postSaveCelebrationActivity,
                            weeklyStreak: model.review.weeklyStreakCelebration,
                            onWeeklyStreakShown: trackWeeklyStreakCelebration,
                            weighInPrompt: model.review.weighInPrompt,
                            isCoachPresented: model.showsPostSaveCoach,
                            onContinue: model.finishPostSaveCelebration
                        )
                    }
                }
                .zIndex(3)
                .overlay(alignment: .top) {
                    if let prompt = model.review.weighInPrompt { PostWorkoutWeighInToast(prompt: prompt) }
                }
                .onChange(of: confirmedAccountStreak, initial: true) { _, celebration in
                    model.review.confirmWeeklyStreakCelebration(celebration)
                }
                .onAppear {
                    guard model.review.lastPostSaveCelebrationExposureID != postSaveCelebrationActivity.id else { return }
                    model.review.lastPostSaveCelebrationExposureID = postSaveCelebrationActivity.id
                    model.track(.init(.featureExposed, properties: [
                        .feature: .string("activity_post_save_celebration"),
                        .sourceType: .string("saved_summary_v2")
                    ]))
                }
            }
            else if let pendingActivity = model.review.pendingActivity { postRunSummarySurface(pendingActivity).transition(postRunSummaryTransition).zIndex(1) }
            else {
                liveRecordingSurface
                    .transition(liveRunCompletionTransition)
                    .zIndex(0)
            }
        }
        .overlay(alignment: .topTrailing) {
            if model.review.postSaveCelebrationActivity != nil, model.postSaveCoachEvent != nil {
                Button(String(localized: "coach.continue")) { model.showsPostSaveCoach = true }
                    .padding(OutboundSpacing.standard).outboundTapTarget()
                    .background(.regularMaterial, in: Capsule()).padding()
            }
        }
        .fullScreenCover(isPresented: binding(\.showsPostSaveCoach)) {
            if let event = model.postSaveCoachEvent { GroupCoachView(eventID: event.id, title: event.title, entrySource: "post_save") }
        }
        .animation(model.activityCompletionAnimation, value: model.review.pendingActivity?.id)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
    }

    private var confirmedAccountStreak: WeeklyStreak.Celebration? {
        let store = model.dependencies.activityStore
        return model.review.accountStreakCandidate?.celebration(
            acceptance: store.latestRecordedActivityAcceptance,
            after: store.currentAccountStatistics,
            account: ActivityAccountBoundary.current,
            now: Date()
        )
    }

    private func trackWeeklyStreakCelebration() {
        guard model.review.markWeeklyStreakCelebrationShown() else { return }
        model.track(.init(.featureExposed, properties: [
            .feature: .string("weekly_streak"), .entrySource: .string("post_save"), .result: .string("celebrated")
        ]))
    }

    func postRunSummarySurface(_ activity: PendingFinishedActivity) -> some View {
        PostRunSummaryView(
            summary: activity.summary,
            indoorDraft: model.review.indoorDraft,
            indoorLocation: model.recorder.indoorWorkoutLocation,
            activityType: model.activeIntent?.resolvedActivityType ?? .running,
            weightKilograms: model.dependencies.onboardingStore.latestWeightKilograms,
            photos: activity.photos,
            reflection: activity.reflection,
            recognitionPreviews: activity.recognitionPreviews,
            guidanceReport: activity.guidanceReport,
            workoutID: (model.activeIntent ?? model.setup.plannedIntent)?.id ?? "freestyle-run",
            completedWorkoutContext: completedWorkoutContext,
            onGuidanceFeedback: model.handleGuidanceFeedback,
            onDiscardPrompted: {
                var properties = model.outcomeProperties(for: activity.summary)
                properties[.photoCountBucket] = .string(ProductAnalyticsBucket.count(activity.photos.count))
                model.track(.init(.activityDiscardPrompted, properties: properties))
            },
            onSave: { selectedPhotos, reflection, rating, quality, journal in
                await model.savePendingActivity(activity, photos: selectedPhotos, reflection: reflection,
                    sessionEffortRating: rating, completionQuality: quality, journal: journal)
            },
            onDiscard: model.discardPendingActivity
        )
    }

    private var completedWorkoutContext: CompletedWorkoutDisplayContext? {
        guard let intent = model.activeIntent ?? model.setup.plannedIntent,
              intent.preparedRoute == nil else { return nil }
        return intent.workoutReference?.performedWorkoutReference?.displayContext
    }

    var liveRunCompletionTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .scale(scale: 0.98).combined(with: .opacity)
    }

    var postRunSummaryTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .scale(scale: 1.02).combined(with: .opacity)
    }
}
