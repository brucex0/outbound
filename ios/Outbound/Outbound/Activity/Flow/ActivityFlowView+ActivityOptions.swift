import SwiftUI
import UIKit

extension ActivityFlowView {
    var activityOptionsSheet: some View {
        ActivityOptionsPresentation(model: model, groupStore: model.dependencies.liveGroupStore, isSubmitting: $isGroupInviteSubmitting) {
            model.setup.setupSheet = nil
        }
    }
}

private enum ActivityOptionsPage: Hashable {
    case shoes, watch, challenge, joinGroup, dogSettings
}

/// Keep presentation measurement and navigation local to the options sheet.
private struct ActivityOptionsPresentation: View {
    @ObservedObject var model: ActivityFlowCoordinator
    @ObservedObject var groupStore: LiveGroupStore
    @Binding var isSubmitting: Bool
    let onDone: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var path: [ActivityOptionsPage] = []
    @State private var contentHeight: CGFloat = 260
    @State private var chromeHeight: CGFloat = 44
    @State private var expandedByUser = false

    private var dismissalBlocked: Bool { isSubmitting || groupStore.isJoining }
    private var expands: Bool { !path.isEmpty || dynamicTypeSize.isAccessibilitySize }
    private var fittedDetent: PresentationDetent { .height(contentHeight + chromeHeight) }
    private var selection: Binding<PresentationDetent> {
        Binding(get: { expands || expandedByUser ? .large : fittedDetent }, set: { detent in
            guard !expands else { return }
            expandedByUser = detent == .large
        })
    }

    var body: some View {
        NavigationStack(path: $path) {
            ActivityOptionsContent(model: model, contentHeight: $contentHeight, chromeHeight: $chromeHeight)
                .navigationTitle(String(localized: "record.setup.activity_options", defaultValue: "Activity options"))
                .navigationBarTitleDisplayMode(.inline)
                .modifier(ActivityOptionsDone(isSubmitting: dismissalBlocked, onDone: onDone))
                .navigationDestination(for: ActivityOptionsPage.self) { page in
                    Group {
                        switch page {
                        case .shoes: ActivityOptionsShoes(model: model)
                        case .watch: ActivityOptionsWatch(model: model)
                        case .challenge: ActivityOptionsChallenge(model: model)
                        case .dogSettings: DogOutingSettingsView(activityStore: model.dependencies.activityStore)
                        case .joinGroup:
                            ScrollView {
                                LiveGroupLobbyView(store: model.dependencies.liveGroupStore, intent: nil, isSubmittingInvite: $isSubmitting, joinOnly: true)
                                    .padding(OutboundSpacing.screen)
                            }
                                .navigationTitle(String(localized: "record.group.join.title", defaultValue: "Join group run"))
                                .onAppear { model.trackFeatureExposure("group_run") }
                        }
                    }
                    .modifier(ActivityOptionsDone(isSubmitting: dismissalBlocked, onDone: onDone, isVisible: page != .dogSettings))
                }
        }
        .interactiveDismissDisabled(dismissalBlocked)
        .background(ActivityOptionsBackdropDismissal(isEnabled: !dismissalBlocked && !model.setup.isAddShoePresented, onDismiss: onDone))
        .presentationDetents(expands ? [.large] : [fittedDetent, .large], selection: selection)
    }
}

private struct ActivityOptionsDone: ViewModifier {
    let isSubmitting: Bool
    let onDone: () -> Void
    var isVisible = true

    func body(content: Content) -> some View {
        content.toolbar {
            if isVisible {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.done", defaultValue: "Done"), action: onDone)
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("activity.options.done")
                }
            }
        }
    }
}

