import SwiftUI

/// Mounted only by the explicit Today group-run sheet, never by Run options.
struct LiveGroupDirectInviteView: View {
    @ObservedObject var store: LiveGroupStore
    let intent: SessionIntent?
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var attemptedCreation = false
    @State private var isPreparing = false
    @State private var canRetry = false
    @State private var stoppedHere = false
    @State private var toast: String?

    private var hasActiveRun: Bool { store.hasOpenRoom }

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            if hasActiveRun {
                Text(store.displayTitle)
                    .outboundTextStyle(.sectionHeading)
                if let event = store.currentEvent {
                    LiveGroupCoachEntry(event: event.activityEvent, entrySource: "run_together")
                }
                LiveGroupInviteContent(store: store, intent: intent)
                Text(store.isSharing
                    ? String(localized: "run_together.ready", defaultValue: "You’re ready. Close this and tap Start whenever you want to run.")
                    : String(localized: "run_together.invite_only", defaultValue: "You’re not sharing your location with this run. You can still share its invitation."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                if let eventID = store.currentEvent?.id ?? store.activeSession?.activityEventId {
                    GroupActivityPresenceView(eventID: eventID, title: store.displayTitle, onEventLoaded: store.refreshEventMetadata)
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
                if store.isDirectInviteEvent && store.canManageRoom {
                    LiveGroupEndRunButton(store: store) {
                        stoppedHere = true
                        canRetry = false
                        store.end()
                    }
                } else if store.isSharing || store.canManageRoom || store.hasRoomMembership {
                    Button(role: .destructive) {
                        stoppedHere = true
                        canRetry = false
                        if store.isDirectInviteEvent { store.leaveRoom() }
                        else { store.leave() }
                    } label: {
                        Text(String(localized: "run_together.leave", defaultValue: "Leave run"))
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    .frame(minHeight: 44)
                }
            } else if isPreparing || store.isCreating || store.isJoining || !attemptedCreation {
                ProgressView(String(localized: "run_together.preparing", defaultValue: "Preparing…"))
            } else if canRetry && !stoppedHere {
                Text(String(localized: "run_together.error", defaultValue: "Group sharing is unavailable. Please try again."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                Button(String(localized: "common.retry", defaultValue: "Retry")) {
                    beginCreation()
                }
                .buttonStyle(OutboundButtonStyle(.primary))
                .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                .frame(minHeight: 44)
            } else {
                Text(String(localized: "run_together.invite_closed", defaultValue: "This live map is closed. Tap Done to return to your activity."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            // This task runs once for this opening. State is set before any
            // analytics await; store updates never trigger another creation.
            guard !attemptedCreation else { return }
            attemptedCreation = true
            guard !hasActiveRun else { return }
            guard !store.isCreating, !store.isJoining else {
                // An already pending request owns creation/join. Reuse its
                // result, or offer explicit Retry if it leaves no active run.
                canRetry = true
                return
            }
            beginCreation()
        }
        .onChange(of: store.lastErrorMessage) { _, message in toast = message }
        .overlay(alignment: .top) { LiveGroupToast(message: toast) }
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
        canRetry = false
        Task { @MainActor in
            defer { isPreparing = false }
            guard !Task.isCancelled, !hasActiveRun, !store.isCreating, !store.isJoining else {
                canRetry = !hasActiveRun && !stoppedHere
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
                canRetry = !hasActiveRun && !stoppedHere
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
    @Environment(\.analyticsManager) private var analyticsManager

    var body: some View {
        VStack(spacing: OutboundSpacing.standard) {
            if store.hasOpenRoom,
               let presentation = store.invitePresentation(intent: intent) {
                Text(String(localized: "run_together.scan_help", defaultValue: "Friends can scan this code to review and join your run."))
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
                Button(String(localized: "run_together.share_link", defaultValue: "Share invite link")) {
                    Task {
                        await analyticsManager?.track(.init(.groupRunInviteShared, properties: [
                            .participantCountBucket: .string(ProductAnalyticsBucket.count(store.participants.count))
                        ]))
                        guard store.hasOpenRoom,
                              store.currentInvitationURL == presentation.url else { return }
                        await SystemSharePresenter.present(activityItems: presentation.activityItems)
                    }
                }
                .buttonStyle(OutboundButtonStyle(.primary))
                .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                .frame(minHeight: 44)
            } else {
                Text(String(localized: "run_together.invite_unavailable", defaultValue: "An invitation isn’t available for this live map."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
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
