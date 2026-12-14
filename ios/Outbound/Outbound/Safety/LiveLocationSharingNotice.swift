import SwiftUI
import Combine

/// An explicit sharing-intent confirmation. Remembering the notice never enables sharing.
@MainActor
final class LiveLocationSharingNotice: ObservableObject {
    @Published var isPresented = false
    @Published var doNotShowAgain = false
    private let defaults: UserDefaults
    private let currentAccount: @MainActor () -> String?
    private var requestedAccount: String?

    init(defaults: UserDefaults = .standard, currentAccount: @escaping @MainActor () -> String? = { AuthStore.currentUserId }) {
        self.defaults = defaults
        self.currentAccount = currentAccount
    }

    private func preferenceKey(_ account: String) -> String { "live_location_notice.dismissed.v1.\(account)" }

    private var confirmAction: (() -> Task<Void, Never>?)?
    private var isConfirming = false

    static var message: String {
        String(localized: "run_together.location_notice.message", defaultValue: "People sharing in this run and the organizer can see your precise location, pace, and distance while you record this workout. You can stop sharing at any time.")
    }

    static var confirmationMessage: String {
        String(localized: "run_together.location_notice.compact_message", defaultValue: "Participants and the organizer can see your location, pace, and distance. You can stop sharing at any time.")
    }

    func request(isValid: @escaping () -> Bool, action: @escaping () -> Task<Void, Never>) {
        guard !isPresented, !isConfirming, isValid() else { return }
        let account = currentAccount()
        requestedAccount = account
        doNotShowAgain = false
        confirmAction = { [weak self] in
            guard let self, self.currentAccount() == account, isValid() else { return nil }
            return action()
        }
        if let account, defaults.bool(forKey: preferenceKey(account)) {
            confirm()
        } else {
            isPresented = true
        }
    }

    func confirm() {
        let action = confirmAction
        confirmAction = nil
        isPresented = false
        guard let task = action?() else { return }
        if doNotShowAgain, let account = requestedAccount {
            defaults.set(true, forKey: preferenceKey(account))
        }
        doNotShowAgain = false
        requestedAccount = nil
        isConfirming = true
        Task {
            await task.value
            isConfirming = false
        }
    }

    func cancel() {
        confirmAction = nil
        requestedAccount = nil
        doNotShowAgain = false
        isPresented = false
    }
}

private struct LiveLocationSharingNoticeModifier: ViewModifier {
    let contextID: String?
    @ObservedObject var notice: LiveLocationSharingNotice
    @Environment(\.analyticsManager) private var analyticsManager
    @AccessibilityFocusState private var titleHasFocus: Bool

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $notice.isPresented, onDismiss: notice.cancel) {
            ZStack {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .onTapGesture { notice.cancel() }
                    .accessibilityHidden(true)
                ViewThatFits(in: .vertical) {
                    VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                        disclosure
                        actionButtons
                    }
                    .padding(OutboundSpacing.screen)
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                        ScrollView { disclosure }
                            .scrollBounceBehavior(.basedOnSize)
                        actionButtons
                    }
                    .padding(OutboundSpacing.screen)
                }
                .frame(maxWidth: 360)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.card))
                .padding(OutboundSpacing.screen)
                .accessibilityAction(.escape) { notice.cancel() }
            }
            .presentationBackground(.clear)
        }
        .onChange(of: notice.isPresented) { _, shown in
            guard shown else { notice.cancel(); return }
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("run_together_consent"), .result: .string("opened")
            ])) }
        }
        .onChange(of: contextID) { _, _ in notice.cancel() }
        .onChange(of: AuthStore.currentUserId) { _, _ in notice.cancel() }
        .onDisappear { if !notice.isPresented { notice.cancel() } }
    }

    private var disclosure: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            Text(String(localized: "run_together.location_notice.title", defaultValue: "Share live location?"))
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleHasFocus)
                .onAppear { titleHasFocus = true }
            Text(LiveLocationSharingNotice.confirmationMessage)
                .font(.title3)
                .fixedSize(horizontal: false, vertical: true)
            Button { notice.doNotShowAgain.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: OutboundSpacing.compact) {
                    Image(systemName: notice.doNotShowAgain ? "checkmark.square.fill" : "square")
                        .accessibilityHidden(true)
                    Text(String(localized: "run_together.location_notice.remember", defaultValue: "Do not show again"))
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .outboundTapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("liveLocationNotice.remember")
            .accessibilityValue(notice.doNotShowAgain ? String(localized: "run_together.location_notice.checked", defaultValue: "Checked") : String(localized: "run_together.location_notice.unchecked", defaultValue: "Unchecked"))
            .accessibilityAddTraits(notice.doNotShowAgain ? .isSelected : [])
        }
        .foregroundStyle(.primary)
    }

    private var actionButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: OutboundSpacing.standard) { actions }
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) { actions }
        }
    }

    @ViewBuilder private var actions: some View {
        Button(String(localized: "run_together.location_notice.share", defaultValue: "Share")) { notice.confirm() }
            .buttonStyle(OutboundButtonStyle(.primary))
        Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) { notice.cancel() }
            .buttonStyle(OutboundButtonStyle(.secondary))
    }

}

extension View {
    func liveLocationSharingNotice(_ notice: LiveLocationSharingNotice, contextID: String?) -> some View {
        modifier(LiveLocationSharingNoticeModifier(contextID: contextID, notice: notice))
    }
}
