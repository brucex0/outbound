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
            if !joinOnly && !store.isSharing {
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
                store.pendingInvitation = LiveGroupInvitation(invite: payload, automaticallyReview: true)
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
        store.pendingInvitation = LiveGroupInvitation(invite: trimmed, automaticallyReview: true)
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
    var showsSummary = true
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
            if showsSummary, let context, let review = context.review {
                ActivityEventSummaryView(event: review.previewEvent(kind: context.kind), review: review,
                                         rosterNames: Array((review.rosterPreview ?? []).prefix(3)))
            } else if showsSummary && !isLoading && !failed {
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
            if let review = context?.review {
                Text(String.localizedStringWithFormat(String(localized: "run_together.review.expires", defaultValue: "Invitation expires %@"), review.expiresAt.formatted(date: .abbreviated, time: .shortened)))
                    .outboundTextStyle(.caption).foregroundStyle(.secondary)
            }
            Text(String(localized: "run_together.review.location_choice", defaultValue: "You can choose whether to share your location after joining."))
                .outboundTextStyle(.supporting).foregroundStyle(.secondary)
            if let token = URL(string: invite).flatMap({ PlainstrideLinks.activityEventToken(from: $0) }) ?? (invite.range(of: "^[A-Za-z0-9_-]{8,128}$", options: .regularExpression) != nil ? invite : nil),
               let webURL = URL(string: "https://plainstride.ai/runs/\(token)") {
                Link(String(localized: context?.scope == "series" ? "activity.share.browser" : "activity.share.open_browser", table: "WeeklyRunGuests"), destination: webURL)
                    .buttonStyle(OutboundButtonStyle(.secondary))
            }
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
                    let accepted = await store.joinGroup(invite: invite, review: context?.review)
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
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @EnvironmentObject private var activityFlowStore: ActivityFlowStore
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore
    @EnvironmentObject private var groupStore: GroupStore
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
            .environmentObject(appNavigationStore)
            .environmentObject(activityFlowStore)
            .environmentObject(socialStore)
            .environmentObject(socialRecognitionStore)
            .environmentObject(groupStore)
            .environmentObject(store)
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
    @EnvironmentObject private var socialStore: TogetherStore
    let invitation: LiveGroupInvitation
    let dismiss: StableSheetDismissal
    let onJoined: (ActivityEventDetailDTO) -> Void
    @State private var context: ActivityEventInvitationContext?
    @State private var failed = false
    @State private var isSubmitting = false
    @State private var hasJoined = false

    var body: some View {
        NavigationStack {
            Group {
                if let context, let review = context.review {
                    ActivityEventDetailView(run: review.previewEvent(kind: context.kind), entrySource: "activity_invitation",
                                            invitation: LiveGroupInvitation(invite: invitation.invite, context: context),
                                            isInvitationSubmitting: $isSubmitting) { event in
                        hasJoined = true
                        store.consumePendingInvitation(id: invitation.id)
                        if event.kind != "adhoc" {
                            let account = ActivityAccountBoundary.current
                            Task {
                                guard account == ActivityAccountBoundary.current else { return }
                                await socialStore.refresh()
                                guard account == ActivityAccountBoundary.current else { return }
                                await socialStore.refreshNotifications()
                            }
                        }
                    }
                } else if context != nil {
                    // Retain the accept-only fallback for servers without review metadata.
                    ScrollView {
                        LiveGroupJoinConsentView(store: store, invite: invitation.invite, initialContext: context,
                                                 isSubmitting: $isSubmitting) { event in
                            let account = ActivityAccountBoundary.current
                            dismiss { guard account == ActivityAccountBoundary.current else { return }; onJoined(event) }
                        }.padding(OutboundSpacing.screen)
                    }
                } else if failed {
                    ContentUnavailableView {
                        Label(String(localized: "run_together.join_error", defaultValue: "Could not join this run. Check the invite and try again."), systemImage: "exclamationmark.triangle")
                    } actions: {
                        Button(String(localized: "common.retry", defaultValue: "Retry")) { Task { await loadContext() } }
                    }
                } else { ProgressView() }
            }
            .navigationTitle(String(localized: "run_together.details.title", defaultValue: "Run details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(hasJoined ? String(localized: "common.close", defaultValue: "Close") : String(localized: "common.not_now", defaultValue: "Not now")) { dismiss() }
                        .disabled(isSubmitting || store.isJoining)
                }
                if !hasJoined {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "run_together.decline", defaultValue: "Decline"), role: .destructive) {
                            store.consumePendingInvitation(id: invitation.id)
                            dismiss()
                        }.disabled(isSubmitting || store.isJoining)
                    }
                }
            }
            .interactiveDismissDisabled(isSubmitting || store.isJoining)
            .task { await loadContext() }
        }
    }

    private func loadContext() async {
        let account = ActivityAccountBoundary.current
        failed = false
        do {
            let loaded: ActivityEventInvitationContext
            if let initial = invitation.context { loaded = initial }
            else { loaded = try await store.invitationContext(invite: invitation.invite) }
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return }
            context = loaded
        } catch {
            guard !Task.isCancelled, account == ActivityAccountBoundary.current, (error as NSError).code != NSURLErrorCancelled else { return }
            ActivityDiagnosticLog.error(.sync, "Activity invitation details failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            failed = true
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
