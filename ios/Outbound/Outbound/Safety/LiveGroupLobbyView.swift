import SwiftUI

/// Scheduled and spontaneous activities share membership, roster and live-map
/// controls. This surface configures sharing; the normal Start owns recording.
struct LiveGroupLobbyView: View {
    @ObservedObject var store: LiveGroupStore
    let intent: SessionIntent?
    @Binding var isSubmittingInvite: Bool
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var inviteText = ""
    @State private var showsJoin = false
    @State private var showsScanner = false
    @State private var inviteToReview: String?
    @State private var showsQRCode = false
    @State private var toast: String?

    private var eventID: String? { intent?.activityEvent?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            if let eventID { GroupActivityPresenceView(eventID: eventID, onEventLoaded: store.refreshEventMetadata) }

            if store.hasOpenRoom {
                Text(store.displayTitle)
                    .outboundTextStyle(.sectionHeading)
                Text(String(localized: "run_together.ready", defaultValue: "You’re ready. Close this and tap Start whenever you want to run."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                LiveGroupParticipantRoster(participants: store.participants)
                ViewThatFits(in: .horizontal) {
                    HStack { managementActions }
                    VStack(alignment: .leading) { managementActions }
                }
            } else if let inviteToReview {
                LiveGroupJoinConsentView(store: store, invite: inviteToReview, isSubmitting: $isSubmittingInvite) {
                    self.inviteToReview = nil
                    showsJoin = false
                }
                Button(String(localized: "common.cancel", defaultValue: "Cancel")) {
                    self.inviteToReview = nil
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
            .frame(minHeight: 44)
                .disabled(store.isJoining || isSubmittingInvite)
            } else {
                Text(eventID == nil
                    ? String(localized: "run_together.setup", defaultValue: "Invite friends and see each other on the live map. Everyone starts and finishes their own recording.")
                    : String(localized: "record.group.event.detail", defaultValue: "Members can join this activity’s live map without an RSVP. Each participant chooses whether to share."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                Text(String(localized: "run_together.consent", defaultValue: "Joining shares your live location with this run’s participants while you record. You can stop sharing at any time."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await createOrJoinEvent() }
                } label: {
                    Text(store.isCreating || store.isJoining
                        ? String(localized: "run_together.preparing", defaultValue: "Preparing…")
                        : (eventID == nil
                            ? String(localized: "run_together.title", defaultValue: "Run together now")
                            : String(localized: "record.group.event.share", defaultValue: "Share live map with attendees")))
                }
                .buttonStyle(OutboundButtonStyle(.primary))
            .frame(minHeight: 44)
                .disabled(store.isCreating || store.isJoining)

                if eventID == nil {
                    Button(String(localized: "run_together.join_title", defaultValue: "Join a run")) { showsJoin.toggle() }
                        .buttonStyle(OutboundButtonStyle(.secondary))
            .frame(minHeight: 44)
                    if showsJoin {
                        TextField(String(localized: "record.group.invite.placeholder", defaultValue: "Invite link or token"), text: $inviteText)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { reviewInvite() }
                        ViewThatFits(in: .horizontal) {
                            HStack { joinActions }
                            VStack(alignment: .leading) { joinActions }
                        }
                    }
                }
            }
#if DEBUG
            if !store.isSharing && inviteToReview == nil {
                Button(eventID == nil
                    ? String(localized: "record.group.debug.start", defaultValue: "Start test group")
                    : String(localized: "record.group.event.debug.start", defaultValue: "Simulate attendees")) {
                    store.startDebugTestGroupRun(intent: intent, center: nil, activityEventID: eventID)
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
                .frame(minHeight: 44)
                .disabled(store.isCreating || store.isJoining)
            }
#endif
        }
        .interactiveDismissDisabled(isSubmittingInvite || store.isJoining)
        .sheet(isPresented: $showsScanner) {
            SocialConnectionQRScannerView(onGroupInvite: { payload in
                showsScanner = false
                inviteToReview = payload
            })
        }
        .sheet(isPresented: $showsQRCode) {
            NavigationStack {
                ScrollView {
                    LiveGroupInviteContent(store: store, intent: intent)
                        .padding(OutboundSpacing.screen)
                }
                .navigationTitle(String(localized: "common.invite", defaultValue: "Invite"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "common.done", defaultValue: "Done")) { showsQRCode = false }
                    }
                }
            }
        }
        .onChange(of: store.lastErrorMessage) { _, message in toast = message }
        .overlay(alignment: .top) { LiveGroupToast(message: toast) }
        .task(id: toast) {
            guard toast != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    @ViewBuilder private var managementActions: some View {
        if !store.isSharing, let eventID = eventID ?? store.activeSession?.activityEventId {
            Button(String(localized: "record.group.event.share", defaultValue: "Share live map with attendees")) {
                Task { await store.joinActivityEvent(eventID) }
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .frame(minHeight: 44)
            .disabled(store.isJoining)
        }
        if store.currentInvitationURL != nil {
            Button(String(localized: "common.invite", defaultValue: "Invite")) {
                showsQRCode = true
                trackFeature("run_together_invite", result: "opened")
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .frame(minHeight: 44)
        }
        if store.isDirectInviteEvent && store.canManageRoom {
            LiveGroupEndRunButton(store: store) { store.end() }
        } else {
            Button(role: .destructive) {
                if store.isDirectInviteEvent { store.leaveRoom() }
                else { store.leave() }
            } label: {
                Text(!store.isDirectInviteEvent
                    ? String(localized: "record.group.event.stop", defaultValue: "Stop sharing")
                    : String(localized: "run_together.leave", defaultValue: "Leave run"))
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .frame(minHeight: 44)
        }
    }

    @ViewBuilder private var joinActions: some View {
        Button(String(localized: "run_together.review_invite", defaultValue: "Review invite"), action: reviewInvite)
            .buttonStyle(OutboundButtonStyle(.primary))
            .frame(minHeight: 44)
            .disabled(inviteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button(String(localized: "run_together.scan", defaultValue: "Scan code")) { showsScanner = true }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .frame(minHeight: 44)
    }

    private func reviewInvite() {
        let trimmed = inviteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        inviteToReview = trimmed
    }

    private func createOrJoinEvent() async {
        guard !store.isSharing, !store.isJoining, !store.isCreating else { return }
        if let eventID {
            await analyticsManager?.track(.init(.groupRunJoinAttempted))
            await store.joinActivityEvent(eventID)
            if store.isSharing { await analyticsManager?.track(.init(.groupRunJoined, properties: [
                            .participantCountBucket: .string(ProductAnalyticsBucket.count(store.participants.count))
                        ])) }
        } else {
            await analyticsManager?.track(.init(.groupRunCreateAttempted))
            _ = await store.createGroup(intent: intent)
            if store.hasOpenRoom { await analyticsManager?.track(.init(.groupRunCreated, properties: [
                            .participantCountBucket: .string(ProductAnalyticsBucket.count(store.participants.count))
                        ])) }
        }
    }

    private func trackFeature(_ feature: String, result: String) {
        Task { await analyticsManager?.track(.init(.featureExposed, properties: [
            .feature: .string(feature), .result: .string(result)
        ])) }
    }
}

/// Shared by pasted/scanned invites and inbound links. We cannot preview host or
/// route without joining; describe only the context known before consent.
struct LiveGroupJoinConsentView: View {
    @ObservedObject var store: LiveGroupStore
    let invite: String
    @Binding var isSubmitting: Bool
    let onJoined: () -> Void
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var toast: String?

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            Label(String(localized: "run_together.invited", defaultValue: "You’re invited to run together"), systemImage: "person.2.fill")
                .outboundTextStyle(.sectionHeading)
            Text(String(localized: "run_together.invite_context", defaultValue: "This invitation opens a shared live map for an unscheduled run. Start and finish your own recording from Today."))
                .outboundTextStyle(.supporting)
                .foregroundStyle(.secondary)
            Text(String(localized: "run_together.consent", defaultValue: "Joining shares your live location with this run’s participants while you record. You can stop sharing at any time."))
                .outboundTextStyle(.supporting)
                .foregroundStyle(.secondary)
            if store.isSharing {
                Text(String(localized: "run_together.active_conflict", defaultValue: "You’re already sharing with another run. Leave or end that run before joining this one."))
                    .outboundTextStyle(.supporting)
            }
            Button {
                guard !isSubmitting, !store.isSharing, !store.isJoining, !store.isCreating else { return }
                // Lock this presentation synchronously, before the task or any
                // analytics suspension can allow another action to dismiss it.
                isSubmitting = true
                Task {
                    defer { isSubmitting = false }
                    await analyticsManager?.track(.init(.groupRunJoinAttempted))
                    let joinedThisInvitation = await store.joinGroup(invite: invite)
                    guard joinedThisInvitation else { return }
                    await analyticsManager?.track(.init(.groupRunJoined, properties: [
                        .participantCountBucket: .string(ProductAnalyticsBucket.count(store.participants.count))
                    ]))
                    onJoined()
                }
            } label: {
                Text(isSubmitting || store.isJoining
                    ? String(localized: "run_together.joining", defaultValue: "Joining…")
                    : String(localized: "run_together.join_and_share", defaultValue: "Join and share live map"))
            }
            .buttonStyle(OutboundButtonStyle(.primary))
            .frame(minHeight: 44)
            .disabled(isSubmitting || store.isSharing || store.isJoining || store.isCreating)
        }
        .onAppear {
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("run_together_consent"), .result: .string("opened")
            ])) }
        }
        .onChange(of: store.lastErrorMessage) { _, message in toast = message }
        .overlay(alignment: .top) { LiveGroupToast(message: toast) }
        .task(id: toast) {
            guard toast != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }
}

struct LiveGroupParticipantRoster: View {
    let participants: [LiveGroupParticipant]

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(String(localized: "run_together.participants", defaultValue: "Runners with you"))
                .outboundTextStyle(.caption)
                .foregroundStyle(.secondary)
            ForEach(participants) { participant in
                HStack(spacing: OutboundSpacing.compact) {
                    SocialProfileAvatar(
                        person: TogetherPersonDTO(id: participant.userId, displayName: participant.displayName, avatarUrl: nil),
                        entrySource: "live_group_roster", size: 32
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(participant.isCurrentUser ? String(localized: "You") : participant.displayName)
                            .outboundTextStyle(.supporting)
                        HStack(spacing: OutboundSpacing.compact) {
                            Text(participant.statusLabel)
                            if let date = participant.lastLocationAt {
                                Text(date, style: .relative)
                            }
                        }
                        .outboundTextStyle(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

struct LiveGroupToast: View {
    let message: String?
    var body: some View {
        if let message {
            Text(message)
                .outboundTextStyle(.supporting)
                .padding(OutboundSpacing.standard)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

/// Incoming links are queued, never presented automatically over setup/editors.
/// Explicit Review uses the existing stable presenter above any current surface,
/// retaining that surface's edits and a fixed invitation for this opening.
struct LiveGroupInvitationInboxView: View {
    @ObservedObject var store: LiveGroupStore
    let onJoined: () -> Void
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var presenter = StableSheetPresenter()
    @State private var presentedInvitationID: UUID?

    var body: some View {
        VStack {
            if let invitation = store.pendingInvitation, presentedInvitationID == nil {
                Button {
                    review(invitation)
                } label: {
                    Label(String(localized: "run_together.review_queued", defaultValue: "Review run invitation"), systemImage: "person.2.fill")
                        .outboundTextStyle(.compactButton)
                        .padding(.horizontal, OutboundSpacing.standard)
                        .padding(.vertical, OutboundSpacing.compact)
                        .background(.regularMaterial, in: Capsule())
                        .outboundTapTarget()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .padding(.horizontal, OutboundSpacing.screen)
                .padding(.top, OutboundSpacing.compact)
            }
        }
        .background {
            StableSheetPresentationHost(presenter: presenter).frame(width: 0, height: 0)
        }
    }

    private func review(_ invitation: LiveGroupInvitation) {
        guard presentedInvitationID == nil else { return }
        presentedInvitationID = invitation.id
        let presented = presenter.present(diagnosticName: "run_invitation_review", onDismiss: {
            presentedInvitationID = nil
        }) { dismiss in
            LiveGroupInvitationReviewView(store: store, invitation: invitation, dismiss: dismiss) {
                onJoined()
            }
            .environment(\.analyticsManager, analyticsManager)
        }
        guard presented else {
            presentedInvitationID = nil
            return
        }
        Task { await analyticsManager?.track(.init(.featureExposed, properties: [
            .feature: .string("run_together_invitation_review"), .result: .string("opened")
        ])) }
    }
}

private struct LiveGroupInvitationReviewView: View {
    @ObservedObject var store: LiveGroupStore
    let invitation: LiveGroupInvitation
    let dismiss: StableSheetDismissal
    let onJoined: () -> Void
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LiveGroupJoinConsentView(store: store, invite: invitation.invite, isSubmitting: $isSubmitting) {
                    store.consumePendingInvitation(id: invitation.id)
                    dismiss { onJoined() }
                }
                .padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "run_together.join_title", defaultValue: "Join a run"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.not_now", defaultValue: "Not now")) {
                        // Keep the invitation queued so review can be resumed.
                        dismiss()
                    }
                    .disabled(isSubmitting || store.isJoining)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "run_together.decline", defaultValue: "Decline"), role: .destructive) {
                        store.consumePendingInvitation(id: invitation.id)
                        dismiss()
                    }
                    .disabled(isSubmitting || store.isJoining)
                }
            }
            .interactiveDismissDisabled(isSubmitting || store.isJoining)
        }
    }
}

/// Confirmation owns only presentation state. The caller mutates room and local
/// state after confirming the same open room that prompted the alert.
struct LiveGroupEndRunButton: View {
    @ObservedObject var store: LiveGroupStore
    let onConfirm: () -> Void
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var showsConfirmation = false
    @State private var pendingEventID: String?

    private var currentEventID: String? { store.currentEvent?.id ?? store.activeSession?.activityEventId }

    var body: some View {
        Button(String(localized: "run_together.end", defaultValue: "End group run"), role: .destructive) {
            pendingEventID = currentEventID
            showsConfirmation = true
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("run_together_end_confirmation"), .result: .string("opened")
            ])) }
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
        .frame(minHeight: 44)
        .alert(String(localized: "run_together.end_confirmation.title", defaultValue: "End group run?"), isPresented: $showsConfirmation) {
            Button(String(localized: "run_together.end", defaultValue: "End group run"), role: .destructive) {
                guard let pendingEventID, pendingEventID == currentEventID,
                      store.hasOpenRoom, store.isDirectInviteEvent, store.canManageRoom else { return }
                onConfirm()
            }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) { }
        } message: {
            Text(String(localized: "run_together.end_confirmation.message", defaultValue: "This closes the room and stops location sharing for everyone. Everyone’s workout recording will continue, and each runner can finish and save their own workout."))
        }
    }
}
