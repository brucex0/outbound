import Testing
import Foundation
@testable import Outbound

struct PlanPausePresentationTests {
    @Test func pauseStartsOnAccountLocalDateAndDoesNotAutoResume() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: -8 * 3600)!
        let before = ISO8601DateFormatter().date(from: "2026-12-05T07:59:00Z")!
        let after = ISO8601DateFormatter().date(from: "2026-12-05T08:00:00Z")!
        let paused = PlanAvailabilityDTO(paused: true, pausedOn: "2026-12-05", reminderDate: "2026-12-05")
        #expect(!paused.isActivelyPaused(at: before, calendar: calendar))
        #expect(paused.isActivelyPaused(at: after, calendar: calendar))
        #expect(paused.isActivelyPaused(at: after.addingTimeInterval(86400), calendar: calendar))
    }

    @Test func unpausedAndUnavailableStatesDoNotShowPause() {
        let now = Date()
        let calendar = Calendar(identifier: .gregorian)
        for paused in [nil, false] as [Bool?] {
            let availability = PlanAvailabilityDTO(paused: paused, pausedOn: "2020-01-01",
                unavailableFrom: "2020-01-01", unavailableThrough: "2099-01-01", availableDays: [])
            #expect(!availability.isActivelyPaused(at: now, calendar: calendar))
            #expect(availability.advice(at: now, calendar: calendar) != nil)
        }
        #expect(PlanAvailabilityDTO(paused: true).isActivelyPaused(at: now, calendar: calendar))
    }
}

@MainActor
struct ScheduledPlanDayOffTests {
    @Test func scheduledRestIsDistinctFromPauseUnavailabilitySafetyAndRecovery() throws {
        #expect(try store().isScheduledPlanDayOff)
        #expect(try !store(availability: .init(paused: true, pausedOn: "2020-01-01")).isScheduledPlanDayOff)
        let unavailable = try store(availability: .init(unavailableFrom: "2020-01-01", unavailableThrough: "2099-01-01", availableDays: []))
        #expect(unavailable.isScheduledRestDay, "Launch blocking keeps the existing availability aggregate")
        #expect(!unavailable.isScheduledPlanDayOff)
        for reason in ["plan_paused", "temporarily_unavailable", "planned_workout_completed_today", "recovery_advised", "recovery_change_recommended"] {
            #expect(try !store(reasons: ["scheduled_rest_day", reason]).isScheduledPlanDayOff)
        }
        #expect(try !store(reasons: ["scheduled_rest_day"], safetyFlags: ["pain"]).isScheduledPlanDayOff)
        #expect(try store(reasons: ["scheduled_rest_day"]).isScheduledPlanDayOff)
        #expect(try !store(missingWeek: true).isScheduledPlanDayOff)
    }

    @Test func pausedPlanDoesNotBlockIndependentScheduledActivity() throws {
        let pausedStore = try store(availability: .init(paused: true, pausedOn: "2020-01-01"))
        var eventIntent = SessionIntent.freestyleRun
        eventIntent.activityEvent = ActivityEventLaunchContext(id: "scheduled-event", title: "Scheduled run",
            role: "participant", attendanceMode: nil, organizerName: "Organizer")
        #expect(pausedStore.shouldBlockPlannedLaunch)
        #expect(!pausedStore.shouldBlockPlannedLaunch(for: eventIntent))
        #expect(pausedStore.shouldBlockPlannedLaunch(for: .freestyleRun))
        #expect(pausedStore.shouldBlockPlannedLaunch(for: nil))
        #expect(pausedStore.isPlanActivelyPaused, "Independent recording must never resume the plan")

        let pairedPrescription = SessionIntent(id: "planned", sport: .run, title: "Planned run", detail: "",
            guideLine: "", startLabel: "Start", workoutReference: .init(source: "planned_workout", id: "workout", version: nil),
            activityEvent: eventIntent.activityEvent)
        #expect(pausedStore.shouldBlockPlannedLaunch(for: pairedPrescription),
                "Joining an event must not bypass restrictions on a personal prescription")
        let activeStore = try store(missingWeek: true)
        #expect(!activeStore.shouldBlockPlannedLaunch(for: pairedPrescription), "Ordinary active-plan launches stay available")
    }

    private func store(availability: PlanAvailabilityDTO? = nil, reasons: [String]? = nil,
                       safetyFlags: [String] = [], missingWeek: Bool = false) throws -> TrainingPlanStore {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let now = Date()
        let calendar = PlanningCalendarContext(policyVersion: "monday-v1", timeZone: "America/Los_Angeles", firstWeekday: 2,
            weekStart: now.addingTimeInterval(-86400), weekEnd: now.addingTimeInterval(86400),
            planStartDate: nil, planWeekIndex: 1, isPartialWeek: false)
        let plan = ActiveTrainingPlan(id: "rest-fixture", templateID: "fixture", focus: .consistency, sport: .run,
            titleKey: "training_plan.focus.base", subtitle: "", durationWeeks: 8, sessionsPerWeek: 3,
            targetWeeklyMinutes: 90, longSessionMinutes: 40, createdAt: now, calendar: calendar, availability: availability)
        let week = TrainingPlanWeekSnapshot(calendar: calendar,
            currentWeekIndex: 1, totalWeeks: 8, completedSessions: 0, targetSessions: 0, completedMinutes: 0,
            targetMinutes: 0, progressPercent: 0, summaryLine: "", guideLine: "", focus: "", weekSummary: "",
            scheduledWorkouts: [], notes: [])
        let suggestion = reasons.map { reasons in
            ActivitySuggestionResponse(status: "restRecommended", source: "plan", relationship: "rest", primary: nil,
                alternates: [], guideLine: "", planningStatus: "ready", generatedAt: ISO8601DateFormatter().string(from: now),
                validForDate: "2026-12-05", validUntil: ISO8601DateFormatter().string(from: now.addingTimeInterval(86400)),
                planVersionId: nil, planContext: nil,
                activityWatermark: .init(lastActivityId: nil, lastActivityStartedAt: nil),
                decision: .init(algorithmVersion: "fixture", reasons: reasons, safetyFlags: safetyFlags))
        }
        let state = TrainingPlanStateResponse(activePlan: plan, recommendations: [], currentWeek: missingWeek ? nil : week,
            todaySuggestion: nil, activitySuggestion: suggestion)
        defaults.set(AppLanguage.currentIdentifier, forKey: "training_plan_store_cache_locale_v1.guest")
        defaults.set(try JSONEncoder().encode(state), forKey: "training_plan_store_state_v3.guest")
        let store = TrainingPlanStore(defaults: defaults)
        #expect(store.activePlan != nil, "Fixture must load the authoritative guest plan cache")
        return store
    }
}
