import Combine
import CoreLocation
import Foundation

struct LiveGroupInvitation: Identifiable {
    let id = UUID()
    let invite: String
    var automaticallyReview = false
    var context: ActivityEventInvitationContext? = nil
}

struct LiveGroupSession: Identifiable, Hashable {
    let id: String
    let activityEventId: String
    let creatorUserId: String
    let currentUserId: String
    let title: String?
    let sport: String?
    let startedAt: Date
    let expiresAt: Date
    var endedAt: Date?
    var status: String
    var eventKind: String = "scheduled"
    var canClose: Bool = false
    var directInvite: Bool = false

    var isActive: Bool {
        endedAt == nil && status == "active" && expiresAt > Date()
    }

    var isCreatedByCurrentUser: Bool {
        creatorUserId == currentUserId
    }

    var displayTitle: String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? String(localized: "record.group.title", defaultValue: "Group run") : trimmed
    }
}

struct LiveGroupParticipant: Identifiable, Hashable {
    let id: String
    let userId: String
    let displayName: String
    let status: String
    let joinedAt: Date
    let leftAt: Date?
    let lastLocationAt: Date?
    let coordinate: CLLocationCoordinate2D?
    let distanceM: Double?
    let paceSecondsPerKM: Double?
    let isCurrentUser: Bool
    var accuracyMeters: Double? = nil

    var initials: String {
        let parts = displayName
            .split(separator: " ")
            .prefix(2)
            .compactMap { $0.first }
        let value = parts.map { String($0) }.joined().uppercased()
        return value.isEmpty ? "?" : value
    }

    var isVisibleOnMap: Bool {
        guard !isCurrentUser else { return false }
        guard coordinate != nil else { return false }
        if status == "left" { return false }
        if status == "active" || status == "stale" { return true }
        guard let lastLocationAt else { return false }
        return Date().timeIntervalSince(lastLocationAt) < 5 * 60
    }

    var isFresh: Bool {
        status == "active" && lastLocationAt.map { Date().timeIntervalSince($0) <= 15 } == true
    }

    var statusLabel: String {
        if isCurrentUser, status == "active" { return String(localized: "run_together.sharing", defaultValue: "Sharing") }
        switch status {
        case "active":
            return lastLocationAt == nil ? String(localized: "run_together.waiting_location", defaultValue: "Joined · waiting for location") : String(localized: "run_together.live", defaultValue: "Live")
        case "stale":
            return String(localized: "run_together.last_seen", defaultValue: "Last seen")
        case "left":
            return String(localized: "run_together.left", defaultValue: "Left")
        case "finished":
            return String(localized: "run_together.finished", defaultValue: "Finished")
        default:
            return String(localized: "run_together.joined", defaultValue: "Joined")
        }
    }

    static func == (lhs: LiveGroupParticipant, rhs: LiveGroupParticipant) -> Bool {
        lhs.id == rhs.id
            && lhs.userId == rhs.userId
            && lhs.displayName == rhs.displayName
            && lhs.status == rhs.status
            && lhs.joinedAt == rhs.joinedAt
            && lhs.leftAt == rhs.leftAt
            && lhs.lastLocationAt == rhs.lastLocationAt
            && lhs.coordinate?.latitude == rhs.coordinate?.latitude
            && lhs.coordinate?.longitude == rhs.coordinate?.longitude
            && lhs.distanceM == rhs.distanceM
            && lhs.paceSecondsPerKM == rhs.paceSecondsPerKM
            && lhs.accuracyMeters == rhs.accuracyMeters
            && lhs.isCurrentUser == rhs.isCurrentUser
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(userId)
        hasher.combine(displayName)
        hasher.combine(status)
        hasher.combine(joinedAt)
        hasher.combine(leftAt)
        hasher.combine(lastLocationAt)
        hasher.combine(coordinate?.latitude)
        hasher.combine(coordinate?.longitude)
        hasher.combine(distanceM)
        hasher.combine(paceSecondsPerKM)
        hasher.combine(isCurrentUser)
        hasher.combine(accuracyMeters)
    }
}

struct LiveGroupStartPresentation: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let message: String

    var activityItems: [Any] {
        [message, url]
    }
}

/// Telemetry is observed only by participant surfaces, independently of room metadata.
@MainActor
final class LiveGroupParticipantState: ObservableObject {
    @Published fileprivate(set) var participants: [LiveGroupParticipant] = []
}

@MainActor
final class LiveGroupStore: ObservableObject {
    @Published var pendingInvitation: LiveGroupInvitation?
    // Presentation marker prevents duplicate link deliveries replacing a newer queued invite.
    @Published var invitationUnderReview: LiveGroupInvitation?
    @Published private(set) var currentEvent: ActivityEventDetailDTO?
    @Published private(set) var currentInvitationURL: URL?
    @Published private(set) var roomClosed = false
    @Published private(set) var hasRoomMembership = false
    @Published private(set) var activeSession: LiveGroupSession?
    let participantState = LiveGroupParticipantState()
    private(set) var participants: [LiveGroupParticipant] {
        get { participantState.participants }
        set { reconcileParticipants(newValue) }
    }
    func reconcileParticipants(_ updated: [LiveGroupParticipant]) {
        guard participants != updated else { return }
        // Room sharing/count/roster identity still refresh all existing consumers.
        // Coordinates, age, pace, distance and accuracy update participant UI only.
        if !Self.hasSameMembership(participants, updated) { objectWillChange.send() }
        participantState.participants = updated
    }
    private static func hasSameMembership(_ lhs: [LiveGroupParticipant], _ rhs: [LiveGroupParticipant]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { old, new in
            old.id == new.id && old.userId == new.userId && old.displayName == new.displayName
                && old.status == new.status && old.joinedAt == new.joinedAt
                && old.leftAt == new.leftAt && old.isCurrentUser == new.isCurrentUser
        }
    }
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var isRestoringRoom = false
    @Published private(set) var invitationLookupFailed = false
    @Published private(set) var isCreating = false
    @Published private(set) var isJoining = false
    private(set) var isUpdating = false

