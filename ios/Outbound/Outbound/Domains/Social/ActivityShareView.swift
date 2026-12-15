import SwiftUI

/// One mutation owner serializes explicit weekly enable/share and revoke operations.
struct ActivityShareView: View {
    let event: ActivityEventDTO
    let weeklyEligible: Bool
    let occurrenceEligible: Bool
    @ObservedObject var socialStore: TogetherStore
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var weekly = false
    @State private var weeklyEnabled: Bool
    @State private var weeklyURL: URL?
    @State private var updating = false
    @State private var toast: String?

    init(event: ActivityEventDTO, weeklyEligible: Bool, weeklyEnabled: Bool, occurrenceEligible: Bool, socialStore: TogetherStore) {
        self.event = event
        self.weeklyEligible = weeklyEligible
        self.occurrenceEligible = occurrenceEligible
        self.socialStore = socialStore
        _weeklyEnabled = State(initialValue: weeklyEnabled)
    }

    private var isWeekly: Bool { !occurrenceEligible || weekly }

    var body: some View {
        VStack(spacing: 0) {
            if weeklyEligible && occurrenceEligible {
                Picker(String(localized: "activity.share.title", table: "WeeklyRunGuests"), selection: $weekly) {
                    Text(String(localized: "activity.share.this", table: "WeeklyRunGuests")).tag(false)
                    Text(String(localized: "activity.share.weekly", table: "WeeklyRunGuests")).tag(true)
                }
                .pickerStyle(.segmented).padding(OutboundSpacing.standard)
                .disabled(updating)
            }
            if isWeekly && weeklyURL == nil {
                VStack(spacing: OutboundSpacing.standard) {
                    Text(String(localized: "weekly_guests.explanation", table: "WeeklyRunGuests"))
                    Button(String(localized: weeklyEnabled ? "activity.share.weekly" : "activity.share.enable", table: "WeeklyRunGuests")) {
                        Task { await prepareWeeklyShare() }
                    }
                    .buttonStyle(OutboundButtonStyle(.primary)).disabled(updating)
                    if updating { ProgressView() }
                }.padding(OutboundSpacing.standard)
                Spacer()
            } else {
                SocialInvitationQRCodeView(subject: event.title, startsAt: isWeekly ? nil : event.startsAt,
                    membersOnly: !isWeekly && event.group != nil, source: isWeekly ? "weekly_series" : "scheduled_activity") {
                    if isWeekly { return weeklyURL }
                    return await socialStore.invitationURL(forActivityEvent: event.id, publishesLegacyState: false, scope: "occurrence")
                }
                .id(isWeekly)
            }
            if isWeekly && weeklyEnabled {
                Button(String(localized: "weekly_guests.stop", table: "WeeklyRunGuests"), role: .destructive) {
                    Task { await stopWeeklyShare() }
                }.disabled(updating).padding(OutboundSpacing.standard)
            }
        }
        .overlay(alignment: .top) { LiveGroupToast(message: toast) }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            toast = nil
        }
        .navigationTitle(String(localized: "activity.share.title", table: "WeeklyRunGuests"))
    }

    @MainActor private func prepareWeeklyShare() async {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        let url = await socialStore.invitationURL(forActivityEvent: event.id, publishesLegacyState: false, scope: "series")
        if let url {
            weeklyEnabled = true
            weeklyURL = url
        } else {
            toast = String(localized: "weekly_guests.failed", table: "WeeklyRunGuests")
        }
        await trackWeeklyLink(result: url == nil ? "failure" : "enabled")
    }

    @MainActor private func stopWeeklyShare() async {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        let state = await socialStore.setWeeklyRunGuestLink(id: event.id, enabled: false)
        if let state {
            weeklyEnabled = state.invitationURL != nil
            weeklyURL = nil
            if occurrenceEligible { weekly = false }
        } else {
            toast = String(localized: "weekly_guests.failed", table: "WeeklyRunGuests")
        }
        await trackWeeklyLink(result: state == nil ? "failure" : "revoked")
    }

    @MainActor private func trackWeeklyLink(result: String) async {
        await analyticsManager?.track(.init(.featureExposed, properties: [
            .feature: .string("weekly_run_guest_link"), .result: .string(result)
        ]))
    }
}
