import Combine
import Foundation
import os

struct SocialPeopleSearchOutcome: Sendable {
    let count: Int
    let matchMode: String
}

enum SocialPeopleSearchResult: Sendable {
    case completed(SocialPeopleSearchOutcome)
    case failed
    case superseded
}

struct ConnectionLinkPreviewOutcome: Sendable {
    let shouldClearPendingURL: Bool
}

struct ConnectionLinkConsumptionOutcome: Sendable {
    let shouldClearPendingURL: Bool
    let analyticsResult: String
}

struct ConnectionLinkFeedback: Equatable {
    enum Style: Equatable {
        case progress
        case success
        case information
        case error
    }

    let text: String
    let style: Style
}

@MainActor
final class TogetherStore: ObservableObject {
    @Published private(set) var state: TogetherResponseDTO
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMorePosts = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var latestInvitationURL: URL?
    @Published private(set) var connections: [SocialConnectionDTO] = []
    @Published private(set) var hasLoadedConnections = false
    @Published private(set) var peopleResults: [SocialPersonSearchResultDTO] = []
    @Published private(set) var isConnectionsLoading = false
    @Published private(set) var isLoadingMoreConnections = false
    @Published private(set) var pendingConnectionIDs: Set<String> = []
    @Published private(set) var profilesByID: [String: SocialProfileResponseDTO] = [:]
    @Published private(set) var profileSessionRevision = 0
    @Published private(set) var profilePostsByID: [String: TogetherPostDTO] = [:]
    @Published private(set) var commentsByPostID: [String: [TogetherCommentDTO]] = [:]
    @Published private(set) var isSocialMutationPending = false
    @Published private(set) var notifications: [SocialNotificationDTO] = []
    @Published private(set) var discoverableGroups: [SocialGroupDTO] = []
    @Published private(set) var blocks: [SocialBlockDTO] = []
    @Published private(set) var resultsByActivityEventID: [String: ActivityEventResultDTO] = [:]
    @Published private(set) var recordingActivityEventID: String?
    @Published private(set) var connectionLinkFeedback: ConnectionLinkFeedback?
    @Published private(set) var pendingConnectionProfile: ConnectionLinkProfilePreview?
    @Published private(set) var isConnectionProfileLoading = false
    @Published private(set) var homeRefreshRevision = 0
    @Published private(set) var latestViewedFeedPostID: String?

    private let api: APIClient
    private let defaults: UserDefaults
    private let analyticsManager: AnalyticsManager?
    private let legacyCacheKey = "together_state_v1"
    private let cacheKeyPrefix = "together_state_v2_account_"
    private let connectionsCacheKeyPrefix = "social_connections_v1_account_"
    private let viewedFeedPostKeyPrefix = "social_viewed_feed_post_v1_account_"
    private var activeUserID: String?
    private var signedInPerson: SocialPersonDTO?
    private var cheerIdentityRevision = 0
    private var authGeneration = 0
    private var feedRevision = 0
    private var eventReadRevision = 0
    private var appliedEventReadRevision = 0
    private var resultReadRevisions: [String: Int] = [:]
    // Keep confirmed inserts/updates when a home read started before them.
    private var ownPostChangesDuringHomeRead: Set<String> = []
    private var commentCountsDuringHomeRead: [String: Int] = [:]
    private var commentReadRevisions: [String: Int] = [:]
    private var uploadedPostReads: [String: Task<Void, Never>] = [:]
    private var pendingShareActivityID: String?
    private var profileRelationshipRevisions: [String: Int] = [:]
    @Published private(set) var unavailableProfileIDs: Set<String> = []
    @Published private(set) var nextConnectionsCursor: String?
    private var peopleSearchRevision = 0

    var hasMoreConnections: Bool {
        nextConnectionsCursor != nil
    }

    init(api: APIClient? = nil, defaults: UserDefaults = .standard, analyticsManager: AnalyticsManager? = nil) {
        self.api = api ?? .shared
        self.defaults = defaults
        self.analyticsManager = analyticsManager
        defaults.removeObject(forKey: legacyCacheKey)
        let hasUITestSeedData = ProcessInfo.processInfo.arguments.contains("-OutboundUITestSeedData")
        state = hasUITestSeedData
            ? Self.uiTestFixture
            : Self.emptyState
        if hasUITestSeedData {
            loadUITestState()
        }
    }

    func activate(userID: String?, user: AuthenticatedUser? = nil) {
        let person = user.flatMap { user in
            user.id == userID ? SocialPersonDTO(id: user.id, username: user.username,
                displayName: user.displayName, avatarUrl: user.avatarUrl) : nil
        }
        if activeUserID == userID {
            if let person, person != signedInPerson {
                signedInPerson = person
                cheerIdentityRevision += 1
            }
            return
        }
        if let activeUserID {
            defaults.removeObject(forKey: cacheKey(for: activeUserID))
            defaults.removeObject(forKey: connectionsCacheKey(for: activeUserID))
        }
        authGeneration += 1
        activeUserID = userID
        signedInPerson = person
        resetState()

        guard let userID else { return }
        latestViewedFeedPostID = defaults.string(forKey: viewedFeedPostKey(for: userID))
        if isUITestSeedData {
            state = Self.uiTestFixture
            loadUITestState()
            return
        }
        state = Self.decode(
            TogetherResponseDTO.self,
            from: defaults.data(forKey: cacheKey(for: userID))
        ) ?? Self.emptyState
        state = replacingPosts(state.posts.map { SocialCheerUpdate.normalizingLegacyActor(in: $0, actor: currentCheerer) })
        persist()
        if let cachedConnections = Self.decode(
            SocialConnectionsResponseDTO.self,
            from: defaults.data(forKey: connectionsCacheKey(for: userID))
        ) {
            connections = cachedConnections.connections
            nextConnectionsCursor = cachedConnections.nextCursor
            hasLoadedConnections = true
        }
    }