    private let api: APIClient
    private let defaults: UserDefaults
    private var acceptedInvitationToOpen: (invite: String, eventID: String)?
    private var accountID: String?
    private var restorationRevision = 0
    private var lastSentAt: Date?
    private var lastSentMeasurementAt: Date?
    private var updateTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private var snapshotSessionID: String?
    private var sharingRevision = 0
    private var hasLocationConsent = false
    private var hasVerifiedLocationAuthorization = false
    private var lastCheckpointAt: Date?
    private var isRefreshingRoster = false
    private var snapshotRevision = 0
    private var authorizedSnapshotAt: ContinuousClock.Instant?
    private var authorizationExpiryTask: Task<Void, Never>?
#if DEBUG
    private var isDebugTestGroupRun = false
#endif

    init(api: APIClient? = nil, defaults: UserDefaults = .standard) {
        self.api = api ?? APIClient.shared
        self.defaults = defaults
    }

    private var roomCacheKey: String? { accountID.map { "group.open_room.v1.\($0)" } }
    private struct SavedRoom: Codable { let id: String }

    func activateAccount(_ userID: String?) {
        guard accountID != userID else { return }
        restorationRevision += 1
        sharingRevision += 1
        stopLocalState(markEnded: false)
        currentEvent = nil
        currentInvitationURL = nil
        hasRoomMembership = false
        roomClosed = false
        isRestoringRoom = false
        invitationLookupFailed = false
        acceptedInvitationToOpen = nil
        accountID = userID
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestResetRecording"), let key = roomCacheKey {
            defaults.removeObject(forKey: key)
        }
#endif
    }

    static func canRestoreRoom(_ event: ActivityEventDTO, now: Date = Date(), completed: Bool = false) -> Bool {
        event.kind == "adhoc" && event.capabilities?.directInvite == true
            && event.closedAt == nil && event.currentUserGoing == true
            && event.currentUserOutcome == nil && !completed
            && ["active", "scheduled"].contains(event.status ?? "scheduled")
            && (event.endsAt ?? .distantPast) > now
    }

    private func rememberRoom() {
        guard let key = roomCacheKey, let event = currentEvent, event.kind == "adhoc" else { return }
        do { defaults.set(try JSONEncoder().encode(SavedRoom(id: event.id)), forKey: key) }
        catch { ActivityDiagnosticLog.error(.persistence, "Open room cache encode failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
    }

    /// Hydration reads membership only. It never opts into GPS, creates a room,
    /// issues an invitation, or attaches an unfinished personal recording.
    func restoreOpenRoom(from events: [ActivityEventDTO], allowDiscoveryFallback: Bool = true) async {
        guard let key = roomCacheKey, !isCreating, !isJoining else { return }
        // Leave/close revoke membership locally before their request completes.
        // A refresh must not undo that explicit intent using a still-going read.
        guard currentEvent == nil || (hasRoomMembership && !roomClosed) else { return }
        let saved = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(SavedRoom.self, from: $0) }
        let eligible = events.first { Self.canRestoreRoom($0, completed: ActivityFlowStore.shared.hasCompletedEvent($0.id)) }
        // An active scheduled map and unfinished recording retain their owner.
        guard currentEvent == nil || currentEvent?.kind == "adhoc" else { return }
        restorationRevision += 1
        let revision = restorationRevision
        let sharing = sharingRevision
        let account = accountID
        isRestoringRoom = true
        defer { if revision == restorationRevision { isRestoringRoom = false } }
        var id = currentEvent?.id ?? saved?.id ?? eligible?.id
        var attemptedDiscovery = false
        do {
            var discovered: OpenRoomInvitationResponse.Room?
            if id == nil {
                attemptedDiscovery = true
                discovered = try await api.fetchOpenRoomInvitation().room
                try Task.checkCancellation()
                guard revision == restorationRevision, sharing == sharingRevision, account == accountID else { return }
                id = discovered?.activityEventId
            }
            guard let id, activeSession == nil || activeSession?.activityEventId == id else { return }
            let event = try await api.fetchActivityEvent(id: id)
            try Task.checkCancellation()
            guard revision == restorationRevision, sharing == sharingRevision, account == accountID else { return }
            guard Self.canRestoreRoom(event.activityEvent, completed: ActivityFlowStore.shared.hasCompletedEvent(id)) else {
                if currentEvent?.id == id {
                    stopLocalState(markEnded: false)
                    currentEvent = nil
                    currentInvitationURL = nil
                    hasRoomMembership = false
                }
                ActivityFlowStore.shared.clearEventSelection(for: id)
                defaults.removeObject(forKey: key)
                if let eligible, eligible.id != id {
                    await restoreOpenRoom(from: [eligible], allowDiscoveryFallback: false)
                } else if allowDiscoveryFallback && !attemptedDiscovery {
                    // One fresh owner-slot discovery replaces a stale remembered ID,
                    // including when the capped Social summary has no matching row.
                    await restoreOpenRoom(from: [], allowDiscoveryFallback: false)
                }
                return
            }
            if currentEvent?.id != event.id { currentInvitationURL = nil }
            currentEvent = event
            hasRoomMembership = true
            roomClosed = false
            // Retain an in-memory validated URL during refresh; no bearer link is persisted.
            invitationLookupFailed = false
            rememberRoom()
            ActivityFlowStore.shared.applyParticipationDefault(event.activityEvent)
            trackRoomOperation("restore", result: "success")
            if event.capabilities?.canInvite == true {
                do {
                    let room: OpenRoomInvitationResponse.Room?
                    if let discovered { room = discovered }
                    else { room = try await api.fetchOpenRoomInvitation(eventID: id).room }
                    try Task.checkCancellation()
                    guard revision == restorationRevision, sharing == sharingRevision, account == accountID,
                          currentEvent?.id == id, hasOpenRoom, !isCreating else { return }
                    currentInvitationURL = room?.activityEventId == id ? room?.invitationURL : nil
                    invitationLookupFailed = false
                    rememberRoom()
                    trackRoomOperation("invitation_restore", result: "success")
                } catch {
                    guard revision == restorationRevision, sharing == sharingRevision, account == accountID,
                          !Task.isCancelled, (error as NSError).code != NSURLErrorCancelled else { return }
                    if case let APIError.http(status, _, _) = error, [403, 404, 409].contains(status) {
                        currentInvitationURL = nil
                    }
                    invitationLookupFailed = true
                    ActivityDiagnosticLog.error(.recovery, "Room invitation lookup failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                    trackRoomOperation("invitation_restore", result: "failure")
                }
            }
        } catch {
            guard revision == restorationRevision, sharing == sharingRevision, account == accountID,
                  !Task.isCancelled, (error as NSError).code != NSURLErrorCancelled else { return }
            ActivityDiagnosticLog.error(.recovery, "Open room restore failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            if let id, case let APIError.http(status, _, _) = error, status == 404 || status == 403 {
                if currentEvent?.id == id {
                    stopLocalState(markEnded: false)
                    currentEvent = nil
                    currentInvitationURL = nil
                    hasRoomMembership = false
                }
                ActivityFlowStore.shared.clearEventSelection(for: id)
                defaults.removeObject(forKey: key)
                if let eligible, eligible.id != id {
                    await restoreOpenRoom(from: [eligible], allowDiscoveryFallback: false)
                } else if allowDiscoveryFallback && !attemptedDiscovery {
                    // One fresh owner-slot discovery replaces a stale remembered ID,
                    // including when the capped Social summary has no matching row.
                    await restoreOpenRoom(from: [], allowDiscoveryFallback: false)
                }
            }
        }
    }

    /// Issuing an invite is an explicit organizer action, separate from hydration.
    func prepareRoomInvitation() async {
        guard hasOpenRoom, let event = currentEvent, event.capabilities?.canInvite == true,
              currentInvitationURL == nil, !isCreating, !isJoining else { return }
        restorationRevision += 1 // Explicit Invite supersedes in-flight restoration.
        isRestoringRoom = false
        invitationLookupFailed = false
        let revision = sharingRevision
        isCreating = true
        defer { isCreating = false }
        do {
            let url = try await ActivityEventRoomService(api: api).invitation(eventID: event.id)
            guard revision == sharingRevision, currentEvent?.id == event.id, hasOpenRoom else { return }
            currentInvitationURL = url
            rememberRoom()
        } catch {
            guard revision == sharingRevision, !Task.isCancelled else { return }
            ActivityDiagnosticLog.error(.sync, "Room invitation failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            lastErrorMessage = String(localized: "run_together.error", defaultValue: "Group sharing is unavailable. Please try again.")
        }
    }

    var isSharing: Bool {
        guard hasLocationConsent, activeSession?.isActive == true else { return false }
#if DEBUG
        if isDebugTestGroupRun { return true }
#endif
        guard hasVerifiedLocationAuthorization else { return false }
        return participants.contains { $0.isCurrentUser && ($0.status == "active" || $0.status == "stale") }
    }

    var visibleParticipants: [LiveGroupParticipant] {
        participants.filter { $0.isVisibleOnMap }
    }

    var activeParticipantCount: Int {
        participants.filter { $0.status == "active" || $0.status == "stale" }.count
    }

    var statusSummary: String {
        guard let session = activeSession else { return "Off" }
        guard session.isActive else { return "Ended" }
        let count = max(activeParticipantCount, 1)
        return count == 1 ? "1 runner" : "\(count) runners"
    }

    var displayTitle: String {
        currentEvent?.title ?? activeSession?.displayTitle ?? String(localized: "record.group.title", defaultValue: "Group run")
    }

    func invalidateAutomaticInvitations() {
        if pendingInvitation?.automaticallyReview == true { pendingInvitation = nil }
        if invitationUnderReview?.automaticallyReview == true { invitationUnderReview = nil }
    }

    func consumePendingInvitation(id: UUID) {
        // A newer link may arrive while an earlier invitation is being reviewed.
        guard pendingInvitation?.id == id else { return }
        pendingInvitation = nil
    }

    var isDirectInviteEvent: Bool {
        currentEvent?.capabilities?.directInvite ?? activeSession?.directInvite ?? false
    }

    var hasOpenRoom: Bool {
        !roomClosed && (currentEvent.map { $0.closedAt == nil && $0.status != "cancelled" && ($0.kind != "adhoc" || ($0.endsAt ?? .distantFuture) > Date()) } ?? (activeSession?.isActive == true))
    }

    func refreshEventMetadata(_ event: ActivityEventDetailDTO) {
        guard currentEvent?.id == event.id || activeSession?.activityEventId == event.id else { return }
        currentEvent = event
        hasRoomMembership = event.currentUserGoing
        if event.closedAt != nil || event.status == "cancelled" {
            roomClosed = true
            currentInvitationURL = nil
            markCurrentUserInactive(status: "left")
            ActivityFlowStore.shared.clearEventSelection(for: event.id)
        } else if event.kind == "adhoc", !event.currentUserGoing || event.currentUserOutcome != nil {
            ActivityFlowStore.shared.clearEventSelection(for: event.id)
        }
    }

    var selectedRoomEvent: ActivityEventDTO? {
        guard hasOpenRoom, hasRoomMembership, let event = currentEvent,
              !ActivityFlowStore.shared.hasCompletedEvent(event.id),
              event.currentUserGoing, event.currentUserOutcome == nil else { return nil }
        return event.activityEvent
    }

    var canManageRoom: Bool {
        !roomClosed && (currentEvent?.capabilities?.canClose ?? activeSession?.canClose ?? false)
    }

    func invitePresentation(intent: SessionIntent?) -> LiveGroupStartPresentation? {
        guard hasOpenRoom, let url = currentInvitationURL else { return nil }
        return LiveGroupStartPresentation(url: url, message: shareMessage(url: url, intent: intent, title: displayTitle))
    }

    func createGroup(intent: SessionIntent?, enableLocationSharing: Bool = false) async -> LiveGroupStartPresentation? {
        guard !isCreating, !isJoining else { return nil }
        if let existing = invitePresentation(intent: intent) { return existing }
        guard !isSharing else { return nil }
#if DEBUG
        isDebugTestGroupRun = false
#endif
        sharingRevision += 1
        let revision = sharingRevision
        isCreating = true
        lastErrorMessage = nil
        defer { isCreating = false }
        do {
            let service = ActivityEventRoomService(api: api)
            let event = try await service.ensureAdhoc(intent: intent)
            let url = try await service.invitation(eventID: event.id)
            guard revision == sharingRevision else { return nil }
            if activeSession?.activityEventId != event.id { stopLocalState(markEnded: false) }
            currentEvent = event
            hasRoomMembership = event.currentUserGoing
            currentInvitationURL = url
            roomClosed = false
            rememberRoom()
            if event.createdForAdhocRequest != true || !enableLocationSharing {
                // Opening a room and selecting it for recording are independent
                // of live-map consent. The direct setup explicitly leaves it off.
                if event.currentUserGoing && event.currentUserOutcome == nil { selectEventForPersonalRecording(event) }
                return invitePresentation(intent: intent)
            }
            // This explicit host action arms live-map consent. Event creation by
            // itself and RSVP/default selection do not call the transport join.
            let response = try await api.joinLiveGroupRun(activityEventID: event.id)
            guard revision == sharingRevision else {
                _ = try await api.leaveLiveGroupRun(sessionID: response.id)
                return nil
            }
            hasLocationConsent = true
            apply(response)
            selectEventForPersonalRecording(event)
            startSnapshotRefresh(sessionID: response.id)
            return invitePresentation(intent: intent)
        } catch {
            guard revision == sharingRevision else { return nil }
            if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled { return nil }
            ActivityDiagnosticLog.error(.sync, "Activity event host failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            lastErrorMessage = String(localized: "run_together.error", defaultValue: "Group sharing is unavailable. Please try again.")
            return nil
        }
    }

    private func selectEventForPersonalRecording(_ event: ActivityEventDetailDTO) {
        guard event.kind == "adhoc" else { return }
        ActivityFlowStore.shared.coordinator?.attachActivityEventIfRecording(event.activityEventContext)
        ActivityFlowStore.shared.rememberLocationSharingChoice(for: event.id)
        ActivityFlowStore.shared.setJoined(event.activityEvent, joined: true, entrySource: "run_together")
        Task { await ActivityFlowStore.shared.coordinator?.dependencies.socialStore.refresh() }
    }

    @discardableResult
    func joinGroup(invite: String, review: ActivityInvitationReviewDTO? = nil) async -> ActivityEventDetailDTO? {
        guard !isSharing, !isCreating, !isJoining else { return nil }
        let account = ActivityAccountBoundary.context
        guard account == ActivityAccountBoundary.current else { return nil }
        let trimmed = invite.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
#if DEBUG
        isDebugTestGroupRun = false
#endif
        sharingRevision += 1
        let revision = sharingRevision
        isJoining = true
        lastErrorMessage = nil
        defer { isJoining = false }
        do {
            let eventID: String
            if let accepted = acceptedInvitationToOpen, accepted.invite == trimmed {
                eventID = accepted.eventID
            } else {
                eventID = try await ActivityEventRoomService(api: api).acceptEventID(invite: trimmed, review: review)
                guard revision == sharingRevision, account == ActivityAccountBoundary.current else { return nil }
                acceptedInvitationToOpen = (trimmed, eventID)
            }
            let event = try await api.fetchActivityEvent(id: eventID)
            guard revision == sharingRevision, account == ActivityAccountBoundary.current else { return nil }
            // Accepting membership is independent of live location consent.
            if event.kind == "adhoc" {
                stopLocalState(markEnded: false)
                currentEvent = event
                hasRoomMembership = true
                currentInvitationURL = nil
                roomClosed = false
                hasLocationConsent = false
                rememberRoom()
                // Preserve any personal recording already in progress.
                ActivityFlowStore.shared.rememberLocationSharingChoice(for: event.id)
                ActivityFlowStore.shared.setJoined(event.activityEvent, joined: true, entrySource: "run_invitation")
            }
            acceptedInvitationToOpen = nil
            return event
        } catch {
            guard revision == sharingRevision, account == ActivityAccountBoundary.current else { return nil }
            if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled { return nil }
            ActivityDiagnosticLog.error(.sync, "Activity invitation join failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            lastErrorMessage = hasAcceptedInvitationToOpen(invite: trimmed)
                ? String(localized: "run_together.review.open_retry", defaultValue: "You joined, but the run couldn’t be opened. Tap Retry to open it.")
                : String(localized: "run_together.join_error", defaultValue: "Could not join this run. Check the invite and try again.")
            return nil
        }
    }

    func hasAcceptedInvitationToOpen(invite: String) -> Bool {
        acceptedInvitationToOpen?.invite == invite.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func invitationContext(invite: String) async throws -> ActivityEventInvitationContext {
        let token = URL(string: invite).flatMap(PlainstrideLinks.activityEventToken(from:)) ?? invite
        return try await api.activityEventInvitationContext(token: token)
    }

    func restoreSession(
        sessionID: String,
        intent: SessionIntent? = nil,
        snapshot: ActiveSessionSnapshot? = nil
    ) async {
        guard activeSession == nil, !isJoining, !isCreating else { return }
        // Never send the fixture ID to the API or restore it on a physical phone.
        if sessionID == "debug-test-group-run" {
#if DEBUG && targetEnvironment(simulator)
            let center = snapshot?.location.map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            }
            startDebugTestGroupRun(
                intent: intent,
                center: center,
                activityEventID: intent?.activityEvent?.id,
                distanceMeters: snapshot?.distanceMeters ?? 0
            )
            ActivityDiagnosticLog.notice(.recovery, "Local test group recovery completed")
#endif
            return
        }
        isJoining = true
        let revision = sharingRevision
        defer { isJoining = false }
        do {
            let response = try await api.fetchLiveGroupRun(sessionID: sessionID)
            guard activeSession == nil, revision == sharingRevision else { return }
            guard response.locationAuthorizationVersion == 1,
                  response.status == "active", response.endedAt == nil, response.expiresAt > Date(),
                  response.participants.contains(where: { $0.userId == response.currentUserId && ($0.status == "active" || $0.status == "stale") }) else { return }
            let restoredEvent = try await api.fetchActivityEvent(id: response.activityEventId)
            let restoredURL = restoredEvent.capabilities?.canInvite == true
                ? try await ActivityEventRoomService(api: api).invitation(eventID: response.activityEventId) : nil
            guard activeSession == nil, revision == sharingRevision else { return }
            currentEvent = restoredEvent
            hasRoomMembership = restoredEvent.currentUserGoing
            roomClosed = restoredEvent.closedAt != nil
            currentInvitationURL = restoredURL
            hasLocationConsent = true
            apply(response)
            startSnapshotRefresh(sessionID: response.id)
            ActivityDiagnosticLog.notice(.recovery, "Live group recovery completed")
        } catch {
            if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled { return }
            ActivityDiagnosticLog.error(.recovery, "Live group recovery failed error=\(ActivityDiagnosticLog.errorCategory(error)) code=\((error as NSError).code)")
            lastErrorMessage = String(localized: "group.activity.live_error", table: "GroupActivity")
        }
    }

    func joinActivityEvent(_ activityEventID: String) async {
        guard !isSharing, !isJoining, !isCreating else { return }
        sharingRevision += 1
        let revision = sharingRevision
        isJoining = true
        lastErrorMessage = nil
        defer { isJoining = false }

        do {
            let event = try await ActivityEventRoomService(api: api).eventForMapOptIn(eventID: activityEventID)
            let response = try await api.joinLiveGroupRun(activityEventID: activityEventID)
            guard revision == sharingRevision else {
                // Finish won while consent was being enabled; undo only our membership.
                _ = try await api.leaveLiveGroupRun(sessionID: response.id)
                return
            }
            if currentEvent?.id != event.id { currentInvitationURL = nil }
            currentEvent = event
            hasRoomMembership = true
            roomClosed = false
            rememberRoom()
            hasLocationConsent = true
            apply(response)
            guard isSharing else {
                ActivityDiagnosticLog.error(.sync, "Event live map join rejected snapshot authorizationVersion=\(response.locationAuthorizationVersion ?? -1) active=\(response.status == "active") unexpired=\(response.expiresAt > Date()) currentParticipant=\(response.participants.contains { $0.userId == response.currentUserId && ["active", "stale"].contains($0.status) })")
                lastErrorMessage = String(localized: "group.activity.live_error", table: "GroupActivity")
                return
            }
            selectEventForPersonalRecording(event)
            startSnapshotRefresh(sessionID: response.id)
        } catch {
            if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled { return }
            ActivityDiagnosticLog.error(.persistence, "Event live map join failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            lastErrorMessage = String(localized: "group.activity.live_error", table: "GroupActivity")
        }
    }

    @discardableResult
    func ingest(_ snapshot: ActiveSessionSnapshot, activityEventID: String?) -> Bool {
        guard let session = activeSession, isSharing, snapshot.isActive,
              Self.canPublish(recordingEventID: activityEventID, mapEventID: session.activityEventId) else { return false }
        guard let location = snapshot.location else { return false }
#if DEBUG && targetEnvironment(simulator)
        if isDebugTestGroupRun {
            participants = Self.debugParticipants(
                centeredAt: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
                timestamp: snapshot.recordedAt,
                distanceMeters: snapshot.distanceMeters,
                includesRemoteAttendee: session.eventKind != "adhoc"
            )
            return false
        }
#endif
        guard shouldSend(snapshot: snapshot) else { return false }

        guard !isUpdating, lastCheckpointAt.map({ snapshot.recordedAt.timeIntervalSince($0) >= 5 }) ?? true else { return false }
        let startsStream = lastSentAt == nil
        lastSentMeasurementAt = location.measuredAt
        lastSentAt = snapshot.recordedAt
        lastCheckpointAt = snapshot.recordedAt
        snapshotRevision += 1
        let checkpointRevision = snapshotRevision
        let sharingStartedAt = participants.first(where: { $0.isCurrentUser })?.joinedAt
        let revision = sharingRevision
        isUpdating = true
        updateTask?.cancel()
        updateTask = Task { [api] in
            do {
                let response = try await api.updateLiveGroupLocation(
                    sessionID: session.id,
                    request: LiveGroupLocationUpdateRequest(
                        sharingStartedAt: sharingStartedAt,
                        recordedAt: location.measuredAt,
                        latitude: location.latitude,
                        longitude: location.longitude,
                        altitudeM: location.altitudeMeters.isFinite ? location.altitudeMeters : nil,
                        accuracyM: location.horizontalAccuracyMeters.isFinite ? location.horizontalAccuracyMeters : nil,
                        elapsedSeconds: snapshot.elapsedSeconds,
                        distanceM: snapshot.distanceMeters,
                        paceSecondsPerKM: snapshot.currentPaceSecsPerKm
                    )
                )
                await MainActor.run {
                    guard !Task.isCancelled, revision == sharingRevision,
                          activeSession?.id == session.id, isSharing,
                          participants.first(where: { $0.isCurrentUser })?.joinedAt == sharingStartedAt else { return }
                    if checkpointRevision == snapshotRevision { apply(response) }
                    isUpdating = false
                    if lastErrorMessage != nil { lastErrorMessage = nil }
                }
            } catch is CancellationError {
                // Superseding a checkpoint or finishing/leaving cancels it normally.
                return
            } catch {
                // URLSession cancellation is URLError.cancelled, not CancellationError.
                guard !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
                await MainActor.run {
                    guard !Task.isCancelled, revision == sharingRevision,
                          activeSession?.id == session.id, isSharing,
                          participants.first(where: { $0.isCurrentUser })?.joinedAt == sharingStartedAt else { return }
                    ActivityDiagnosticLog.error(.sync, "Group location checkpoint failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                    isUpdating = false
                    if case let APIError.http(status, _, _) = error, [403, 404, 410].contains(status) {
                        markCurrentUserInactive(status: "left")
                    }
                    let message = String(localized: "run_together.signal_stale", defaultValue: "Group signal is stale.")
                    if lastErrorMessage != message { lastErrorMessage = message }
                }
            }
        }
        return startsStream
    }

    func finishActivity() {
        sharingRevision += 1
        guard let sessionID = activeSession?.id, isSharing else { return }
#if DEBUG
        if isDebugTestGroupRun {
            isDebugTestGroupRun = false
            stopLocalState(markEnded: true)
            return
        }
#endif
        markCurrentUserInactive(status: "finished")
        Task { [api] in
            do {
                _ = try await api.finishLiveGroupRunParticipation(sessionID: sessionID)
            } catch {
                ActivityDiagnosticLog.error(.sync, "Event sharing finish failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                lastErrorMessage = String(localized: "group.activity.live_error", table: "GroupActivity")
            }
        }
    }

    private func markCurrentUserInactive(status: String) {
        hasLocationConsent = false
        authorizationExpiryTask?.cancel()
        authorizationExpiryTask = nil
        authorizedSnapshotAt = nil
        sharingRevision += 1
        updateTask?.cancel()
        updateTask = nil
        pollingTask?.cancel()
        pollingTask = nil
        snapshotSessionID = nil
        lastSentAt = nil
        isUpdating = false
        participants = participants.map { old in
            guard old.isCurrentUser else { return old }
            return LiveGroupParticipant(id: old.id, userId: old.userId, displayName: old.displayName,
                status: status, joinedAt: old.joinedAt, leftAt: Date(), lastLocationAt: nil,
                coordinate: nil, distanceM: nil, paceSecondsPerKM: nil, isCurrentUser: true)
        }
        clearParticipantTelemetry()
        // Retain the roster; local consent is not the group's lifetime.
    }

    func leaveRoom() {
        guard isDirectInviteEvent, let eventID = currentEvent?.id ?? activeSession?.activityEventId else { leave(); return }
        hasRoomMembership = false
        if let key = roomCacheKey { defaults.removeObject(forKey: key) }
        ActivityFlowStore.shared.clearEventSelection(for: eventID)
        markCurrentUserInactive(status: "left")
        Task { [api] in
            do {
                _ = try await api.leaveActivityEvent(id: eventID)
                guard currentEvent?.id == eventID else { return }
                trackRoomOperation("leave", result: "success")
            }
            catch {
                guard currentEvent?.id == eventID, !Task.isCancelled else { return }
                trackRoomOperation("leave", result: "failure")
                ActivityDiagnosticLog.error(.sync, "Activity event leave failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                lastErrorMessage = String(localized: "run_together.error", defaultValue: "Group sharing is unavailable. Please try again.")
                hasRoomMembership = true // Keep the explicit Leave action available for retry.
            }
        }
    }

    func leave() {
        guard let sessionID = activeSession?.id, isSharing else { return }
        if let eventID = activeSession?.activityEventId {
            ActivityFlowStore.shared.rememberLocationSharingChoice(for: eventID)
        }
#if DEBUG
        if isDebugTestGroupRun {
            isDebugTestGroupRun = false
            stopLocalState(markEnded: true)
            return
        }
#endif
        markCurrentUserInactive(status: "left")
        isJoining = true
        Task { [api] in
            defer { isJoining = false }
            do { _ = try await api.leaveLiveGroupRun(sessionID: sessionID) }
            catch {
                ActivityDiagnosticLog.error(.sync, "Event sharing leave failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                lastErrorMessage = String(localized: "group.activity.live_error", table: "GroupActivity")
            }
        }
    }

    func end() {
        guard let eventID = currentEvent?.id ?? activeSession?.activityEventId else { return }
        sharingRevision += 1
        ActivityFlowStore.shared.clearEventSelection(for: eventID)
        hasRoomMembership = false
        roomClosed = true
#if DEBUG
        if isDebugTestGroupRun {
            isDebugTestGroupRun = false
            stopLocalState(markEnded: true)
            return
        }
#endif
        stopLocalState(markEnded: true)
        Task { [api] in
            do {
                _ = try await api.closeActivityEvent(id: eventID)
                guard currentEvent?.id == eventID else { return }
                currentInvitationURL = nil
                trackRoomOperation("close", result: "success")
            }
            catch {
                guard currentEvent?.id == eventID, !Task.isCancelled else { return }
                trackRoomOperation("close", result: "failure")
                ActivityDiagnosticLog.error(.sync, "Activity event close failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                lastErrorMessage = String(localized: "run_together.error", defaultValue: "Group sharing is unavailable. Please try again.")
                roomClosed = false // Keep management available for explicit retry.
            }
        }
    }

    private func trackRoomOperation(_ operation: String, result: String) {
        ActivityFlowStore.shared.coordinator?.track(.init(.featureExposed, properties: [
            .feature: .string("run_together_\(operation)"), .result: .string(result)
        ]))
    }

    /// Group GPS is read only through participant-authorized HTTP snapshots.
    private func startSnapshotRefresh(sessionID: String) {
        guard isSharing, snapshotSessionID != sessionID else { return }
        snapshotSessionID = sessionID
        lastCheckpointAt = nil
        lastSentAt = nil
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, self.activeSession?.id == sessionID, self.isSharing else { return }
                // A checkpoint response already includes the authorized roster.
                guard !self.isUpdating,
                      self.lastCheckpointAt.map({ Date().timeIntervalSince($0) >= 5 }) ?? true else { continue }
                await self.refreshRoster(sessionID: sessionID)
            }
        }
    }

    private func refreshRoster(sessionID: String) async {
        guard !isRefreshingRoster else { return }
        isRefreshingRoster = true
        defer { isRefreshingRoster = false }
        let revision = sharingRevision
        snapshotRevision += 1
        let readRevision = snapshotRevision
        do {
            let response = try await api.fetchLiveGroupRun(sessionID: sessionID)
            guard activeSession?.id == sessionID, revision == sharingRevision,
                  readRevision == snapshotRevision else { return }
            apply(response)
        } catch {
            if Task.isCancelled { return }
            ActivityDiagnosticLog.error(.sync, "Live group roster refresh failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            guard activeSession?.id == sessionID, revision == sharingRevision else { return }
            if case let APIError.http(status, _, _) = error, [403, 404, 410].contains(status) {
                markCurrentUserInactive(status: "left")
            }
        }
    }

    private func stopLocalState(markEnded: Bool) {
        authorizationExpiryTask?.cancel()
        authorizationExpiryTask = nil
        authorizedSnapshotAt = nil
        hasLocationConsent = false
        updateTask?.cancel()
        pollingTask?.cancel()
        pollingTask = nil
        snapshotSessionID = nil
        updateTask = nil

        let sessionID = activeSession?.id
        if markEnded, var session = activeSession {
            session.status = "ended"
            session.endedAt = Date()
            activeSession = session
        }
        activeSession = nil
        participants = []
        lastSentAt = nil
        isUpdating = false

        if sessionID == nil {
            lastErrorMessage = nil
        }
    }

#if DEBUG && targetEnvironment(simulator)
    func startDebugTestGroupRun(
        intent: SessionIntent?,
        center: CLLocationCoordinate2D?,
        activityEventID: String? = nil,
        distanceMeters: Double = 0
    ) {
        sharingRevision += 1
        updateTask?.cancel()
        pollingTask?.cancel()
        updateTask = nil
        pollingTask = nil
        lastSentAt = nil
        isUpdating = false
        lastErrorMessage = nil

        let now = Date()
        let origin = center ?? CLLocationCoordinate2D(latitude: 37.7699, longitude: -122.4862)
        let sessionID = "debug-test-group-run"
        let currentUserID = "debug-current-runner"
        isDebugTestGroupRun = true
        hasLocationConsent = true
        activeSession = LiveGroupSession(
            id: sessionID,
            activityEventId: activityEventID ?? "debug-adhoc-event",
            creatorUserId: currentUserID,
            currentUserId: currentUserID,
            title: "Test group run",
            sport: intent?.sport.rawValue ?? "running",
            startedAt: now,
            expiresAt: now.addingTimeInterval(4 * 60 * 60),
            endedAt: nil,
            status: "active",
            eventKind: activityEventID == nil ? "adhoc" : "scheduled",
            canClose: true, directInvite: activityEventID == nil
        )
        participants = Self.debugParticipants(
            centeredAt: origin,
            timestamp: now,
            distanceMeters: distanceMeters,
            includesRemoteAttendee: activityEventID != nil
        )
    }

    private static func debugParticipants(
        centeredAt center: CLLocationCoordinate2D,
        timestamp: Date,
        distanceMeters: Double,
        includesRemoteAttendee: Bool
    ) -> [LiveGroupParticipant] {
        var runners: [(String, String, Double, Double, Double)] = [
            ("debug-runner-1", "Maya Chen", 42, 24, 430),
            ("debug-runner-2", "Jordan Lee", -28, -36, 456),
            ("debug-runner-3", "Alex Rivera", 8, 68, 415),
        ]
        if includesRemoteAttendee {
            runners.append(("debug-runner-remote", "Remote attendee", 0, 15_000, 448))
        }
        return runners.map { id, name, northMeters, eastMeters, pace in
            let coordinate = CLLocationCoordinate2D(
                latitude: center.latitude + northMeters / 111_000,
                longitude: center.longitude + eastMeters / (111_000 * max(cos(center.latitude * .pi / 180), 0.2))
            )
            return LiveGroupParticipant(
                id: id,
                userId: id,
                displayName: name,
                status: "active",
                joinedAt: timestamp,
                leftAt: nil,
                lastLocationAt: timestamp,
                coordinate: coordinate,
                distanceM: max(0, distanceMeters + northMeters),
                paceSecondsPerKM: pace,
                isCurrentUser: false
            )
        }
    }
#endif

    static func canPublish(recordingEventID: String?, mapEventID: String) -> Bool {
        recordingEventID == mapEventID
    }

    /// An outage cannot indefinitely extend authorization to cached peer GPS.
    func recordAuthorizedSnapshot(now: ContinuousClock.Instant = .now) {
        authorizedSnapshotAt = now
        authorizationExpiryTask?.cancel()
        let revision = sharingRevision
        authorizationExpiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, revision == self.sharingRevision else { return }
            self.expireAuthorizedSnapshot()
        }
    }

    func expireAuthorizedSnapshot(now: ContinuousClock.Instant = .now) {
        guard let authorizedSnapshotAt, authorizedSnapshotAt.duration(to: now) >= .seconds(30) else { return }
        clearParticipantTelemetry()
        // Consent and roster survive temporary network failures. A successful
        // authorized snapshot can restore pins without another opt-in.
    }

    private func clearParticipantTelemetry() {
        participants = participants.map { old in
            LiveGroupParticipant(id: old.id, userId: old.userId, displayName: old.displayName,
                status: old.status, joinedAt: old.joinedAt, leftAt: old.leftAt,
                lastLocationAt: nil, coordinate: nil, distanceM: nil, paceSecondsPerKM: nil,
                isCurrentUser: old.isCurrentUser)
        }
    }

    private func shouldSend(snapshot: ActiveSessionSnapshot) -> Bool {
        guard let location = snapshot.location,
              snapshot.recordedAt.timeIntervalSince(location.measuredAt) <= 15,
              location.measuredAt.timeIntervalSince(snapshot.recordedAt) <= 5,
              lastSentAt == nil || lastSentMeasurementAt.map({ location.measuredAt > $0 }) == true
        else { return false }
        guard let lastSentAt else { return true }
        return snapshot.recordedAt.timeIntervalSince(lastSentAt) >= 1
    }

    func apply(_ response: LiveGroupSessionResponse) {
        hasVerifiedLocationAuthorization = response.locationAuthorizationVersion == 1
        if currentEvent?.id != response.activityEventId {
            if currentEvent != nil { currentEvent = nil }
            if currentInvitationURL != nil { currentInvitationURL = nil }
            if roomClosed { roomClosed = false }
            if hasRoomMembership { hasRoomMembership = false }
        }
        let nextSession = LiveGroupSession(
            id: response.id,
            activityEventId: response.activityEventId,
            creatorUserId: response.creatorUserId,
            currentUserId: response.currentUserId,
            title: response.title,
            sport: response.sport,
            startedAt: response.startedAt,
            expiresAt: response.expiresAt,
            endedAt: response.endedAt,
            status: response.status,
            eventKind: response.activityEventKind,
            canClose: response.capabilities.canClose,
            directInvite: response.capabilities.directInvite
        )
        if activeSession != nextSession { activeSession = nextSession }
        participants = response.participants.map { incoming in
            let next = Self.participant(incoming, currentUserID: response.currentUserId)
            // Redaction always wins. Retain a newer fix only when this authorized
            // response still grants GPS and the membership generation is unchanged.
            guard next.coordinate != nil, let nextTime = next.lastLocationAt,
                  next.status == "active" || next.status == "stale",
                  let old = participants.first(where: { $0.id == next.id && $0.joinedAt == next.joinedAt }),
                  old.status == "active" || old.status == "stale",
                  let oldTime = old.lastLocationAt, oldTime > nextTime else { return next }
            return old
        }
        // Membership history is the lobby's source of truth. Map visibility is
        // a separate projection (`visibleParticipants`), never a roster filter.
        if response.eventClosedAt != nil {
            roomClosed = true; currentInvitationURL = nil; hasLocationConsent = false
            ActivityFlowStore.shared.clearEventSelection(for: response.activityEventId)
        }
        if isSharing {
            recordAuthorizedSnapshot()
        } else {
            authorizationExpiryTask?.cancel()
            authorizationExpiryTask = nil
            authorizedSnapshotAt = nil
            hasLocationConsent = false
            pollingTask?.cancel()
            pollingTask = nil
            snapshotSessionID = nil
            clearParticipantTelemetry()
        }
    }

    private static func participant(
        _ response: LiveGroupParticipantResponse,
        currentUserID: String
    ) -> LiveGroupParticipant {
        let coordinate = response.lastLocation.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
        return LiveGroupParticipant(
            id: response.id,
            userId: response.userId,
            displayName: response.displayName,
            status: response.status,
            joinedAt: response.joinedAt,
            leftAt: response.leftAt,
            lastLocationAt: response.lastLocationAt,
            coordinate: coordinate,
            distanceM: response.lastActivitySnapshot?.distanceM,
            paceSecondsPerKM: response.lastActivitySnapshot?.paceSecondsPerKM,
            isCurrentUser: response.userId == currentUserID,
            accuracyMeters: response.lastLocation?.accuracyM
        )
    }

    private func shareMessage(url: URL, intent: SessionIntent?, title: String?) -> String {
        let sport = intent?.sport.rawValue ?? "run"
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty {
            return "Join \(name) on Plainstride: \(url.absoluteString)"
        }
        return "Join my Plainstride group \(sport): \(url.absoluteString)"
    }
}
