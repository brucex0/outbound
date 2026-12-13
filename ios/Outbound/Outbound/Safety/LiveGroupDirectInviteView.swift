import SwiftUI

/// Mounted only by the explicit Today group-run sheet, never by Run options.
struct LiveGroupDirectInviteView: View {
    @ObservedObject var store: LiveGroupStore
    let intent: SessionIntent?
    @Environment(\.analyticsManager) private var analyticsManager
    @StateObject private var locationNotice = LiveLocationSharingNotice()
    @State private var isPreparing = false
    @State private var sharesLocation = false
    @State private var stoppedHere = false
    @State private var toast: String?
    @State private var showsPlanning = false
    @State private var scrollPosition = ScrollPosition(edge: .top)

    @Environment(\.dismiss) private var dismiss

    private var hasActiveRun: Bool { store.hasOpenRoom }
    private var canPrepareInvitation: Bool {
        hasActiveRun && store.currentInvitationURL == nil && store.currentEvent?.capabilities?.canInvite == true
    }
    private var isBusy: Bool { isPreparing || store.isCreating || store.isJoining || store.isRestoringRoom }

    // Generic sport titles duplicate the sheet title; named events remain useful.
    private var eventTitle: String? {
        let title = store.displayTitle
        let genericTitles = [SportType.run.displayName,
            String(localized: "run_together.title", defaultValue: "Run together now")]
        return store.isDirectInviteEvent && genericTitles.contains(title) ? nil : title
    }

