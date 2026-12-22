import Foundation
import Observation

struct PostWorkoutWeighInPeriod: Equatable {
    let day: WeighInDay
    let monday: WeighInDay
    let timeZone: TimeZone

    init(now: Date, timeZone: TimeZone) {
        let day = WeighInDay(now, in: timeZone)
        self.day = day
        self.monday = WeighInDay(day.monday)
        self.timeZone = timeZone
    }
}

/// All recap presentations write through the same main-actor preference boundary.
@MainActor struct PostWorkoutWeighInPolicy {
    let account: ActivityAccountContext
    var defaults: UserDefaults = .standard

    private var hiddenKey: String { "recap_weigh_in_hidden_v1.\(account.owner)" }
    private var lastWeekKey: String { "recap_weigh_in_last_week_v1.\(account.owner)" }

    func allowsPrompt(currentAccount: ActivityAccountContext) -> Bool {
        account.owner != "guest" && account == currentAccount && !defaults.bool(forKey: hiddenKey)
    }

    func canPresent(in period: PostWorkoutWeighInPeriod, currentAccount: ActivityAccountContext) -> Bool {
        guard allowsPrompt(currentAccount: currentAccount) else { return false }
        let lastWeek = defaults.string(forKey: lastWeekKey).flatMap(WeighInDay.init(label:))
        return lastWeek.map { $0 < period.monday } ?? true
    }

    func markPresented(in period: PostWorkoutWeighInPeriod, currentAccount: ActivityAccountContext) -> Bool {
        guard canPresent(in: period, currentAccount: currentAccount) else { return false }
        defaults.set(period.monday.label, forKey: lastWeekKey)
        return true
    }

    func permitsRecap(in period: PostWorkoutWeighInPeriod, presentedPeriod: PostWorkoutWeighInPeriod?,
                      currentAccount: ActivityAccountContext) -> Bool {
        if presentedPeriod == period { return allowsPrompt(currentAccount: currentAccount) }
        return canPresent(in: period, currentAccount: currentAccount)
    }

    func hide(currentAccount: ActivityAccountContext) {
        guard allowsPrompt(currentAccount: currentAccount) else { return }
        defaults.set(true, forKey: hiddenKey)
    }

    static func isEligible(motivation: RunnerPrimaryMotivation, confirmedNoEntry: Bool) -> Bool {
        motivation == .weightLoss && confirmedNoEntry
    }
}

/// One optional opportunity owned by the durable recap for the saved run.
@Observable @MainActor final class PostWorkoutWeighInPrompt {
    enum Event: String { case shown, opened, hidden }
    enum EditorFeedback: Equatable { case saved, deleted }

    let account: ActivityAccountContext
    private let policy: PostWorkoutWeighInPolicy
    private let store: WeighInStore
    private var eligiblePeriod: PostWorkoutWeighInPeriod?
    private var presentedPeriod: PostWorkoutWeighInPeriod?
    private var finished = false
    private(set) var editorFeedback: EditorFeedback?

    init?(account: ActivityAccountContext, type: ActivityType) {
        guard type == .running, account.owner != "guest", account == ActivityAccountBoundary.current else { return nil }
        self.account = account
        self.policy = PostWorkoutWeighInPolicy(account: account)
        self.store = WeighInStore.shared(for: account)
    }

    var needsCalendar: Bool {
        !finished && policy.allowsPrompt(currentAccount: ActivityAccountBoundary.current)
    }

    private var currentAccount: ActivityAccountContext { ActivityAccountBoundary.current }

    private func permitsRecap(in period: PostWorkoutWeighInPeriod) -> Bool {
        !finished && policy.permitsRecap(in: period, presentedPeriod: presentedPeriod, currentAccount: currentAccount)
    }

    func prepare(for period: PostWorkoutWeighInPeriod) async -> Date? {
        guard permitsRecap(in: period), !Task.isCancelled else { return nil }
        if eligiblePeriod == period, let expiry = store.confirmedEmptyDayExpiry(on: period.day) { return expiry }
        eligiblePeriod = nil

        do {
            let profile = try await store.inAccount { try await APIClient.shared.fetchTrainingProfile() }
            guard profile.primaryMotivation == .weightLoss,
                  permitsRecap(in: period) else { return nil }
            let confirmed = await store.confirmNoEntry(on: period.day)
            guard !Task.isCancelled,
                  PostWorkoutWeighInPolicy.isEligible(motivation: profile.primaryMotivation, confirmedNoEntry: confirmed),
                  permitsRecap(in: period),
                  PostWorkoutWeighInPeriod(now: Date(), timeZone: period.timeZone) == period,
                  let expiry = store.confirmedEmptyDayExpiry(on: period.day) else { return nil }
            eligiblePeriod = period
            return expiry
        } catch {
            guard currentAccount == account, !Task.isCancelled, !PrivateMeasurementDiagnostics.didCancel(error) else { return nil }
            PrivateMeasurementDiagnostics.failure("recap_weigh_in_eligibility", error)
            return nil
        }
    }

    func shouldShow(in period: PostWorkoutWeighInPeriod?) -> Bool {
        guard let period, eligiblePeriod == period, permitsRecap(in: period) else { return false }
        return store.confirmedEmptyDayExpiry(on: period.day) != nil
    }

    func markVisible(in period: PostWorkoutWeighInPeriod) -> Bool {
        guard shouldShow(in: period),
              PostWorkoutWeighInPeriod(now: Date(), timeZone: period.timeZone) == period,
              policy.markPresented(in: period, currentAccount: currentAccount) else { return false }
        presentedPeriod = period
        return true
    }

    func makeEditor(for period: PostWorkoutWeighInPeriod, unit: WeighInUnit) -> WeighInEditorModel? {
        guard shouldShow(in: period),
              PostWorkoutWeighInPeriod(now: Date(), timeZone: period.timeZone) == period else { return nil }
        return WeighInEditorModel(store: store, entry: nil, today: period.day, preferredUnit: unit)
    }

    func hide(in period: PostWorkoutWeighInPeriod) -> Bool {
        guard shouldShow(in: period) else { return false }
        policy.hide(currentAccount: currentAccount)
        finished = true
        return true
    }

    func didCompleteEditor(_ action: WeighInEditorModel.Action) {
        switch action {
        case .save, .saveWithoutPhoto:
            finished = true
            editorFeedback = .saved
        case .delete:
            eligiblePeriod = nil
            editorFeedback = .deleted
        case .reload:
            break
        }
    }

    func dismissToast() { editorFeedback = nil }
}
