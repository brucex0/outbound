import Combine
import SwiftUI

enum TooltipBudget: Sendable, Equatable {
    case discovery
    case contextual
}

/// A discovery tooltip and its scheduling policy. Add new tips here, then attach
/// them to their anchor with `coordinatedTooltip`.
struct AppTooltip: Hashable, Sendable {
    let id: String
    let analyticsFeature: String
    let priority: Int
    let maximumPresentations: Int
    let delay: Duration
    let budget: TooltipBudget
    let legacyDismissedKey: String?
    var persistenceVersion = 1
    var usesSessionBudget = false
    var bypassesDailyBudget = false
    var retiresOnOpen = false

    static let todaySportSelector = AppTooltip(
        id: "today_sport_selector",
        analyticsFeature: "today_sport_selector_tip",
        priority: 700,
        maximumPresentations: 3,
        delay: .milliseconds(650),
        budget: .discovery,
        legacyDismissedKey: nil,
        persistenceVersion: 3,
        usesSessionBudget: true,
        bypassesDailyBudget: true
    )

    static let todayMoreOptions = AppTooltip(
        id: "today_more_options",
        analyticsFeature: "today_more_options_tip",
        priority: 690,
        maximumPresentations: 1,
        delay: .milliseconds(650),
        budget: .discovery,
        legacyDismissedKey: nil,
        usesSessionBudget: true,
        bypassesDailyBudget: true,
        retiresOnOpen: true
    )

    static let activityOverflow = AppTooltip(
        id: "activity_overflow",
        analyticsFeature: "activity_overflow_tip",
        priority: 300,
        maximumPresentations: 2,
        delay: .milliseconds(650),
        budget: .discovery,
        legacyDismissedKey: "activity_overflow_tip_dismissed_v1"
    )

    static let musicDiscovery = AppTooltip(
        id: "music_discovery",
        analyticsFeature: "music_discovery_tip",
        priority: 200,
        maximumPresentations: 1,
        delay: .milliseconds(650),
        budget: .discovery,
        legacyDismissedKey: "music_discovery_tip_dismissed_v1"
    )

    static let photoManagement = AppTooltip(
        id: "photo_management",
        analyticsFeature: "photo_management_tip",
        priority: 600,
        maximumPresentations: 1,
        delay: .milliseconds(450),
        budget: .contextual,
        legacyDismissedKey: nil
    )

    static let saveRoute = AppTooltip(
        id: "save_route",
        analyticsFeature: "save_route_tip",
        priority: 500,
        maximumPresentations: 1,
        delay: .milliseconds(450),
        budget: .contextual,
        legacyDismissedKey: nil
    )

    static let cheerMeOn = AppTooltip(
        id: "cheer_me_on",
        analyticsFeature: "cheer_me_on_tip",
        priority: 250,
        maximumPresentations: 1,
        delay: .milliseconds(650),
        budget: .discovery,
        legacyDismissedKey: nil
    )

    static let voiceGuide = AppTooltip(
        id: "voice_guide",
        analyticsFeature: "voice_guide_tip",
        priority: 225,
        maximumPresentations: 1,
        delay: .milliseconds(650),
        budget: .discovery,
        legacyDismissedKey: nil
    )

    static let shoes = AppTooltip(
        id: "shoes",
        analyticsFeature: "shoes_tip",
        priority: 175,
        maximumPresentations: 1,
        delay: .milliseconds(650),
        budget: .discovery,
        legacyDismissedKey: nil
    )

    static let swipeToMap = AppTooltip(
        id: "swipe_to_map",
        analyticsFeature: "swipe_to_map_tip",
        priority: 150,
        maximumPresentations: 1,
        delay: .milliseconds(650),
        budget: .discovery,
        legacyDismissedKey: nil
    )
}

@MainActor
final class TooltipCoordinator: ObservableObject {
    @Published private(set) var presentedTooltip: AppTooltip?

    private let analyticsManager: AnalyticsManager
    private let defaults: UserDefaults
    // A launch/process is one app session; tab, scene and background changes
    // do not start another. All app-level coordinator instances share this token.
    private static let processSessionID = UUID().uuidString
    private let sessionID: String
    private var candidates: [String: AppTooltip] = [:]
    private var selectionTask: Task<Void, Never>?
    private var discoverySuspensionOwners: Set<UUID> = []
    private let dailyPresentationLimit = 1

