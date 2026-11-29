import SwiftUI
import Combine
import OSLog

/// One shell-owned configuration snapshot. Visibility fails closed; Plus policy is independent.
@MainActor
final class RewardsFeatureControlStore: ObservableObject {
    @Published private(set) var paywallEnabled = false
    @Published private var rewardsEnabled = false
    private var accountID: String?
    private var fetchedAt: Date?
    private var requestID: UUID?
    private static let logger = Logger(subsystem: "plainstride.outbound", category: "FeatureControls")

    var rewardsCenterEnabled: Bool {
        accountID == AuthStore.currentUserId && rewardsEnabled
    }

    func refresh() async {
        let account = AuthStore.currentUserId
        if accountID != account {
            accountID = account
            fetchedAt = nil
            requestID = nil
            rewardsEnabled = false
            paywallEnabled = false
        }
        guard account != nil, requestID == nil else { return }
        if let fetchedAt, Date().timeIntervalSince(fetchedAt) < 60 { return }
        let request = UUID()
        requestID = request
        defer { if requestID == request { requestID = nil } }
        do {
            let status = try await APIClient.shared.fetchRewardsStatus()
            guard !Task.isCancelled, requestID == request, account == AuthStore.currentUserId else { return }
            paywallEnabled = status.featureControls.paywallEnabled
            rewardsEnabled = status.featureControls.rewardsCenterEnabled
            fetchedAt = Date()
        } catch {
            guard !Task.isCancelled, requestID == request, account == AuthStore.currentUserId else { return }
            rewardsEnabled = false
            let failure = error as NSError
            Self.logger.error("Feature controls refresh failed; rewards hidden. domain=\(failure.domain, privacy: .public) code=\(failure.code)")
        }
    }
}

/// Applies the same authoritative visibility rule to restored and nested destinations.
struct RewardsVisibilityGate<Content: View>: View {
    @EnvironmentObject private var controls: RewardsFeatureControlStore
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            if controls.rewardsCenterEnabled { content() }
        }
        .task {
            await controls.refresh()
            if !controls.rewardsCenterEnabled { dismiss() }
        }
        .onChange(of: controls.rewardsCenterEnabled) { _, enabled in
            if !enabled { dismiss() }
        }
    }
}