private struct ActivityOptionsContent: View {
    @ObservedObject private var dogProfiles = DogProfileStore.shared
    @ObservedObject var model: ActivityFlowCoordinator
    @Binding var contentHeight: CGFloat
    @Binding var chromeHeight: CGFloat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact) {
                    ActivityOptionsEnvironmentSelector(isIndoor: Binding(
                        get: { model.setup.isIndoorSession },
                        set: { model.performActivityOption(.environment(isIndoor: $0)) }
                    ))
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: 44)
                    optionToggle(String(localized: "today.stop.at.goal", defaultValue: "Pause at goal"), selected: model.autoStopAtGoalEnabled, id: "pause_at_goal") {
                        model.performActivityOption(.pauseAtGoal)
                    }
                    if (model.setup.plannedIntent?.resolvedActivityType ?? .running) == .running {
                        optionToggle(String(localized: "record.ai_coach.title", defaultValue: "AI Coach"), selected: model.isAICoachEnabled, id: "ai_coach") {
                            model.performActivityOption(.aiCoach)
                        }
                    }
                    if model.setup.isCompanionControlAvailable {
                        let dogs = dogProfiles.primaryDog.map { [$0] } ?? []
                        let title = ActivityCompanionType.dog.displayName(dogs: dogs)
                        optionToggle(title, selected: model.setup.companionType != nil, id: "companion") {
                            model.performActivityOption(.companion)
                        }
                        NavigationLink(value: ActivityOptionsPage.dogSettings) {
                            ActivityOptionPillLabel(title: String(localized: "dog_outing.settings", defaultValue: "Dog settings"), value: nil, disclosure: true)
                        }
                        .activityOptionDestination()
                        .accessibilityIdentifier("activity.options.dog_settings")
                    }
                }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact) {
                        NavigationLink(value: ActivityOptionsPage.shoes) {
                            ActivityOptionPillLabel(title: String(localized: "record.setup.shoes", defaultValue: "Shoes"), value: model.setup.selectedSessionShoe?.displayName, disclosure: true)
                        }
                        .activityOptionDestination()
                        .accessibilityIdentifier("activity.options.shoes")
                        NavigationLink(value: ActivityOptionsPage.watch) {
                            ActivityOptionPillLabel(title: String(localized: "record.setup.apple_watch", defaultValue: "Apple Watch"), value: model.startWatchApp ? String(localized: "record.watch.available.short", defaultValue: "Use when available") : String(localized: "record.watch.phone_only", defaultValue: "iPhone only"), disclosure: true)
                        }
                        .activityOptionDestination()
                        .accessibilityIdentifier("activity.options.watch")
                    }
                    OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact) {
                        NavigationLink(value: ActivityOptionsPage.challenge) {
                            ActivityOptionPillLabel(title: String(localized: "record.setup.live_challenge", defaultValue: "Live challenge"), value: nil, disclosure: true)
                        }
                        .activityOptionDestination()
                        .accessibilityIdentifier("activity.options.challenge")
                        NavigationLink(value: ActivityOptionsPage.joinGroup) {
                            ActivityOptionPillLabel(title: String(localized: "record.group.join.title", defaultValue: "Join group run"), value: nil, disclosure: true)
                        }
                        .activityOptionDestination()
                        .accessibilityIdentifier("activity.options.group")
                    }
                }
#if DEBUG
                OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact) {
                    optionToggle(String(localized: "record.setup.simulation.short", defaultValue: "Simulated run"), selected: model.isRunSimulationEnabled, id: "simulation") {
                        model.configureHarvestRunSimulation(enabled: !model.isRunSimulationEnabled)
                    }
                    .disabled(model.recorder.state != .idle)
                }
#endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(OutboundSpacing.screen)
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { max(44, $0.safeAreaInsets.top) } action: {
            // A standard inline bar is 44pt; the local inset also includes native sheet chrome.
            chromeHeight = $0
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
            .modifier(ActivityOptionShape())
    }

    func activityOptionDestination() -> some View {
        buttonStyle(OutboundButtonStyle(.secondary, compact: true))
            .modifier(ActivityOptionShape(outlined: true))
    }
}

/// Large multiline labels keep the shared compact surface instead of clipping into capsule corners.
private struct ActivityOptionShape: ViewModifier {
    var outlined = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ViewBuilder
    func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            content
                .overlay {
                    if outlined {
                        RoundedRectangle(cornerRadius: OutboundRadius.control, style: .continuous)
                            .strokeBorder(.secondary.opacity(0.25), lineWidth: 1)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: OutboundRadius.control, style: .continuous))
        } else {
            content
                .overlay { if outlined { Capsule().strokeBorder(.secondary.opacity(0.25), lineWidth: 1) } }
                .clipShape(Capsule())
        }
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

/// SwiftUI's segmented Picker re-applies selection while the observable launch
/// host refreshes. Retain the native control and update only changed values so a
/// tap's native selection animation is not restarted by those refreshes.
private struct ActivityOptionsEnvironmentSelector: UIViewRepresentable {
    let isIndoor: Binding<Bool>

    func makeCoordinator() -> Coordinator { Coordinator(selection: isIndoor) }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: [
            String(localized: "record.environment.outdoor", defaultValue: "Outdoor"),
            String(localized: "record.environment.indoor", defaultValue: "Indoor")
        ])
        control.accessibilityIdentifier = "activity.options.environment"
        control.accessibilityLabel = String(localized: "record.environment.title", defaultValue: "Indoor / Outdoor")
        control.selectedSegmentIndex = isIndoor.wrappedValue ? 1 : 0
        control.addTarget(context.coordinator, action: #selector(Coordinator.selectEnvironment(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.selection = isIndoor
        let selected = isIndoor.wrappedValue ? 1 : 0
        if control.selectedSegmentIndex != selected {
            control.selectedSegmentIndex = selected
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        CGSize(width: uiView.intrinsicContentSize.width, height: max(44, uiView.intrinsicContentSize.height))
    }

    final class Coordinator: NSObject {
        var selection: Binding<Bool>
        init(selection: Binding<Bool>) { self.selection = selection }
        @objc func selectEnvironment(_ sender: UISegmentedControl) {
            selection.wrappedValue = sender.selectedSegmentIndex == 1
        }
    }
}
