import SwiftUI
import Combine

/// A transient, presentation-local confirmation. Restored sharing never requests it.
@MainActor
final class LiveLocationSharingNotice: ObservableObject {
    @Published var isPresented = false
    private var confirmAction: (() -> Task<Void, Never>?)?
    private var isConfirming = false

    static var message: String {
        String(localized: "run_together.location_notice.message", defaultValue: "People sharing in this run and the organizer can see your precise location, pace, and distance while you record this workout. You can stop sharing at any time.")
    }

    func request(isValid: @escaping () -> Bool, action: @escaping () -> Task<Void, Never>) {
        guard !isPresented, !isConfirming, isValid() else { return }
        let account = AuthStore.currentUserId
        confirmAction = {
            guard AuthStore.currentUserId == account, isValid() else { return nil }
            return action()
        }
        isPresented = true
    }

    func confirm() {
        let action = confirmAction
        confirmAction = nil
        isPresented = false
        guard let task = action?() else { return }
        isConfirming = true
        Task {
            await task.value
            isConfirming = false
        }
    }

    func cancel() {
        confirmAction = nil
        isPresented = false
    }
}

private struct LiveLocationSharingNoticeModifier: ViewModifier {
    let contextID: String?
    @ObservedObject var notice: LiveLocationSharingNotice
    @Environment(\.analyticsManager) private var analyticsManager

    func body(content: Content) -> some View {
        content.background {
            // Scope the native alert's neutral tint to its own presenter, so the
            // surrounding card and its controls retain the selected app theme.
            Color.clear
                .alert(String(localized: "run_together.location_notice.title", defaultValue: "Share live location?"), isPresented: $notice.isPresented) {
                    Button(String(localized: "run_together.location_notice.confirm", defaultValue: "Share live location")) { notice.confirm() }
                    Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) { notice.cancel() }
                } message: {
                    Text(LiveLocationSharingNotice.message)
                }
                .tint(.primary)
        }
        .onChange(of: notice.isPresented) { _, shown in
            guard shown else { return }
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("run_together_consent"), .result: .string("opened")
            ])) }
        }
        .onChange(of: contextID) { _, _ in notice.cancel() }
        .onChange(of: AuthStore.currentUserId) { _, _ in notice.cancel() }
        .onDisappear { notice.cancel() }
    }
}

extension View {
    func liveLocationSharingNotice(_ notice: LiveLocationSharingNotice, contextID: String?) -> some View {
        modifier(LiveLocationSharingNoticeModifier(contextID: contextID, notice: notice))
    }
}