    func refresh(resetFeed: Bool = false) async {
        guard isUITestSeedData || activeUserID != nil else { return }
        let generation = authGeneration
        await ActivityEventParticipationSync.shared.flush()
        guard !Task.isCancelled, generation == authGeneration else { return }
        if isUITestSeedData {
            state = Self.uiTestFixture
            errorMessage = nil
            homeRefreshRevision += 1
            return
        }
        feedRevision += 1
        let revision = feedRevision
        eventReadRevision += 1
        let eventsRevision = eventReadRevision
        let retainedPostCount = resetFeed ? 0 : state.posts.count
        ownPostChangesDuringHomeRead.removeAll()
        commentCountsDuringHomeRead.removeAll()
        isLoading = true
        isLoadingMorePosts = false
        defer {
            if generation == authGeneration, revision == feedRevision {
                isLoading = false
                ownPostChangesDuringHomeRead.removeAll()
                commentCountsDuringHomeRead.removeAll()
            }
        }
        do {
            let refreshedState = try await withTransientNetworkRetry {
                try await self.refreshHomeOnce(retainingPostCount: retainedPostCount, revision: revision)
            }
            try Task.checkCancellation()
            guard generation == authGeneration, revision == feedRevision, activeUserID != nil else { return }
            var posts = refreshedState.posts
            for post in state.posts where ownPostChangesDuringHomeRead.contains(post.id) {
                posts = SocialFeedPosts.inserting(post, into: posts, nextCursor: refreshedState.nextFeedCursor)
            }
            for index in posts.indices {
                if let count = commentCountsDuringHomeRead[posts[index].id] {
                    posts[index].commentCount = count
                }
            }
            // An upload-triggered first page can confirm event state while an
            // older feed refresh is still walking its loaded pages.
            let events = eventsRevision > appliedEventReadRevision ? refreshedState : state
            appliedEventReadRevision = max(appliedEventReadRevision, eventsRevision)
            state = TogetherResponseDTO(upcomingRuns: events.upcomingRuns,
                pastEvents: events.pastEvents, groups: refreshedState.groups,
                posts: posts, nextFeedCursor: refreshedState.nextFeedCursor)
            persist()
            errorMessage = nil
            homeRefreshRevision += 1
        } catch {
            // SwiftUI cancels this task whenever the view's `.task(id:)`
            // identity changes or the view disappears — for example when a
            // background activity sync lands mid-pull. Cancellation means the
            // request never finished through no fault of its own; treating it
            // as a failure surfaced a bogus "couldn't refresh" toast even
            // though the server responded fine.
            guard !Self.isCancellation(error), generation == authGeneration, revision == feedRevision else { return }
            Self.logger.error("Social home refresh failed (\(Self.networkErrorCode(error), privacy: .public)): \(error.localizedDescription, privacy: .public)")
            errorMessage = state.upcomingRuns.isEmpty && state.posts.isEmpty
                ? "Together is unavailable. Your private training remains available."
                : "Showing saved Together activity."
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError { return urlError.code == .cancelled }
        return false
    }

    private nonisolated static let logger = Logger(subsystem: "plainstride.outbound", category: "Social")

    /// True for failures that heal on their own a beat later: the device log
    /// shows the launch-time request wave losing connections ("Operation timed
    /// out" right after process start) and recovering within seconds once the
    /// radio is warm. Server rejections and decoding errors never qualify —
    /// retrying those is pointless.
    private nonisolated static func isTransientNetworkError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
                .dnsLookupFailed, .notConnectedToInternet:
            return true
        default:
            return false
        }
    }

    private nonisolated static func networkErrorCode(_ error: Error) -> String {
        if let urlError = error as? URLError { return String(urlError.errorCode) }
        if let apiError = error as? APIError,
           case let .http(statusCode, _, _) = apiError {
            return "http_\(statusCode)"
        }
        return String(describing: type(of: error))
    }

    // One bounded retry for transient network failures (see
    // isTransientNetworkError). A pull-to-refresh landing in a launch-window
    // blip surfaced the "couldn't fully refresh" toast for a condition the
    // very next request would have healed; waiting out a short backoff and
    // retrying once keeps that toast reserved for real, persistent failures.
    private func withTransientNetworkRetry<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch {
            guard Self.isTransientNetworkError(error), !Task.isCancelled else { throw error }
            Self.logger.error("Social refresh hit a transient network error (code \(Self.networkErrorCode(error), privacy: .public)); retrying once")
            try? await Task.sleep(for: .seconds(1.5))
            if Task.isCancelled { throw CancellationError() }
            return try await operation()
        }
    }

    // Session recovery after a refresh-token rotation blip can take a beat
    // (a sibling surface races the rotation and the session heals moments
    // later), and a pull-to-refresh that lands in that window should not
    // surface a failure toast. Give the request one bounded second attempt
    // before reporting failure.
    private func refreshHomeOnce(retainingPostCount: Int, revision: Int) async throws -> TogetherResponseDTO {
        guard revision == feedRevision else { throw CancellationError() }
        let firstPage: TogetherResponseDTO
        do {
            firstPage = try await api.fetchTogether()
        } catch let apiError as APIError where apiError.isAuthenticationRejected {
            try? await Task.sleep(for: .seconds(1.5))
            firstPage = try await api.fetchTogether()
        }
        // Refresh the loaded range atomically. Publishing page one alone removes
        // the row under the viewport; merging stale cached rows can retain posts
        // that were deleted or made invisible by a block/connection change.
        var posts = firstPage.posts
        var seenIDs = Set(posts.map(\.id))
        var cursor = firstPage.nextFeedCursor
        var visitedCursors = Set<String>()
        while posts.count < retainingPostCount,
              let nextCursor = cursor,
              visitedCursors.insert(nextCursor).inserted {
            try Task.checkCancellation()
            guard revision == feedRevision else { throw CancellationError() }
            let page = try await api.fetchTogether(feedCursor: nextCursor)
            posts.append(contentsOf: page.posts.filter { seenIDs.insert($0.id).inserted })
            cursor = page.nextFeedCursor
        }
        return TogetherResponseDTO(
            upcomingRuns: firstPage.upcomingRuns,
            pastEvents: firstPage.pastEvents,
            groups: firstPage.groups,
            posts: posts,
            nextFeedCursor: cursor
        )
    }

    var hasUnseenFeedPosts: Bool {
        guard let newestPostID = state.posts.first?.id else { return false }
        return newestPostID != latestViewedFeedPostID
    }

    func markNewestFeedPostViewed() {
        guard let activeUserID, let newestPostID = state.posts.first?.id else { return }
        latestViewedFeedPostID = newestPostID
        defaults.set(newestPostID, forKey: viewedFeedPostKey(for: activeUserID))
    }

    var nextFeedPage: SocialFeedPageRequest? {
        state.nextFeedCursor.map { SocialFeedPageRequest(cursor: $0, revision: feedRevision) }
    }

    func loadMorePosts(_ request: SocialFeedPageRequest) async -> Int? {
        guard activeUserID != nil, !isLoading, !isLoadingMorePosts, request == nextFeedPage else { return 0 }
        let generation = authGeneration
        isLoadingMorePosts = true
        defer {
            if generation == authGeneration, request.revision == feedRevision {
                isLoadingMorePosts = false
            }
        }
        do {
            let page = try await api.fetchTogether(feedCursor: request.cursor)
            try Task.checkCancellation()
            guard generation == authGeneration, request == nextFeedPage else { return 0 }
            let existingIDs = Set(state.posts.map(\.id))
            let appendedPosts = page.posts.filter { !existingIDs.contains($0.id) }
            state = TogetherResponseDTO(
                upcomingRuns: state.upcomingRuns,
                pastEvents: state.pastEvents,
                groups: state.groups,
                posts: state.posts + appendedPosts,
                nextFeedCursor: page.nextFeedCursor
            )
            persist()
            errorMessage = nil
            return appendedPosts.count
        } catch {
            guard !Self.isCancellation(error), request == nextFeedPage, generation == authGeneration else { return 0 }
            return nil
        }
    }

    func invite(to run: ActivityEventDTO) async {
        if isUITestSeedData {
            latestInvitationURL = URL(string: "https://plainstride.app/invite/ui-test-run")
            return
        }
        do {
            let invitation = try await api.createTogetherInvitation(runID: run.id)
            latestInvitationURL = PlainstrideLinks.activityEventInvitation(token: invitation.token)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func invitationURL(forActivityEvent id: String, publishesLegacyState: Bool = true, scope: String? = nil) async -> URL? {
        let generation = authGeneration
        guard activeUserID != nil else { return nil }
        do {
            let invitation = try await api.createTogetherInvitation(runID: id, scope: scope)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            let url = PlainstrideLinks.activityEventInvitation(token: invitation.token)
            if publishesLegacyState { latestInvitationURL = url }
            return url
        } catch {
            guard generation == authGeneration, !Self.isCancellation(error) else { return nil }
            Self.logger.error("Social invitation link failed (\(Self.networkErrorCode(error), privacy: .public))")
            if publishesLegacyState { errorMessage = String(localized: "Invitation unavailable. Try again.", table: "SocialInvitationQR") }
            return nil
        }
    }

    func invite(_ connection: SocialConnectionDTO, to run: ActivityEventDTO) async -> Bool {
        if isUITestSeedData { return true }
        do {
            _ = try await api.createTogetherInvitation(runID: run.id, recipientUserID: connection.person.id)
            await refreshNotifications()
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func createActivityEvent(_ request: CreateActivityEventRequestDTO) async -> ActivityEventDetailDTO? {
        do {
            let created = try await api.createActivityEvent(request)
            await refresh()
            errorMessage = nil
            return created
        } catch {
            Self.logger.error("Social activity creation failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func inviteConnections(_ userIDs: [String], toActivityEvent id: String) async -> Bool {
        guard !userIDs.isEmpty else { return true }
        do {
            _ = try await api.inviteConnections(userIDs, toActivityEvent: id)
            await refreshNotifications()
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func loadActivityEventResults(id: String, reportsFailure: Bool = true) async {
        let generation = authGeneration
        let revision = resultReadRevisions[id, default: 0] + 1
        resultReadRevisions[id] = revision
        do {
            let results = try await api.fetchActivityEventResults(id: id)
            guard generation == authGeneration, revision == resultReadRevisions[id], !Task.isCancelled else { return }
            resultsByActivityEventID[id] = results
            if reportsFailure { errorMessage = nil }
        } catch {
            guard generation == authGeneration, revision == resultReadRevisions[id], !Self.isCancellation(error) else { return }
            Self.logger.error("Social activity results lookup failed (\(Self.networkErrorCode(error), privacy: .public))")
            if reportsFailure { errorMessage = error.localizedDescription }
        }
    }

    func markActivityEventWithoutRecording(id: String) async -> Bool {
        ActivityEventParticipationSync.shared.enqueueFinishWithoutRecording(eventID: id)
        await ActivityEventParticipationSync.shared.flush()
        do {
            _ = try await api.markActivityEventWithoutRecording(id: id)
            await loadActivityEventResults(id: id)
            await refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func prepareToRecord(activityEventID: String) {
        recordingActivityEventID = activityEventID
    }

    /// Resolve the accepted event directly: the capped Upcoming list may omit it.
    func acceptActivityEventInvitation(token: String) async -> ActivityEventDTO? {
        let generation = authGeneration
        do {
            let accepted = try await api.acceptActivityEventInvitation(token: token)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            guard let eventID = accepted.activityEventId else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Missing accepted activity event ID"))
            }
            let detail = try await api.fetchActivityEvent(id: eventID)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            errorMessage = nil
            return detail.activityEvent
        } catch {
            guard generation == authGeneration, !Self.isCancellation(error) else { return nil }
            Self.logger.error("Activity invitation acceptance/detail failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func consumeRecordingActivityEventID() -> String? {
        defer { recordingActivityEventID = nil }
        return recordingActivityEventID
    }

    func referralInvitationURL() async -> URL? {
        do {
            let referral = try await api.createReferralLink()
            errorMessage = nil
            return referral.url
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func consumeConnectionLink(code: String) async -> ConnectionLinkConsumptionOutcome {
        connectionLinkFeedback = ConnectionLinkFeedback(
            text: String(localized: "Checking QR code…", table: "ConnectionQRCode"),
            style: .progress
        )
        do {
            let response = try await api.requestConnection(linkCode: code)
            connectionLinkFeedback = switch response.result {
            case "requested":
                ConnectionLinkFeedback(text: String(localized: "Connection request sent"), style: .success)
            case "already_pending":
                ConnectionLinkFeedback(text: String(localized: "Connection request already sent"), style: .information)
            case "incoming_pending":
                ConnectionLinkFeedback(text: String(localized: "This runner already sent you a connection request"), style: .information)
            case "already_connected":
                ConnectionLinkFeedback(text: String(localized: "You’re already connected"), style: .information)
            case "self":
                ConnectionLinkFeedback(text: String(localized: "This is your QR code"), style: .information)
            default:
                ConnectionLinkFeedback(text: String(localized: "Connection request updated"), style: .success)
            }
            errorMessage = nil
            if response.result != "self" {
                await refreshConnections()
                await refreshNotifications()
                await refresh()
            }
            return ConnectionLinkConsumptionOutcome(
                shouldClearPendingURL: true,
                analyticsResult: Self.analyticsConnectionLinkResult(response.result)
            )
        } catch {
            connectionLinkFeedback = ConnectionLinkFeedback(
                text: String(localized: "Could not send the connection request. Try again."),
                style: .error
            )
            let isPermanentFailure: Bool
            if let apiError = error as? APIError,
               case let .http(statusCode, _, _) = apiError {
                isPermanentFailure = (400..<500).contains(statusCode)
            } else {
                isPermanentFailure = false
            }
            return ConnectionLinkConsumptionOutcome(
                shouldClearPendingURL: isPermanentFailure,
                analyticsResult: isPermanentFailure ? "invalid" : "failure"
            )
        }
    }

    func previewConnectionLink(code: String) async -> ConnectionLinkPreviewOutcome {
        isConnectionProfileLoading = true
        defer { isConnectionProfileLoading = false }
        do {
            let response = try await api.fetchConnectionLinkProfile(linkCode: code)
            pendingConnectionProfile = ConnectionLinkProfilePreview(
                code: code,
                person: response.person,
                isSelf: response.isSelf
            )
            errorMessage = nil
            return ConnectionLinkPreviewOutcome(shouldClearPendingURL: true)
        } catch {
            connectionLinkFeedback = ConnectionLinkFeedback(
                text: String(localized: "Could not load your connection code. Try again.", table: "ConnectionQRCode"),
                style: .error
            )
            let isPermanentFailure: Bool
            if let apiError = error as? APIError,
               case let .http(statusCode, _, _) = apiError {
                isPermanentFailure = (400..<500).contains(statusCode)
            } else {
                isPermanentFailure = false
            }
            return ConnectionLinkPreviewOutcome(shouldClearPendingURL: isPermanentFailure)
        }
    }

    func takePendingConnectionProfile() -> ConnectionLinkProfilePreview? {
        defer { pendingConnectionProfile = nil }
        return pendingConnectionProfile
    }

    func requestConnection(linkCode: String) async -> ConnectionLinkRequestResponseDTO? {
        do {
            let response = try await api.requestConnection(linkCode: linkCode)
            errorMessage = nil
            if response.result != "self" {
                await refreshConnections()
                await refreshNotifications()
                await refresh()
            }
            return response
        } catch {
            return nil
        }
    }

    func clearConnectionLinkFeedback() {
        connectionLinkFeedback = nil
    }

    func canReadProfileActivities(personID: String) -> Bool {
        guard !unavailableProfileIDs.contains(personID) else { return false }
        if let profile = profilesByID[personID] {
            return personID == activeUserID || profile.person.relationship?.status == "accepted"
        }
        // The account-scoped connection cache remains useful when opening offline.
        return personID == activeUserID || connections.contains { $0.person.id == personID && $0.status == "accepted" }
    }

    func isOwnProfile(personID: String) -> Bool { personID == activeUserID }

    func profileConnection(personID: String) -> SocialConnectionDTO? {
        guard !unavailableProfileIDs.contains(personID) else { return nil }
        guard let profile = profilesByID[personID] else {
            return connections.first { $0.person.id == personID }
        }
        guard let relationship = profile.person.relationship else { return nil }
        return SocialConnectionDTO(id: relationship.id, status: relationship.status,
                                   direction: relationship.direction, person: profile.person)
    }

    func refreshProfile(personID: String) async throws {
        let generation = authGeneration
        let relationshipRevision = profileRelationshipRevisions[personID, default: 0]
        do {
            let profile = try await api.fetchSocialProfile(userID: personID)
            try Task.checkCancellation()
            guard generation == authGeneration, activeUserID != nil,
                  relationshipRevision == profileRelationshipRevisions[personID, default: 0] else { throw CancellationError() }
            unavailableProfileIDs.remove(personID)
            profilesByID[personID] = profile
        } catch {
            guard generation == authGeneration,
                  relationshipRevision == profileRelationshipRevisions[personID, default: 0] else { throw CancellationError() }
            if case APIError.http(let status, _, _) = error, status == 404 {
                unavailableProfileIDs.insert(personID)
                profilesByID[personID] = nil
                profilePostsByID = profilePostsByID.filter { $0.value.user.id != personID }
            }
            throw error
        }
    }

    private func updateProfileRelationship(personID: String, relationship: SocialRelationshipDTO?) {
        profileRelationshipRevisions[personID, default: 0] += 1
        guard let profile = profilesByID[personID] else { return }
        var person = profile.person
        person.relationship = relationship
        profilesByID[personID] = SocialProfileResponseDTO(person: person, recognitions: profile.recognitions)
        if relationship?.status != "accepted", personID != activeUserID {
            profilePostsByID = profilePostsByID.filter { $0.value.user.id != personID }
        }
    }

    func cacheProfilePosts(_ posts: [TogetherPostDTO]) {
        for post in posts {
            profilePostsByID[post.id] = SocialCheerUpdate.normalizingLegacyActor(in: post, actor: currentCheerer)
        }
    }

    func react(to post: TogetherPostDTO) async {
        await toggleCheer(on: post)
    }

    @discardableResult
    func toggleCheer(on post: TogetherPostDTO) async -> Bool {
        guard !isSocialMutationPending else { return false }
        let generation = authGeneration
        let current = state.posts.first { $0.id == post.id } ?? profilePostsByID[post.id] ?? post
        let originalProfilePost = profilePostsByID[post.id]
        guard let actor = currentCheerer else { return false }
        let cheered = !current.currentUserCheered
        updateCheer(on: current, actor: actor, cheered: cheered)
        if isUITestSeedData { return true }
        isSocialMutationPending = true
        defer {
            if generation == authGeneration { isSocialMutationPending = false }
        }
        do {
            if cheered {
                _ = try await api.cheerSocialPost(postID: post.id)
            } else {
                _ = try await api.removeCheerFromSocialPost(postID: post.id)
            }
            guard generation == authGeneration else { return false }
            let acceptedActor = currentCheerer ?? actor
            updateCheer(on: current, actor: acceptedActor, cheered: cheered)
            persist()
            if cheered {
                let identityRevision = cheerIdentityRevision
                // Optional identity reconciliation must not delay acknowledged
                // support, unlock, or the user's next Social action.
                Task { [weak self] in
                    await self?.reconcileCheerActor(generation: generation, identityRevision: identityRevision,
                        expectedActor: acceptedActor)
                }
            }
            return true
        } catch {
            guard generation == authGeneration else { return false }
            // Restore only this post's engagement; retain unrelated feed updates.
            restoreCheer(on: current)
            if let profilePost = profilePostsByID[post.id] {
                profilePostsByID[post.id] = restoringCheer(in: profilePost, from: originalProfilePost ?? current)
            }
            if !Self.isCancellation(error) {
                Self.logger.error("Social cheer update failed operation=\(cheered ? "add" : "remove", privacy: .public) error=\(Self.networkErrorCode(error), privacy: .public)")
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    private func reconcileCheerActor(generation: Int, identityRevision: Int, expectedActor: SocialPersonDTO) async {
        do {
            let profile = try await api.fetchMyProfile()
            guard generation == authGeneration,
                  identityRevision == cheerIdentityRevision,
                  currentCheerer == expectedActor else { return }
            guard profile.id == activeUserID else {
                Self.logger.error("Cheer actor refresh ignored: account identity mismatch")
                return
            }
            let person = SocialPersonDTO(id: profile.id, username: profile.username,
                displayName: profile.displayName, avatarUrl: profile.avatarUrl)
            signedInPerson = person
            UserAvatarPersistence.save(profile.avatarUrl, for: profile.id)
            // Identity belongs to the account, so update all existing self entries.
            // This never inserts a reaction or changes its count/selection state.
            state = replacingPosts(state.posts.map { SocialCheerUpdate.replacingActor(person, in: $0) })
            profilePostsByID = profilePostsByID.mapValues { SocialCheerUpdate.replacingActor(person, in: $0) }
            persist()
        } catch {
            guard generation == authGeneration else { return }
            if !Self.isCancellation(error) {
                Self.logger.error("Cheer actor refresh failed (\(Self.networkErrorCode(error), privacy: .public))")
            }
        }
    }

    func loadComments(for post: TogetherPostDTO) async {
        if isUITestSeedData {
            commentsByPostID[post.id] = post.comments
            return
        }
        let generation = authGeneration
        let revision = commentReadRevisions[post.id, default: 0] + 1
        commentReadRevisions[post.id] = revision
        do {
            let comments = try await api.fetchSocialComments(postID: post.id).comments
            guard generation == authGeneration, revision == commentReadRevisions[post.id], !Task.isCancelled else { return }
            let pending = commentsByPostID[post.id, default: []].filter { $0.id.hasPrefix("pending-") }
            commentsByPostID[post.id] = comments + pending
            reconcileCommentCount(postID: post.id, confirmedCount: comments.count, pendingCount: pending.count)
            errorMessage = nil
        } catch {
            guard generation == authGeneration, revision == commentReadRevisions[post.id], !Self.isCancellation(error) else { return }
            Self.logger.error("Social comments lookup failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
        }
    }

    private func reconcileCommentCount(postID: String, confirmedCount: Int, pendingCount: Int) {
        if isLoading { commentCountsDuringHomeRead[postID] = confirmedCount }
        let count = confirmedCount + pendingCount
        profilePostsByID[postID]?.commentCount = count
        guard let index = state.posts.firstIndex(where: { $0.id == postID }),
              state.posts[index].commentCount != count else { return }
        var posts = state.posts
        posts[index].commentCount = count
        state = replacingPosts(posts)
        persist()
    }

    @discardableResult
    func addComment(_ body: String, to post: TogetherPostDTO) async -> Bool {
        let cleaned = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        let generation = authGeneration
        let revision = homeRefreshRevision
        let optimisticComment = TogetherCommentDTO(
            id: "pending-\(UUID().uuidString)",
            body: cleaned,
            createdAt: Date(),
            author: SocialPersonDTO(id: "current-user", username: "you", displayName: "You", avatarUrl: nil),
            canDelete: false
        )
        var comments = commentsByPostID[post.id] ?? post.comments
        comments.append(optimisticComment)
        commentsByPostID[post.id] = comments
        state = replacing(post: post, commentCountDelta: 1)
        if isUITestSeedData {
            return true
        }
        do {
            let confirmed = try await api.commentOnSocialPost(postID: post.id, body: cleaned)
            guard generation == authGeneration else { return false }
            if var comments = commentsByPostID[post.id],
               let index = comments.firstIndex(where: { $0.id == optimisticComment.id }) {
                if comments.contains(where: { $0.id == confirmed.id }) {
                    comments.remove(at: index)
                } else {
                    comments[index] = confirmed
                }
                commentsByPostID[post.id] = comments
            }
            await loadComments(for: post)
            guard generation == authGeneration else { return false }
            persist()
            return true
        } catch {
            guard generation == authGeneration else { return false }
            commentsByPostID[post.id]?.removeAll { $0.id == optimisticComment.id }
            // A successful home refresh has already replaced the optimistic feed
            // count. Roll back only this post, preserving newer feed additions.
            if revision == homeRefreshRevision {
                state = replacing(post: post, commentCountDelta: -1)
            } else if let profilePost = profilePostsByID[post.id] {
                profilePostsByID[post.id] = shiftingCommentCount(of: profilePost, by: -1)
            }
            if !Self.isCancellation(error) {
                Self.logger.error("Social comment submission failed (\(Self.networkErrorCode(error), privacy: .public))")
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    func deleteComment(_ comment: TogetherCommentDTO, from post: TogetherPostDTO) async {
        do {
            _ = try await api.deleteSocialComment(id: comment.id)
            await loadComments(for: post)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func shareActivity(_ activity: SavedActivity, caption: String?) async -> Bool {
        if isUITestSeedData { return true }
        guard let userID = activeUserID, !isSocialMutationPending else { return false }
        guard let serverActivityID = activity.sync?.serverActivityId else {
            errorMessage = String(localized: "This activity is still syncing. Try sharing again shortly.")
            return false
        }
        let generation = authGeneration
        pendingShareActivityID = serverActivityID
        isSocialMutationPending = true
        defer {
            if generation == authGeneration {
                pendingShareActivityID = nil
                isSocialMutationPending = false
            }
        }
        do {
            let post = try await api.shareSocialActivity(activityID: serverActivityID, caption: caption)
            guard generation == authGeneration, pendingShareActivityID == serverActivityID else { return false }
            guard SocialFeedPosts.matches(post, userID: userID, activityID: serverActivityID) else {
                Self.logger.error("Social activity share returned a mismatched post")
                return false
            }
            // Older servers can return a post from the share write even when
            // it was soft-deleted. The posts read enforces feed eligibility.
            let visiblePost = try await fetchVisibleOwnPost(activityID: serverActivityID,
                startedAt: SocialFeedPosts.start(of: post), userID: userID, generation: generation)
            guard generation == authGeneration, pendingShareActivityID == serverActivityID else { return false }
            guard let visiblePost, visiblePost.id == post.id else {
                Self.logger.error("Social activity share was absent from visible posts")
                return false
            }
            uploadedPostReads[serverActivityID]?.cancel()
            applyConfirmedOwnPost(visiblePost)
            errorMessage = nil
            return true
        } catch {
            guard generation == authGeneration, !Self.isCancellation(error) else { return false }
            Self.logger.error("Social activity share failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return false
        }
    }

    func applyActivityChange(_ change: ActivityStore.SocialFeedChange, account: ActivityAccountContext) {
        guard let userID = activeUserID, account.owner == "account:\(userID)",
              account == ActivityAccountBoundary.current, !isUITestSeedData
        else { return }
        switch change {
        case let .uploaded(activityID, startedAt):
            guard uploadedPostReads[activityID] == nil,
                  !state.posts.contains(where: { $0.activity?.id == activityID }),
                  state.nextFeedCursor == nil || state.posts.last.map({ SocialFeedPosts.start(of: $0) <= startedAt }) != false
            else { return }
            let generation = authGeneration
            uploadedPostReads[activityID] = Task { [weak self] in
                await self?.loadUploadedPost(activityID: activityID, startedAt: startedAt,
                    userID: userID, generation: generation)
            }
        case let .recordedParticipation(eventID):
            let generation = authGeneration
            Task { [weak self] in
                await self?.reconcileRecordedParticipation(eventID: eventID, generation: generation)
            }
        case let .deleted(activityID):
            uploadedPostReads[activityID]?.cancel()
            if pendingShareActivityID == activityID { pendingShareActivityID = nil }
            removeConfirmedPosts { $0.isCurrentUser && $0.activity?.id == activityID }
        }
    }

    private func reconcileRecordedParticipation(eventID: String, generation: Int) async {
        guard generation == authGeneration else { return }
        eventReadRevision += 1
        let revision = eventReadRevision
        async let results: Void = loadActivityEventResults(id: eventID, reportsFailure: false)
        do {
            // Only Home provides its membership-filtered event lists and limits.
            let home = try await withTransientNetworkRetry { try await self.api.fetchTogether() }
            if generation == authGeneration, revision > appliedEventReadRevision, !Task.isCancelled {
                appliedEventReadRevision = revision
                state = TogetherResponseDTO(upcomingRuns: home.upcomingRuns, pastEvents: home.pastEvents,
                    groups: state.groups, posts: state.posts, nextFeedCursor: state.nextFeedCursor)
                persist()
            }
        } catch {
            if generation == authGeneration, !Self.isCancellation(error) {
                Self.logger.error("Social event reconciliation after upload failed (\(Self.networkErrorCode(error), privacy: .public))")
            }
        }
        await results
    }

    private func loadUploadedPost(activityID: String, startedAt: Date, userID: String, generation: Int) async {
        defer { if generation == authGeneration { uploadedPostReads[activityID] = nil } }
        let lookupStarted = Date()
        do {
            guard let post = try await fetchVisibleOwnPost(activityID: activityID, startedAt: startedAt,
                userID: userID, generation: generation),
                generation == authGeneration, !Task.isCancelled,
                !state.posts.contains(where: { $0.id == post.id || $0.activity?.id == activityID }),
                applyConfirmedOwnPost(post)
            else { return }
            await analyticsManager?.track(.init(.socialActivityPostReconciled, properties: [
                .latencyBucket: .string(ProductAnalyticsBucket.latency(
                    milliseconds: Date().timeIntervalSince(lookupStarted) * 1_000))
            ]))
        } catch {
            guard generation == authGeneration, !Self.isCancellation(error) else { return }
            Self.logger.error("Social uploaded post lookup failed (\(Self.networkErrorCode(error), privacy: .public))")
        }
    }

    private func fetchVisibleOwnPost(activityID: String, startedAt: Date, userID: String,
                                     generation: Int) async throws -> TogetherPostDTO? {
        var cursor: String?
        var visitedCursors = Set<String>()
        repeat {
            try Task.checkCancellation()
            let page = try await withTransientNetworkRetry {
                try await self.api.fetchSocialPosts(userID: userID, cursor: cursor)
            }
            try Task.checkCancellation()
            guard generation == authGeneration else { return nil }
            if let post = page.posts.first(where: { SocialFeedPosts.matches($0, userID: userID, activityID: activityID) }) {
                return post
            }
            guard let next = page.nextFeedCursor, visitedCursors.insert(next).inserted,
                  let last = page.posts.last, SocialFeedPosts.start(of: last) >= startedAt.addingTimeInterval(-1)
            else { return nil }
            cursor = next
        } while cursor != nil
        return nil
    }

    @discardableResult
    private func applyConfirmedOwnPost(_ post: TogetherPostDTO) -> Bool {
        let posts = SocialFeedPosts.inserting(post, into: state.posts, nextCursor: state.nextFeedCursor)
        if profilePostsByID[post.id] != nil { profilePostsByID[post.id] = post }
        if isLoading, posts.contains(where: { $0.id == post.id }) {
            ownPostChangesDuringHomeRead.insert(post.id)
        }
        guard posts != state.posts else { return false }
        state = replacingPosts(posts)
        persist()
        return true
    }

    func refreshConnections(retainingLoadedPages: Bool = false) async {
        guard isUITestSeedData || activeUserID != nil else { return }
        let generation = authGeneration
        if isUITestSeedData {
            if !hasShortPeopleUITestFixture {
                connections = connections.isEmpty ? Self.uiTestConnections : connections
            }
            hasLoadedConnections = true
            nextConnectionsCursor = nil
            return
        }
        guard !isConnectionsLoading, !isLoadingMoreConnections else { return }
        isConnectionsLoading = true
        defer {
            if generation == authGeneration {
                isConnectionsLoading = false
            }
        }
        do {
            let retainedCount = retainingLoadedPages ? connections.count : 0
            var page = try await withTransientNetworkRetry { try await self.api.fetchSocialConnections() }
            var refreshedConnections = page.connections
            while refreshedConnections.count < retainedCount, let cursor = page.nextCursor {
                try Task.checkCancellation()
                page = try await withTransientNetworkRetry { try await self.api.fetchSocialConnections(cursor: cursor) }
                refreshedConnections.append(contentsOf: page.connections)
            }
            try Task.checkCancellation()
            guard generation == authGeneration, activeUserID != nil else { return }
            connections = refreshedConnections
            // A partial directory cannot prove an absent relationship was removed.
            for personID in Array(profilesByID.keys) where personID != activeUserID {
                if let connection = refreshedConnections.first(where: { $0.person.id == personID }) {
                    updateProfileRelationship(personID: personID, relationship: SocialRelationshipDTO(
                        id: connection.id, status: connection.status, direction: connection.direction))
                } else if page.nextCursor == nil {
                    updateProfileRelationship(personID: personID, relationship: nil)
                }
            }
            hasLoadedConnections = true
            nextConnectionsCursor = page.nextCursor
            persistConnections()
            errorMessage = nil
        } catch {
            // A cancelled refresh (view identity change, navigation away)
            // is not a refresh failure — stay silent.
            guard !Self.isCancellation(error), generation == authGeneration else { return }
            Self.logger.error("Social connections refresh failed (\(Self.networkErrorCode(error), privacy: .public)): \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func loadMoreConnections() async -> Int? {
        guard activeUserID != nil, !isConnectionsLoading, !isLoadingMoreConnections,
              let cursor = nextConnectionsCursor else { return 0 }
        let generation = authGeneration
        isLoadingMoreConnections = true
        defer {
            if generation == authGeneration {
                isLoadingMoreConnections = false
            }
        }
        do {
            let page = try await api.fetchSocialConnections(cursor: cursor)
            guard generation == authGeneration, activeUserID != nil else { return nil }
            let existingIDs = Set(connections.map(\.id))
            let appended = page.connections.filter { !existingIDs.contains($0.id) }
            connections.append(contentsOf: appended)
            nextConnectionsCursor = page.nextCursor
            persistConnections()
            errorMessage = nil
            return appended.count
        } catch {
            guard !Self.isCancellation(error), generation == authGeneration else { return nil }
            Self.logger.error("Social connections pagination failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func loadRemainingConnections() async {
        while nextConnectionsCursor != nil {
            guard await loadMoreConnections() != nil else { return }
        }
    }

    @discardableResult
    func searchPeople(_ query: String) async -> SocialPeopleSearchResult {
        guard activeUserID != nil, !Task.isCancelled else { return .superseded }
        let generation = authGeneration
        peopleSearchRevision += 1
        let revision = peopleSearchRevision
        let cleaned = Self.normalizedPeopleSearchQuery(query)
        guard !cleaned.isEmpty else {
            peopleResults = []
            return .completed(SocialPeopleSearchOutcome(count: 0, matchMode: "none"))
        }
        if isUITestSeedData {
            peopleResults = Self.uiTestPeople.filter {
                $0.displayName.localizedCaseInsensitiveContains(cleaned)
                    || $0.username.localizedCaseInsensitiveContains(cleaned)
            }
            return .completed(SocialPeopleSearchOutcome(
                count: peopleResults.count,
                matchMode: peopleResults.isEmpty ? "none" : "literal"
            ))
        }
        do {
            let response = try await api.searchSocialPeople(query: cleaned)
            try Task.checkCancellation()
            guard generation == authGeneration,
                  activeUserID != nil,
                  peopleSearchRevision == revision else { return .superseded }
            peopleResults = response.people
            errorMessage = nil
            return .completed(SocialPeopleSearchOutcome(
                count: peopleResults.count,
                matchMode: Self.analyticsSearchMatchMode(response.matchMode)
            ))
        } catch {
            // A query edit cancels the old task before the next debounced search
            // reaches this store. Cancellation is expected, even while its query
            // is still the latest one. Revisions also reject A → B → A responses.
            guard !Task.isCancelled, !Self.isCancellation(error),
                  generation == authGeneration,
                  activeUserID != nil,
                  peopleSearchRevision == revision else { return .superseded }
            Self.logger.error("Social people search failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return .failed
        }
    }

    nonisolated static func normalizedPeopleSearchQuery(_ query: String) -> String {
        query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
    }

    nonisolated private static func analyticsSearchMatchMode(_ value: String?) -> String {
        switch value {
        case "none", "literal", "fuzzy", "mixed": value ?? "unknown"
        default: "unknown"
        }
    }

    @discardableResult
    func requestConnection(to person: SocialPersonSearchResultDTO) async -> Bool {
        let generation = authGeneration
        do {
            let response = try await api.requestSocialConnection(userID: person.id)
            guard generation == authGeneration else { return false }
            if let id = response.id, let status = response.status {
                updateProfileRelationship(personID: person.id, relationship: SocialRelationshipDTO(
                    id: id, status: status, direction: person.relationship?.direction ?? "outgoing"))
            }
            await refreshConnections()
            await searchPeople(person.username)
            return true
        } catch {
            guard !Self.isCancellation(error), generation == authGeneration else { return false }
            Self.logger.error("Social connection mutation failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func acceptConnection(_ connection: SocialConnectionDTO) async -> Bool {
        let generation = authGeneration
        guard pendingConnectionIDs.insert(connection.id).inserted else { return false }
        defer { pendingConnectionIDs.remove(connection.id) }
        if isUITestSeedData {
            replaceConnection(connection, status: "accepted", direction: "incoming")
            return true
        }
        do {
            _ = try await api.acceptSocialConnection(id: connection.id)
            guard generation == authGeneration else { return false }
            replaceConnection(connection, status: "accepted", direction: "incoming")
            persistConnections()
            notifications.removeAll { $0.type == "connectionRequest" && $0.objectId == connection.id }
            errorMessage = nil
            // Acceptance already succeeded; refreshing newly visible milestones is best effort.
            do {
                try await refreshProfile(personID: connection.person.id)
            } catch {
                if !Self.isCancellation(error), generation == authGeneration {
                    Self.logger.error("Accepted profile refresh failed (\(Self.networkErrorCode(error), privacy: .public))")
                }
            }
            guard generation == authGeneration else { return true }
            await refreshConnections()
            await refresh()
            return true
        } catch {
            guard !Self.isCancellation(error), generation == authGeneration else { return false }
            Self.logger.error("Social connection mutation failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func removeConnection(_ connection: SocialConnectionDTO) async -> Bool {
        let generation = authGeneration
        guard pendingConnectionIDs.insert(connection.id).inserted else { return false }
        defer { pendingConnectionIDs.remove(connection.id) }
        if isUITestSeedData {
            connections.removeAll { $0.id == connection.id }
            updateProfileRelationship(personID: connection.person.id, relationship: nil)
            return true
        }
        do {
            _ = try await api.removeSocialConnection(id: connection.id)
            guard generation == authGeneration else { return false }
            connections.removeAll { $0.id == connection.id }
            updateProfileRelationship(personID: connection.person.id, relationship: nil)
            persistConnections()
            notifications.removeAll { $0.type == "connectionRequest" && $0.objectId == connection.id }
            errorMessage = nil
            await refreshConnections()
            await refresh()
            return true
        } catch {
            guard !Self.isCancellation(error), generation == authGeneration else { return false }
            Self.logger.error("Social connection removal failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func persist() {
        guard let activeUserID else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        defaults.set(try? encoder.encode(state), forKey: cacheKey(for: activeUserID))
    }

    private func cacheKey(for userID: String) -> String {
        cacheKeyPrefix + userID
    }

    private func connectionsCacheKey(for userID: String) -> String {
        connectionsCacheKeyPrefix + userID
    }

    private func persistConnections() {
        guard let activeUserID else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let snapshot = SocialConnectionsResponseDTO(
            connections: connections,
            nextCursor: nextConnectionsCursor
        )
        defaults.set(try? encoder.encode(snapshot), forKey: connectionsCacheKey(for: activeUserID))
    }

    private func resetState() {
        feedRevision += 1
        uploadedPostReads.values.forEach { $0.cancel() }
        uploadedPostReads.removeAll()
        ownPostChangesDuringHomeRead.removeAll()
        commentCountsDuringHomeRead.removeAll()
        commentReadRevisions.removeAll()
        pendingShareActivityID = nil
        state = Self.emptyState
        isLoading = false
        isLoadingMorePosts = false
        errorMessage = nil
        latestInvitationURL = nil
        connections = []
        hasLoadedConnections = false
        peopleResults = []
        isConnectionsLoading = false
        isLoadingMoreConnections = false
        pendingConnectionIDs = []
        commentsByPostID = [:]
        profilePostsByID = [:]
        profilesByID = [:]
        unavailableProfileIDs = []
        profileRelationshipRevisions = [:]
        profileSessionRevision += 1
        isSocialMutationPending = false
        notifications = []
        discoverableGroups = []
        blocks = []
        resultsByActivityEventID = [:]
        resultReadRevisions.removeAll()
        recordingActivityEventID = nil
        connectionLinkFeedback = nil
        pendingConnectionProfile = nil
        isConnectionProfileLoading = false
        homeRefreshRevision = 0
        latestViewedFeedPostID = nil
        nextConnectionsCursor = nil
        peopleSearchRevision += 1
    }

    nonisolated private static func analyticsConnectionLinkResult(_ result: String) -> String {
        switch result {
        case "requested", "already_pending", "incoming_pending", "already_connected", "self": result
        default: "unknown"
        }
    }

    private func loadUITestState() {
        connections = hasShortPeopleUITestFixture
            ? Self.uiTestConnections.filter { $0.status == "accepted" }
            : Self.uiTestConnections
        hasLoadedConnections = true
        notifications = Self.uiTestNotifications
        discoverableGroups = Self.uiTestGroups
        blocks = hasShortPeopleUITestFixture ? [] : Self.uiTestBlocks
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private static var emptyState: TogetherResponseDTO {
        TogetherResponseDTO(upcomingRuns: [], groups: [], posts: [])
    }

    private var hasShortPeopleUITestFixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("-OutboundPeopleShortListUITest")
        #else
        return false
        #endif
    }

    private var isUITestSeedData: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-OutboundGroupNetworkUITest") { return false }
        #endif
        return ProcessInfo.processInfo.arguments.contains("-OutboundUITestSeedData")
    }

    private func viewedFeedPostKey(for userID: String) -> String {
        viewedFeedPostKeyPrefix + userID
    }

    private static var uiTestFixture: TogetherResponseDTO {
        let restoreRoomTest = ProcessInfo.processInfo.arguments.contains("-OutboundOpenRoomRestoreUITest")
        let todayJoinTest = restoreRoomTest || ProcessInfo.processInfo.arguments.contains("-OutboundTodayGroupJoinUITest")
        let group = TogetherGroupDTO(
            id: "ui-test-group",
            name: "Golden Gate Community",
            description: "Friendly local miles for every pace.",
            city: "San Francisco",
            role: "member"
        )
        let maya = TogetherPersonDTO(id: "ui-test-maya", displayName: "Maya Chen", avatarUrl: nil)
        return TogetherResponseDTO(
            upcomingRuns: [
                ActivityEventDTO(
                    kind: restoreRoomTest ? "adhoc" : nil,
                    capabilities: restoreRoomTest ? .init(canInvite: true, canClose: true, mapJoin: true, directInvite: true) : nil,
                    id: todayJoinTest ? "ui-recovery-event" : "ui-test-saturday-5k",
                    title: todayJoinTest ? "Recovery group run" : "Saturday waterfront 5K",
                    startsAt: Date().addingTimeInterval(todayJoinTest ? -60 : 86_400),
                    endsAt: restoreRoomTest ? Date().addingTimeInterval(3_600) : nil,
                    locationName: "Crissy Field",
                    paceNote: "Conversational pace",
                    group: ProcessInfo.processInfo.arguments.contains("-OutboundTodayUnlinkedCardUITest") ? nil : group,
                    creator: maya,
                    groups: [TogetherRunGroupDTO(id: "ui-test-social", label: "Social", distanceMeters: 5_000, paceMinSeconds: 330, paceMaxSeconds: 390)],
                    compatibility: TogetherCompatibilityDTO(groupId: "ui-test-social", explanation: "This easy group matches your current training week."),
                    attendeeCount: todayJoinTest ? 7 : nil,
                    attendeePreview: todayJoinTest ? [maya, TogetherPersonDTO(id: "card-alice", displayName: "Alice Lee", avatarUrl: nil), TogetherPersonDTO(id: "card-jordan", displayName: "Jordan Park", avatarUrl: nil)] : nil,
                    canParticipate: todayJoinTest ? true : nil,
                    currentUserGoing: todayJoinTest ? true : nil,
                    status: todayJoinTest ? "active" : nil
                ),
            ],
            groups: [group],
            posts: [
                TogetherPostDTO(
                    id: "ui-test-post",
                    caption: "Easy miles and good company this morning.",
                    createdAt: Date().addingTimeInterval(-3_600),
                    isCurrentUser: false,
                    user: maya,
                    activity: {
                        var fixturePhotos: [TogetherActivityPhotoDTO]? = nil
                        #if DEBUG && targetEnvironment(simulator)
                        if ProcessInfo.processInfo.arguments.contains("-OutboundIndoorSocialUITest"),
                           ProcessInfo.processInfo.arguments.contains("-OutboundIndoorSocialMissingPhotoUITest") {
                            fixturePhotos = [TogetherActivityPhotoDTO(id: "missing-indoor-photo", clientPhotoId: "missing-indoor-photo",
                                url: URL(fileURLWithPath: "/missing-indoor-fixture.jpg"),
                                thumbnailUrl: URL(fileURLWithPath: "/missing-indoor-fixture.jpg"), takenAt: Date(),
                                paceAtShot: nil, hrAtShot: nil, distAtShot: nil, latitude: nil, longitude: nil, captureContext: nil)]
                        }
                        #endif
                        var activity = TogetherActivityDTO(id: "ui-test-social-activity", title: "Presidio Morning Run", durationSecs: 2_040, distanceM: 5_800, avgPace: 352, route: nil, photos: fixturePhotos)
                        #if DEBUG && targetEnvironment(simulator)
                        if ProcessInfo.processInfo.arguments.contains("-OutboundIndoorSocialUITest") {
                            activity.isIndoor = true
                            if !ProcessInfo.processInfo.arguments.contains("-OutboundIndoorSocialNoAreaUITest") {
                                activity.indoorArea = SocialIndoorAreaDTO(south: 47.66, north: 47.68, west: -122.14, east: -122.11)
                            }
                        }
                        #endif
                        return activity
                    }(),
                    reactionCount: 2,
                    cheers: [
                        SocialPersonDTO(id: "ui-test-leo", username: "leo.runs", displayName: "Leo Martinez", avatarUrl: nil),
                        SocialPersonDTO(id: "ui-test-priya", username: "priya.trails", displayName: "Priya Shah", avatarUrl: nil),
                    ],
                    currentUserCheered: false,
                    commentCount: 1,
                    comments: [TogetherCommentDTO(
                        id: "ui-test-comment",
                        body: "See you next time!",
                        createdAt: Date().addingTimeInterval(-1_800),
                        author: SocialPersonDTO(id: "ui-test-maya", username: "maya", displayName: "Maya Chen", avatarUrl: nil),
                        canDelete: false
                    )]
                ),
            ]
        )
    }

    var unreadNotificationCount: Int {
        notifications.filter { $0.readAt == nil && NotificationPresentationPolicy.isCurrent($0) }.count
    }
    var actionableNotificationCount: Int {
        NotificationPresentationPolicy.actionableAttentionCount(in: notifications)
    }
    var pendingInvitationCount: Int {
        connections.filter { $0.status == "pending" && $0.direction == "incoming" }.count
            + notifications.filter { $0.type == "runInvitation" }.count
    }
    var showsNotificationBadge: Bool {
        unreadNotificationCount > 0 || pendingInvitationCount > 0
    }

    func refreshNotifications() async {
        guard isUITestSeedData || activeUserID != nil else { return }
        let generation = authGeneration
        if isUITestSeedData {
            notifications = notifications.isEmpty ? Self.uiTestNotifications : notifications
            return
        }
        do {
            var refreshedNotifications = try await withTransientNetworkRetry { try await self.api.fetchSocialNotifications() }.notifications
            if refreshedNotifications.contains(where: { $0.type == "liveCheerInvitation" }) {
                if let liveShares = try? await api.fetchInvitedLiveShares() {
                    let activeShareIDs = Set(liveShares.sessions.map(\.id))
                    refreshedNotifications.removeAll { notification in
                        notification.type == "liveCheerInvitation"
                            && notification.objectId.map { activeShareIDs.contains($0) } != true
                    }
                } else {
                    refreshedNotifications.removeAll { !NotificationPresentationPolicy.isCurrent($0) }
                }
            }
            guard generation == authGeneration, activeUserID != nil else { return }
            notifications = refreshedNotifications
            errorMessage = nil
        } catch {
            // A cancelled refresh (view identity change, navigation away)
            // is not a refresh failure — stay silent.
            guard !Self.isCancellation(error), generation == authGeneration else { return }
            Self.logger.error("Social notifications refresh failed (\(Self.networkErrorCode(error), privacy: .public)): \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }

    func markNotificationsRead() async {
        if isUITestSeedData {
            notifications = notifications.map {
                SocialNotificationDTO(id: $0.id, type: $0.type, objectId: $0.objectId, message: $0.message, readAt: $0.readAt ?? Date(), createdAt: $0.createdAt, actor: $0.actor)
            }
            return
        }
        do {
            _ = try await api.markSocialNotificationsRead()
            await refreshNotifications()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reportPerson(id: String, reason: String) async -> Bool {
        do {
            _ = try await api.reportSocialContent(SocialReportRequestDTO(targetType: "user", targetId: id, reason: reason, details: nil))
            return true
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return false }
            Self.logger.error("Social profile report failed (\(Self.networkErrorCode(error), privacy: .public))")
            return false
        }
    }

    func reportPost(_ post: TogetherPostDTO, reason: String) async {
        do {
            _ = try await api.reportSocialContent(SocialReportRequestDTO(targetType: "post", targetId: post.id, reason: reason, details: nil))
            state = TogetherResponseDTO(upcomingRuns: state.upcomingRuns, pastEvents: state.pastEvents, groups: state.groups, posts: state.posts.filter { $0.id != post.id }, nextFeedCursor: state.nextFeedCursor)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func blockAuthor(of post: TogetherPostDTO) async {
        let generation = authGeneration
        do {
            _ = try await api.blockSocialUser(id: post.user.id)
            guard generation == authGeneration else { return }
            // Revoke access immediately, even when the directory is partial or refresh fails.
            updateProfileRelationship(personID: post.user.id, relationship: nil)
            unavailableProfileIDs.insert(post.user.id)
            profilesByID[post.user.id] = nil
            profilePostsByID = profilePostsByID.filter { $0.value.user.id != post.user.id }
            connections.removeAll { $0.person.id == post.user.id }
            persistConnections()
            state = TogetherResponseDTO(upcomingRuns: state.upcomingRuns, pastEvents: state.pastEvents,
                groups: state.groups, posts: state.posts.filter { $0.user.id != post.user.id }, nextFeedCursor: state.nextFeedCursor)
            persist()
            await refreshConnections()
            await refresh()
        } catch {
            guard !Self.isCancellation(error), generation == authGeneration else { return }
            Self.logger.error("Social block failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
        }
    }

    func refreshGroups(query: String? = nil, city: String? = nil) async {
        guard isUITestSeedData || activeUserID != nil else { return }
        let generation = authGeneration
        if isUITestSeedData {
            discoverableGroups = discoverableGroups.isEmpty ? Self.uiTestGroups : discoverableGroups
            return
        }
        do {
            async let mine = withTransientNetworkRetry { try await self.api.fetchSocialGroups(scope: "mine") }
            async let discover = withTransientNetworkRetry { try await self.api.fetchSocialGroups(scope: "discover", query: query, city: city) }
            let mineGroups = try await mine
            let discoverGroups = try await discover
            let refreshedGroups = (mineGroups.groups + discoverGroups.groups).reduce(into: [SocialGroupDTO]()) { result, group in
                if !result.contains(where: { $0.id == group.id }) { result.append(group) }
            }
            guard generation == authGeneration, activeUserID != nil else { return }
            discoverableGroups = refreshedGroups
            errorMessage = nil
        } catch {
            // A cancelled refresh (view identity change, navigation away)
            // is not a refresh failure — stay silent.
            guard !Self.isCancellation(error), generation == authGeneration else { return }
            Self.logger.error("Social groups refresh failed (\(Self.networkErrorCode(error), privacy: .public)): \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func toggleMembership(in group: SocialGroupDTO) async -> Bool {
        if isUITestSeedData {
            discoverableGroups = discoverableGroups.map {
                guard $0.id == group.id else { return $0 }
                return SocialGroupDTO(id: $0.id, name: $0.name, description: $0.description, city: $0.city, memberCount: max(0, $0.memberCount + ($0.membershipRole == nil ? 1 : -1)), membershipRole: $0.membershipRole == nil ? "member" : nil)
            }
            return true
        }
        do {
            if group.membershipRole == nil {
                _ = try await api.joinSocialGroup(id: group.id)
            } else {
                _ = try await api.leaveSocialGroup(id: group.id)
            }
            await refreshGroups()
            await refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func cancelActivityEvent(id: String, scope: String = "this") async -> ActivityEventDetailDTO? {
        let generation = authGeneration
        do {
            let updated = try await api.cancelActivityEvent(id: id, scope: scope)
            guard generation == authGeneration, activeUserID != nil else { return nil }
            eventReadRevision += 1
            appliedEventReadRevision = eventReadRevision
            var pastEvents = state.pastEvents.filter { $0.id != id }
            if var event = state.upcomingRuns.first(where: { $0.id == id }) {
                event.status = "cancelled"
                event.canParticipate = false
                pastEvents.insert(event, at: 0)
            }
            state = TogetherResponseDTO(upcomingRuns: state.upcomingRuns.filter { $0.id != id }, pastEvents: pastEvents, groups: state.groups, posts: state.posts, nextFeedCursor: state.nextFeedCursor)
            persist()
            await refresh()
            await refreshNotifications()
            return updated
        } catch {
            guard !Self.isCancellation(error), generation == authGeneration else { return nil }
            Self.logger.error("Social activity cancellation failed (\(Self.networkErrorCode(error), privacy: .public))")
            return nil
        }
    }

    func updateActivityEvent(id: String, request: UpdateActivityEventRequestDTO) async -> ActivityEventDetailDTO? {
        if isUITestSeedData {
            return await activityEventDetail(id: id)
        }
        do {
            let updated = try await api.updateActivityEvent(id: id, request)
            await refresh()
            errorMessage = nil
            return updated
        } catch {
            Self.logger.error("Social activity update failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func changeActivityEventAttendance(id: String, action: ActivityEventAttendanceAction) async -> ActivityEventAttendanceResult? {
        guard activeUserID != nil else { return nil }
        let generation = authGeneration
        return await ActivityAccountBoundary.withAccount {
            do {
                switch action {
                case let .arrival(arrived): _ = try await api.setActivityEventArrival(id: id, arrived: arrived)
                case .finish: _ = try await api.setActivityEventFinish(id: id, finished: true)
                }
            } catch {
                guard !Self.isCancellation(error), !Task.isCancelled, generation == authGeneration else { return nil }
                Self.logger.error("Activity attendance update \(String(describing: action), privacy: .public) failed (\(Self.networkErrorCode(error), privacy: .public))")
                return .failed
            }
            guard !Task.isCancelled, generation == authGeneration else { return nil }
            let detail = await activityEventDetail(id: id)
            guard !Task.isCancelled, generation == authGeneration else { return nil }
            return .saved(detail)
        }
    }

    func setWeeklyRunGuestLink(id: String, enabled: Bool) async -> WeeklyRunGuestsDTO? {
        let generation = authGeneration
        guard activeUserID != nil else { return nil }
        do {
            let state = try await api.setWeeklyRunGuestLink(id: id, enabled: enabled)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            return state
        } catch {
            guard generation == authGeneration, !Self.isCancellation(error) else { return nil }
            Self.logger.error("Weekly guest link change failed (\(Self.networkErrorCode(error), privacy: .public))")
            return nil
        }
    }

    func activityEventDetail(id: String) async -> ActivityEventDetailDTO? {
        guard isUITestSeedData || activeUserID != nil else { return nil }
        let generation = authGeneration
        if isUITestSeedData && !ProcessInfo.processInfo.arguments.contains("-OutboundTodayGroupRouteUITest") {
            guard let run = state.upcomingRuns.first(where: { $0.id == id }) else { return nil }
            return Self.uiTestRunDetail(run: run, isGoing: false)
        }
        do {
            let detail = try await api.fetchActivityEvent(id: id)
            guard generation == authGeneration, activeUserID != nil else { return nil }
            errorMessage = nil
            return detail
        } catch {
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return nil }
            Self.logger.error("Activity detail fetch failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func toggleRSVP(for run: ActivityEventDetailDTO, attendanceMode: String? = nil) async -> ActivityEventAttendanceResult? {
        if isUITestSeedData {
            guard let fixture = state.upcomingRuns.first(where: { $0.id == run.id }) else { return nil }
            return .saved(Self.uiTestRunDetail(run: fixture, isGoing: !run.currentUserGoing))
        }
        guard activeUserID != nil else { return nil }
        let generation = authGeneration
        return await ActivityAccountBoundary.withAccount {
            do {
                if run.currentUserGoing {
                    _ = try await api.leaveActivityEvent(id: run.id)
                } else {
                    guard let attendanceMode else { return nil }
                    _ = try await api.joinActivityEvent(id: run.id, attendanceMode: attendanceMode)
                }
            } catch {
                guard !Self.isCancellation(error), !Task.isCancelled, generation == authGeneration else { return nil }
                Self.logger.error("Activity event RSVP failed operation=\(run.currentUserGoing ? "leave" : "join", privacy: .public) error=\(Self.networkErrorCode(error), privacy: .public)")
                errorMessage = error.localizedDescription
                return .failed
            }
            guard !Task.isCancelled, generation == authGeneration else { return nil }
            let detail = await activityEventDetail(id: run.id)
            guard !Task.isCancelled, generation == authGeneration else { return nil }
            return .saved(detail)
        }
    }

    func deleteActivityEventInvitation(id invitationID: String, activityEventID: String) async -> ActivityEventDetailDTO? {
        if isUITestSeedData {
            guard var detail = await activityEventDetail(id: activityEventID) else { return nil }
            detail.pendingInvitations?.removeAll { $0.id == invitationID }
            return detail
        }
        do {
            _ = try await api.deleteActivityEventInvitation(id: invitationID, activityEventID: activityEventID)
            errorMessage = nil
            return await activityEventDetail(id: activityEventID)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func acceptRunInvitation(_ notification: SocialNotificationDTO, attendanceMode: String) async {
        guard let invitationID = notification.objectId else { return }
        if isUITestSeedData {
            notifications.removeAll { $0.id == notification.id }
            return
        }
        do {
            _ = try await api.acceptSocialRunInvitation(id: invitationID, attendanceMode: attendanceMode)
            notifications.removeAll { $0.id == notification.id }
            await refreshNotifications()
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setPostMapVisibility(_ post: TogetherPostDTO, hideRouteEndpoints: Bool) async -> Bool {
        guard !isSocialMutationPending, activeUserID != nil, post.isCurrentUser else { return false }
        let generation = authGeneration
        isSocialMutationPending = true
        defer {
            if generation == authGeneration { isSocialMutationPending = false }
        }
        do {
            let replacement = try await api.updateSocialPostMapVisibility(
                postID: post.id, hideRouteEndpoints: hideRouteEndpoints
            )
            guard generation == authGeneration else { return false }
            func applyingVisibility(to current: TogetherPostDTO) -> TogetherPostDTO {
                var updated = current
                updated.hideRouteEndpoints = replacement.hideRouteEndpoints
                updated.activity = replacement.activity
                return updated
            }
            // Any read begun before the mutation may still contain the old route.
            feedRevision += 1
            isLoading = false
            isLoadingMorePosts = false
            state = replacingPosts(state.posts.map { $0.id == post.id ? applyingVisibility(to: $0) : $0 })
            if let current = profilePostsByID[post.id] {
                profilePostsByID[post.id] = applyingVisibility(to: current)
            }
            persist()
            return true
        } catch {
            guard generation == authGeneration, !Self.isCancellation(error) else { return false }
            Self.logger.error("Social map visibility update failed (\(Self.networkErrorCode(error), privacy: .public))")
            return false
        }
    }

    func deletePost(_ post: TogetherPostDTO) async {
        guard activeUserID != nil, post.isCurrentUser else { return }
        let generation = authGeneration
        do {
            _ = try await api.deleteSocialPost(id: post.id)
            guard generation == authGeneration else { return }
            if let id = post.activity?.id {
                uploadedPostReads[id]?.cancel()
                if pendingShareActivityID == id { pendingShareActivityID = nil }
            }
            removeConfirmedPosts { $0.id == post.id }
            errorMessage = nil
        } catch {
            guard generation == authGeneration, !Self.isCancellation(error) else { return }
            Self.logger.error("Social post deletion failed (\(Self.networkErrorCode(error), privacy: .public))")
            errorMessage = error.localizedDescription
        }
    }

    private func removeConfirmedPosts(where matches: (TogetherPostDTO) -> Bool) {
        let removedPosts = state.posts.filter(matches) + profilePostsByID.values.filter(matches)
        for post in removedPosts {
            commentsByPostID.removeValue(forKey: post.id)
            commentReadRevisions[post.id, default: 0] += 1
            profilePostsByID.removeValue(forKey: post.id)
        }
        // An older home or page response may still contain a deleted post.
        feedRevision += 1
        isLoading = false
        isLoadingMorePosts = false
        ownPostChangesDuringHomeRead.removeAll()
        commentCountsDuringHomeRead.removeAll()
        state = replacingPosts(state.posts.filter { !matches($0) })
        persist()
    }

    func reportComment(_ comment: TogetherCommentDTO) async {
        do {
            _ = try await api.reportSocialContent(SocialReportRequestDTO(targetType: "comment", targetId: comment.id, reason: "other", details: nil))
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshBlocks() async {
        if isUITestSeedData {
            blocks = hasShortPeopleUITestFixture ? [] : (blocks.isEmpty ? Self.uiTestBlocks : blocks)
            return
        }
        do {
            blocks = try await api.fetchSocialBlocks().blocks
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func unblock(_ block: SocialBlockDTO) async {
        if isUITestSeedData {
            blocks.removeAll { $0.id == block.id }
            return
        }
        do {
            _ = try await api.unblockSocialUser(id: block.person.id)
            await refreshBlocks()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var currentCheerer: SocialPersonDTO? {
        if isUITestSeedData { return Self.uiTestCheerer }
        guard let signedInPerson, signedInPerson.id == activeUserID else { return nil }
        return SocialPersonDTO(id: signedInPerson.id, username: signedInPerson.username,
            displayName: signedInPerson.displayName,
            avatarUrl: UserAvatarPersistence.resolvedURL(for: activeUserID, fallback: signedInPerson.avatarUrl))
    }

    private func replacingPosts(_ posts: [TogetherPostDTO]) -> TogetherResponseDTO {
        TogetherResponseDTO(upcomingRuns: state.upcomingRuns, pastEvents: state.pastEvents,
            groups: state.groups, posts: posts, nextFeedCursor: state.nextFeedCursor)
    }

    private func updateCheer(on post: TogetherPostDTO, actor: SocialPersonDTO, cheered: Bool) {
        state = replacingPosts(state.posts.map {
            $0.id == post.id ? SocialCheerUpdate.settingCheered(cheered, on: $0, actor: actor) : $0
        })
        if let profilePost = profilePostsByID[post.id] {
            profilePostsByID[post.id] = SocialCheerUpdate.settingCheered(cheered, on: profilePost, actor: actor)
        }
    }

    private func restoreCheer(on post: TogetherPostDTO) {
        state = replacingPosts(state.posts.map {
            $0.id == post.id ? restoringCheer(in: $0, from: post) : $0
        })
    }

    private func restoringCheer(in current: TogetherPostDTO, from original: TogetherPostDTO) -> TogetherPostDTO {
        SocialCheerUpdate.replacingEngagement(in: current, reactionCount: original.reactionCount,
            cheers: original.cheers, currentUserCheered: original.currentUserCheered)
    }

    private func shiftingCommentCount(of post: TogetherPostDTO, by delta: Int) -> TogetherPostDTO {
        var adjusted = post
        adjusted.commentCount = max(0, post.commentCount + delta)
        return adjusted
    }

    private func replacing(post: TogetherPostDTO, commentCountDelta: Int) -> TogetherResponseDTO {
        let posts = state.posts.map { $0.id == post.id ? shiftingCommentCount(of: $0, by: commentCountDelta) : $0 }
        if let profilePost = profilePostsByID[post.id] {
            profilePostsByID[post.id] = shiftingCommentCount(of: profilePost, by: commentCountDelta)
        }
        return TogetherResponseDTO(upcomingRuns: state.upcomingRuns, pastEvents: state.pastEvents, groups: state.groups, posts: posts, nextFeedCursor: state.nextFeedCursor)
    }

    private func replaceConnection(_ connection: SocialConnectionDTO, status: String, direction: String) {
        updateProfileRelationship(personID: connection.person.id, relationship: SocialRelationshipDTO(
            id: connection.id, status: status, direction: direction))
        connections = connections.map {
            $0.id == connection.id
                ? SocialConnectionDTO(
                    id: $0.id,
                    status: status,
                    direction: direction,
                    person: $0.person,
                    isInActiveWorkout: status == "accepted" ? $0.isInActiveWorkout : false
                )
                : $0
        }
    }

    private static let uiTestCheererID = "current-user"

    private static var uiTestCheerer: SocialPersonDTO {
        SocialPersonDTO(id: uiTestCheererID, username: "you", displayName: "You", avatarUrl: nil)
    }

    private static let uiTestConnections = [
        SocialConnectionDTO(id: "ui-connection-maya", status: "accepted", direction: "incoming", person: SocialPersonDTO(id: "ui-maya", username: "maya", displayName: "Maya Chen", avatarUrl: nil), isInActiveWorkout: true),
        SocialConnectionDTO(id: "ui-connection-leo", status: "pending", direction: "incoming", person: SocialPersonDTO(id: "ui-leo", username: "leo.runs", displayName: "Leo Martinez", avatarUrl: nil)),
        SocialConnectionDTO(id: "ui-connection-priya", status: "pending", direction: "outgoing", person: SocialPersonDTO(id: "ui-priya", username: "priya.trails", displayName: "Priya Shah", avatarUrl: nil)),
    ]

    private static let uiTestPeople = [
        SocialPersonSearchResultDTO(id: "ui-jordan", username: "jordan.miles", displayName: "Jordan Miles", avatarUrl: nil, relationship: nil),
        SocialPersonSearchResultDTO(id: "ui-maya", username: "maya", displayName: "Maya Chen", avatarUrl: nil, relationship: SocialRelationshipDTO(id: "ui-connection-maya", status: "accepted", direction: "incoming")),
    ]

    private static let uiTestGroups = [
        SocialGroupDTO(id: "ui-test-weekend-crew", name: "Bruce, Daniel, Rina's Group", description: nil, city: nil, memberCount: 3, membershipRole: "owner", groupType: "private", trustPolicy: "trusted_private"),
        SocialGroupDTO(id: "ui-test-group", name: "Golden Gate Community", description: "Friendly local miles for every pace.", city: "San Francisco", memberCount: 128, membershipRole: "member"),
        SocialGroupDTO(id: "ui-sunset-group", name: "Sunset Striders", description: "Easy evening runs by the ocean.", city: "San Francisco", memberCount: 42, membershipRole: nil),
    ]

    private static let uiTestNotifications = [
        SocialNotificationDTO(id: "ui-notification-request", type: "connectionRequest", objectId: "ui-connection-leo", message: "Leo Martinez wants to connect.", readAt: nil, createdAt: Date().addingTimeInterval(-600), actor: SocialPersonDTO(id: "ui-leo", username: "leo.runs", displayName: "Leo Martinez", avatarUrl: nil)),
        SocialNotificationDTO(id: "ui-notification-cheer", type: "cheer", objectId: "ui-test-post", message: "Maya Chen cheered your run.", readAt: nil, createdAt: Date().addingTimeInterval(-1_200), actor: SocialPersonDTO(id: "ui-maya", username: "maya", displayName: "Maya Chen", avatarUrl: nil)),
        SocialNotificationDTO(id: "ui-notification-run", type: "runInvitation", objectId: "ui-invitation-run", message: "Maya Chen invited you to Saturday waterfront 5K.", readAt: nil, createdAt: Date().addingTimeInterval(-1_800), actor: SocialPersonDTO(id: "ui-maya", username: "maya", displayName: "Maya Chen", avatarUrl: nil)),
    ]

    private static let uiTestBlocks = [
        SocialBlockDTO(id: "ui-block", person: SocialPersonDTO(id: "ui-blocked", username: "blocked.runner", displayName: "Blocked Runner", avatarUrl: nil)),
    ]

    private static func uiTestRunDetail(run: ActivityEventDTO, isGoing: Bool) -> ActivityEventDetailDTO {
        ActivityEventDetailDTO(id: run.id, title: run.title, startsAt: run.startsAt, locationName: run.locationName, paceNote: run.paceNote, group: run.group, creator: run.creator, groups: run.groups, attendeeCount: isGoing ? 19 : 18, currentUserGoing: isGoing, compatibility: run.compatibility)
    }

    private static func uiTestComment(body: String) -> TogetherCommentDTO {
        TogetherCommentDTO(id: "ui-comment-\(UUID().uuidString)", body: body, createdAt: Date(), author: SocialPersonDTO(id: "ui-current", username: "ui.tester", displayName: "UI Test Runner", avatarUrl: nil), canDelete: true)
    }
}

struct ReferralLinkResponseDTO: Decodable {
    let code: String
    let url: URL
    let clickCount: Int
    let claimCount: Int
}

struct ReferralClaimResponseDTO: Decodable {
    let claimed: Bool
    let reason: String?
}

struct ConnectionLinkResponseDTO: Decodable, Sendable {
    let code: String
    let url: URL
}

struct ConnectionLinkRequestResponseDTO: Decodable, Sendable {
    let result: String
    let person: SocialPersonDTO
    let relationship: SocialRelationshipDTO?
}