    init(analyticsManager: AnalyticsManager, defaults: UserDefaults = .standard, sessionID: String? = nil) {
        self.analyticsManager = analyticsManager
        self.defaults = defaults
        self.sessionID = sessionID ?? Self.processSessionID
    }

    /// Explicit consent takes priority over optional discovery popovers. A
    /// suspension does not mark a tip dismissed or change its learned state.
    func setDiscoveryPresentationSuspended(_ suspended: Bool, owner: UUID) {
        if suspended {
            discoverySuspensionOwners.insert(owner)
            if let presentedTooltip, presentedTooltip.budget == .discovery {
                if presentedTooltip.usesSessionBudget { candidates[presentedTooltip.id] = presentedTooltip }
                self.presentedTooltip = nil
            }
        } else {
            discoverySuspensionOwners.remove(owner)
            scheduleSelection()
        }
    }

    func request(_ tooltip: AppTooltip) {
        guard isEligible(tooltip) else { return }
        candidates[tooltip.id] = tooltip
        scheduleSelection()
    }

    /// Removes an off-screen anchor without treating the tooltip as learned.
    func withdraw(_ tooltip: AppTooltip) {
        candidates.removeValue(forKey: tooltip.id)
        guard presentedTooltip?.id == tooltip.id else { return }
        presentedTooltip = nil
        if candidates.values.contains(where: \.usesSessionBudget) { scheduleSelection() }
    }

    func dismiss(_ tooltip: AppTooltip, outcome: String = "dismissed") {
        candidates.removeValue(forKey: tooltip.id)
        let wasPresented = presentedTooltip?.id == tooltip.id
        // Session-budget instructions close only this presentation. Other tips
        // retain their existing permanent-dismissal policy.
        if !tooltip.usesSessionBudget || (tooltip.retiresOnOpen && outcome == "opened") {
            defaults.set(true, forKey: dismissedKey(for: tooltip))
        }
        if wasPresented {
            presentedTooltip = nil
            trackDismissal(tooltip, outcome: outcome)
            if candidates.values.contains(where: \.usesSessionBudget) { scheduleSelection() }
        }
    }

    /// Called by the mounted callout, not by the scheduler. A pending or
    /// consent-blocked instruction does not consume a qualifying app session.
    func recordDisplayed(_ tooltip: AppTooltip) {
        guard tooltip.usesSessionBudget, isPresented(tooltip),
              defaults.string(forKey: sessionKey(for: tooltip)) != sessionID else { return }
        defaults.set(sessionID, forKey: sessionKey(for: tooltip))
        defaults.set(presentationCount(for: tooltip) + 1, forKey: presentationKey(for: tooltip))
        trackExposure(tooltip)
    }

    func isPresented(_ tooltip: AppTooltip) -> Bool {
        presentedTooltip?.id == tooltip.id
    }

    func canEventuallyPresent(_ tooltip: AppTooltip) -> Bool {
        isEligible(tooltip)
    }

    private func presentNextIfPossible() {
        guard presentedTooltip == nil else { return }
        let eligibleCandidates = candidates.values.filter {
            isEligible($0) && ($0.budget == .contextual
                || (discoverySuspensionOwners.isEmpty && ($0.bypassesDailyBudget || presentationsToday < dailyPresentationLimit)))
        }
        guard let next = eligibleCandidates
                .sorted(by: tooltipOrder)
                .first
        else { return }

        // Preserve pending session-budget instructions until their anchor can display.
        // Existing discovery tips still do not cascade after another closes.
        candidates = candidates.filter { $0.key != next.id && $0.value.usesSessionBudget }
        presentedTooltip = next
        if !next.usesSessionBudget {
            defaults.set(presentationCount(for: next) + 1, forKey: presentationKey(for: next))
        }
        if next.budget == .discovery && !next.bypassesDailyBudget {
            let priorDailyCount = presentationsToday
            defaults.set(todayStamp, forKey: dailyStampKey)
            defaults.set(priorDailyCount + 1, forKey: dailyCountKey)
        }
        if !next.usesSessionBudget { trackExposure(next) }
    }

    private func trackExposure(_ tooltip: AppTooltip) {
        Task {
            await analyticsManager.track(.init(.featureExposed, properties: [
                .feature: .string(tooltip.analyticsFeature)
            ]))
        }
    }

    private func scheduleSelection() {
        selectionTask?.cancel()
        selectionTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                return
            }
            self?.presentNextIfPossible()
        }
    }

    private func isEligible(_ tooltip: AppTooltip) -> Bool {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-OutboundDemoCapture") {
            return false
        }
