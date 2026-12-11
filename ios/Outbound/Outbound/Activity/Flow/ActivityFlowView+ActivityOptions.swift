import SwiftUI

extension ActivityFlowView {
    var activityOptionsSheet: some View {
        ScrollView {
            OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact) {
                Picker(String(localized: "record.environment.title", defaultValue: "Indoor / Outdoor"), selection: Binding(
                    get: { model.setup.isIndoorSession },
                    set: { model.performActivityOption(.environment(isIndoor: $0)) }
                )) {
                    Text(String(localized: "record.environment.outdoor", defaultValue: "Outdoor")).tag(false)
                    Text(String(localized: "record.environment.indoor", defaultValue: "Indoor")).tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 44)
                .accessibilityIdentifier("activity.options.environment")
                if (model.setup.plannedIntent?.resolvedActivityType ?? .running) == .running {
                    optionToggle(String(localized: "record.ai_coach.title", defaultValue: "AI Coach"), selected: model.isAICoachEnabled, id: "ai_coach") {
                        model.performActivityOption(.aiCoach)
                    }
                }
                if model.setup.isCompanionControlAvailable {
                    optionToggle(String(localized: "recording.companion.accessibility", defaultValue: "With dog"), selected: model.setup.companionType != nil, id: "companion") {
                        model.performActivityOption(.companion)
                    }
                }
                if model.isSetupPauseAtGoalAvailable {
                    optionToggle(String(localized: "today.stop.at.goal", defaultValue: "Pause at goal"), selected: model.autoStopAtGoalEnabled, id: "pause_at_goal") {
                        model.performActivityOption(.pauseAtGoal)
                    }
                }
                NavigationLink {
                    ActivityOptionsChallenge(model: model)
                } label: {
                    ActivityOptionPillLabel(title: String(localized: "record.setup.live_challenge", defaultValue: "Live challenge"), value: nil, disclosure: true)
                }
                .activityOptionPill()
                .accessibilityIdentifier("activity.options.challenge")
                NavigationLink {
                    ActivityOptionsShoes(model: model)
                } label: {
                    ActivityOptionPillLabel(title: String(localized: "record.setup.shoes", defaultValue: "Shoes"), value: model.setup.selectedSessionShoe?.displayName, disclosure: true)
                }
                .activityOptionPill()
                .accessibilityIdentifier("activity.options.shoes")
                NavigationLink {
                    ActivityOptionsWatch(model: model)
                } label: {
                    ActivityOptionPillLabel(title: String(localized: "record.setup.apple_watch", defaultValue: "Apple Watch"), value: model.startWatchApp ? String(localized: "record.watch.available.short", defaultValue: "Use when available") : String(localized: "record.watch.phone_only", defaultValue: "iPhone only"), disclosure: true)
                }
                .activityOptionPill()
                .accessibilityIdentifier("activity.options.watch")
                NavigationLink {
                    ScrollView { liveGroupSetup.padding(OutboundSpacing.screen) }
                        .navigationTitle(String(localized: "record.group.title", defaultValue: "Group run"))
                        .onAppear { model.trackFeatureExposure("group_run") }
                } label: {
                    ActivityOptionPillLabel(title: String(localized: "record.group.title", defaultValue: "Group run"), value: nil, disclosure: true)
                }
                .activityOptionPill()
                .accessibilityIdentifier("activity.options.group")
#if DEBUG
                optionToggle(String(localized: "record.setup.simulation.short", defaultValue: "Simulated run"), selected: model.isRunSimulationEnabled, id: "simulation") {
                    model.configureHarvestRunSimulation(enabled: !model.isRunSimulationEnabled)
                }
                .disabled(model.recorder.state != .idle)
#endif
            }
            .padding(OutboundSpacing.screen)
        }
        .accessibilityIdentifier("activity.options.sheet")
    }

    private func optionToggle(_ title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ActivityOptionPillLabel(title: title, value: nil)
        }
        .activityOptionPill(selected: selected)
        .accessibilityIdentifier("activity.options.\(id)")
    }
}

private struct ActivityOptionPillLabel: View {
    let title: String
    let value: String?
    var disclosure = false

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text(title).outboundTextStyle(.compactButton)
                if disclosure {
                    Image(systemName: "chevron.forward").font(.caption2).accessibilityHidden(true)
                }
            }
            if let value {
                Text(value).font(.caption)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, OutboundSpacing.standard)
        .padding(.vertical, 4)
        .outboundTapTarget()
    }
}

private extension View {
    func activityOptionPill(selected: Bool = false) -> some View {
        buttonStyle(OutboundButtonStyle(.choice(isSelected: selected), compact: true))
            .clipShape(Capsule())
    }
}

private struct ActivityOptionsWatch: View {
    @ObservedObject var model: ActivityFlowCoordinator

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                ForEach([true, false], id: \.self) { enabled in
                    Button { model.performActivityOption(.watch(enabled: enabled)) } label: {
                        ActivityOptionPillLabel(title: enabled
                            ? String(localized: "record.watch.available", defaultValue: "Use Watch when available")
                            : String(localized: "record.watch.phone_only", defaultValue: "iPhone only"), value: nil)
                    }
                    .activityOptionPill(selected: model.startWatchApp == enabled)
                    .accessibilityIdentifier(enabled ? "activity.options.watch.available" : "activity.options.watch.phone")
                }
                Text(String(localized: "record.watch.applies_to_phone", defaultValue: "Applies when you start a workout on iPhone."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
            .padding(OutboundSpacing.screen)
        }
        .navigationTitle(String(localized: "record.setup.apple_watch", defaultValue: "Apple Watch"))
    }
}

private struct ActivityOptionsShoes: View {
    @ObservedObject var model: ActivityFlowCoordinator

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                ForEach(model.setup.sessionShoeMenuItems) { shoe in
                    Button { model.performActivityOption(.shoe(shoe.id)) } label: {
                        ActivityOptionPillLabel(title: shoe.displayName, value: nil)
                    }
                    .activityOptionPill(selected: shoe.id == model.setup.selectedSessionShoe?.id)
                }
                Button { model.performActivityOption(.addShoe) } label: {
                    ActivityOptionPillLabel(title: String(localized: "record.shoes.new", defaultValue: "New Shoe"), value: nil)
                }
                .activityOptionPill()
            }
            .padding(OutboundSpacing.screen)
        }
        .navigationTitle(String(localized: "record.setup.shoes", defaultValue: "Shoes"))
    }
}

private struct ActivityOptionsChallenge: View {
    @ObservedObject var model: ActivityFlowCoordinator

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                ForEach(LiveGuidanceChallenge.allCases) { challenge in
                    Button { model.performActivityOption(.challenge(challenge)) } label: {
                        ActivityOptionPillLabel(title: challenge.displayName, value: nil)
                    }
                    .activityOptionPill(selected: model.setup.selectedGuidanceChallenge == challenge)
                    Text(challenge.detail).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                }
            }
            .padding(OutboundSpacing.screen)
        }
        .navigationTitle(String(localized: "record.setup.live_challenge", defaultValue: "Live challenge"))
    }
}
