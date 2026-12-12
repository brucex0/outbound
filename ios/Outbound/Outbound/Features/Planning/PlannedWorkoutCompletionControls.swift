import SwiftUI

func manualCompletionText(_ key: String) -> String {
    let resourceKey = "plan.completion." + key
    return String(localized: String.LocalizationValue(resourceKey))
}

func manualCompletionMatches(_ type: ActivityType, modality: String?) -> Bool {
    WorkoutLinkCandidateQuery.matches(type, modality: modality)
}

/// Only an explicitly unrecorded completion with no recorded association can
/// offer a first link from completion surfaces. Local hydration alone cannot establish this.
func canLinkUnrecordedWorkout(_ workout: TrainingPlanWorkout, store: TrainingPlanStore, activities: ActivityStore) -> Bool {
    workout.completionMode == "manual_unrecorded"
        && workout.status == "completed"
        && !activities.repositoryProjection.confirmedCompletions.contains {
            $0.plannedWorkoutId == workout.id && $0.status == "completed"
        }
        && !store.completedPlanActivities.contains { $0.workoutID == workout.id }
}

/// Online, explicit association editing. Saving the recording remains independently durable.
struct PlannedWorkoutCompletionControls: View {
    let workout: TrainingPlanWorkout
    enum Presentation {
        case workoutDetail
        case todayFooter
    }
    let presentation: Presentation
    var onSuccess: (() -> Void)? = nil
    var onFeedback: ((String) -> Void)? = nil
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    @EnvironmentObject private var activityStore: ActivityStore

    var body: some View {
        WorkoutCompletionObservationHost(workout: workout, presentation: presentation,
            onSuccess: onSuccess, onFeedback: onFeedback,
            trainingPlanStore: trainingPlanStore, activityStore: activityStore)
            .id(SelectedWorkoutObservation.Identity(workoutID: workout.id,
                plan: trainingPlanStore, activities: activityStore))
    }
}

/// Today's existing environment-driven wrapper retains fresh callbacks. Detail
/// passes its already-owned selected projection directly to the controls below.
private struct WorkoutCompletionObservationHost: View {
    let workout: TrainingPlanWorkout
    let presentation: PlannedWorkoutCompletionControls.Presentation
    var onSuccess: (() -> Void)?
    var onFeedback: ((String) -> Void)?
    @StateObject private var observation: SelectedWorkoutObservation

    init(workout: TrainingPlanWorkout, presentation: PlannedWorkoutCompletionControls.Presentation,
         onSuccess: (() -> Void)?, onFeedback: ((String) -> Void)?,
         trainingPlanStore: TrainingPlanStore, activityStore: ActivityStore) {
        self.workout = workout
        self.presentation = presentation
        self.onSuccess = onSuccess
        self.onFeedback = onFeedback
        _observation = StateObject(wrappedValue: SelectedWorkoutObservation(workout: workout,
            trainingPlanStore: trainingPlanStore, activityStore: activityStore))
    }

    var body: some View {
        SelectedWorkoutCompletionControls(observation: observation, workout: workout, presentation: presentation,
            onSuccess: onSuccess, onFeedback: onFeedback)
            .onChange(of: workout) { _, workout in observation.updateFallback(workout) }
    }
}

struct SelectedWorkoutCompletionControls: View {
    @ObservedObject var observation: SelectedWorkoutObservation
    let workout: TrainingPlanWorkout
    let presentation: PlannedWorkoutCompletionControls.Presentation
    var onSuccess: (() -> Void)? = nil
    var onFeedback: ((String) -> Void)? = nil
    private var trainingPlanStore: TrainingPlanStore { observation.trainingPlanStore }
    private var activityStore: ActivityStore { observation.activityStore }
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics

    @State private var pickerQuery: WorkoutLinkCandidateQuery?
    @State private var pickerContext: ActivityAccountContext?
    @State private var pickerID = UUID()
    @State private var candidateLoadTask: Task<Void, Never>?

    private var candidates: [WorkoutLinkCandidate] {
        guard pickerContext == ActivityAccountBoundary.current, let pickerQuery else { return [] }
        return activityStore.workoutLinkCandidates(for: pickerQuery)
    }
    @State private var choosing = false
    @State private var confirming = false
    @State private var pendingAction: PendingAction?
    @State private var toast: String?

