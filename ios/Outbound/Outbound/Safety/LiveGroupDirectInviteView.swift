import SwiftUI

/// Mounted only by the explicit Today group-run sheet, never by Run options.
struct LiveGroupDirectInviteView: View {
    @ObservedObject var store: LiveGroupStore
    let intent: SessionIntent?
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var isPreparing = false
    @State private var stoppedHere = false
    @State private var toast: String?

    @Environment(\.dismiss) private var dismiss

    private var hasActiveRun: Bool { store.hasOpenRoom }
    private var isBusy: Bool { isPreparing || store.isCreating || store.isJoining }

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
                LiveGroupInviteContent(store: store, intent: intent, showsShareButton: false)
                Text(store.isSharing
                    ? String(localized: "run_together.ready", defaultValue: "You’re ready. Close this and tap Start whenever you want to run.")
                    : String(localized: "run_together.invite_only", defaultValue: "You’re not sharing your location with this run. You can still share its invitation."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                if let eventID = store.currentEvent?.id ?? store.activeSession?.activityEventId {
                    GroupActivityPresenceView(eventID: eventID, title: String(localized: "run_together.setup_participants", defaultValue: "Participants"), onEventLoaded: store.refreshEventMetadata)
                } else {
                    LiveGroupParticipantRoster(participants: store.participants)
                }
                if !store.isSharing, let eventID = store.currentEvent?.id ?? store.activeSession?.activityEventId {
                    Button(String(localized: "record.group.event.share", defaultValue: "Share live map with attendees")) {
                        Task { await store.joinActivityEvent(eventID) }
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .frame(minHeight: 44)
                    .disabled(store.isJoining)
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
            } else if isBusy {
                ProgressView(String(localized: "run_together.preparing", defaultValue: "Preparing…"))
            } else if stoppedHere {
                Text(String(localized: "run_together.setup_closed", defaultValue: "This group run is closed. You can close this page and continue your activity."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            } else {
                Text(String(localized: "run_together.setup", defaultValue: "Invite friends and see each other on the live map. Everyone starts and finishes their own recording."))
                    .outboundTextStyle(.supporting)
                Text(String(localized: "run_together.create_consent", defaultValue: "Creating a run enables live location sharing with its participants while you record. You can stop sharing at any time."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        ScrollView {
            setupContent.padding(OutboundSpacing.screen)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    Label(String(localized: "common.close", defaultValue: "Close"), systemImage: "xmark")
                }
                .accessibilityIdentifier("group.setup.close")
            }
            ToolbarItemGroup(placement: .confirmationAction) {
                if hasActiveRun {
                    LiveGroupInviteAction(store: store, intent: intent)
                    if store.isDirectInviteEvent && store.canManageRoom {
                        LiveGroupEndRunButton(store: store, compact: true) {
                            stoppedHere = true
                            store.end()
                        }
                    }
                } else if !stoppedHere {
                    Button(String(localized: "run_together.create", defaultValue: "Create")) { beginCreation() }
                        .disabled(isBusy)
                        .accessibilityIdentifier("group.setup.create")
                }
            }
        }
        .onChange(of: store.hasOpenRoom) { wasOpen, isOpen in
            if wasOpen && !isOpen { stoppedHere = true }
        }
        .onChange(of: store.lastErrorMessage) { _, message in toast = message }
        .overlay(alignment: .bottom) {
            LiveGroupToast(message: toast)
                .fixedSize(horizontal: false, vertical: true)
                .padding(OutboundSpacing.screen)
                .allowsHitTesting(false)
                .accessibilityIdentifier("group.setup.toast")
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

    private func beginCreation() {
        guard !isPreparing, !stoppedHere, !hasActiveRun, !store.isCreating, !store.isJoining else { return }
        isPreparing = true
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
            let presentation = await store.createGroup(intent: intent)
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
