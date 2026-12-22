import SwiftUI

struct PostSaveRecapActions: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var activities: ActivityStore
    @EnvironmentObject private var measurements: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()
    @State private var isInViewport = false
    @State private var isSharePresented = false
    @State private var editor: EditorPresentation?
    let activity: SavedActivity
    let prompt: PostWorkoutWeighInPrompt?
    let isCoachPresented: Bool

    private struct EditorPresentation: Identifiable {
        let id = UUID()
        let model: WeighInEditorModel
    }

    private var matchesAccount: Bool {
        guard let prompt, let userID = auth.user?.id else { return false }
        return prompt.account.owner == "account:\(userID)" && prompt.account == ActivityAccountBoundary.current
    }

    private var period: PostWorkoutWeighInPeriod? {
        guard matchesAccount, let identifier = activities.currentAccountStatistics?.timeZone,
              let zone = TimeZone(identifier: identifier) else { return nil }
        return PostWorkoutWeighInPeriod(now: now, timeZone: zone)
    }

    var body: some View {
        VStack(spacing: OutboundSpacing.section) {
            PostSaveActivityActions(activity: activity, isSharePresented: $isSharePresented)
            if let prompt, let period, prompt.shouldShow(in: period) {
                card(for: period, prompt: prompt)
                    .onScrollVisibilityChange(threshold: 0.25) { isInViewport = $0 }
                    .onChange(of: isInViewport && canShowImpression, initial: true) { _, visible in
                        if visible { recordPresentation(in: period, prompt: prompt) }
                    }
                    .onDisappear { isInViewport = false }
            }
        }
        .task(id: needsCalendar) {
            if needsCalendar { await activities.refreshAccountStatistics() }
        }
        .task(id: eligibilityPeriod) {
            guard let eligibilityPeriod, let prompt else { return }
            while let expiry = await prompt.prepare(for: eligibilityPeriod) {
                do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = Date() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .onChange(of: matchesAccount) { _, matches in
            if !matches { editor = nil }
        }
        .sheet(item: $editor) { presentation in
            WeighInEditor(model: presentation.model) { action in prompt?.didCompleteEditor(action) }
        }
    }

    private var needsCalendar: Bool {
        scenePhase == .active && matchesAccount && period == nil && prompt?.needsCalendar == true
    }

    private var eligibilityPeriod: PostWorkoutWeighInPeriod? {
        canShowImpression ? period : nil
    }

    private var canShowImpression: Bool {
        scenePhase == .active && !isSharePresented && !isCoachPresented && editor == nil
    }

    private func card(for period: PostWorkoutWeighInPeriod, prompt: PostWorkoutWeighInPrompt) -> some View {
        OutboundCard {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text(String(localized: "activity.post_save.weigh_in.message", defaultValue: "Already weighed today? Log it here."))
                    .outboundTextStyle(.supporting)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: OutboundSpacing.compact) { actions(for: period, prompt: prompt) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) { actions(for: period, prompt: prompt) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("PostWorkoutWeighInCard")
    }

    @ViewBuilder private func actions(for period: PostWorkoutWeighInPeriod, prompt: PostWorkoutWeighInPrompt) -> some View {
        Button {
            let unit: WeighInUnit = measurements.unitSystem == .metric ? .kilograms : .pounds
            guard editor == nil, let model = prompt.makeEditor(for: period, unit: unit) else { return }
            recordPresentation(in: period, prompt: prompt)
            editor = EditorPresentation(model: model)
            track(.opened, account: prompt.account)
        } label: {
            Text(String(localized: "activity.post_save.weigh_in.log", defaultValue: "Log a weigh-in"))
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .accessibilityIdentifier("PostWorkoutWeighInLog")

        Button {
            recordPresentation(in: period, prompt: prompt)
            if prompt.hide(in: period) { track(.hidden, account: prompt.account) }
        } label: {
            Text(String(localized: "activity.post_save.weigh_in.hide", defaultValue: "Hide these prompts"))
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.quiet))
        .accessibilityIdentifier("PostWorkoutWeighInHide")
    }

    private func recordPresentation(in period: PostWorkoutWeighInPeriod, prompt: PostWorkoutWeighInPrompt) {
        if prompt.markVisible(in: period) { track(.shown, account: prompt.account) }
    }

    private func track(_ event: PostWorkoutWeighInPrompt.Event, account: ActivityAccountContext) {
        Task {
            guard account == ActivityAccountBoundary.current else { return }
            await analytics?.track(.init(.featureExposed, properties: [
                .feature: .string("post_workout_weigh_in_prompt"), .result: .string(event.rawValue)
            ]))
        }
    }
}

struct PostWorkoutWeighInToast: View {
    let prompt: PostWorkoutWeighInPrompt

    var body: some View {
        if let feedback = prompt.editorFeedback, prompt.account == ActivityAccountBoundary.current {
            PrivateMeasurementToast(text: feedback == .saved
                ? String(localized: "weight.saved", defaultValue: "Weigh-in saved")
                : String(localized: "weight.deleted", defaultValue: "Weigh-in deleted"))
                .task(id: feedback) {
                    do { try await Task.sleep(for: .seconds(4)) } catch { return }
                    prompt.dismissToast()
                }
        }
    }
}
