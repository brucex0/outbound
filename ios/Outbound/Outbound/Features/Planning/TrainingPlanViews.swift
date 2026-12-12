import SwiftUI
import UIKit

private struct TrainingPlanWorkoutWeekGroup: Identifiable {
    let index: Int
    let title: String
    let workouts: [TrainingPlanWorkout]
    var id: Int { index }
}

struct TrainingPlanPickerView: View {
    @Environment(\.dismiss) private var dismiss

    let recommendations: [TrainingPlanRecommendation]
    let isRefreshing: Bool
    let loadFailed: Bool
    let onRetry: () -> Void
    let accentColor: Color
    let onBuildPlan: () -> Void
    let onSelectPlan: (TrainingPlanRecommendation) -> Void
    let onUsePlan: (TrainingPlanRecommendation) -> Void

    var showsDismissButton = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button(action: onBuildPlan) {
                    HStack(spacing: 14) {
                        Image(systemName: "sparkles").font(.title2.weight(.bold))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(String(localized: "plan_builder.build", defaultValue: "Build my plan")).font(.headline)
                            Text(String(localized: "plan_builder.build.detail", defaultValue: "Create a plan around your goals, activities, and week.")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(Color.primary)
                    .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)

                if loadFailed {
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        Text(String(localized: "plan_catalog.load_failed")).font(.subheadline).foregroundStyle(.secondary)
                        Button(String(localized: "Retry"), action: onRetry).buttonStyle(OutboundButtonStyle(.secondary))
                    }
                }
                if recommendations.isEmpty {
                    HStack(spacing: 10) {
                        if isRefreshing {
                            ProgressView()
                        }
                        Text(isRefreshing ? String(localized: "Loading plans...") : String(localized: "No alternate plans are available right now."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                } else if isRefreshing {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Refreshing plans")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(recommendations) { recommendation in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(recommendation.template.localizedTitle)
                            .font(.headline)

                        Text(recommendation.template.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 8) {
                            pill("\(recommendation.durationWeeks) weeks")
                            pill("\(recommendation.sessionsPerWeek)x / week")
                            pill("\(recommendation.targetWeeklyMinutes) min")
                        }

                        Label(recommendation.template.source?.name == "Plainstride plan standards" ? "Curated" : "Reviewed plan", systemImage: "checkmark.seal.fill")
                            .outboundTextStyle(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.primary)

                        if let openingWeek = recommendation.template.weeks.first {
                            Text(openingWeek.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text(recommendation.rationale)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 10) {
                            Button("Details") {
                                onSelectPlan(recommendation)
                            }
                            .buttonStyle(OutboundButtonStyle(.secondary))

                            Button("Use plan") {
                                onUsePlan(recommendation)
                            }
                            .buttonStyle(OutboundButtonStyle(.primary))
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            .padding()
        }
        .connectionsToolbar()
        .navigationTitle("More Plans")
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.systemBackground), in: Capsule())
    }
}
struct TrainingPlanRecommendationDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let recommendation: TrainingPlanRecommendation
    let accentColor: Color
    let onUsePlan: () -> Void
    let onMorePlans: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                statGrid
                section("Plan standard", text: planStandardText)
                section("Why this fits", text: recommendation.rationale)
                section("What to expect", text: recommendation.template.summary)
                section("Tradeoff", text: recommendation.tradeoff)
                highlightsSection
                weekPreviewSection
            }
            .padding()
        }
        .connectionsToolbar()
        .navigationTitle("Plan Details")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") {
                    dismiss()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                Button("More plans") {
                    dismiss()
                    onMorePlans()
                }
                .buttonStyle(OutboundButtonStyle(.secondary))

