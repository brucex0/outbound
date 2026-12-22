import Combine
import SwiftUI
import PhotosUI

/// Presentation state for one retained activity flow; domain data stays in its existing stores.
@MainActor
final class ActivityReviewViewModel: ObservableObject {
    let indoorDraft = IndoorActivityDraft()
    var isIndoorSession = false
    @Published var pendingActivity: PendingFinishedActivity? = nil {
        didSet {
            if let pendingActivity { indoorDraft.configure(id: pendingActivity.id, summary: pendingActivity.summary, isIndoor: isIndoorSession) }
            else { indoorDraft.equipmentPhoto = nil }
        }
    }
    @Published var postSaveStretchContext: PostSavedStretchContext? = nil
    @Published var postSaveCelebrationActivity: SavedActivity? = nil {
        didSet { if postSaveCelebrationActivity == nil { weighInPrompt = nil } }
    }
    var weighInPrompt: PostWorkoutWeighInPrompt?
    @Published var lastPostSaveCelebrationExposureID: UUID? = nil
    @Published var elevationCorrectionTask: Task<ActivitySummary, Never>? = nil
    private(set) var accountStreakCandidate: WeeklyStreak.AccountCandidate?
    @Published private(set) var weeklyStreakCelebration: WeeklyStreak.Celebration?
    private var localStreakTask: Task<Void, Never>?
    private let streakPreferences = WeeklyStreakPresentationPreferences()
    private var streakOwner: ActivityAccountContext?
    private var didShowStreakCelebration = false

    func prepareWeeklyStreakRecap(
        account: ActivityAccountContext,
        saved: SavedActivity,
        baseline: AccountStatisticsSnapshot?,
        priorLocalActivities: [SavedActivity]?,
        savedLocalActivities: [SavedActivity]
    ) {
        clearWeeklyStreakRecap()
        guard account == ActivityAccountBoundary.current,
              let durableSave = savedLocalActivities.first(where: { $0.id == saved.id }),
              durableSave.source.kind == .outbound,
              durableSave.recordingSession?.sessionUUID == saved.recordingSession?.sessionUUID else { return }
        streakOwner = account
        // The manifest normalizes timestamp precision. Use the persisted row, as
        // the outbox does, both for date attribution and for matching its receipt.
        let candidate = WeeklyStreak.LocalActivity(durableSave)
        if let baseline {
            accountStreakCandidate = .init(saved: candidate, account: account, before: baseline, now: Date())
        } else if let priorLocalActivities {
            let before = priorLocalActivities.map(WeeklyStreak.LocalActivity.init)
            let after = savedLocalActivities.map(WeeklyStreak.LocalActivity.init)
            let calendar = PlanningCalendarContext.accountCalendar(timeZone: TimeZone.current.identifier)
            let now = Date()
            localStreakTask = Task { [weak self] in
                let calculation = Task.detached(priority: .utility) {
                    WeeklyStreak.localCelebration(saved: candidate, before: before, after: after, now: now, calendar: calendar)
                }
                let result = await withTaskCancellationHandler {
                    await calculation.value
                } onCancel: {
                    calculation.cancel()
                }
                guard let self, !Task.isCancelled, self.postSaveCelebrationActivity?.id == saved.id else { return }
                self.confirmWeeklyStreakCelebration(result)
            }
        }
    }

    func confirmWeeklyStreakCelebration(_ celebration: WeeklyStreak.Celebration?) {
        guard let celebration, weeklyStreakCelebration == nil,
              let streakOwner, streakOwner == ActivityAccountBoundary.current else { return }
        if let previous = streakPreferences.lastCelebratedWeek(owner: streakOwner.owner),
           previous >= celebration.weekStart { return }
        weeklyStreakCelebration = celebration
    }

    func markWeeklyStreakCelebrationShown() -> Bool {
        guard !didShowStreakCelebration, let celebration = weeklyStreakCelebration,
              let streakOwner, streakOwner == ActivityAccountBoundary.current else { return false }
        didShowStreakCelebration = true
        return streakPreferences.markCelebrationShown(celebration.weekStart, owner: streakOwner.owner)
    }

    func clearWeeklyStreakRecap() {
        localStreakTask?.cancel()
        localStreakTask = nil
        streakOwner = nil
        accountStreakCandidate = nil
        weeklyStreakCelebration = nil
        didShowStreakCelebration = false
    }
}
