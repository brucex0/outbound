import SwiftUI
import PhotosUI
import CoreLocation
import MapKit

extension ActivityFlowView {
    @ViewBuilder
    var launchDock: some View {
        if host.isEmbeddedInToday { centeredLaunchDock } else { standaloneLaunchDock }
    }

    var standaloneLaunchDock: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(LaunchWorkoutChoice.allCases) { choice in
                        launchWorkoutButton(choice)
                    }
                }
                .padding(.horizontal, 16)
            }
            .defaultScrollAnchor(host.isEmbeddedInToday ? .center : .leading, for: .alignment)
            .accessibilityIdentifier("activity.launch.workouts")

            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        launchMusicControl()
                        launchVoiceGuideControl()
                        if (model.setup.plannedIntent?.resolvedActivityType ?? .running) == .running {
                            launchAICoachControl
                        }
                        launchCheerMeOnControl()
                        launchShoeControl
                        launchCompanionControl
                        launchWatchRecorderControl
                        launchEnvironmentControl
                        launchPauseAtGoalControl
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, host.isEmbeddedInToday ? 16 : 0)
                }
                .frame(maxWidth: .infinity)
                .defaultScrollAnchor(host.isEmbeddedInToday ? .center : .leading, for: .alignment)
                .accessibilityIdentifier("activity.launch.options")

                if !host.isEmbeddedInToday {
                    Divider()
                        .frame(height: 44)

                    photoLaunchControl
                        .padding(.trailing, 16)
                }
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(height: 148)
        .background(.ultraThickMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    var showsRunEnvironmentMenu: Bool {
        guard host.isEmbeddedInToday else { return false }
        switch model.setup.selectedWorkoutChoice {
        case .sport(.run): return true
        case .planned: return model.setup.plannedWorkoutIntent?.resolvedActivityType == .running
        default: return false
        }
    }

    var centeredLaunchDock: some View {
        GeometryReader { geometry in
            centeredLaunchRow(width: geometry.size.width)
        }
        .frame(height: 44)
        .padding(.horizontal, 6)
        .padding(.top, OutboundSpacing.standard)
        .onChange(of: host.isVisible) { _, visible in
            if !visible { didOpenSportSelectorThisVisit = false }
        }
        .background(.ultraThickMaterial)
    }

    func centeredLaunchRow(width: CGFloat) -> some View {
        let sideDiameter = min(40, max(34, 34 + (width - 308) * 6 / 110))
        return HStack(spacing: 0) {
            // Match the secondary More target so the five main controls form
            // a symmetric lane whose middle activity remains screen-centered.
            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            HStack(spacing: 0) {
                launchMusicControl(iconDiameter: sideDiameter)
                Spacer(minLength: 0)
                launchVoiceGuideControl(iconDiameter: sideDiameter)
                Spacer(minLength: 0)
                StableLaunchMenu(
                    symbol: model.todayWorkoutChoice.systemImage,
                    configured: true,
                    accessibilityHint: String(localized: "record.sport_selector.hint", defaultValue: "Opens sport choices"),
                    accessibilityLabel: model.todayWorkoutChoice.title,
                    accessibilityValue: model.setup.selectedWorkoutChoice.accessibilityValue(
                        plannedIntent: model.setup.plannedWorkoutIntent,
                        curatedIntent: model.setup.curatedWorkoutIntent,
                        selectedMode: model.setup.selectedGoalMode,
                        manualGoal: model.setup.manualActivityGoal,
                        unitSystem: model.dependencies.measurementPreferences.unitSystem
                    ),
                    accessibilityIdentifier: "activity.launch.workouts",
                    items: model.todayWorkoutChoices.map { choice in
                        StableLaunchMenuItem(id: choice.id, title: choice.title, symbol: choice.systemImage,
                                             selected: choice == model.todayWorkoutChoice)
                    },
                    singleSelection: true,
                    onOpen: {
                        didOpenSportSelectorThisVisit = true
                        model.dependencies.tooltipCoordinator.dismiss(.todaySportSelector, outcome: "opened")
                        model.trackFeatureExposure("activity_picker")
                    },
                    onAction: { id in
                        guard let choice = model.todayWorkoutChoices.first(where: { $0.id == id }) else { return }
                        model.selectWorkoutChoice(choice)
                    }
                )
                .frame(width: 44, height: 44)
                .todaySportSelectorTip(
                    isEligible: host.isVisible && !didOpenSportSelectorThisVisit && !model.showCamera && model.setup.setupSheet == nil,
                    text: String(localized: "record.sport_selector.tip", defaultValue: "Tap to change sports"),
                    availableWidth: width
                )
                Spacer(minLength: 0)
                todayRouteControl(iconDiameter: sideDiameter)
                Spacer(minLength: 0)
                launchCheerMeOnControl(iconDiameter: sideDiameter)
            }
            .frame(width: width - 88)
            StableLaunchMenu(
                symbol: "ellipsis", configured: false, showsBackground: false, glyphSize: 16,
                verticalDots: true,
                accessibilityLabel: String(localized: "record.setup.more_options", defaultValue: "More options"),
                accessibilityIdentifier: "activity.launch.settings",
                items: launchSettingsMenuItems,
                preservesItemOrder: showsRunEnvironmentMenu,
                returnsToParentAfterSelection: true,
                onOpen: { model.trackFeatureExposure("launch_settings") },
                onAction: performLaunchSettingsAction
            )
            .frame(width: 44, height: 44)
        }
        .frame(width: width, height: 44)
    }

    @ViewBuilder
    func todayRouteControl(iconDiameter: CGFloat) -> some View {
        let title = String(localized: "record.setup.route", defaultValue: "Route")
        let route = model.setup.plannedIntent?.preparedRoute
        let value = model.owner.isLoadingGroupRoute
            ? String(localized: "today.group.route.loading", defaultValue: "Loading group route", table: "TodayGroupRoute")
            : route.map { model.owner.routeDisplayName($0) } ?? String(localized: "common.none", defaultValue: "None")
        if model.owner.offersGroupRoute || model.owner.groupRouteSelection.failed {
            ActivityLaunchRouteMenu(title: title, value: value, items: todayRouteMenuItems,
                onOpen: trackTodayRouteEntry,
                onAction: { id in
                    switch id {
                    case "group": model.owner.useGroupRoute()
                    case "retry": model.owner.retryGroupRoute()
                    default: model.openRouteLibrary()
                    }
                }) {
                    utilityButtonLabel(title, isConfigured: route != nil,
                                       systemImage: "map", iconDiameter: iconDiameter)
                }
        } else {
            setupUtilityButton(title: title, value: value, isConfigured: route != nil,
                               systemImage: "map", iconDiameter: iconDiameter) {
                trackTodayRouteEntry()
                model.openRouteLibrary()
            }
            .accessibilityIdentifier("activity.launch.route")
            .overlay {
                if model.owner.isLoadingGroupRoute {
                    ProgressView()
                        .padding(OutboundSpacing.compact)
                        .background(OutboundPalette.surface, in: Circle())
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    var todayRouteMenuItems: [StableLaunchMenuItem] {
        var items: [StableLaunchMenuItem] = []
        if model.owner.offersGroupRoute {
            items.append(.init(id: "group", title: String(localized: "today.group.route.use", defaultValue: "Use group route", table: "TodayGroupRoute"), symbol: "person.2", subtitle: model.owner.groupRouteSelection.groupRoute?.name))
        }
        if model.owner.groupRouteSelection.failed {
            items.append(.init(id: "retry", title: String(localized: "today.group.route.retry", defaultValue: "Retry group route", table: "TodayGroupRoute"), symbol: "arrow.clockwise", subtitle: String(localized: "today.group.route.failed", defaultValue: "Group route couldn’t be loaded. Your route is unchanged.", table: "TodayGroupRoute")))
        }
        items.append(.init(id: "choose", title: String(localized: "record.route.choose", defaultValue: "Choose route"), symbol: "map"))
        return items
    }

    func trackTodayRouteEntry() {
        model.track(.init(.activityConfigurationChanged, properties: [.changeType: .string("route_entry"), .selectionType: .string("launch_dock")]))
    }

    var launchSettingsMenuItems: [StableLaunchMenuItem] {
        var items: [StableLaunchMenuItem] = []
        if showsRunEnvironmentMenu {
            items.append(.init(id: "environment", title: model.setup.indoorOutdoorLabel, children: [
                .init(id: "environment:outdoor", title: String(localized: "record.environment.outdoor", defaultValue: "Outdoor"),
                      selected: !model.setup.isIndoorSession, returnsToParentOnSelection: true),
                .init(id: "environment:indoor", title: String(localized: "record.environment.indoor", defaultValue: "Indoor"),
                      selected: model.setup.isIndoorSession, returnsToParentOnSelection: true)
            ], singleSelection: true))
        }
        if (model.setup.plannedIntent?.resolvedActivityType ?? .running) == .running {
            items.append(.init(id: "ai_coach", title: String(localized: "record.ai_coach.title", defaultValue: "AI Coach"), selected: model.isAICoachEnabled))
        }
        let shoes = model.setup.sessionShoeMenuItems
        if shoes.isEmpty {
            items.append(.init(id: "add_shoe", title: String(localized: "record.setup.shoes", defaultValue: "Shoes")))
        } else {
            var choices = shoes.map { shoe in
                StableLaunchMenuItem(id: "shoe:\(shoe.id.uuidString)", title: shoe.displayName,
                                     selected: shoe.id == model.setup.selectedSessionShoe?.id, returnsToParentOnSelection: true)
            }
            choices.append(.init(id: "add_shoe", title: String(localized: "record.shoes.new", defaultValue: "New Shoe"), symbol: "plus"))
            items.append(.init(id: "shoes", title: String(localized: "record.setup.shoes", defaultValue: "Shoes"), children: choices,
                                subtitle: model.setup.selectedSessionShoe?.displayName))
        }
        if model.setup.isCompanionControlAvailable {
            items.append(.init(id: "companion", title: String(localized: "recording.companion.accessibility", defaultValue: "With dog"), selected: model.setup.companionType != nil))
        }
        items.append(.init(id: "watch", title: String(localized: "watch.app.toggle", defaultValue: "Watch app"), selected: model.startWatchApp))
        if !showsRunEnvironmentMenu {
            items.append(.init(id: "environment", title: model.setup.indoorOutdoorLabel))
        }
        if model.isSetupPauseAtGoalAvailable {
            items.append(.init(id: "pause_at_goal", title: String(localized: "today.stop.at.goal", defaultValue: "Pause at goal"), selected: model.autoStopAtGoalEnabled))
        }
        items.append(.init(id: "more", title: String(localized: "record.setup.more_options", defaultValue: "More options")))
        return items
    }

    func performLaunchSettingsAction(_ id: String) {
        // Revalidate against current eligibility, not the menu's opening snapshot.
        guard launchSettingsMenuItems.contains(where: { $0.id == id || $0.children.contains(where: { $0.id == id }) }) else { return }
        switch id {
        case "ai_coach": model.setAICoachEnabled(!model.isAICoachEnabled)
        case "add_shoe":
            model.dependencies.tooltipCoordinator.dismiss(.shoes, outcome: "opened")
            model.openAddShoe()
        case "companion": model.toggleCompanionContext()
        case "watch":
            model.startWatchApp.toggle()
            model.track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("watch_app"), .selectionType: .string(model.startWatchApp ? "enabled" : "disabled")
            ]))
        case "environment:outdoor", "environment:indoor":
            let isIndoor = id == "environment:indoor"
            guard model.setup.isIndoorSession != isIndoor else { return }
            model.setup.isIndoorSession = isIndoor
            model.track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("environment"), .selectionType: .string(isIndoor ? "indoor" : "outdoor")
            ]))
        case "environment":
            guard !showsRunEnvironmentMenu else { return }
            model.setup.isIndoorSession.toggle()
            model.track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("environment"), .selectionType: .string(model.setup.isIndoorSession ? "indoor" : "outdoor")
            ]))
        case "pause_at_goal": model.toggleSetupPauseAtGoal()
        case "more": model.setup.setupSheet = .more
        default:
            guard let shoe = model.setup.sessionShoeMenuItems.first(where: { "shoe:\($0.id.uuidString)" == id }) else { return }
            model.setup.selectedSessionShoeID = shoe.id
            model.track(.init(.shoeSelected, properties: [.selectionType: .string("active_shoe")]))
        }
    }

    func launchMusicControl(iconDiameter: CGFloat = 34) -> AnyView {
        AnyView(setupUtilityButton(
            title: String(localized: "record.setup.music", defaultValue: "Music"),
            value: model.setup.musicSetupValue,
            isConfigured: model.setup.musicIsConfigured,
            systemImage: "music.note",
            iconDiameter: iconDiameter
        ) {
            model.trackFeatureExposure("music")
            model.setup.dismissMusicDiscoveryTip(result: "opened")
            model.setup.setupSheet = .music
        }
        .outboundWarningBadge(isVisible: model.dependencies.musicStore.needsAttention)
        .accessibilityValue(model.dependencies.musicStore.needsAttention
            ? String(localized: "music.attention.accessibility") : model.setup.musicSetupValue)
        .coordinatedTooltip(
            .musicDiscovery,
            isEligible: model.canRequestMusicDiscoveryTip,
            text: String(localized: "record.music.discovery.tip", defaultValue: "Tap to add music"),
            arrowEdge: .bottom
        ))
    }

    var launchAICoachControl: some View {
        setupUtilityButton(
            title: String(localized: "record.ai_coach.title", defaultValue: "AI Coach"),
            value: model.isAICoachEnabled ? String(localized: "common.on", defaultValue: "On") : String(localized: "common.off", defaultValue: "Off"),
            isConfigured: model.isAICoachEnabled
        ) { model.setAICoachEnabled(!model.isAICoachEnabled) }
        .accessibilityIdentifier("LaunchAICoach")
        .accessibilityHint(String(localized: "record.ai_coach.detail", defaultValue: "Get adaptive coaching. With Voice off, advice appears onscreen."))
    }

    func launchVoiceGuideControl(iconDiameter: CGFloat = 34) -> AnyView {
        AnyView(setupUtilityButton(
            title: String(localized: "record.voice_guide.title", defaultValue: "Voice"),
            value: model.isVoiceGuideExplicitlyUnavailable
                ? String(localized: "record.voice_guide.unavailable.short", defaultValue: "Unavailable")
                : (model.isVoiceGuideEnabled
                    ? String(localized: "common.on", defaultValue: "On")
                    : String(localized: "common.off", defaultValue: "Off")),
            isConfigured: model.voiceGuideSpeechEnabled,
            systemImage: model.voiceGuideSpeechEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
            iconDiameter: iconDiameter
        ) {
            model.dependencies.tooltipCoordinator.dismiss(.voiceGuide, outcome: "opened")
            model.setVoiceGuideEnabled(
                model.isVoiceGuideExplicitlyUnavailable ? true : !model.isVoiceGuideEnabled
            )
        }
        .coordinatedTooltip(
            .voiceGuide,
            isEligible: host.isVisible && !model.showCamera && model.dependencies.activityStore.activities.count == 1,
            text: String(localized: "tooltip.voice_guide", defaultValue: "Hear announcements and coaching while you move"),
            arrowEdge: .bottom
        ))
    }

    func launchCheerMeOnControl(iconDiameter: CGFloat = 34) -> AnyView {
        AnyView(setupUtilityButton(
            title: String(localized: "record.setup.cheer_me_on", defaultValue: "Cheer me on"),
            value: model.setup.liveTrackValue,
            isConfigured: model.dependencies.liveShareStore.isArmedForNextActivity,
            systemImage: "hands.clap.fill",
            iconDiameter: iconDiameter
        ) {
            model.dependencies.tooltipCoordinator.dismiss(.cheerMeOn, outcome: "opened")
            model.setup.showsTrustedContacts = true
        }
        .coordinatedTooltip(
            .cheerMeOn,
            isEligible: host.isVisible && !model.showCamera && model.dependencies.socialStore.connections.contains { $0.status == "accepted" },
            text: String(localized: "tooltip.cheer_me_on", defaultValue: "Invite loved ones to follow along and cheer you on"),
            arrowEdge: .bottom
        ))
    }

    var launchWatchRecorderControl: some View {
        Button {
            model.startWatchApp.toggle()
            model.track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("watch_app"),
                .selectionType: .string(model.startWatchApp ? "enabled" : "disabled")
            ]))
        } label: {
            utilityButtonLabel(
                String(localized: "watch.app.toggle", defaultValue: "Watch app"),
                isConfigured: model.startWatchApp
            )
        }
        .buttonStyle(.plain)
        .accessibilityValue(model.startWatchApp
            ? String(localized: "common.on", defaultValue: "On")
            : String(localized: "common.off", defaultValue: "Off"))
        .accessibilityHint(String(localized: "watch.app.toggle.hint", defaultValue: "Start Plainstride on Apple Watch when you start an activity."))
        .accessibilityAddTraits(model.startWatchApp ? .isSelected : [])
    }

    var launchEnvironmentControl: AnyView {
        AnyView(setupUtilityButton(
            title: model.setup.indoorOutdoorLabel,
            value: model.setup.indoorOutdoorLabel,
            isConfigured: true
        ) {
            model.setup.isIndoorSession.toggle()
            model.track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("environment"),
                .selectionType: .string(model.setup.isIndoorSession ? "indoor" : "outdoor")
            ]))
        })
    }

    var launchPauseAtGoalControl: AnyView {
        guard model.isSetupPauseAtGoalAvailable else { return AnyView(EmptyView()) }
        let enabled = model.autoStopAtGoalEnabled
        return AnyView(setupUtilityButton(
            title: String(localized: "today.stop.at.goal", defaultValue: "Pause at goal"),
            value: enabled
                ? String(localized: "common.on", defaultValue: "On")
                : String(localized: "common.off", defaultValue: "Off"),
            isConfigured: enabled
        ) {
            model.toggleSetupPauseAtGoal()
        })
    }

    var launchCompanionControl: AnyView {
        guard model.setup.isCompanionControlAvailable else { return AnyView(EmptyView()) }
        let isSelected = model.setup.companionType != nil
        return AnyView(
            Button {
                model.toggleCompanionContext()
            } label: {
                Text(ActivityCompanionType.dog.displayName)
                    .outboundTextStyle(.compactButton)
                .foregroundStyle(isSelected ? theme.actionForegroundColor : Color.primary)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(
                    isSelected ? theme.actionColor : Color(.secondarySystemBackground),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .stroke(isSelected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "recording.companion.accessibility", defaultValue: "With dog"))
            .accessibilityValue(String(localized: "activity.companion.dog.title", defaultValue: "With dog"))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(String(localized: "recording.companion.accessibility_hint", defaultValue: "Tags this activity as taken with your dog"))
        )
    }

    var launchGoalPillRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.setup.availableManualGoalModes, id: \.self) { mode in
                    launchGoalPill(mode)
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityIdentifier("activity.launch.modes")
    }

    var contextualStartControl: some View {
        Button(action: { model.ensureLocationReadyThenStart() }) {
            VStack(spacing: 1) {
                Group {
                    if model.isStartingActivity {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.title3.weight(.black))
                            .offset(x: 1)
                    }
                }
                .frame(width: 54, height: 54)
                .foregroundStyle(theme.actionForegroundColor)
                .background(theme.actionColor, in: Circle())
                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 5))
                .shadow(color: theme.actionColor.opacity(0.28), radius: 10, y: 5)

                Text(String(localized: "record.start.short", defaultValue: "Start"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(theme.actionColor)
                    .textCase(.uppercase)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.isStartingActivity)
        .accessibilityLabel(model.isStartingActivity ? String(localized: "record.start.preparing", defaultValue: "Preparing activity") : (model.setup.plannedIntent ?? .freestyleRun).startLabel)
        .accessibilityHint(String(localized: "record.start.accessibility_hint", defaultValue: "Starts the prepared activity"))
    }

    func launchWorkoutButton(_ choice: LaunchWorkoutChoice) -> some View {
        Button {
            model.selectWorkoutChoice(choice)
        } label: {
            VStack(spacing: 5) {
                Image(systemName: choice.systemImage)
                    .font((host.isEmbeddedInToday ? Font.title3 : .body).weight(.semibold))
                if !host.isEmbeddedInToday {
                    Text(choice.title)
                        .outboundTextStyle(.compactButton)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
            }
            .foregroundStyle(choice == model.setup.selectedWorkoutChoice ? theme.actionForegroundColor : Color.primary)
            .frame(
                width: host.isEmbeddedInToday ? 52 : ActivityLaunchLayout.controlWidth,
                height: host.isEmbeddedInToday ? 52 : ActivityLaunchLayout.controlHeight
            )
            .background(
                choice == model.setup.selectedWorkoutChoice ? theme.actionColor : Color(.secondarySystemBackground),
                in: host.isEmbeddedInToday
                    ? AnyShape(Circle())
                    : AnyShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            )
            .overlay {
                (host.isEmbeddedInToday
                    ? AnyShape(Circle())
                    : AnyShape(RoundedRectangle(cornerRadius: 15, style: .continuous)))
                    .stroke(choice == model.setup.selectedWorkoutChoice ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("activity.workout.\(choice.id)")
        .accessibilityLabel(choice.title)
        .accessibilityValue(choice.accessibilityValue(
            plannedIntent: model.setup.plannedWorkoutIntent,
            curatedIntent: model.setup.curatedWorkoutIntent,
            selectedMode: model.setup.selectedGoalMode,
            manualGoal: model.setup.manualActivityGoal,
            unitSystem: model.dependencies.measurementPreferences.unitSystem
        ))
        .accessibilityAddTraits(choice == model.setup.selectedWorkoutChoice ? .isSelected : [])
    }

    func launchGoalPill(_ mode: SessionGoalMode) -> some View {
        let isSelected = mode == model.setup.selectedGoalMode
        return Button {
            model.selectLaunchMode(mode)
        } label: {
            Text(mode.pillTitle)
                .outboundTextStyle(.compactButton)
                .foregroundStyle(isSelected ? theme.actionForegroundColor : Color.primary)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(isSelected ? theme.actionColor : Color(.systemBackground).opacity(0.88), in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(isSelected ? Color.clear : Color.primary.opacity(0.1), lineWidth: 1)
                }
                .shadow(color: .black.opacity(isSelected ? 0.12 : 0.07), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("activity.mode.\(mode.rawValue)")
        .accessibilityLabel(mode.pillTitle)
        .accessibilityValue(
            mode == .curated && isSelected
                ? model.setup.curatedWorkoutIntent?.title ?? mode.compactValue(goal: nil)
                : mode.compactValue(goal: isSelected ? model.setup.manualActivityGoal : model.setup.manualDraftGoal(for: mode))
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    func setupUtilityButton(
        title: String,
        value: String,
        isConfigured: Bool,
        systemImage: String? = nil,
        iconDiameter: CGFloat = 34,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            utilityButtonLabel(title, isConfigured: isConfigured, systemImage: systemImage, iconDiameter: iconDiameter)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    @ViewBuilder
    func utilityButtonLabel(_ title: String, isConfigured: Bool, systemImage: String? = nil, iconDiameter: CGFloat = 34) -> some View {
        if host.isEmbeddedInToday, let systemImage {
            Image(systemName: systemImage)
                .font(.system(size: 18 + (iconDiameter - 34) / 3, weight: .semibold))
                .foregroundStyle(isConfigured ? theme.actionForegroundColor : Color.primary)
                .frame(width: iconDiameter, height: iconDiameter)
                .background(isConfigured ? theme.actionColor : Color(.systemFill), in: Circle())
                .frame(width: 44, height: 44)
                .outboundTapTarget()
        } else {
        Text(title)
            .font((host.isEmbeddedInToday ? Font.caption : .subheadline).weight(.semibold))
            .foregroundStyle(isConfigured ? theme.actionForegroundColor : Color.primary)
            .lineLimit(host.isEmbeddedInToday ? 2 : 1)
            .multilineTextAlignment(.center)
            .padding(.horizontal, host.isEmbeddedInToday ? 3 : 14)
            .frame(minWidth: 44, maxWidth: host.isEmbeddedInToday ? .infinity : nil, minHeight: 44)
            .background(
                isConfigured ? theme.actionColor : Color(.secondarySystemBackground),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .stroke(isConfigured ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
    }

    var launchShoeControl: AnyView {
        if model.dependencies.gearStore.activeShoes.isEmpty {
            AnyView(setupUtilityButton(
                title: String(localized: "record.setup.shoes", defaultValue: "Shoes"),
                value: String(localized: "common.none", defaultValue: "None"),
                isConfigured: false
            ) {
                model.dependencies.tooltipCoordinator.dismiss(.shoes, outcome: "opened")
                model.openAddShoe()
            }
            .coordinatedTooltip(
                .shoes,
                isEligible: host.isVisible && !model.showCamera && model.dependencies.activityStore.activities.count >= 1,
                text: String(localized: "tooltip.shoes", defaultValue: "Track mileage and know when to replace your shoes"),
                arrowEdge: .bottom
            ))
        } else {
            AnyView(Menu {
                ForEach(model.setup.sessionShoeMenuItems) { shoe in
                    Button {
                        model.setup.selectedSessionShoeID = shoe.id
                        model.track(.init(.shoeSelected, properties: [.selectionType: .string("active_shoe")]))
                    } label: {
                        shoeMenuLabel(shoe)
                    }
                }
                Divider()
                Button(action: model.openAddShoe) {
                    Label(
                        String(localized: "record.shoes.new", defaultValue: "New Shoe"),
                        systemImage: "plus"
                    )
                }
            } label: {
                utilityButtonLabel(
                    String(localized: "record.setup.shoes", defaultValue: "Shoes"),
                    isConfigured: model.setup.selectedSessionShoe != nil
                )
            }
            .menuOrder(.fixed)
            .accessibilityLabel(String(localized: "record.setup.shoes", defaultValue: "Shoes"))
            .accessibilityValue(model.setup.selectedSessionShoe?.displayName ?? String(localized: "common.none", defaultValue: "None")))
        }
    }

    var photoLaunchControl: some View {
        Button(action: model.handlePreActivityPhotoAction) {
            ZStack(alignment: .bottomTrailing) {
                if let photo = model.preActivityPhoto {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(theme.actionColor, lineWidth: 2))

                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: 17, height: 17)
                        .background(Color.green, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .offset(x: 2, y: 2)
                } else {
                    Circle()
                        .fill(theme.actionColor)
                        .frame(width: 52, height: 52)
                        .overlay {
                            Image(systemName: "camera.fill")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(theme.actionForegroundColor)
                        }
                }
            }
            .frame(width: 56, height: ActivityLaunchLayout.controlHeight)
            .contentShape(Rectangle())
            .shadow(color: theme.actionColor.opacity(0.24), radius: 7, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "record.photo.control", defaultValue: "Photo"))
        .accessibilityValue(model.photoAccessibilityValue)
    }

    func launchUtilityButton(
        title: String,
        systemImage: String,
        isConfigured: Bool,
        accessibilityValue: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack(alignment: .bottomTrailing) {
                launchUtilityIcon(systemImage: systemImage, isConfigured: isConfigured)
                if isConfigured { configuredBadge }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
    }

    func launchUtilityIcon(systemImage: String, isConfigured: Bool) -> some View {
        Image(systemName: systemImage)
            .font(.headline.weight(.bold))
            .foregroundStyle(isConfigured ? Color.white : Color.orange)
            .frame(width: 52, height: 52)
            .background(isConfigured ? Color.orange : Color(.secondarySystemBackground), in: Circle())
    }

    var configuredBadge: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 8, weight: .black))
            .foregroundStyle(.white)
            .frame(width: 17, height: 17)
            .background(Color.green, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
    }

    @ViewBuilder
    var shoeLaunchControl: some View {
        if model.dependencies.gearStore.activeShoes.isEmpty {
            launchUtilityButton(
                title: String(localized: "record.setup.shoes", defaultValue: "Shoes"),
                systemImage: "shoeprints.fill",
                isConfigured: false,
                accessibilityValue: String(localized: "record.shoes.none_accessibility", defaultValue: "No shoes configured")
            ) { model.openAddShoe() }
        } else {
            Menu {
                ForEach(model.setup.sessionShoeMenuItems) { shoe in
                    Button {
                        model.setup.selectedSessionShoeID = shoe.id
                        model.track(.init(.shoeSelected, properties: [.selectionType: .string("active_shoe")]))
                    } label: {
                        shoeMenuLabel(shoe)
                    }
                }
                Divider()
                Button(action: model.openAddShoe) {
                    Label(
                        String(localized: "record.shoes.new", defaultValue: "New Shoe"),
                        systemImage: "plus"
                    )
                }
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    launchUtilityIcon(systemImage: "shoeprints.fill", isConfigured: model.setup.selectedSessionShoe != nil)
                    if model.setup.selectedSessionShoe != nil { configuredBadge }
                }
            }
            .menuOrder(.fixed)
            .accessibilityLabel(String(localized: "record.setup.shoes", defaultValue: "Shoes"))
            .accessibilityValue(model.setup.selectedSessionShoe?.displayName ?? String(localized: "common.none", defaultValue: "None"))
        }
    }
}