    private enum PendingAction {
        case loadCandidates
        case save

        var accessibilityValue: String {
            switch self {
            case .loadCandidates: manualCompletionText("loading")
            case .save: String(localized: "Saving…")
            }
        }
    }

    private var busy: Bool { pendingAction != nil }

    private var current: TrainingPlanWorkout {
        presentation == .todayFooter ? liveWorkout : observation.snapshot.workout
    }
    private var liveWorkout: TrainingPlanWorkout {
        (trainingPlanStore.activePlan?.plannedSchedule ?? trainingPlanStore.currentWeek?.scheduledWorkouts ?? []).first { $0.id == workout.id } ?? workout
    }
    private var eligible: Bool {
        guard observation.initialAccount == ActivityAccountBoundary.current else { return false }
        return presentation == .todayFooter ? liveEligible : observation.snapshot.isEligible
    }
    private var liveEligible: Bool {
        observation.initialAccount == ActivityAccountBoundary.current
            && SelectedWorkoutObservation.isEligible(liveWorkout, calendar: trainingPlanStore.nutritionCalendar)
    }
    private var canLinkUnrecorded: Bool {
        presentation == .todayFooter ? liveCanLinkUnrecorded : observation.snapshot.canLinkUnrecorded
    }
    private var liveCanLinkUnrecorded: Bool {
        canLinkUnrecordedWorkout(liveWorkout, store: trainingPlanStore, activities: activityStore)
    }

    private var linkedActivity: SavedActivity? { observation.snapshot.linkedActivity }

    private var liveRequiresFirstLinkEligibility: Bool {
        presentation == .todayFooter || liveWorkout.status == "completed"
    }

