import SwiftUI

/// Scheduled and spontaneous activities share membership, roster and live-map
/// controls. This surface configures sharing; the normal Start owns recording.
struct LiveGroupLobbyView: View {
    @ObservedObject var store: LiveGroupStore
    let intent: SessionIntent?
    @Binding var isSubmittingInvite: Bool
    var joinOnly = false
    @Environment(\.analyticsManager) private var analyticsManager
    @StateObject private var locationNotice = LiveLocationSharingNotice()
    @State private var inviteText = ""
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @State private var eventDetail: ActivityEventDetailDTO?
    @State private var showsJoin = false
    @State private var showsScanner = false
    @State private var inviteToReview: String?
    @State private var showsQRCode = false
    @State private var toast: String?

    private var eventID: String? { intent?.activityEvent?.id }
    private var coachEvent: ActivityEventDetailDTO? {
        if eventDetail?.id == eventID { return eventDetail }
        if store.currentEvent?.id == eventID { return store.currentEvent }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            if let coachEvent, !joinOnly { LiveGroupCoachEntry(event: coachEvent.activityEvent, entrySource: "planned_group_setup") }
            if let eventID, !joinOnly {
                GroupActivityPresenceView(eventID: eventID, onEventLoaded: { event in
                    eventDetail = event
                    store.refreshEventMetadata(event)
                })
            }

            if store.hasOpenRoom {
                Text(store.displayTitle)
                    .outboundTextStyle(.sectionHeading)
                Text(store.isSharing
                    ? String(localized: "run_together.ready", defaultValue: "You’re ready. Close this and tap Start whenever you want to run.")
                    : String(localized: "run_together.setup_ready_private", defaultValue: "Location sharing is off. Close and tap Start to record your run."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                LiveGroupParticipantContent(state: store.participantState) { participants in
                    LiveGroupParticipantRoster(participants: participants)
                }
                ViewThatFits(in: .horizontal) {
                    HStack { managementActions }
                    VStack(alignment: .leading) { managementActions }
                }
            } else if let inviteToReview {
                LiveGroupJoinConsentView(store: store, invite: inviteToReview, isSubmitting: $isSubmittingInvite) { event in
                    if event.kind != "adhoc" {
                        appNavigationStore.openSharedDestination(.plannedActivity(event.activityEvent, entrySource: "activity_invitation"))
                    }
                    self.inviteToReview = nil
                    if joinOnly { inviteText = "" }
                    showsJoin = false
                }
                Button(String(localized: "common.cancel", defaultValue: "Cancel")) {
                    self.inviteToReview = nil
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
            .frame(minHeight: 44)
                .disabled(store.isJoining || isSubmittingInvite)
            } else {
                if !joinOnly {
                    Text(eventID == nil
                        ? String(localized: "run_together.setup", defaultValue: "Invite friends and see each other on the live map. Everyone starts and finishes their own recording.")
                        : String(localized: "record.group.event.detail", defaultValue: "Members can join this activity’s live map without an RSVP. Each participant chooses whether to share."))
                        .outboundTextStyle(.supporting)
                        .foregroundStyle(.secondary)
                    if eventID == nil {
                        Text(LiveLocationSharingNotice.message)
                            .outboundTextStyle(.supporting)
                            .foregroundStyle(.primary)
                    }
                    Button {
                        if let eventID { requestLocationSharing(eventID) }
                        else { Task { await createOrJoinEvent() } }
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
                }

                if eventID == nil || joinOnly {
                    if !joinOnly {
                        Button(String(localized: "run_together.join_title", defaultValue: "Join a run")) { showsJoin.toggle() }
                            .buttonStyle(OutboundButtonStyle(.secondary))
                            .frame(minHeight: 44)
                    }
                    if showsJoin || joinOnly {
                        TextField(String(localized: "record.group.invite.placeholder", defaultValue: "Invite link or token"), text: $inviteText).outboundInputFocus()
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
#if DEBUG && targetEnvironment(simulator)
            if !joinOnly && !store.isSharing && inviteToReview == nil {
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
        .liveLocationSharingNotice(locationNotice, contextID: eventID ?? store.activeSession?.activityEventId)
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
                requestLocationSharing(eventID)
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

    private func requestLocationSharing(_ requestedID: String) {
        locationNotice.request(isValid: {
            (eventID ?? store.activeSession?.activityEventId) == requestedID && !store.isSharing && !store.isJoining
        }) { Task {
            await analyticsManager?.track(.init(.groupRunJoinAttempted))
            await store.joinActivityEvent(requestedID)
            if store.isSharing { await analyticsManager?.track(.init(.groupRunJoined, properties: [
                .participantCountBucket: .string(ProductAnalyticsBucket.count(store.participants.count))
            ])) }
        } }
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

/// Shared authenticated preview for pasted/scanned invites and incoming links.
/// Previewing has no membership or location side effects.
struct LiveGroupJoinConsentView: View {
    @ObservedObject var store: LiveGroupStore
    let invite: String
    var initialContext: ActivityEventInvitationContext? = nil
    @Binding var isSubmitting: Bool
    let onJoined: (ActivityEventDetailDTO) -> Void
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var context: ActivityEventInvitationContext?
    @State private var isLoading = true
    @State private var failed = false
    @State private var toast: String?

    private var canOpenInvitation: Bool {
        store.hasAcceptedInvitationToOpen(invite: invite) || (context?.review?.expiresAt ?? .distantFuture) > Date()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            if let review = context?.review {
                HStack(spacing: OutboundSpacing.compact) {
                    SocialProfileAvatar(person: review.inviter, entrySource: "run_invitation_review")
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        Text(review.inviter.displayName).outboundTextStyle(.body)
                        Text(String(localized: "run_together.review.invited_by", defaultValue: "Invited you"))
                            .outboundTextStyle(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(review.title).outboundTextStyle(.sectionHeading)
                    .accessibilityIdentifier("run.invitation.title")
                if let group = review.groupName { Text(group).outboundTextStyle(.supporting) }
                if let organizer = review.organizer, organizer.id != review.inviter.id {
                    Text(String.localizedStringWithFormat(String(localized: "run_together.review.organizer", defaultValue: "Organized by %@"), organizer.displayName))
                        .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                }
                let sport = SportType(activityType: review.activityType.flatMap(ActivityType.init(rawValue:)))
                Label(sport.displayName, systemImage: sport.systemImage).outboundTextStyle(.supporting)
                if context?.kind == "adhoc" {
                    Label(String(localized: "run_together.review.open_now", defaultValue: "Happening now"), systemImage: "dot.radiowaves.left.and.right")
                        .outboundTextStyle(.supporting)
                } else {
                    Text(review.startsAt.formatted(date: .abbreviated, time: .shortened))
                        .outboundTextStyle(.supporting)
                }
                Text(String.localizedStringWithFormat(
                    review.participantCount == 1
                        ? String(localized: "run_together.review.one_participant", defaultValue: "%lld participant")
                        : String(localized: "run_together.review.participant_count", defaultValue: "%lld participants"),
                    Int64(review.participantCount)))
                    .outboundTextStyle(.supporting)
                    .accessibilityIdentifier("run.invitation.participants")
                ForEach(Array(review.options.enumerated()), id: \.offset) { _, option in
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        Text(option.label).outboundTextStyle(.supporting)
                        if let distance = option.distanceMeters {
                            Text(measurementPreferences.unitSystem.distanceString(meters: distance, fractionDigits: 1))
                                .outboundTextStyle(.caption).foregroundStyle(.secondary)
                        }
                        if let minimum = option.paceMinSeconds, let maximum = option.paceMaxSeconds {
                            Text("\(minimum.paceString(for: measurementPreferences.unitSystem)) – \(maximum.paceString(for: measurementPreferences.unitSystem))")
                                .outboundTextStyle(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let meetup = review.meetupName { Text(meetup).outboundTextStyle(.supporting) }
                if let note = review.note { Text(note).outboundTextStyle(.supporting) }
                Text(String.localizedStringWithFormat(String(localized: "run_together.review.expires", defaultValue: "Invitation expires %@"), review.expiresAt.formatted(date: .abbreviated, time: .shortened)))
                    .outboundTextStyle(.caption).foregroundStyle(.secondary)
            } else if !isLoading && !failed {
                Text(String(localized: "run_together.invited", defaultValue: "You’re invited to run together"))
                    .outboundTextStyle(.sectionHeading)
            }
            if isLoading { ProgressView() }
            if failed {
                Text(String(localized: "run_together.join_error", defaultValue: "Could not join this run. Check the invite and try again."))
                    .outboundTextStyle(.supporting)
                Button(String(localized: "common.retry", defaultValue: "Retry")) { Task { await loadContext() } }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .frame(minHeight: 44)
            }
            Text(String(localized: "run_together.review.location_choice", defaultValue: "You can choose whether to share your location after joining."))
                .outboundTextStyle(.supporting).foregroundStyle(.secondary)
            if store.isSharing {
                Text(String(localized: "run_together.active_conflict", defaultValue: "You’re already sharing with another run. Leave or end that run before joining this one."))
                    .outboundTextStyle(.supporting)
            }
            Button {
                guard !isSubmitting, !store.isSharing, !store.isJoining, !store.isCreating, canOpenInvitation else { return }
                let account = ActivityAccountBoundary.current
                isSubmitting = true
                Task { await ActivityAccountBoundary.$operation.withValue(account) {
                    defer { isSubmitting = false }
                    guard account == ActivityAccountBoundary.current else { return }
                    await analyticsManager?.track(.init(.groupRunJoinAttempted))
                    guard account == ActivityAccountBoundary.current else { return }
                    let accepted = await store.joinGroup(invite: invite)
                    guard account == ActivityAccountBoundary.current else { return }
                    await analyticsManager?.track(.init(.activityEventRSVPResult, properties: [
                        .entrySource: .string("qr_invitation"), .selectionType: .string("join"),
                        .result: .string(accepted != nil ? "success" : "failure")
                    ]))
                    guard account == ActivityAccountBoundary.current, let accepted else { return }
                    await analyticsManager?.track(.init(.groupRunJoined, properties: [
                        .participantCountBucket: .string(ProductAnalyticsBucket.count(accepted.attendeeCount))
                    ]))
                    guard account == ActivityAccountBoundary.current else { return }
                    onJoined(accepted)
                } }
            } label: {
                Text(isSubmitting || store.isJoining
                    ? String(localized: "run_together.joining", defaultValue: "Joining…")
                    : (store.hasAcceptedInvitationToOpen(invite: invite)
                        ? String(localized: "common.retry", defaultValue: "Retry")
                        : String(localized: "run_together.join", defaultValue: "Join")))
            }
            .accessibilityIdentifier("run.invitation.join")
            .buttonStyle(OutboundButtonStyle(.primary))
            .frame(minHeight: 44)
            .disabled(isLoading || failed || isSubmitting || store.isSharing || store.isJoining || store.isCreating || !canOpenInvitation)
        }
        .task(id: invite) { await loadContext() }
        .onChange(of: store.lastErrorMessage) { _, message in toast = message }
        .overlay(alignment: .top) { LiveGroupToast(message: toast) }
        .task(id: toast) {
            guard toast != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    private func loadContext() async {
        let account = ActivityAccountBoundary.current
        isLoading = true
        failed = false
        defer { isLoading = false }
        do {
            let loaded: ActivityEventInvitationContext
            if let initialContext { loaded = initialContext }
            else { loaded = try await store.invitationContext(invite: invite) }
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return }
            context = loaded
        } catch {
            guard !Task.isCancelled, (error as NSError).code != NSURLErrorCancelled else { return }
            ActivityDiagnosticLog.error(.sync, "Activity invitation review failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            failed = true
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

/// The authenticated app root presents queued invitations directly, preserving
/// the current surface beneath consent. Dismissal never immediately reopens it.
struct LiveGroupInvitationInboxView: View {
    @ObservedObject var store: LiveGroupStore
    let onJoined: (ActivityEventDetailDTO) -> Void
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analyticsManager
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var tooltipCoordinator: TooltipCoordinator
    @ObservedObject private var foregroundLocation = ForegroundLocationSource.shared
    @State private var tooltipSuspensionOwner = UUID()
    @State private var presenter = StableSheetPresenter()
    @State private var presentedInvitationID: UUID?
    @State private var reviewedInvitationID: UUID?
    @State private var isActive = true
    @State private var isPresentingAutomaticInvitation = false

    var body: some View {
        VStack {
            // Manually deferred setup invitations retain their existing Review action.
            if let invitation = store.pendingInvitation, !invitation.automaticallyReview, presentedInvitationID == nil {
                Button { review(invitation) } label: {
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
                StableSheetPresentationHost(presenter: presenter, onReady: reviewPendingInvitation)
                    .frame(width: 0, height: 0)
            }
            .onAppear {
                isActive = true
                updateDiscoverySuspension()
                reviewPendingInvitation()
            }
            .onDisappear {
                isActive = false
                // Covering the root with consent/system permission is not a
                // decline. Account invalidation explicitly dismisses below.
                if !isPresentingAutomaticInvitation {
                    tooltipCoordinator.setDiscoveryPresentationSuspended(false, owner: tooltipSuspensionOwner)
                }
            }
            .task(id: store.pendingInvitation?.id) {
                updateDiscoverySuspension()
                reviewPendingInvitation()
            }
            .onReceive(store.$invitationUnderReview) { invitation in
                if invitation == nil, isPresentingAutomaticInvitation {
                    presenter.dismiss()
                }
            }
            .onChange(of: foregroundLocation.isAuthorizationRequestInFlight) { _, inFlight in
                if !inFlight { reviewPendingInvitation() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { reviewPendingInvitation() }
            }
    }

    private func updateDiscoverySuspension() {
        tooltipCoordinator.setDiscoveryPresentationSuspended(
            store.pendingInvitation?.automaticallyReview == true || isPresentingAutomaticInvitation,
            owner: tooltipSuspensionOwner
        )
    }

    private func reviewPendingInvitation() {
        guard isActive, scenePhase == .active, !foregroundLocation.isAuthorizationRequestInFlight, let invitation = store.pendingInvitation, invitation.automaticallyReview,
              invitation.id != reviewedInvitationID, presentedInvitationID == nil else { return }
        review(invitation)
    }

    private func review(_ invitation: LiveGroupInvitation) {
        guard isActive, presentedInvitationID == nil else { return }
        presentedInvitationID = invitation.id
        isPresentingAutomaticInvitation = invitation.automaticallyReview
        store.invitationUnderReview = invitation
        updateDiscoverySuspension()
        let presented = presenter.present(diagnosticName: "run_invitation_review", onPresented: {
            ActivityDiagnosticLog.notice(.lifecycle, "run_invitation_review_presented")
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("run_together_invitation_review"), .result: .string("opened")
            ])) }
        }, whenReady: reviewPendingInvitation, onDismiss: {
            if invitation.automaticallyReview { store.consumePendingInvitation(id: invitation.id) }
            if store.invitationUnderReview?.id == invitation.id { store.invitationUnderReview = nil }
            isPresentingAutomaticInvitation = false
            presentedInvitationID = nil
            updateDiscoverySuspension()
            reviewPendingInvitation()
        }) { dismiss in
            LiveGroupInvitationReviewView(store: store, invitation: invitation, dismiss: dismiss, onJoined: onJoined)
            .environmentObject(measurementPreferences)
            .environment(\.analyticsManager, analyticsManager)
        }
        guard presented else {
            if store.invitationUnderReview?.id == invitation.id { store.invitationUnderReview = nil }
            isPresentingAutomaticInvitation = false
            presentedInvitationID = nil
            return
        }
        reviewedInvitationID = invitation.id
    }
}

private struct LiveGroupInvitationReviewView: View {
    @ObservedObject var store: LiveGroupStore
    let invitation: LiveGroupInvitation
    let dismiss: StableSheetDismissal
    let onJoined: (ActivityEventDetailDTO) -> Void
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LiveGroupJoinConsentView(store: store, invite: invitation.invite, initialContext: invitation.context, isSubmitting: $isSubmitting) { event in
                    store.consumePendingInvitation(id: invitation.id)
                    let account = ActivityAccountBoundary.current
                    dismiss {
                        guard account == ActivityAccountBoundary.current else { return }
                        onJoined(event)
                    }
                }
                .padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "run_together.join_title", defaultValue: "Join a run"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.not_now", defaultValue: "Not now")) {
                        // Manual setup invitations remain queued; incoming links can be reopened.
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
    var compact = false
    let onConfirm: () -> Void
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var showsConfirmation = false
    @State private var pendingEventID: String?

    private var currentEventID: String? { store.currentEvent?.id ?? store.activeSession?.activityEventId }

    private var confirmationButton: some View {
        Button(compact ? String(localized: "run_together.end_short", defaultValue: "End") : String(localized: "run_together.end", defaultValue: "End group run"), role: .destructive) {
            pendingEventID = currentEventID
            showsConfirmation = true
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("run_together_end_confirmation"), .result: .string("opened")
            ])) }
        }
    }

    var body: some View {
        Group {
            if compact {
                confirmationButton.tint(.red)
            } else {
                confirmationButton
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    .frame(minHeight: 44)
            }
        }
        .alert(String(localized: "run_together.end_confirmation.title", defaultValue: "End group run?"), isPresented: $showsConfirmation) {
            Button(String(localized: "run_together.end", defaultValue: "End group run"), role: .destructive) {
                guard let pendingEventID, pendingEventID == currentEventID,
                      store.hasOpenRoom, store.isDirectInviteEvent, store.canManageRoom else { return }
                onConfirm()
            }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) { }
        } message: {
            Text(String(localized: "run_together.end_confirmation.message", defaultValue: "This ends the group run and stops location sharing for everyone. Everyone’s workout recording will continue, and each runner can finish and save their own workout."))
        }
    }
}