#endif
        let legacyDismissed = tooltip.legacyDismissedKey.map(defaults.bool(forKey:)) ?? false
        let permanentlyDismissed = (!tooltip.usesSessionBudget || tooltip.retiresOnOpen)
            && defaults.bool(forKey: dismissedKey(for: tooltip))
        return !legacyDismissed
            && !permanentlyDismissed
            && presentationCount(for: tooltip) < tooltip.maximumPresentations
            && (!tooltip.usesSessionBudget || defaults.string(forKey: sessionKey(for: tooltip)) != sessionID)
    }

    private func tooltipOrder(_ lhs: AppTooltip, _ rhs: AppTooltip) -> Bool {
        if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
        return lhs.id < rhs.id
    }

    private func presentationCount(for tooltip: AppTooltip) -> Int {
        defaults.integer(forKey: presentationKey(for: tooltip))
    }

    private func trackDismissal(_ tooltip: AppTooltip, outcome: String) {
        Task {
            await analyticsManager.track(.init(.activityConfigurationChanged, properties: [
                .changeType: .string("coordinated_tooltip"),
                .selectionType: .string(outcome),
                .sourceType: .string(tooltip.id)
            ]))
        }
    }

    private var todayStamp: String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }

    private var presentationsToday: Int {
        defaults.string(forKey: dailyStampKey) == todayStamp
            ? defaults.integer(forKey: dailyCountKey)
            : 0
    }

    private func dismissedKey(for tooltip: AppTooltip) -> String { "tooltip.\(tooltip.id).dismissed.v\(tooltip.persistenceVersion)" }
    private func presentationKey(for tooltip: AppTooltip) -> String { "tooltip.\(tooltip.id).presentations.v\(tooltip.persistenceVersion)" }
    private func sessionKey(for tooltip: AppTooltip) -> String { "tooltip.\(tooltip.id).last_session.v\(tooltip.persistenceVersion)" }
    private let dailyStampKey = "tooltip.daily.stamp.v1"
    private let dailyCountKey = "tooltip.daily.count.v1"
}

private struct TooltipCandidateModifier: ViewModifier {
    @EnvironmentObject private var coordinator: TooltipCoordinator

    let tooltip: AppTooltip
    let isEligible: Bool

    func body(content: Content) -> some View {
        content
            .task(id: isEligible) {
                guard isEligible else {
                    coordinator.withdraw(tooltip)
                    return
                }
                do {
                    try await Task.sleep(for: tooltip.delay)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                coordinator.request(tooltip)
            }
            .onDisappear { coordinator.withdraw(tooltip) }
    }
}

private struct CoordinatedTooltipModifier: ViewModifier {
    @EnvironmentObject private var coordinator: TooltipCoordinator

    let tooltip: AppTooltip
    let isEligible: Bool
    let text: String
    let arrowEdge: Edge

    func body(content: Content) -> some View {
        content
            .tooltipCandidate(tooltip, isEligible: isEligible)
            .popover(
                isPresented: presentation,
                attachmentAnchor: .point(anchorPoint),
                arrowEdge: arrowEdge
            ) {
                OutboundTooltip(text: text) {
                    coordinator.dismiss(tooltip, outcome: "tapped")
                }
            }
    }

    private var anchorPoint: UnitPoint {
        switch arrowEdge {
        case .top: .bottom
        case .bottom: .top
        case .leading: .trailing
        case .trailing: .leading
        }
    }

    private var presentation: Binding<Bool> {
        Binding(
            get: { coordinator.isPresented(tooltip) },
            set: { isPresented in
                if !isPresented { coordinator.dismiss(tooltip) }
            }
        )
    }
}

extension View {
    /// Registers an inline discovery surface with the same scheduling and analytics
    /// as anchored popovers, without presenting a native modal over its controls.
    func tooltipCandidate(_ tooltip: AppTooltip, isEligible: Bool) -> some View {
        modifier(TooltipCandidateModifier(tooltip: tooltip, isEligible: isEligible))
    }

    func coordinatedTooltip(
        _ tooltip: AppTooltip,
        isEligible: Bool,
        text: String,
        arrowEdge: Edge
    ) -> some View {
        modifier(CoordinatedTooltipModifier(
            tooltip: tooltip,
            isEligible: isEligible,
            text: text,
            arrowEdge: arrowEdge
        ))
    }
}