    var body: some View {
        if (presentation == .workoutDetail && current.status == "completed") || (eligible && (presentation != .todayFooter || canLinkUnrecorded)) {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                switch presentation {
                case .workoutDetail:
                    detailActions
                case .todayFooter:
                    Button { startLoadingCandidates() } label: {
                        Text(String(localized: "today.workout.link", defaultValue: "Link activity"))
                            .opacity(busy ? 0 : 1)
                    }
                    .outboundSecondaryActionStyle(.cardText)
                    .accessibilityLabel(manualCompletionText("link"))
                    .accessibilityValue(pendingAction?.accessibilityValue ?? "")
                    .overlay { progressIndicator }
                }
            }
            .modifier(CompletionActionStyle(presentation: presentation))
            .disabled(busy)
            .sheet(isPresented: $choosing, onDismiss: {
                pickerID = UUID()
                pickerQuery = nil
                pickerContext = nil
            }) { candidateSheet }
            .onDisappear { candidateLoadTask?.cancel() }
            .onChange(of: observation.snapshot.account) { _, _ in
                if pickerContext != ActivityAccountBoundary.current {
                    choosing = false
                    confirming = false
                    candidateLoadTask?.cancel()
                }
            }
            .confirmationDialog(manualCompletionText("manual_title"), isPresented: $confirming, titleVisibility: .visible) {
                Button(manualCompletionText("manual")) {
                    confirming = false
                    Task { await apply("complete") }
                }
                Button(String(localized: "Cancel"), role: .cancel) { confirming = false }
            } message: { Text(manualCompletionText("manual_message")) }
            .overlay(alignment: .top) {
                if let toast {
                    Text(toast)
                        .font(.subheadline)
                        .padding()
                        .background(.regularMaterial, in: Capsule())
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .task(id: toast) {
                guard toast != nil else { return }
                do { try await Task.sleep(for: .seconds(4)); toast = nil } catch { /* Toast replaced or dismissed. */ }
            }
        }
    }

    private func showFeedback(_ message: String) {
        if let onFeedback {
            onFeedback(message)
        } else {
            toast = message
        }
    }

    private func detailLabel(_ title: String, loading: Bool = false) -> some View {
        Text(title)
            .outboundTextStyle(.compactButton)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(loading ? 0 : 1)
            .padding(.horizontal, OutboundSpacing.standard)
            .padding(.vertical, OutboundSpacing.compact)
            .outboundTapTarget()
    }

    @ViewBuilder private var detailActions: some View {
        if current.status == "completed" {
            if let activity = linkedActivity {
                NavigationLink {
                    ActivityDetailView(activity: activity)
                } label: {
                    detailLabel(manualCompletionText("view_action"))
                }
                .accessibilityLabel(String(localized: "plan.workout.view_activity.accessibility", defaultValue: "View completed activity"))
                .simultaneousGesture(TapGesture().onEnded {
                    Task {
                        await analytics?.track(.init(.featureExposed, properties: [.feature: .string("plan_completed_activity"), .result: .string("opened")]))
                    }
                })
            } else if canLinkUnrecorded {
                Text(manualCompletionText("unrecorded"))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                Button { startLoadingCandidates() } label: {
                    detailLabel(manualCompletionText("link_action"), loading: busy)
                }
                .accessibilityLabel(manualCompletionText("link"))
                .accessibilityValue(pendingAction?.accessibilityValue ?? "")
                .overlay { progressIndicator }
            } else {
                Button { } label: {
                    detailLabel(manualCompletionText("view_action"))
                }
                .disabled(true)
                .accessibilityLabel(String(localized: "plan.workout.view_activity.accessibility", defaultValue: "View completed activity"))
                .accessibilityHint(String(localized: "plan.workout.activity_unavailable", defaultValue: "The linked activity is not available on this device yet."))
                Text(String(localized: "plan.workout.activity_unavailable", defaultValue: "The linked activity is not available on this device yet."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
        } else {
            StableActionMenu(
                accessibilityLabel: manualCompletionText("complete_action"),
                accessibilityValue: pendingAction?.accessibilityValue ?? "",
                items: [
                    StableLaunchMenuItem(id: "link", title: manualCompletionText("link_action")),
                    StableLaunchMenuItem(id: "complete", title: manualCompletionText("manual_menu_action"))
                ],
                onAction: { action in
                    switch action {
                    case "link": startLoadingCandidates()
                    case "complete":
                        confirming = true
                        Task { await trackDetailChoice("complete") }
                    default: break
                    }
                }
            ) {
                detailLabel(manualCompletionText("complete_action"), loading: busy)
                    .foregroundStyle(Color.primary)
                    .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                    .opacity(busy ? 0.4 : 1)
            }
            .overlay { progressIndicator }
        }
    }

    @ViewBuilder private var progressIndicator: some View {
        if busy {
            ProgressView()
                .tint(Color.primary)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func trackDetailChoice(_ action: String) async {
        await analytics?.track(.init(.featureExposed, properties: [.feature: .string("manual_workout_completion"), .selectionType: .string(action), .result: .string("opened"), .entrySource: .string("plan_workout_details")]))
    }

    private struct CompletionActionStyle: ViewModifier {
        let presentation: PlannedWorkoutCompletionControls.Presentation

        @ViewBuilder
        func body(content: Content) -> some View {
            if presentation == .workoutDetail {
                content
                    .buttonStyle(OutboundButtonStyle(.secondary, compact: true))
                    .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    .controlSize(.small)
            } else {
                content
            }
        }
    }

    private var candidateSheet: some View {
        WorkoutCandidateObservation(activityStore: activityStore) {
            candidateSheetContent
        }
    }

    private var candidateSheetContent: some View {
        let displayedCandidates = candidates
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    Text(manualCompletionText("choose_message")).font(.subheadline).foregroundStyle(.secondary)
                    if displayedCandidates.isEmpty { Text(manualCompletionText("empty")).foregroundStyle(.secondary) }
                    ForEach(displayedCandidates, id: \.id) { candidate in
                        Button {
                            guard pickerContext == ActivityAccountBoundary.current,
                                  candidates.contains(where: { $0.id == candidate.id }) else { return }
                            let context = pickerContext
                            choosing = false
                            Task {
                                guard context == ActivityAccountBoundary.current else { return }
                                await ActivityAccountBoundary.$operation.withValue(context) {
                                    await apply("link", activityID: candidate.id)
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                Text(candidate.title).font(.headline)
                                Text(candidate.startedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: trainingPlanStore.nutritionCalendar.timeZone))).font(.subheadline)
                                Text(measurementPreferences.unitSystem.distanceValueString(meters: candidate.distanceM) + " " + measurementPreferences.unitSystem.distanceUnit + " · " + Duration.seconds(candidate.durationSecs).formatted(.time(pattern: .hourMinuteSecond))).font(.subheadline)
                            }.frame(maxWidth: .infinity, alignment: .leading).outboundTapTarget()
                        }.buttonStyle(OutboundButtonStyle(.secondary)).buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    }
                }.padding()
            }
            .task {
                let requestID = pickerID
                await refreshPicker(requestID: requestID, showFailure: false)
            }
            .connectionsToolbar()
            .navigationTitle(manualCompletionText("link"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { choosing = false } } }
        }
    }

    private func startLoadingCandidates() {
        guard !busy else { return }
        candidateLoadTask?.cancel()
        candidateLoadTask = Task { await loadCandidates() }
    }

    private func loadCandidates() async {
        guard !busy, liveEligible, !liveRequiresFirstLinkEligibility || liveCanLinkUnrecorded else { return }
        pendingAction = .loadCandidates
        defer { pendingAction = nil }
        let requestID = UUID()
        pickerID = requestID
        pickerContext = ActivityAccountBoundary.current
        let calendar = trainingPlanStore.nutritionCalendar
        pickerQuery = .init(
            scheduledDate: liveWorkout.scheduledDateKey.flatMap { PlanningCalendarContext.logicalDate($0, calendar: calendar) } ?? liveWorkout.logicalScheduledDate,
            modality: liveWorkout.modality, calendar: calendar)
        if presentation == .todayFooter {
            await analytics?.track(.init(.featureExposed, properties: [.feature: .string("manual_workout_completion"), .selectionType: .string("link"), .result: .string("opened"), .entrySource: .string("today_complete_footer")]))
        }
        if presentation == .workoutDetail { await trackDetailChoice("link") }
        guard !Task.isCancelled, pickerID == requestID, pickerContext == ActivityAccountBoundary.current else { return }
        if candidates.isEmpty {
            guard await refreshPicker(requestID: requestID, showFailure: true) else { return }
        }
        guard !Task.isCancelled, pickerID == requestID, pickerContext == ActivityAccountBoundary.current,
              liveEligible, !liveRequiresFirstLinkEligibility || liveCanLinkUnrecorded else { return }
        await analytics?.track(.init(.featureExposed, properties: [.feature: .string("manual_workout_completion_picker"), .sourceType: .string("same_day"), .result: .string(candidates.isEmpty ? "empty" : "shown")]))
        guard !Task.isCancelled, pickerID == requestID, pickerContext == ActivityAccountBoundary.current else { return }
        choosing = true
    }

    @discardableResult
    private func refreshPicker(requestID: UUID, showFailure: Bool) async -> Bool {
        guard let context = pickerContext, context == ActivityAccountBoundary.current else { return false }
        do {
            try await ActivityAccountBoundary.$operation.withValue(context) {
                try await activityStore.refreshWorkoutLinkCandidates()
            }
            try Task.checkCancellation()
            return pickerID == requestID && context == ActivityAccountBoundary.current
        } catch is CancellationError { return false }
        catch {
            guard pickerID == requestID, context == ActivityAccountBoundary.current, !Task.isCancelled else { return false }
            ActivityDiagnosticLog.error(.sync, "Manual workout candidate load failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            // A warm failure retains the useful observed history without dismissing the picker.
            if showFailure { showFeedback(manualCompletionText("failed")) }
            return false
        }
    }

    private func apply(_ action: String, activityID: String? = nil) async {
        guard !busy, liveEligible else { return }
        if liveRequiresFirstLinkEligibility {
            guard action == "link", liveCanLinkUnrecorded else { return }
        }
        do {
            pendingAction = .save
            do {
                // Only the command and its durable checkpoint block another action.
                // Association hydration may page through the entire activity history.
                defer { pendingAction = nil }
                try await trainingPlanStore.setManualCompletion(workoutID: liveWorkout.id, action: action, activityID: activityID)
                if let activityID { activityStore.invalidateWorkoutLinkCandidate(serverID: activityID) }
            }
            // Today replaces Link with View as soon as the command checkpoints.
            // Let its stable page own success feedback before this control unmounts.
            onSuccess?()
            if onSuccess == nil { showFeedback(manualCompletionText("saved")) }
            await analytics?.track(.init(.featureExposed, properties: [.feature: .string("manual_workout_completion"), .selectionType: .string(action), .result: .string("success")]))
            // Accepted command is already checkpointed. A metadata failure must not suggest it was rejected.
            do { try await activityStore.refreshCompletionAssociations() }
            catch is CancellationError { return }
            catch { ActivityDiagnosticLog.error(.sync, "Manual workout association refresh failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
        } catch is CancellationError { }
        catch {
            ActivityDiagnosticLog.error(.sync, "Manual workout completion failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            showFeedback(manualCompletionText("failed"))
            await analytics?.track(.init(.featureExposed, properties: [.feature: .string("manual_workout_completion"), .selectionType: .string(action), .result: .string("failure")]))
        }
    }
}

/// Candidate changes are observed only while this sheet is mounted.
private struct WorkoutCandidateObservation<Content: View>: View {
    @ObservedObject var activityStore: ActivityStore
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// Optional after-save question; never holds the local Save transaction open.
struct GroupWorkoutCompletionPrompt: View {
    let activity: SavedActivity
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    @EnvironmentObject private var activityStore: ActivityStore
    @Environment(\.analyticsManager) private var analytics
    @State private var dismissed = false
    @State private var busy = false
    @State private var toast: String?

    private var match: TrainingPlanWorkout? {
        let calendar = trainingPlanStore.nutritionCalendar
        guard activity.activityEventID != nil, activity.performedWorkoutReference == nil,
              calendar.isDateInToday(activity.startedAt),
              !activityStore.repositoryProjection.confirmedCompletions.contains(where: { $0.activityId == activityStore.activity(id: activity.id)?.sync?.serverActivityId }) else { return nil }
        let matches = (trainingPlanStore.activePlan?.plannedSchedule ?? []).filter {
            !$0.isOptional && ["planned", "missed"].contains($0.status ?? "planned")
                && $0.logicalScheduledDate.map { calendar.isDateInToday($0) } == true
                && manualCompletionMatches(activity.activityType, modality: $0.modality)
                && activity.durationSecs >= $0.durationSeconds / 2
        }
        return matches.count == 1 ? matches.first : nil
    }

    var body: some View {
        if !dismissed, let match {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text(manualCompletionText("group_question")).font(.headline)
                Text(BuiltinWorkoutText.localized(match.title)).font(.subheadline).foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack { groupActions(match) }
                    VStack(alignment: .leading) { groupActions(match) }
                }.buttonStyle(OutboundButtonStyle(.secondary)).buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control)).disabled(busy)
                if busy { ProgressView() }
            }
            .overlay(alignment: .top) {
                if let toast { Text(toast).font(.subheadline).padding().background(.regularMaterial, in: Capsule()).accessibilityAddTraits(.updatesFrequently) }
            }
            .task(id: toast) {
                guard toast != nil else { return }
                do { try await Task.sleep(for: .seconds(4)); toast = nil } catch { /* Toast dismissed. */ }
            }
        }
    }

    @ViewBuilder private func groupActions(_ workout: TrainingPlanWorkout) -> some View {
        Button { Task { await link(workout) } } label: { Text(manualCompletionText("count")).outboundTapTarget() }
        Button { dismissed = true } label: { Text(manualCompletionText("not_now")).outboundTapTarget() }
    }

    private func link(_ workout: TrainingPlanWorkout) async {
        busy = true
        defer { busy = false }
        let context = ActivityAccountBoundary.current
        do {
            try await ActivityAccountBoundary.$operation.withValue(context) {
                await activityStore.syncPendingActivitiesIfNeeded()
                try ActivityAccountBoundary.validate()
                guard let serverID = activityStore.activity(id: activity.id)?.sync?.serverActivityId else {
                    toast = manualCompletionText("sync_first")
                    return
                }
                try await trainingPlanStore.setManualCompletion(workoutID: workout.id, action: "link", activityID: serverID)
                activityStore.invalidateWorkoutLinkCandidate(serverID: serverID)
                do { try await activityStore.refreshCompletionAssociations() }
                catch is CancellationError { return }
                catch { ActivityDiagnosticLog.error(.sync, "Group workout association refresh failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
                dismissed = true
                await analytics?.track(.init(.featureExposed, properties: [.feature: .string("group_workout_completion"), .result: .string("success")]))
            }
        } catch is CancellationError { }
        catch {
            ActivityDiagnosticLog.error(.sync, "Group workout completion failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            toast = manualCompletionText("failed")
            await analytics?.track(.init(.featureExposed, properties: [.feature: .string("group_workout_completion"), .result: .string("failure")]))
        }
    }
}