    private var setupContent: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            if hasActiveRun {
                if let eventTitle {
                    Text(eventTitle).outboundTextStyle(.sectionHeading)
                }
                if let event = store.currentEvent, LiveGroupCoachEntry.canOpen(event.activityEvent) {
                    LiveGroupCoachEntry(event: event.activityEvent, entrySource: "run_together")
                }
                if store.invitationLookupFailed && store.currentInvitationURL == nil {
                    Text(String(localized: "run_together.invite_lookup_failed", defaultValue: "Your room is open. The invitation couldn’t be loaded."))
                        .outboundTextStyle(.supporting)
                    Button(String(localized: "common.retry", defaultValue: "Retry")) {
                        Task { await store.restoreOpenRoom(from: []) }
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    .frame(minHeight: 44)
                    .disabled(isBusy)
                    .accessibilityIdentifier("group.setup.retry_invite")
                } else if store.isRestoringRoom && store.currentInvitationURL == nil {
                    ProgressView()
                } else if !canPrepareInvitation, store.currentInvitationURL != nil {
                    LiveGroupInviteContent(store: store, intent: intent, showsShareButton: false)
                }
                Text(store.isSharing
                    ? String(localized: "run_together.ready", defaultValue: "You’re ready. Close this and tap Start whenever you want to run.")
                    : String(localized: "run_together.setup_ready_private", defaultValue: "Location sharing is off. Close and tap Start to record your run."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                if let eventID = store.currentEvent?.id ?? store.activeSession?.activityEventId {
                    GroupActivityPresenceView(eventID: eventID, title: String(localized: "run_together.setup_participants", defaultValue: "Participants"), onEventLoaded: store.refreshEventMetadata)
                } else {
                    LiveGroupParticipantContent(state: store.participantState) { participants in
                        LiveGroupParticipantRoster(participants: participants)
                    }
                }
                if store.isDirectInviteEvent {
                    locationCheckbox
                } else if !store.isSharing, let eventID = store.currentEvent?.id ?? store.activeSession?.activityEventId {
                    Button(String(localized: "record.group.event.share", defaultValue: "Share live map with attendees")) {
                        requestLocationSharing(eventID)
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .frame(minHeight: 44)
                    .disabled(store.isJoining)
                    .accessibilityIdentifier("group.setup.share_map")
                }
                if !(store.isDirectInviteEvent && store.canManageRoom),
                   store.isSharing || store.canManageRoom || store.hasRoomMembership {
                    Button(role: .destructive) {
                        stoppedHere = true
                        if store.isDirectInviteEvent { store.leaveRoom() }
                        else { store.leave() }
                    } label: {
                        Text(String(localized: "run_together.leave", defaultValue: "Leave run"))
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    .frame(minHeight: 44)
                }
            } else if store.isRestoringRoom {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if stoppedHere {
                Text(String(localized: "run_together.setup_closed", defaultValue: "This group run is closed. You can close this page and continue your activity."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            } else {
                Text(String(localized: "run_together.setup_intro", defaultValue: "Start a group run and invite friends by QR code or invite link. Participants can share their live location and see each other on the map, send private voice messages. You can message the whole group and give other runners permission to do the same."))
                    .outboundTextStyle(.body)
                locationCheckbox
                Text(LiveLocationSharingNotice.message)
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.primary)
                Text(String(localized: "run_together.setup_location_consent", defaultValue: "With Share location selected, Start now enables your live map. Your personal recording starts separately."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                setupActions
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                setupContent.padding(OutboundSpacing.screen)
            }
            .accessibilityIdentifier("group.setup.scroll")
            .scrollPosition($scrollPosition)
            .defaultScrollAnchor(hasActiveRun ? .top : .bottom, for: .sizeChanges)
            .clipped()
            if toast != nil {
                LiveGroupToast(message: toast)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(OutboundSpacing.screen)
                    .accessibilityIdentifier("group.setup.toast")
            }
        }
        .liveLocationSharingNotice(locationNotice, contextID: store.currentEvent?.id ?? store.activeSession?.activityEventId)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    Label(String(localized: "common.close", defaultValue: "Close"), systemImage: "xmark")
                }
                .accessibilityIdentifier("group.setup.close")
            }
            ToolbarItemGroup(placement: .confirmationAction) {
                if hasActiveRun {
                    if canPrepareInvitation {
                        Button(String(localized: "common.invite", defaultValue: "Invite")) {
                            Task { await store.prepareRoomInvitation() }
                        }
                        .disabled(isBusy)
                        .accessibilityIdentifier("group.setup.prepare_invite")
                    }
                    LiveGroupInviteAction(store: store, intent: intent)
                    if store.isDirectInviteEvent && store.canManageRoom {
                        LiveGroupEndRunButton(store: store, compact: true) {
                            stoppedHere = true
                            store.end()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showsPlanning) { CreateActivityEventView() }
        .onChange(of: store.hasOpenRoom) { wasOpen, isOpen in
            if wasOpen && !isOpen { stoppedHere = true }
            if !wasOpen && isOpen { scrollPosition.scrollTo(edge: .top) }
        }
        .onChange(of: store.lastErrorMessage) { _, message in
            toast = message.map { hasActiveRun || stoppedHere ? $0
                : String(localized: "run_together.setup_create_error", defaultValue: "Couldn’t start the group run. Try again.") }
        }
        .task(id: toast) {
            guard toast != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            toast = nil
        }
        .onAppear {
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("run_together_direct_invite"), .result: .string("opened")
            ])) }
        }
    }

    private func requestLocationSharing(_ requestedID: String) {
        locationNotice.request(isValid: {
            (store.currentEvent?.id ?? store.activeSession?.activityEventId) == requestedID && !store.isSharing && !isBusy
        }) { Task { await store.joinActivityEvent(requestedID) } }
    }

    private var locationCheckbox: some View {
        let enabled = hasActiveRun ? store.isSharing : sharesLocation
        return Button {
            let next = !enabled
            trackSetupChoice(next ? "share_location_on" : "share_location_off")
            if hasActiveRun {
                if next, let eventID = store.currentEvent?.id ?? store.activeSession?.activityEventId {
                    requestLocationSharing(eventID)
                } else { store.leave() }
            } else { sharesLocation = next }
        } label: {
            Label(String(localized: "group.activity.share_location_short", table: "GroupActivity"),
                  systemImage: enabled ? "checkmark.square.fill" : "square")
                .outboundTextStyle(.body)
                .outboundTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(enabled ? [.isSelected] : [])
        .accessibilityValue(enabled
            ? String(localized: "common.on", defaultValue: "On")
            : String(localized: "common.off", defaultValue: "Off"))
        .accessibilityIdentifier("group.setup.share_map")
        .disabled(isBusy)
    }

    private var setupActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: OutboundSpacing.compact) { setupActionButtons }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .center, spacing: OutboundSpacing.compact) { setupActionButtons }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .controlSize(.regular)
        .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
    }

    @ViewBuilder private var setupActionButtons: some View {
        Button { beginCreation() } label: {
            Text(String(localized: "run_together.start_now", defaultValue: "Start now"))
                .outboundTextStyle(.compactButton)
                .opacity(isBusy ? 0 : 1)
                .overlay {
                    if isBusy { ProgressView().accessibilityHidden(true) }
                }
        }
        .accessibilityLabel(isBusy
            ? String(localized: "run_together.preparing", defaultValue: "Preparing…")
            : String(localized: "run_together.start_now", defaultValue: "Start now"))
        .disabled(isBusy)
        .buttonStyle(OutboundButtonStyle(.primary))
        .frame(minHeight: 44)
        .accessibilityIdentifier("group.setup.create")
        Button {
            trackSetupChoice("plan_for_later")
            showsPlanning = true
        } label: {
            Text(String(localized: "run_together.plan_later", defaultValue: "Plan for later"))
                .outboundTextStyle(.compactButton)
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .frame(minHeight: 44)
        .accessibilityIdentifier("group.setup.plan_later")
        .disabled(isBusy)
    }

    private func trackSetupChoice(_ choice: String) {
        Task { await analyticsManager?.track(.init(.groupRunSetupChoiceSelected, properties: [
            .entrySource: .string("run_together_setup"), .selectionType: .string(choice)
        ])) }
    }

    private func beginCreation() {
        guard !isPreparing, !stoppedHere, !hasActiveRun, !store.isCreating, !store.isJoining else { return }
        isPreparing = true
        trackSetupChoice("start_now")
        trackSetupChoice(sharesLocation ? "share_location_on" : "share_location_off")
        Task { @MainActor in
            defer { isPreparing = false }
            guard !Task.isCancelled, !hasActiveRun, !store.isCreating, !store.isJoining else {
                return
            }
            // Start the store operation without awaiting analytics first. The
            // store synchronously claims its own operation/revision guard.
            let attemptTracking = Task {
                await analyticsManager?.track(.init(.groupRunCreateAttempted))
            }
            let presentation = await store.createGroup(intent: intent, enableLocationSharing: false)
            if sharesLocation, presentation != nil, store.hasOpenRoom,
               !store.isSharing, let eventID = store.currentEvent?.id {
                await store.joinActivityEvent(eventID)
            }
            await attemptTracking.value
            // The returned invitation belongs to this operation. A concurrent
            // finish/end cannot turn an unrelated active run into success.
            guard let presentation, store.hasOpenRoom,
                  store.currentInvitationURL == presentation.url else {
                return
            }
            await analyticsManager?.track(.init(.groupRunCreated, properties: [
                .participantCountBucket: .string(ProductAnalyticsBucket.count(store.participants.count))
            ]))
        }
    }
}

/// The inline quick-entry page and the manual lobby's Invite sheet share one
/// QR renderer and explicit link-sharing action.
struct LiveGroupInviteContent: View {
    @ObservedObject var store: LiveGroupStore
    let intent: SessionIntent?
    var showsShareButton = true

    var body: some View {
        VStack(spacing: OutboundSpacing.standard) {
            if store.hasOpenRoom,
               let presentation = store.invitePresentation(intent: intent) {
                Text(showsShareButton
                    ? String(localized: "run_together.scan_help", defaultValue: "Friends can scan this code to review and join your run.")
                    : String(localized: "run_together.setup_scan_help", defaultValue: "Friends can scan this code to join your run."))
                    .outboundTextStyle(.supporting)
                    .multilineTextAlignment(.center)
                if let image = QRCodeRenderer.image(for: presentation.url) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 280)
                        .accessibilityLabel(String(localized: "run_together.qr_accessibility", defaultValue: "Run invitation QR code"))
                }
                if showsShareButton {
                    LiveGroupInviteAction(store: store, intent: intent, compact: false)
                        .buttonStyle(OutboundButtonStyle(.primary))
                        .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                        .frame(minHeight: 44)
                }
            } else {
                Text(String(localized: "run_together.invite_unavailable", defaultValue: "An invitation isn’t available for this live map."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Uses the same current invitation and system share affordance in both surfaces.
struct LiveGroupInviteAction: View {
    @ObservedObject var store: LiveGroupStore
    let intent: SessionIntent?
    var compact = true
    @Environment(\.analyticsManager) private var analyticsManager

    var body: some View {
        if store.hasOpenRoom, let presentation = store.invitePresentation(intent: intent) {
            Button {
                Task {
                    await analyticsManager?.track(.init(.groupRunInviteShared, properties: [
                        .participantCountBucket: .string(ProductAnalyticsBucket.count(store.participants.count))
                    ]))
                    guard store.hasOpenRoom, store.currentInvitationURL == presentation.url else { return }
                    await SystemSharePresenter.present(activityItems: presentation.activityItems)
                }
            } label: {
                if compact {
                    Label(String(localized: "common.invite", defaultValue: "Invite"), systemImage: "square.and.arrow.up")
                } else {
                    Text(String(localized: "run_together.share_link", defaultValue: "Share invite link"))
                }
            }
            .accessibilityIdentifier("group.setup.invite")
        }
    }
}

/// The ordinary ad hoc and planned setup screens share the same organizer entry.
/// Backend authorization remains authoritative when the coach surface opens.
struct LiveGroupCoachEntry: View {
    let event: ActivityEventDTO
    let entrySource: String
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var activityFlowStore: ActivityFlowStore
    @State private var showsCoach = false

    static func canOpen(_ event: ActivityEventDTO) -> Bool {
        let deadline = event.kind == "adhoc" ? event.endsAt : event.startsAt.addingTimeInterval(8 * 60 * 60)
        return event.creator.id == AuthStore.currentUserId
            && event.closedAt == nil && event.status != "cancelled"
            && (deadline ?? .distantPast) > Date()
    }

    var body: some View {
        if Self.canOpen(event) {
            Button(String(localized: "coach.title")) {
                guard Self.canOpen(event) else { return }
                if let coordinator = activityFlowStore.coordinator,
                   coordinator.recorder.state != .idle,
                   (coordinator.activeIntent ?? coordinator.setup.plannedIntent)?.activityEvent?.id == event.id {
                    coordinator.live.activePage = .map
                    GroupCoachStore.shared.requestedEventID = event.id
                    dismiss()
                } else { showsCoach = true }
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
            .frame(minHeight: 44)
            .accessibilityIdentifier("group.setup.coach")
            .fullScreenCover(isPresented: $showsCoach) {
                GroupCoachView(eventID: event.id, title: event.title, entrySource: entrySource)
            }
        }
    }
}