                Button("Use this plan") {
                    onUsePlan()
                }
                .buttonStyle(OutboundButtonStyle(.primary))
            }
            .font(.headline)
            .padding(.horizontal)
            .padding(.top, 10)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(recommendation.template.localizedTitle)
                .font(.system(.title2, design: .rounded).weight(.bold))
            Text(recommendation.template.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            detailStat("Length", value: "\(recommendation.durationWeeks) weeks")
            detailStat("Weekly rhythm", value: "\(recommendation.sessionsPerWeek)x sessions")
            detailStat("Target time", value: "\(recommendation.targetWeeklyMinutes) min")
            detailStat("Long day", value: "\(recommendation.longSessionMinutes) min")
        }
    }

    private func detailStat(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var highlightsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Plan shape")
                .font(.headline)
            ForEach(recommendation.template.highlights, id: \.self) { highlight in
                Label(highlight, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var weekPreviewSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Week Preview")
                .font(.headline)
            ForEach(recommendation.template.weeks.prefix(2)) { week in
                VStack(alignment: .leading, spacing: 8) {
                    Text("Week \(week.index): \(BuiltinWorkoutText.localized(week.focus))")
                        .font(.subheadline.weight(.semibold))
                    Text(week.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(week.workouts.filter { $0.durationSeconds > 0 }.prefix(3)) { workout in
                        workoutPreviewRow(workout)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private func workoutPreviewRow(_ workout: TrainingPlanWorkout) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(workout.dayLabel)
                .outboundTextStyle(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(Color.primary)
                .frame(width: 32, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(BuiltinWorkoutText.localized(workout.title))
                    .font(.subheadline.weight(.semibold))
                Text("\(workout.durationLabel) • \(workout.intervalEffortLabel ?? BuiltinWorkoutText.localized(workout.effortLabel))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var planStandardText: String {
        if recommendation.template.source?.name == "Plainstride plan standards" {
            return "Plainstride-authored and benchmarked against established road-running structure: mostly easy running, controlled quality, cutback weeks, and event-specific tapering."
        }
        return "Reviewed against Plainstride's guidance standards for safe progression, clear recovery, and practical workout purpose."
    }
}

struct ActiveTrainingPlanDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.outboundTheme) private var theme
    @Environment(\.analyticsManager) private var analytics
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences

    let activePlan: ActiveTrainingPlan
    let week: TrainingPlanWeekSnapshot
    let todaySuggestion: TodayTrainingSuggestion?
    let accentColor: Color
    var onChangePlan: (() -> Void)? = nil
    var onEndPlan: (() -> Void)? = nil
    var completedActivities: [TrainingPlanCompletedActivity] = []
    var benchmarkSaveOverride: ((RunningBenchmarkReport?) async throws -> Void)? = nil
    @State private var showsPastWeeks = false
    @State private var expandedScheduleWeeks: Set<Date> = []
    @State private var initializedScheduleDisclosurePlanID: String?
    @State private var showsPlanAdjustment = false
    @State private var adjustmentSaved = false

    var showsDismissButton = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                planHeading

                VStack(alignment: .leading, spacing: 12) {
                    Text(String(localized: "plan.details.your_scheduled_workouts", defaultValue: "Your schedule"))
                        .font(.headline)

                    if let completed = trainingPlanStore.completedPlannedWorkoutToday {
                        PlanCompletedActivityLink(workout: completed)
                    } else if let todaySuggestion, !scheduleWorkouts.contains(where: { $0.id == todaySuggestion.suggestedSession.plannedWorkoutID }) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(String(localized: "plan.details.today_recommendation", defaultValue: "Today's recommendation"))
                                .font(.subheadline.weight(.semibold))
                            Text(todaySuggestion.title)
                                .font(.subheadline.weight(.semibold))
                            Text(todaySuggestion.detail)
                                .outboundTextStyle(.body)
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.primary)
                            Text(todaySuggestion.guideLine)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 6)
                    }

                    if scheduleGroups.isEmpty {
                        Text(String(localized: "plan.details.no_scheduled_workouts", defaultValue: "No workouts are scheduled right now."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if !pastScheduleGroups.isEmpty {
                        DisclosureGroup(isExpanded: $showsPastWeeks) {
                            ForEach(pastScheduleGroups) { group in scheduleWeekView(group) }
                        } label: {
                            Text(String(localized: "plan.details.past_weeks", defaultValue: "Past weeks"))
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .frame(minHeight: 44, alignment: .leading)
                        }
                        .onChange(of: showsPastWeeks) { _, expanded in
                            Task { await analytics?.track(.init(.featureExposed, properties: [
                                .feature: .string("plan_past_weeks"), .result: .string(expanded ? "expanded" : "collapsed")
                            ])) }
                        }
                    }
                    ForEach(scheduleGroups.filter { !isPastScheduleGroup($0) }) { group in
                        scheduleWeekView(group)
                    }
                    ForEach(week.notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle.fill")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(18)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                if activePlan.raceGoal?.targetDate != nil, let roadmap = activePlan.roadmap {
                    compactPhaseSummary(roadmap)
                } else if activePlan.raceGoal?.targetDate != nil {
                    Text(String(localized: "plan.details.roadmap_syncing", defaultValue: "The training roadmap will appear when the latest plan details finish syncing."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "plan.details.what_comes_next", defaultValue: "What comes next"))
                            .font(.headline)
                        Text(activePlan.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(String(localized: "plan.details.rolling_outlook", defaultValue: "This is a rolling schedule based on your goal and recent training. New workouts appear as the plan updates."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(18)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                if let progress = activePlan.programmeProgress, progress.programme != nil || progress.requiresReview {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "plan.details.training_context", defaultValue: "Training context")).font(.headline)
                        RunningProgrammeProgressView(progress: progress)
                    }
                }
                if let benchmark = activePlan.runningBenchmark {
                    VStack(alignment: .leading, spacing: 8) {
                        RunningBenchmarkManagementRow(context: benchmark, saveOverride: benchmarkSaveOverride)
                    }
                }
            }
            .padding()
        }
        .connectionsToolbar()
        .navigationTitle("Plan Details")
        .sheet(isPresented: $showsPlanAdjustment) {
            PlanAdjustmentSheet(plan: activePlan) { adjustmentSaved = true }
        }
        .overlay(alignment: .top) {
            if adjustmentSaved { Text(planAdjustText("applied")).font(.subheadline).padding().background(.regularMaterial, in: Capsule()).padding().accessibilityAddTraits(.updatesFrequently) }
        }
        .task(id: adjustmentSaved) {
            guard adjustmentSaved else { return }
            do { try await Task.sleep(for: .seconds(4)); adjustmentSaved = false } catch { /* Dismissed toast. */ }
        }
        .onAppear(perform: initializeScheduleDisclosureIfNeeded)
        .onChange(of: activePlan.id) { _, _ in initializeScheduleDisclosureIfNeeded() }
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var planHeading: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(activePlan.localizedTitle).font(.system(.title2, design: .rounded).weight(.bold))
                if let goal = activePlan.raceGoal {
                    Text("·").foregroundStyle(.secondary)
                    Text(goalSummary(goal)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            TrainingPlanManagementActions(onChangePlan: onChangePlan, onEndPlan: onEndPlan, onAdjustPlan: { showsPlanAdjustment = true })
            if activePlan.availability?.paused == true {
                if let pauseSummary { Text(pauseSummary).font(.subheadline.weight(.semibold)) }
                Text(planAdjustText("pause_manage")).font(.footnote).foregroundStyle(.secondary)
            }
            if activePlan.raceGoal == nil {
                Text(String(format: String(localized: "plan.details.weekly_rhythm", defaultValue: "%d planned sessions each week"), activePlan.sessionsPerWeek))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let goal = activePlan.raceGoal {
                DisclosureGroup(String(localized: "plan.details.race_goal_details", defaultValue: "Race goal details")) {
                    RaceGoalCard(goal: goal)
                }
                .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var pauseSummary: String? {
        guard let start = activePlan.availability?.pausedOn else { return nil }
        let account = activePlan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar()
        let keyFormatter = DateFormatter(); keyFormatter.locale = Locale(identifier: "en_US_POSIX"); keyFormatter.calendar = account; keyFormatter.timeZone = account.timeZone; keyFormatter.dateFormat = "yyyy-MM-dd"
        let today = keyFormatter.string(from: Date())
        let logical = DateFormatter(); logical.locale = Locale(identifier: "en_US_POSIX"); logical.timeZone = TimeZone(secondsFromGMT: 0); logical.dateFormat = "yyyy-MM-dd"
        let dateFormatter = DateFormatter(); dateFormatter.locale = locale; dateFormatter.timeZone = logical.timeZone; dateFormatter.setLocalizedDateFormatFromTemplate("MMMddEEE")
        let label = logical.date(from: start).map { dateFormatter.string(from: $0) } ?? start
        return String(format: planAdjustText(start > today ? "pause_scheduled" : "paused_since"), label)
    }

    private func goalSummary(_ goal: SavedRaceGoal) -> String {
        guard let meters = goal.targetDistanceMeters else { return String(localized: "plan.details.race_goal", defaultValue: "Race goal") }
        return "\(measurementPreferences.unitSystem.distanceValue(meters: meters).formatted(.number.precision(.fractionLength(1)))) \(measurementPreferences.unitSystem.distanceUnit)"
    }

    private var scheduleWorkouts: [TrainingPlanWorkout] {
        activePlan.plannedSchedule ?? week.scheduledWorkouts
    }

    @ViewBuilder
    private func compactPhaseSummary(_ roadmap: RaceGoalRoadmap) -> some View {
        let calendar = activePlan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar()
        let todayKey = logicalDateKey(Date(), calendar: calendar)
        let displayedPhases = roadmap.phases.filter { String($0.endDate.prefix(10)) >= todayKey }
        if !displayedPhases.isEmpty {
            OutboundCard {
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(String(localized: "plan.details.training_phases", defaultValue: "Training phases"))
                        .font(.headline)
                    ForEach(displayedPhases, id: \.phase) { phase in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: String.LocalizationValue("today.race_goal." + phase.phase)))
                                .font(.subheadline.weight(phase.phase == roadmap.currentPhase ? .semibold : .regular))
                            Text(phaseDateRange(phase, calendar: calendar))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .onAppear {
                Task {
                    await analytics?.track(.init(.featureExposed, properties: [
                        .feature: .string("plan_phase_summary"),
                        .result: .string("shown")
                    ]))
                }
            }
        }
    }

    private func phaseDateRange(_ phase: RaceGoalRoadmap.Phase, calendar: Calendar) -> String {
        let startKey = String(phase.startDate.prefix(10))
        let endKey = String(phase.endDate.prefix(10))
        // Roadmap boundaries are logical account dates, not UTC instants or issued-workout coverage.
        guard let start = PlanningCalendarContext.logicalDate(startKey, calendar: calendar),
              let end = PlanningCalendarContext.logicalDate(endKey, calendar: calendar),
              logicalDateKey(start, calendar: calendar) == startKey,
              logicalDateKey(end, calendar: calendar) == endKey,
              start <= end else {
            print("[planning] phase_date_range_failed category=invalid_roadmap_dates")
            return String(localized: "plan.details.phase_dates_unavailable", defaultValue: "Dates unavailable")
        }
        if calendar.isDate(start, inSameDayAs: end) {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate("MMM d y")
            return formatter.string(from: start)
        }
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: start, to: end)
    }

    private func logicalDateKey(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    private var scheduleGroups: [TrainingPlanWorkoutWeekGroup] {
        let calendar = activePlan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar()
        let start = activePlan.calendar?.planStartDate.flatMap { PlanningCalendarContext.logicalDate($0, calendar: calendar) } ?? activePlan.createdAt
        let anchor = calendar.dateInterval(of: .weekOfYear, for: start)?.start ?? calendar.startOfDay(for: start)
        let dated = scheduleWorkouts.compactMap { workout -> (Int, Date, TrainingPlanWorkout)? in
            guard let date = workout.scheduledDateKey.flatMap({ PlanningCalendarContext.logicalDate($0, calendar: calendar) }) ?? workout.logicalScheduledDate,
                  let days = calendar.dateComponents([.day], from: anchor, to: calendar.startOfDay(for: date)).day else { return nil }
            return (max(0, days / 7), date, workout)
        }
        let grouped = Dictionary(grouping: dated, by: { $0.0 })
        var groups = grouped.keys.sorted().compactMap { index -> TrainingPlanWorkoutWeekGroup? in
            guard let start = calendar.date(byAdding: .day, value: index * 7, to: anchor),
                  let end = calendar.date(byAdding: .day, value: 6, to: start),
                  let entries = grouped[index]?.map(\.2) else { return nil }
            let format = String(localized: "plan.details.workout_week", defaultValue: "Week %1$d · %2$@–%3$@")
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate("MMM d")
            let title = String(format: format, index + 1,
                               formatter.string(from: start), formatter.string(from: end))
            return TrainingPlanWorkoutWeekGroup(index: index, title: title, workouts: entries.sorted {
                let left = $0.scheduledDateKey.flatMap { PlanningCalendarContext.logicalDate($0, calendar: calendar) } ?? $0.logicalScheduledDate ?? .distantPast
                let right = $1.scheduledDateKey.flatMap { PlanningCalendarContext.logicalDate($0, calendar: calendar) } ?? $1.logicalScheduledDate ?? .distantPast
                return left < right
            })
        }
        let undated = scheduleWorkouts.filter { $0.scheduledDateKey == nil && $0.logicalScheduledDate == nil }
        if !undated.isEmpty {
            groups.append(TrainingPlanWorkoutWeekGroup(
                index: Int.min,
                title: String(localized: "plan.details.undated_workouts", defaultValue: "Saved workouts · dates unavailable"),
                workouts: undated
            ))
        }
        return groups
    }

    private var pastScheduleGroups: [TrainingPlanWorkoutWeekGroup] { scheduleGroups.filter(isPastScheduleGroup) }

    private func isPastScheduleGroup(_ group: TrainingPlanWorkoutWeekGroup) -> Bool {
        group.index != Int.min && scheduleWeekMonday(for: group.index) < currentAccountWeekMonday
    }

    private var currentAccountWeekMonday: Date {
        let calendar = activePlan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar()
        let today = calendar.startOfDay(for: Date())
        return calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
    }

    private func scheduleWeekMonday(for index: Int) -> Date {
        let calendar = activePlan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar()
        let start = activePlan.calendar?.planStartDate.flatMap { PlanningCalendarContext.logicalDate($0, calendar: calendar) } ?? activePlan.createdAt
        let anchor = calendar.dateInterval(of: .weekOfYear, for: start)?.start ?? calendar.startOfDay(for: start)
        return calendar.date(byAdding: .day, value: index * 7, to: anchor) ?? anchor
    }

    private func calendarDatesEqual(_ lhs: Date, _ rhs: Date) -> Bool {
        let calendar = activePlan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar()
        return calendar.isDate(lhs, inSameDayAs: rhs)
    }

    private func initializeScheduleDisclosureIfNeeded() {
        guard initializedScheduleDisclosurePlanID != activePlan.id else { return }
        expandedScheduleWeeks = [currentAccountWeekMonday]
        initializedScheduleDisclosurePlanID = activePlan.id
    }

    @ViewBuilder
    private func scheduleWeekView(_ group: TrainingPlanWorkoutWeekGroup) -> some View {
        if group.index == Int.min {
            VStack(alignment: .leading, spacing: 8) {
                Text(group.title).font(.headline).foregroundStyle(.primary)
                scheduleWorkoutRows(group.workouts)
            }
            .padding(.top, 6)
        } else {
            let weekMonday = scheduleWeekMonday(for: group.index)
            let expanded = expandedScheduleWeeks.contains(where: { calendarDatesEqual($0, weekMonday) })
            let isCurrentWeek = calendarDatesEqual(weekMonday, currentAccountWeekMonday)
            let thisWeekLabel = String(localized: "plan.details.this_week", defaultValue: "This week")
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    if expanded { expandedScheduleWeeks = expandedScheduleWeeks.filter { !calendarDatesEqual($0, weekMonday) } }
                    else { expandedScheduleWeeks.insert(weekMonday) }
                    Task { await analytics?.track(.init(.featureExposed, properties: [
                        .feature: .string("plan_schedule_week_toggled"),
                        .result: .string(expanded ? "collapsed" : "expanded"),
                    ])) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.title).font(.headline).foregroundStyle(.primary)
                            if isCurrentWeek {
                                HStack(spacing: 6) {
                                    Circle().fill(theme.accentColor).frame(width: 6, height: 6)
                                    Text(thisWeekLabel).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                }
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCurrentWeek ? "\(group.title), \(thisWeekLabel)" : group.title)
                .accessibilityValue(expanded ? String(localized: "plan.details.week_expanded", defaultValue: "Expanded") : String(localized: "plan.details.week_collapsed", defaultValue: "Collapsed"))
                .accessibilityHint(String(localized: "plan.details.week_toggle_hint", defaultValue: "Shows or hides this week's workouts"))
                Text(completedSummary(for: group.workouts))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if expanded { scheduleWorkoutRows(group.workouts) }
            }
            .padding(.top, 6)
        }
    }

    private func completedSummary(for workouts: [TrainingPlanWorkout]) -> String {
        let completedIDs = Set(workouts.filter { $0.status == "completed" }.map(\.id))
        var seen = Set<UUID>()
        let activities = completedActivities.filter { completedIDs.contains($0.workoutID) && seen.insert($0.activityID).inserted }
        guard Set(activities.map(\.workoutID)) == completedIDs,
              activities.allSatisfy({ $0.durationSeconds >= 0 && $0.distanceMeters.isFinite && $0.distanceMeters >= 0 }) else {
            return String(localized: "plan.details.completed_totals_unavailable", defaultValue: "Completed totals unavailable")
        }
        let seconds = activities.reduce(0) { $0 + $1.durationSeconds }
        let duration = String(format: String(localized: "plan.details.completed_time", defaultValue: "%1$dm %2$ds"),
                              seconds / 60, seconds % 60)
        let meters = activities.reduce(0) { $0 + $1.distanceMeters }
        let units = measurementPreferences.unitSystem
        let distance = "\(units.distanceValue(meters: meters).formatted(.number.precision(.fractionLength(1)))) \(units.distanceUnit)"
        return String(format: String(localized: "plan.details.completed_totals", defaultValue: "Completed · %1$@ · %2$@"), duration, distance)
    }

    @ViewBuilder
    private func scheduleWorkoutRows(_ workouts: [TrainingPlanWorkout]) -> some View {
        ForEach(groupedByDay(workouts)) { day in
            ForEach(day.primaryWorkouts) { primary in
                scheduledWorkoutRow(primary, mobility: primary.id == day.primaryWorkouts.first?.id ? day.mobility : [])
            }
            ForEach(day.standalone) { workout in scheduledWorkoutRow(workout) }
        }
    }

    @ViewBuilder
    private func scheduledWorkoutRow(_ workout: TrainingPlanWorkout, mobility: [TrainingPlanWorkout] = []) -> some View {
        let effectiveWorkout = todaySuggestion?.suggestedSession.plannedWorkoutID == workout.id ? todaySuggestion?.workout : nil
        let displayWorkout = effectiveWorkout ?? workout
        let scheduledGoal = displayWorkout.targetCalories.map {
            String(format: String(localized: "activity.goal.calories.format", defaultValue: "%d kcal"), locale: .autoupdatingCurrent, $0)
        } ?? displayWorkout.distanceLabel

        NavigationLink {
            ScheduledPlanWorkoutDetailView(
                initialWorkout: workout,
                displayWorkout: displayWorkout,
                todaySuggestion: effectiveWorkout == nil ? nil : todaySuggestion,
                mobility: mobility,
                accentColor: accentColor
            )
        } label: {
            HStack(alignment: .center, spacing: 12) {
                dateTile(workout)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(BuiltinWorkoutText.localized(displayWorkout.title))
                            .font(.title3.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        statusIcon(for: workout)
                    }
                    Text(brief(goal: scheduledGoal, duration: displayWorkout.durationLabel,
                               effort: BuiltinWorkoutText.localized(displayWorkout.effortLabel)))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if workout.isOptional {
                        Text(String(localized: "plan.details.optional", defaultValue: "Optional"))
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "plan.details.workout.open_hint", defaultValue: "Opens workout details"))
        .padding(.vertical, 8)
    }

    @ViewBuilder private func dateTile(_ workout: TrainingPlanWorkout) -> some View {
        if let date = workout.logicalScheduledDate {
            VStack(spacing: 1) {
                Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.subheadline.weight(.semibold))
                Text(date.formatted(.dateTime.day())).font(.title2.weight(.bold))
            }
            .frame(width: 54)
            .frame(minHeight: 60)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        } else {
            VStack(spacing: 3) {
                Image(systemName: "calendar")
                Text(BuiltinWorkoutText.localized(workout.dayLabel)).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 54)
            .frame(minHeight: 60)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func statusIcon(for workout: TrainingPlanWorkout) -> some View {
        if workout.status == "completed" {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(accentColor).accessibilityLabel(String(localized: "plan.details.status.completed", defaultValue: "Completed"))
        } else if let status = workout.status, status != "planned" {
            Image(systemName: status == "skipped" || status == "missed" ? "minus.circle" : "clock.badge.exclamationmark")
                .foregroundStyle(.secondary).accessibilityLabel(workoutStatusLabel(status))
        }
    }

    private func brief(goal: String?, duration: String?, effort: String?) -> String {
        return [goal, duration, effort].compactMap { $0 }.joined(separator: " · ")
    }

    private func isMobility(_ workout: TrainingPlanWorkout) -> Bool {
        workout.modality == "mobility" || workout.stimulus == "mobility"
    }

    private struct DayWorkouts: Identifiable {
        let dayKey: String
        let primaryWorkouts: [TrainingPlanWorkout]
        let mobility: [TrainingPlanWorkout]
        let standalone: [TrainingPlanWorkout]
        var id: String { dayKey }
    }

    private func groupedByDay(_ workouts: [TrainingPlanWorkout]) -> [DayWorkouts] {
        let calendar = PlanningCalendarContext.accountCalendar()
        let groups = Dictionary(grouping: workouts, by: { workout in
            workout.logicalScheduledDate.map { calendar.startOfDay(for: $0).formatted(.iso8601.year().month().day().dateSeparator(.dash)) } ?? "undated-\(workout.id)"
        })
        return groups.keys.sorted().compactMap { key in
            guard let rows = groups[key] else { return nil }
            let mobility = rows.filter { $0.isOptional && isMobility($0) }
            let primary = rows.filter { !($0.isOptional && isMobility($0)) }
            let standalone = primary.isEmpty ? mobility : []
            let ordered = primary.sorted { ($0.logicalScheduledDate ?? .distantPast) < ($1.logicalScheduledDate ?? .distantPast) }
            return DayWorkouts(dayKey: key, primaryWorkouts: ordered, mobility: mobility, standalone: standalone)
        }
    }

}

private func workoutStatusLabel(_ status: String) -> String {
    switch status {
    case "sync_conflict": return String(localized: "plan.details.status.sync_conflict", defaultValue: "Saved · plan sync needs attention")
    case "pending_sync": return String(localized: "plan.details.status.pending_sync", defaultValue: "Saved on this device · pending sync")
    case "completed": return String(localized: "plan.details.status.completed", defaultValue: "Completed")
    case "skipped": return String(localized: "plan.details.status.skipped", defaultValue: "Skipped")
    case "missed": return String(localized: "plan.details.status.missed", defaultValue: "Missed")
    default: return String(localized: "plan.details.status.scheduled", defaultValue: "Scheduled")
    }
}

struct PlanCompletedActivityLink: View {
    enum Content: Equatable {
        case all
        case activityAction
        case unavailableStatus
        case todayFooter
    }

    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    @Environment(\.analyticsManager) private var analytics
    let workout: TrainingPlanWorkout
    var showsHeading = true
    var content: Content = .all
    var onLinkSaved: (() -> Void)? = nil

    private var activity: SavedActivity? {
        guard let id = trainingPlanStore.completedPlanActivities.first(where: { $0.workoutID == workout.id })?.activityID else { return nil }
        return activityStore.activities.first { $0.id == id }
    }

    @ViewBuilder
    var body: some View {
        switch content {
        case .all:
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                if showsHeading { Text(String(localized: "plan.workout.complete", defaultValue: "Planned workout complete")).font(.headline) }
                activityAction
                unavailableStatus
            }
        case .activityAction:
            activityAction
        case .unavailableStatus:
            unavailableStatus
        case .todayFooter:
            if activity != nil {
                activityAction
            } else if canLinkUnrecordedWorkout(workout, store: trainingPlanStore, activities: activityStore) {
                PlannedWorkoutCompletionControls(workout: workout, presentation: .todayFooter, onSuccess: onLinkSaved)
            } else {
                // A canonical association may arrive before its local activity.
                // Never offer a replacement link just because hydration is pending.
                Button { } label: {
                    Text(String(localized: "today.workout.view_activity", defaultValue: "View activity"))
                }
                .outboundSecondaryActionStyle(.cardText)
                .disabled(true)
                .accessibilityLabel(String(localized: "plan.workout.view_activity.accessibility", defaultValue: "View completed activity"))
                .accessibilityHint(String(localized: "plan.workout.activity_unavailable", defaultValue: "The linked activity is not available on this device yet."))
            }
        }
    }

    @ViewBuilder
    private var activityAction: some View {
        if let activity {
            NavigationLink {
                ActivityDetailView(activity: activity)
            } label: {
                if content == .todayFooter {
                    Text(String(localized: "today.workout.view_activity", defaultValue: "View activity"))
                } else {
                    Label(String(localized: "plan.workout.view_activity", defaultValue: "View"), systemImage: "checkmark.circle.fill")
                }
            }
            .outboundSecondaryActionStyle(content == .todayFooter ? .cardText : .bordered)
            .accessibilityLabel(String(localized: "plan.workout.view_activity.accessibility", defaultValue: "View completed activity"))
            .simultaneousGesture(TapGesture().onEnded {
                Task {
                    var properties: [ProductPropertyKey: AnalyticsValue] = [.feature: .string("plan_completed_activity"), .result: .string("opened")]
                    if content == .todayFooter { properties[.entrySource] = .string("today_complete_footer") }
                    await analytics?.track(.init(.featureExposed, properties: properties))
                }
            })
        }
    }

    @ViewBuilder
    private var unavailableStatus: some View {
        if activity == nil {
            if workout.completionMode == "manual_unrecorded" {
                Text(manualCompletionText("unrecorded")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(String(localized: "plan.workout.activity_unavailable", defaultValue: "The linked activity is not available on this device yet."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ScheduledPlanWorkoutDetailView: View {
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    let initialWorkout: TrainingPlanWorkout
    let displayWorkout: TrainingPlanWorkout
    let todaySuggestion: TodayTrainingSuggestion?
    let mobility: [TrainingPlanWorkout]
    let accentColor: Color

    var body: some View {
        ScheduledPlanWorkoutDetailContent(initialWorkout: initialWorkout, displayWorkout: displayWorkout,
            todaySuggestion: todaySuggestion, mobility: mobility, accentColor: accentColor,
            trainingPlanStore: trainingPlanStore, activityStore: activityStore)
            .equatable()
            .id(SelectedWorkoutObservation.Identity(workoutID: initialWorkout.id,
                plan: trainingPlanStore, activities: activityStore))
    }
}

/// The parent Plan screen may refresh; unchanged destination inputs do not
/// invalidate the selected workout presentation or its native completion menu.
private struct ScheduledPlanWorkoutDetailContent: View, Equatable {
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @StateObject private var observation: SelectedWorkoutObservation
    @State private var trackedOpen = false
    @State private var completionFeedback: CompletionFeedback?

    private struct CompletionFeedback: Identifiable {
        let id = UUID()
        let message: String
    }

    let initialWorkout: TrainingPlanWorkout
    let displayWorkout: TrainingPlanWorkout
    let todaySuggestion: TodayTrainingSuggestion?
    let mobility: [TrainingPlanWorkout]
    let accentColor: Color
    let trainingPlanStore: TrainingPlanStore
    let activityStore: ActivityStore
    private var workout: TrainingPlanWorkout { observation.snapshot.workout }

    init(initialWorkout: TrainingPlanWorkout, displayWorkout: TrainingPlanWorkout,
         todaySuggestion: TodayTrainingSuggestion?, mobility: [TrainingPlanWorkout], accentColor: Color,
         trainingPlanStore: TrainingPlanStore, activityStore: ActivityStore) {
        self.initialWorkout = initialWorkout
        self.displayWorkout = displayWorkout
        self.todaySuggestion = todaySuggestion
        self.mobility = mobility
        self.accentColor = accentColor
        self.trainingPlanStore = trainingPlanStore
        self.activityStore = activityStore
        _observation = StateObject(wrappedValue: SelectedWorkoutObservation(workout: initialWorkout,
            trainingPlanStore: trainingPlanStore, activityStore: activityStore))
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.initialWorkout == rhs.initialWorkout && lhs.displayWorkout == rhs.displayWorkout
            && lhs.todaySuggestion == rhs.todaySuggestion && lhs.mobility == rhs.mobility
            && lhs.accentColor == rhs.accentColor
            && lhs.trainingPlanStore === rhs.trainingPlanStore && lhs.activityStore === rhs.activityStore
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Text(BuiltinWorkoutText.localized(displayWorkout.title))
                            .font(.title.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        completionIcon(for: workout)
                    }
                    Text(workout.logicalScheduledDate?.formatted(date: .complete, time: .omitted)
                         ?? BuiltinWorkoutText.localized(workout.dayLabel))
                        .font(.body)
                        .foregroundStyle(.secondary)
                    Text(targetLine(for: displayWorkout))
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if workout.isOptional {
                        Text(String(localized: "plan.details.optional", defaultValue: "Optional"))
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    if let status = workout.status, status != "planned", status != "completed" {
                        Text(workoutStatusLabel(status))
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }

                SelectedWorkoutCompletionControls(observation: observation, workout: workout, presentation: .workoutDetail, onFeedback: { message in
                    completionFeedback = CompletionFeedback(message: message)
                })
                if (workout.status == nil || workout.status == "planned"), workout.modality == "run",
                   displayWorkout == initialWorkout, workout == initialWorkout {
                    GarminExportButton(kind: "workout", sourceID: workout.id) { completionFeedback = CompletionFeedback(message: $0) }
                }
                NutritionBetaEntry(context: .scheduled(workout, display: displayWorkout, calendar: observation.snapshot.calendar))

                if let todaySuggestion {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(todaySuggestion.detail)
                            .outboundTextStyle(.body)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.primary)
                        Text(todaySuggestion.guideLine)
                            .font(.body)
                            .foregroundStyle(.secondary)
                        if let adjustment = todaySuggestion.adjustmentLine {
                            Label(adjustment, systemImage: "heart.text.square.fill")
                                .outboundTextStyle(.body)
                                .foregroundStyle(Color.primary)
                        }
                    }
                }
                if !displayWorkout.summary.isEmpty,
                   displayWorkout.summary != todaySuggestion?.detail,
                   displayWorkout.summary != todaySuggestion?.guideLine {
                    Text(displayWorkout.summary)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }

                if !displayWorkout.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(String(localized: "plan.details.workout_phases", defaultValue: "Workout phases"))
                            .font(.title2.weight(.semibold))
                        if displayWorkout.steps.contains(where: { $0.rpeMin != nil && $0.rpeMax != nil }) {
                            Text(String(localized: "plan.details.effort_scale", defaultValue: "Effort is how hard it feels on a 1–10 scale."))
                                .font(.body)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(displayWorkout.steps) { step in
                            phaseCard(step)
                        }
                    }
                }

                if !mobility.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(String(localized: "plan.details.optional_mobility", defaultValue: "Optional mobility"))
                            .font(.title2.weight(.semibold))
                        ForEach(mobility) { support in
                            mobilityCard(support)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .connectionsToolbar()
        .navigationTitle(String(localized: "plan.details.workout_detail", defaultValue: "Workout"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            if let completionFeedback {
                Text(completionFeedback.message)
                    .outboundTextStyle(.supporting)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(OutboundSpacing.standard)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.horizontal, OutboundSpacing.screen)
                    .padding(.bottom, OutboundSpacing.standard)
                    .accessibilityAddTraits(.updatesFrequently)
                    .allowsHitTesting(false)
            }
        }
        .task(id: completionFeedback?.id) {
            guard let completionFeedback else { return }
            UIAccessibility.post(notification: .announcement, argument: completionFeedback.message)
            do {
                try await Task.sleep(for: .seconds(4))
                self.completionFeedback = nil
            } catch { /* Feedback replaced or screen dismissed. */ }
        }
        .onChange(of: initialWorkout) { _, workout in observation.updateFallback(workout) }
        .onAppear {
            guard !trackedOpen else { return }
            trackedOpen = true
            Task {
                await analyticsManager?.track(.init(.featureExposed, properties: [
                    .feature: .string("plan_workout_details"),
                    .result: .string("opened"),
                ]))
            }
        }
    }

    private func targetLine(for workout: TrainingPlanWorkout) -> String {
        let goal = workout.targetCalories.map {
            String(format: String(localized: "activity.goal.calories.format", defaultValue: "%d kcal"), locale: .autoupdatingCurrent, $0)
        } ?? workout.distanceLabel
        return [goal, workout.durationLabel, BuiltinWorkoutText.localized(workout.effortLabel)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private func phaseCard(_ step: TrainingPlanWorkoutStep) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(BuiltinWorkoutText.localized(step.label))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(step.durationLabel)
                    .font(.body.weight(.semibold))
            }
            if let detail = step.detail, !detail.isEmpty {
                Text(BuiltinWorkoutText.localized(detail))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let pace = step.estimatedPace?.rangeLabel(units: measurementPreferences.unitSystem) {
                Text(pace).font(.body).foregroundStyle(.secondary)
            }
            if let effort = effortLabel(for: step) {
                Text(effort).font(.body).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func mobilityCard(_ support: TrainingPlanWorkout) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(BuiltinWorkoutText.localized(support.title))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                completionIcon(for: support)
            }
            Text([String(localized: "plan.details.optional", defaultValue: "Optional"), support.durationLabel].joined(separator: " · "))
                .font(.body)
                .foregroundStyle(.secondary)
            if let status = support.status, status != "planned", status != "completed" {
                Text(workoutStatusLabel(status)).font(.body).foregroundStyle(.secondary)
            }
            if !support.summary.isEmpty {
                Text(support.summary).font(.body).foregroundStyle(.secondary)
            }
            ForEach(support.steps) { step in
                Text("\(BuiltinWorkoutText.localized(step.label)) · \(step.durationLabel)")
                    .font(.body.weight(.semibold))
                if let detail = step.detail, !detail.isEmpty {
                    Text(BuiltinWorkoutText.localized(detail)).font(.body).foregroundStyle(.secondary)
                }
                if let pace = step.estimatedPace?.rangeLabel(units: measurementPreferences.unitSystem) {
                    Text(pace).font(.body).foregroundStyle(.secondary)
                }
                if let effort = effortLabel(for: step) {
                    Text(effort).font(.body).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func effortLabel(for step: TrainingPlanWorkoutStep) -> String? {
        guard let minimum = step.rpeMin, let maximum = step.rpeMax else { return nil }
        if maximum <= 3 {
            return String(format: String(localized: "plan.details.effort_very_easy_range", defaultValue: "Effort %1$d–%2$d/10 · Very easy, comfortable conversation"), minimum, maximum)
        }
        return String(format: String(localized: "plan.details.effort_range_of_ten", defaultValue: "Effort %1$d–%2$d/10"), minimum, maximum)
    }

    @ViewBuilder
    private func completionIcon(for workout: TrainingPlanWorkout) -> some View {
        if workout.status == "completed" {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(accentColor)
                .accessibilityLabel(workoutStatusLabel("completed"))
        }
    }
}

private struct TrainingPlanManagementActions: View {
    @Environment(\.analyticsManager) private var analyticsManager
    @Environment(\.outboundTheme) private var theme

    let onChangePlan: (() -> Void)?
    let onEndPlan: (() -> Void)?
    var onAdjustPlan: (() -> Void)? = nil
    @State private var confirmsEndPlan = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 0) { actionButtons(distributingGaps: true) }
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) { actionButtons(distributingGaps: false) }
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .controlSize(.regular)
        .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
        .font(.subheadline)
        .tint(theme.actionColor)
        .confirmationDialog(String(localized: "plan.details.end_title", defaultValue: "End this plan?"), isPresented: $confirmsEndPlan, titleVisibility: .visible) {
            Button("End plan", role: .destructive) { onEndPlan?() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(String(localized: "plan.details.end_message", defaultValue: "This will remove the active plan and its upcoming workouts. Your saved activities will stay."))
        }
    }

    @ViewBuilder
    private func actionButtons(distributingGaps: Bool) -> some View {
        if let onAdjustPlan {
            Button(action: onAdjustPlan) {
                actionLabel("action_adjust")
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(planAdjustText("title"))
            .accessibilityIdentifier("plan.details.adjust")
        }
        if distributingGaps && onAdjustPlan != nil && (onChangePlan != nil || onEndPlan != nil) {
            Spacer(minLength: OutboundSpacing.compact)
        }
        if let onChangePlan {
            Button(action: onChangePlan) {
                actionLabel("action_change")
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(String(localized: "Change plan"))
            .accessibilityIdentifier("plan.details.change")
        }
        if distributingGaps && onChangePlan != nil && onEndPlan != nil {
            Spacer(minLength: OutboundSpacing.compact)
        }
        if onEndPlan != nil {
            Button(role: .destructive) {
                confirmsEndPlan = true
                Task {
                    await analyticsManager?.track(.init(.featureExposed, properties: [
                        .feature: .string("plan_end_confirmation"),
                    ]))
                }
            } label: {
                actionLabel("action_end")
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .tint(.red)
            .accessibilityLabel(String(localized: "End plan"))
            .accessibilityIdentifier("plan.details.end")
        }
    }

    private func actionLabel(_ key: String) -> some View {
        Text(planAdjustText(key))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 44)
    }
}

struct ActiveTrainingPlanPendingDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let activePlan: ActiveTrainingPlan
    let accentColor: Color
    var onChangePlan: (() -> Void)? = nil
    var onEndPlan: (() -> Void)? = nil

    var showsDismissButton = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(activePlan.localizedTitle)
                        .font(.system(.title2, design: .rounded).weight(.bold))
                    TrainingPlanManagementActions(onChangePlan: onChangePlan, onEndPlan: onEndPlan)
                    if let benchmark = activePlan.runningBenchmark { RunningBenchmarkManagementRow(context: benchmark) }
                    if let goal = activePlan.raceGoal {
                        RaceGoalCard(goal: goal)
                    } else {
                        Text(String(format: String(localized: "plan.details.weekly_rhythm", defaultValue: "%d planned sessions each week"), activePlan.sessionsPerWeek))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Plan details are loading")
                        .font(.headline)
                    Text("The active plan is set. The week schedule will appear here as soon as the latest plan snapshot finishes syncing.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                if let roadmap = activePlan.roadmap {
                    TrainingPlanRoadmapSection(roadmap: roadmap)
                }
            }
            .padding()
        }
        .connectionsToolbar()
        .navigationTitle("Plan Details")
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

}

struct ActiveTrainingPlanDetailsProjectionView: View {
    @ObservedObject var store: TrainingPlanStore
    let accentColor: Color
    var onChangePlan: (() -> Void)? = nil
    var onEndPlan: (() -> Void)? = nil

    var showsDismissButton = true

    var body: some View {
        if let plan = store.activePlan {
            if let week = store.currentWeek {
                ActiveTrainingPlanDetailView(activePlan: plan, week: week, todaySuggestion: store.todaySuggestion,
                    accentColor: accentColor, onChangePlan: onChangePlan, onEndPlan: onEndPlan,
                    completedActivities: store.completedPlanActivities, showsDismissButton: showsDismissButton)
            } else {
                ActiveTrainingPlanPendingDetailView(activePlan: plan, accentColor: accentColor,
                    onChangePlan: onChangePlan, onEndPlan: onEndPlan, showsDismissButton: showsDismissButton)
            }
        } else if store.hasAuthoritativeNoPlan {
            ActiveTrainingPlanEmptyDetailView(showsDismissButton: showsDismissButton)
        } else {
            ActiveTrainingPlanSyncingDetailView(accentColor: accentColor, showsDismissButton: showsDismissButton)
        }
    }
}

struct ActiveTrainingPlanEmptyDetailView: View {
    @Environment(\.dismiss) private var dismiss
    var showsDismissButton = true

    var body: some View {
        ContentUnavailableView {
            Label(String(localized: "settings.no.active.plan"), systemImage: "calendar")
        } description: {
            Text(String(localized: "settings.no.active.plan.body"))
        }
        .connectionsToolbar()
        .navigationTitle("Plan Details")
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct ActiveTrainingPlanSyncingDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let accentColor: Color

    var showsDismissButton = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ProgressView()
                .tint(accentColor)

            Text("Plan details are syncing")
                .font(.system(.title2, design: .rounded).weight(.bold))

            Text("The activity suggestion is linked to an active plan. The full plan will appear here as soon as the latest plan state finishes loading.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .connectionsToolbar()
        .navigationTitle("Plan Details")
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct TrainingPlanProgressBar: View {
    let progress: Double
    let accentColor: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.systemBackground))
                Capsule()
                    .fill(accentColor)
                    .frame(width: geometry.size.width * progress)
            }
        }
        .frame(height: 10)
    }
}
