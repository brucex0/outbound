import Combine
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// A presentation projection, not another writable plan or activity owner.
/// Broad store changes are reduced to selected values before notifying SwiftUI.
@MainActor
final class SelectedWorkoutObservation: ObservableObject {
    struct Identity: Hashable {
        let workoutID: String
        let accountOwner: String
        let accountEpoch: UInt64
        let planStore: ObjectIdentifier
        let activityStore: ObjectIdentifier

        @MainActor init(workoutID: String, plan: TrainingPlanStore, activities: ActivityStore) {
            self.workoutID = workoutID
            accountOwner = ActivityAccountBoundary.current.owner
            accountEpoch = ActivityAccountBoundary.current.epoch
            planStore = ObjectIdentifier(plan)
            activityStore = ObjectIdentifier(activities)
        }
    }

    struct Snapshot: Equatable {
        let workout: TrainingPlanWorkout
        let calendar: Calendar
        let account: ActivityAccountContext
        let linkedActivity: SavedActivity?
        let canLinkUnrecorded: Bool
        let isEligible: Bool
    }

    @Published private(set) var snapshot: Snapshot
    let initialAccount: ActivityAccountContext
    let trainingPlanStore: TrainingPlanStore
    let activityStore: ActivityStore
    private var initialWorkout: TrainingPlanWorkout
    private var subscription: AnyCancellable?
    private let now: () -> Date

    init(workout: TrainingPlanWorkout, trainingPlanStore: TrainingPlanStore, activityStore: ActivityStore,
         now: @escaping () -> Date = Date.init) {
        self.initialAccount = ActivityAccountBoundary.current
        self.initialWorkout = workout
        self.trainingPlanStore = trainingPlanStore
        self.activityStore = activityStore
        self.now = now
        snapshot = Self.project(workout, plan: trainingPlanStore, activities: activityStore, now: now())
        // ObservableObject emits before mutation. Sample on the main queue after
        // the synchronous authoritative mutation, then deduplicate by value.
        var changes = [trainingPlanStore.objectWillChange.eraseToAnyPublisher(),
                       activityStore.objectWillChange.eraseToAnyPublisher()]
        var timeChanges: [Notification.Name] = [.NSCalendarDayChanged]
        #if canImport(UIKit)
        timeChanges += [UIApplication.significantTimeChangeNotification, UIApplication.didBecomeActiveNotification]
        #endif
        // These retain the existing event-driven clock behavior. Device day
        // changes need not coincide with a different persisted account zone.
        changes += timeChanges.map { name in
            NotificationCenter.default.publisher(for: name).map { _ in () }.eraseToAnyPublisher()
        }
        subscription = Publishers.MergeMany(changes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
    }

    func updateFallback(_ workout: TrainingPlanWorkout) {
        initialWorkout = workout
        refresh()
    }

    private func refresh() {
        let next = Self.project(initialWorkout, plan: trainingPlanStore, activities: activityStore, now: now())
        guard next != snapshot else { return }
        snapshot = next
    }

    static func isEligible(_ workout: TrainingPlanWorkout, calendar: Calendar, now: Date = Date()) -> Bool {
        guard let date = workout.logicalScheduledDate else { return false }
        return date <= calendar.startOfDay(for: now)
            && (["planned", "missed"].contains(workout.status ?? "planned") || workout.completionMode?.hasPrefix("manual_") == true)
    }

    private static func project(_ initial: TrainingPlanWorkout, plan: TrainingPlanStore, activities: ActivityStore, now: Date) -> Snapshot {
        let workout = (plan.activePlan?.plannedSchedule ?? plan.currentWeek?.scheduledWorkouts ?? [])
            .first { $0.id == initial.id } ?? initial
        let linkedID = workout.status == "completed"
            ? plan.completedPlanActivities.first { $0.workoutID == workout.id }?.activityID : nil
        return Snapshot(workout: workout, calendar: plan.nutritionCalendar,
                        account: ActivityAccountBoundary.current,
                        linkedActivity: activities.activityAccountContext == ActivityAccountBoundary.current
                            ? linkedID.flatMap { id in activities.activities.first { $0.id == id } } : nil,
                        canLinkUnrecorded: canLinkUnrecordedWorkout(workout, store: plan, activities: activities),
                        isEligible: Self.isEligible(workout, calendar: plan.nutritionCalendar, now: now))
    }
}
