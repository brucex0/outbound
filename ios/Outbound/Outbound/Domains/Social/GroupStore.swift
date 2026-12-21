import Combine
import Foundation
import os

@MainActor
final class GroupContributionCenter: ObservableObject {
    static let shared = GroupContributionCenter()
    @Published private(set) var latest: GroupContributionReceipt?

    func publish(_ contributions: [GroupContributionDTO]) {
        guard let primary = contributions.first else { return }
        latest = GroupContributionReceipt(primary: primary, additionalGroupCount: max(0, contributions.count - 1))
    }
}

@MainActor
final class GroupStore: ObservableObject {
    private nonisolated static let logger = Logger(subsystem: "plainstride.outbound", category: "Groups")

    @Published private(set) var groups: [GroupDTO] = []
    @Published private(set) var invitations: [GroupInvitationDTO] = []
    @Published private(set) var unavailableGroupIDs: Set<String> = []
    @Published private(set) var invitationPreviews: [String: GroupDTO] = [:]
    @Published private(set) var memberLimit = 500
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var toastMessage: String?
    @Published private(set) var lastConfirmedContribution: GroupContributionDTO?

    private let api: APIClient
    private let defaults: UserDefaults
    private let cachePrefix = "group_store_v2_account_"
    private var activeUserID: String?
    private var authGeneration = 0
    private var detailRequestRevisions: [String: Int] = [:]
    private var contributionObserver: AnyCancellable?
    private var uiTestThemeKey = "build_consistency"

    init(api: APIClient? = nil, defaults: UserDefaults = .standard) {
        self.api = api ?? .shared
        self.defaults = defaults
        // Remove obsolete snapshots rather than retain a reader for the old schema.
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("group_store_v1_account_") {
            defaults.removeObject(forKey: key)
        }
        contributionObserver = GroupContributionCenter.shared.$latest
            .compactMap { $0 }
            .sink { [weak self] receipt in
                guard let self else { return }
                let contribution = receipt.primary
                lastConfirmedContribution = contribution
                if !contribution.completed {
                    toastMessage = contributionMessage(receipt)
                }
                Task { await self.refresh() }
            }
    }

    var pendingCompletion: GroupDTO? { groups.first(where: { $0.completionPresentationPending }) }

    func activate(userID: String?) {
        guard activeUserID != userID else { return }
        if let activeUserID { defaults.removeObject(forKey: cacheKey(activeUserID)) }
        authGeneration += 1
        detailRequestRevisions = [:]
        activeUserID = userID
        groups = []
        invitations = []
        unavailableGroupIDs = []
        invitationPreviews = [:]
        memberLimit = 500
        errorMessage = nil
        toastMessage = nil
        lastConfirmedContribution = nil
        if isUITestSeedData, userID != nil {
            uiTestThemeKey = "build_consistency"
            let fixture = Self.uiTestGroup(themeKey: uiTestThemeKey)
            groups = [fixture]
            return
        }
        guard let userID,
              let cached = decode(GroupListResponseDTO.self, from: defaults.data(forKey: cacheKey(userID))) else { return }
        memberLimit = cached.policy.memberLimit
        groups = ordered(cached.groups)
    }

    func refresh() async {
        guard !Task.isCancelled else { return }
        if isUITestSeedData {
            let fixture = Self.uiTestGroup(themeKey: uiTestThemeKey)
            groups = [fixture]
            errorMessage = nil
            return
        }
        guard let userID = activeUserID else { return }
        let generation = authGeneration
        isLoading = true
        defer { if generation == authGeneration { isLoading = false } }
        do {
            let response = try await api.fetchGroups()
            guard generation == authGeneration, activeUserID == userID, !Task.isCancelled else { return }
            memberLimit = response.policy.memberLimit
            // GET /social/groups returns directory summaries. Preserve loaded
            // detail payloads instead of replacing members, theme, and activity
            // data with GroupDTO's decode defaults.
            let existingDetails = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
            groups = ordered(response.groups.map { summary in
                guard let detail = existingDetails[summary.id], detail.isDetailedPayload else { return summary }
                var refreshedDetail = detail
                refreshedDetail.unreadNoticeCount = summary.unreadNoticeCount
                refreshedDetail.pendingRequestCount = summary.pendingRequestCount
                return refreshedDetail
            })
            persistCurrentState()
            errorMessage = nil
        } catch {
            guard generation == authGeneration else { return }
            guard !Self.isCancelledRead(error) else { return }
            Self.logFailure(error, operation: "refresh mine groups")
            errorMessage = String(localized: "group.error.offline", defaultValue: "Your Group is temporarily unavailable. Showing saved information.")
        }
    }

    func refreshInvitations() async {
        guard !Task.isCancelled else { return }
        if isUITestSeedData { invitations = []; errorMessage = nil; return }
        let generation = authGeneration
        guard activeUserID != nil else { return }
        do {
            let response = try await api.fetchGroupInvitations()
            guard generation == authGeneration else { return }
            guard !Task.isCancelled else { return }
            invitations = response.invitations
            errorMessage = nil
        } catch {
            guard generation == authGeneration else { return }
            guard !Self.isCancelledRead(error) else { return }
            Self.logFailure(error, operation: "refresh group invitations")
            errorMessage = String(localized: "group.error.invitations", defaultValue: "Group invitations could not be refreshed.")
        }
    }

    @discardableResult
    func refreshGroup(id: String, invitationID: String? = nil) async -> Bool {
        guard !Task.isCancelled else { return false }
        unavailableGroupIDs.remove(id)
        if isUITestSeedData { upsert(Self.uiTestGroup(themeKey: uiTestThemeKey)); errorMessage = nil; return true }
        let generation = authGeneration
        let requestRevision = (detailRequestRevisions[id] ?? 0) + 1
        detailRequestRevisions[id] = requestRevision
        guard activeUserID != nil else { return false }
        do {
            let group = try await api.fetchGroup(id: id, invitationID: invitationID)
            guard generation == authGeneration, detailRequestRevisions[id] == requestRevision else { return false }
            guard !Task.isCancelled else { return false }
            unavailableGroupIDs.remove(id)
            if group.invitationPreview {
                invitationPreviews[id] = group
                groups.removeAll { $0.id == id }
                persistCurrentState()
            } else {
                invitationPreviews.removeValue(forKey: id)
                upsert(group)
            }
            guard group.isDetailedPayload else { return false }
            errorMessage = nil
            return true
        } catch {
            guard generation == authGeneration, detailRequestRevisions[id] == requestRevision else { return false }
            guard !Self.isCancelledRead(error) else { return false }
            Self.logFailure(error, operation: "refresh group detail")
            if case APIError.http(let status, _, _) = error, [403, 404, 409, 410].contains(status) {
                unavailableGroupIDs.insert(id)
                invitationPreviews.removeValue(forKey: id)
                groups.removeAll { $0.id == id }
                persistCurrentState()
            }
            errorMessage = String(localized: "group.error.operation", defaultValue: "That Group update didn’t go through. Try again.")
            return false
        }
    }

    func reconcileCalendarAttendance(_ event: ActivityEventDetailDTO, account: ActivityAccountContext, recoveringRSVP: Bool) {
        guard let groupID = event.group?.id, let userID = activeUserID,
              account == ActivityAccountBoundary.current, account.owner == "account:\(userID)" else { return }
        let summary = groups.first { $0.id == groupID }?.upcomingActivities.first { $0.id == event.id }
        if let summary {
            guard summary.currentUserGoing != event.currentUserGoing || summary.attendeeCount != event.attendeeCount else { return }
        } else {
            guard recoveringRSVP else { return }
        }
        reconcileActivityEvent(event)
    }

    /// Apply the confirmed occurrence immediately, then reconcile siblings from the
    /// canonical Group endpoint (series edits/cancellations may affect other dates).
    func reconcileActivityEvent(_ event: ActivityEventDetailDTO) {
        guard let groupID = event.group?.id, let userID = activeUserID else { return }
        let generation = authGeneration
        // Fence reads before scheduling refresh, so a pre-mutation response cannot
        // overwrite the confirmed result while the new Task waits for execution.
        let revision = (detailRequestRevisions[groupID] ?? 0) + 1
        detailRequestRevisions[groupID] = revision
        if var group = groups.first(where: { $0.id == groupID }),
           let index = group.upcomingActivities.firstIndex(where: { $0.id == event.id }) {
            let old = group.upcomingActivities[index]
            if let status = event.status {
                if ["scheduled", "active"].contains(status) {
                    group.upcomingActivities[index] = .init(
                        id: event.id, title: event.title, startsAt: event.startsAt, endsAt: event.endsAt,
                        locationName: event.locationName, paceNote: event.paceNote, status: status,
                        creator: old.creator, attendeeCount: event.attendeeCount,
                        currentUserGoing: event.currentUserGoing, currentUserRole: event.currentUserRole ?? old.currentUserRole,
                        currentUserCanCancel: event.currentUserCanCancel ?? old.currentUserCanCancel,
                        seriesId: event.seriesId, seriesFamilyId: event.seriesId == nil ? nil : old.seriesFamilyId
                    )
                } else {
                    group.upcomingActivities.remove(at: index)
                }
                upsert(group)
            } // A partial detail without status keeps its existing summary until reconciliation.
        }
        Task { [weak self] in
            guard let self, self.authGeneration == generation, self.activeUserID == userID,
                  self.detailRequestRevisions[groupID] == revision else { return }
            await self.refreshGroup(id: groupID)
        }
    }

    func updateCommunityImage(_ group: GroupDTO, data: Data) async -> GroupDTO? {
        let generation = authGeneration
        guard activeUserID != nil else { return nil }
        do {
            let updated = try await api.uploadGroupImage(id: group.id, data: data)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            upsert(updated)
            return updated
        } catch {
            guard generation == authGeneration, !Self.isCancelledRead(error) else { return nil }
            return fail(error, operation: "upload community group image")
        }
    }

    func setupCommunity(name: String, description: String, city: String, interests: [String], members: [String], visibility: String, joinPolicy: String, key: String) async -> GroupDTO? {
        let generation = authGeneration
        guard activeUserID != nil else { return nil }
        do {
            let group = try await api.setupCommunityGroup(.init(name: name.trimmingCharacters(in: .whitespacesAndNewlines), description: description.nilIfBlank, city: city.nilIfBlank, activityInterests: interests, memberUserIds: members, timeZone: TimeZone.current.identifier, visibility: visibility, joinPolicy: joinPolicy, idempotencyKey: key))
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            upsert(group)
            return group
        } catch {
            guard generation == authGeneration, !Self.isCancelledRead(error) else { return nil }
            return fail(error, operation: "setup community group")
        }
    }

    func communityPreview(token: String) async -> CommunityGroupPreviewDTO? {
        let generation = authGeneration
        do {
            let preview = try await api.communityGroupPreview(token: token)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            return preview
        } catch {
            guard generation == authGeneration, !Self.isCancelledRead(error) else { return nil }
            _ = fail(error, operation: "preview community group")
            return nil
        }
    }

    func shareCommunity(_ group: GroupDTO) async -> CommunityGroupShareDTO? {
        let generation = authGeneration
        guard activeUserID != nil else { return nil }
        do {
            let share = try await api.shareCommunityGroup(id: group.id)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            return share
        } catch {
            guard generation == authGeneration, !Self.isCancelledRead(error) else { return nil }
            _ = fail(error, operation: "share community group")
            return nil
        }
    }

    func joinCommunity(token: String) async -> CommunityGroupMembershipStatus? {
        let generation = authGeneration
        guard activeUserID != nil else { return nil }
        do {
            let result = try await api.joinCommunityGroup(token: token)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            if let group = result.group, result.status == .joined { upsert(group) }
            return result.status
        } catch {
            guard generation == authGeneration, !Self.isCancelledRead(error) else { return nil }
            _ = fail(error, operation: "join community group")
            return nil
        }
    }

    func create(template: String = "motivation", name: String?, description: String? = nil, city: String? = nil, activityInterests: [String] = [], memberUserIDs: [String], idempotencyKey: String) async -> GroupDTO? {
        do {
            let appleWeekday = Calendar.current.firstWeekday
            let isoWeekday = ((appleWeekday + 5) % 7) + 1
            let group = try await api.createGroup(.init(template: template, name: name?.nilIfBlank, description: description?.nilIfBlank, city: city?.nilIfBlank, activityInterests: activityInterests, memberUserIds: memberUserIDs, timeZone: TimeZone.current.identifier, resetWeekday: isoWeekday, idempotencyKey: idempotencyKey))
            upsert(group)
            toastMessage = String(localized: "group.toast.created", defaultValue: "Group created. Invitations sent.")
            return group
        } catch { return fail(error, operation: "create group") }
    }

    func accept(_ invitation: GroupInvitationDTO) async -> Bool {
        let generation = authGeneration
        do {
            let group = try await api.acceptGroupInvitation(id: invitation.id)
            guard generation == authGeneration, activeUserID != nil else { return false }
            if group.invitationPreview {
                invitationPreviews[group.id] = group
                groups.removeAll { $0.id == group.id }
                persistCurrentState()
                if let pending = group.pendingInvitation {
                    invitations.removeAll { $0.id == invitation.id }
                    invitations.append(pending)
                }
                toastMessage = String(localized: "Waiting for membership approval", table: "GroupMembership")
            } else {
                invitationPreviews.removeValue(forKey: invitation.groupId)
                invitations.removeAll { $0.id == invitation.id }
                upsert(group)
                toastMessage = String(localized: "group.toast.joined", defaultValue: "You joined the Group.")
            }
            return true
        } catch { _ = fail(error, operation: "accept group invitation"); return false }
    }

    func decline(_ invitation: GroupInvitationDTO) async -> Bool {
        do {
            _ = try await api.declineGroupInvitation(id: invitation.id)
            invitations.removeAll { $0.id == invitation.id }
            invitationPreviews.removeValue(forKey: invitation.groupId)
            toastMessage = String(localized: "group.toast.declined", defaultValue: "Invitation declined.")
            return true
        } catch { _ = fail(error, operation: "decline group invitation"); return false }
    }

    func updateMembershipPolicy(group: GroupDTO, joinPolicy: String, approvalRequired: Bool, memberInvitesAllowed: Bool) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.saved", defaultValue: "Group updated."), operationName: "update group membership policy") {
            try await api.updateGroupMembershipPolicy(id: group.id, request: .init(joinPolicy: joinPolicy, memberInviteApprovalRequired: approvalRequired, memberInvitesAllowed: memberInvitesAllowed))
        }
    }

    func reviewMembership(group: GroupDTO, requestID: String, approve: Bool) async -> GroupDTO? {
        await mutate(success: String(localized: "Membership request updated", table: "GroupMembership"), operationName: "review group membership") {
            try await api.reviewGroupMembership(id: group.id, requestID: requestID, approve: approve)
        }
    }

    func updateName(group: GroupDTO, name: String) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.saved", defaultValue: "Group updated."), operationName: "update group name") { try await api.updateGroupName(id: group.id, name: name) }
    }

    func updateDetails(group: GroupDTO, name: String?, city: String??, memberActivityCreation: Bool? = nil) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.saved", defaultValue: "Group updated."), operationName: "update group details") {
            try await api.updateGroupDetails(id: group.id, name: name, city: city, memberActivityCreation: memberActivityCreation)
        }
    }

    func updateFocus(group: GroupDTO, themeKey: String, customTitle: String?, customNote: String?, apply: String = "now") async -> GroupDTO? {
        if isUITestSeedData {
            uiTestThemeKey = themeKey
            let updated = Self.uiTestGroup(themeKey: themeKey)
            upsert(updated)
            toastMessage = String(localized: "group.toast.focus_saved", defaultValue: "Weekly theme updated.")
            return updated
        }
        return await mutate(success: String(localized: "group.toast.focus_saved", defaultValue: "Weekly theme updated."), operationName: "update group focus") {
            try await api.updateGroupFocus(
                id: group.id,
                request: .init(
                    mode: "theme",
                    sharedTarget: nil,
                    themeKey: themeKey,
                    customThemeTitle: customTitle,
                    customThemeNote: customNote,
                    apply: apply
                )
            )
        }
    }

    func updateCommitment(group: GroupDTO, targetCount: Int?, skipped: Bool, clear: Bool = false) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.commitment_saved", defaultValue: "Your weekly commitment is updated."), operationName: "update group commitment") { try await api.updateGroupCommitment(id: group.id, request: .init(targetCount: targetCount, skipped: skipped, clear: clear)) }
    }

    func sendCheer(group: GroupDTO, member: GroupMemberDTO, presetType: String) async -> Bool {
        do {
            let response = try await api.sendGroupCheer(id: group.id, request: .init(recipientUserId: member.user.id, presetType: presetType))
            upsert(response.group)
            toastMessage = String(localized: "group.toast.cheer_sent", defaultValue: "Cheer sent.")
            return true
        } catch { _ = fail(error, operation: "send group cheer"); return false }
    }

    func removeCheer(_ cheer: GroupCheerDTO, from group: GroupDTO) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.cheer_removed", defaultValue: "Cheer removed."), operationName: "remove group cheer") { try await api.removeGroupCheer(id: group.id, cheerID: cheer.id).group }
    }

    func invite(_ userIDs: [String], to group: GroupDTO) async -> GroupInviteOutcome? {
        do {
            let response = try await api.inviteToGroup(id: group.id, request: .init(recipientUserIds: userIDs, idempotencyKey: UUID().uuidString))
            upsert(response.group)
            let results = response.invitations ?? []
            let sentCount = results.filter { $0.status == "sent" }.count
            let rejectedCount = results.filter { !["sent", "already_member", "already_pending"].contains($0.status) }.count
            toastMessage = rejectedCount == 0
                ? String(localized: "group.toast.invitations_sent", defaultValue: "Invitations sent.")
                : String(localized: "group.toast.invitation_partial", defaultValue: "Some invitations could not be sent. Review the Group and try again.")
            return GroupInviteOutcome(group: response.group, sentCount: sentCount, rejectedCount: rejectedCount)
        } catch {
            _ = fail(error, operation: "invite members to group")
            return nil
        }
    }

    func cancel(_ invitation: GroupInvitationDTO, in group: GroupDTO) async -> GroupDTO? {
        do {
            let response = try await api.cancelGroupInvitation(groupID: group.id, invitationID: invitation.id)
            let updated = response.group
            toastMessage = String(localized: "group.toast.invitation_cancelled", defaultValue: "Invitation cancelled.")
            upsert(updated)
            return updated
        } catch { return fail(error, operation: "cancel group invitation") }
    }

    func publishNotice(group: GroupDTO, title: String?, body: String, pinned: Bool) async -> GroupDTO? {
        let published = await mutate(success: String(localized: "group.toast.notice_published", defaultValue: "Notice published."), operationName: "publish group notice") {
            try await api.createGroupNotice(id: group.id, request: .init(title: title?.nilIfBlank, body: body, activityEventId: nil, pinned: pinned))
        }
        guard let published else { return nil }

        // The author has already seen the update they just published. Advance
        // their watermark so it does not appear as unread in the Groups tab.
        return await markNoticesRead(in: published) ?? published
    }

    func markNoticesRead(in group: GroupDTO) async -> GroupDTO? {
        do {
            let updated = try await api.markGroupNoticesRead(id: group.id)
            upsert(updated)
            return updated
        } catch { return fail(error, operation: "mark group notices read") }
    }

    func createInviteLink(for group: GroupDTO) async -> URL? {
        let generation = authGeneration
        guard activeUserID != nil, group.canShareInvitationLink else { return nil }
        do {
            let link = try await api.createGroupInviteLink(id: group.id)
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            guard let url = link.url.flatMap(URL.init(string:)) else {
                Self.logger.error("Group request failed. operation=create group invite link error=invalid_url")
                return nil
            }
            toastMessage = String(localized: "group.toast.link_created", defaultValue: "Invite link created.")
            return url
        } catch {
            guard generation == authGeneration, !Task.isCancelled else { return nil }
            _ = fail(error, operation: "create group invite link")
            return nil
        }
    }

    func consumeInvite(token: String) async -> Bool {
        let generation = authGeneration
        guard activeUserID != nil else { return false }
        do {
            let group = try await api.consumeGroupInvite(token: token)
            guard generation == authGeneration, !Task.isCancelled else { return false }
            upsert(group)
            toastMessage = String(localized: "group.toast.joined", defaultValue: "You joined the Group.")
            return true
        } catch {
            guard generation == authGeneration, !Task.isCancelled else { return false }
            _ = fail(error, operation: "consume group invite")
            return false
        }
    }

    func setMuted(_ group: GroupDTO, muted: Bool) async -> Bool {
        do {
            let refreshed = try await api.setGroupNotifications(id: group.id, muted: muted)
            upsert(refreshed)
            toastMessage = muted ? String(localized: "group.toast.muted", defaultValue: "Group notifications muted.") : String(localized: "group.toast.unmuted", defaultValue: "Group notifications turned on.")
            return true
        } catch { _ = fail(error, operation: "update group notification settings"); return false }
    }

    func updateCalendar(group: GroupDTO, resetWeekday: Int, timeZone: String, apply: String) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.calendar_saved", defaultValue: "Group week updated."), operationName: "update group calendar") { try await api.updateGroupCalendar(id: group.id, request: .init(resetWeekday: resetWeekday, timeZone: timeZone, apply: apply)) }
    }

    func leave(_ group: GroupDTO) async -> Bool {
        do {
            _ = try await api.leaveGroup(id: group.id)
            remove(group)
            toastMessage = String(localized: "group.toast.left", defaultValue: "You left the Group.")
            return true
        } catch { _ = fail(error, operation: "leave group"); return false }
    }

    func requestMembership(in group: GroupDTO) async -> Bool {
        do {
            _ = try await api.joinSocialGroup(id: group.id)
            await refreshGroup(id: group.id)
            toastMessage = group.joinPolicy == "open"
                ? String(localized: "group.toast.joined", defaultValue: "You joined the Group.")
                : String(localized: "group.toast.requested", defaultValue: "Join request sent.")
            return true
        } catch { _ = fail(error, operation: "request group membership"); return false }
    }

    func removeMember(_ member: GroupMemberDTO, from group: GroupDTO) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.member_removed", defaultValue: "Member removed."), operationName: "remove group member") { try await api.removeGroupMember(id: group.id, memberUserID: member.user.id) }
    }

    func setRole(_ role: String, for member: GroupMemberDTO, in group: GroupDTO) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.role_saved", defaultValue: "Member role updated."), operationName: "update group member role") { try await api.updateGroupMemberRole(id: group.id, memberUserID: member.user.id, role: role) }
    }

    func transferOwnership(of group: GroupDTO, to member: GroupMemberDTO) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.owner_transferred", defaultValue: "Ownership transferred."), operationName: "transfer group ownership") { try await api.transferGroupOwnership(id: group.id, recipientUserID: member.user.id) }
    }

    func archive(_ group: GroupDTO) async -> Bool {
        do {
            let archived = try await api.archiveGroup(id: group.id)
            upsert(archived)
            groups = ordered(groups)
            persistCurrentState()
            toastMessage = String(localized: "group.toast.archived", defaultValue: "Group archived.")
            return true
        } catch { _ = fail(error, operation: "archive group"); return false }
    }

    func reactivate(_ group: GroupDTO) async -> GroupDTO? {
        await mutate(success: String(localized: "group.toast.reactivated", defaultValue: "Group reactivated."), operationName: "reactivate group") { try await api.reactivateGroup(id: group.id) }
    }

    func presentCompletionIfNeeded(for group: GroupDTO) async -> Bool {
        guard group.completionPresentationPending else { return false }
        do {
            let presented = try await api.presentGroupWeek(groupID: group.id, weekID: group.week.id).presented
            if presented { await refresh() }
            return presented
        } catch {
            Self.logFailure(error, operation: "present group week")
            return false
        }
    }

    func clearToast() { toastMessage = nil }

    private func mutate(success: String, operationName: String, operation: () async throws -> GroupDTO) async -> GroupDTO? {
        do {
            let group = try await operation()
            upsert(group)
            toastMessage = success
            return group
        } catch { return fail(error, operation: operationName) }
    }

    private func fail(_ error: Error, operation: String) -> GroupDTO? {
        Self.logFailure(error, operation: operation)
        errorMessage = String(localized: "group.error.operation", defaultValue: "That Group update didn’t go through. Try again.")
        return nil
    }

    private nonisolated static func isCancelledRead(_ error: Error) -> Bool {
        // Leaving a screen or changing account cancels its read task. Keep the
        // last snapshot and error state; cancellation is not an API failure.
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private nonisolated static func logFailure(_ error: Error, operation: String) {
        let diagnostic: String
        if let apiError = error as? APIError, case let .http(statusCode, _, code) = apiError {
            diagnostic = "http_status=\(statusCode) api_code=\(code ?? "none")"
        } else if let urlError = error as? URLError {
            diagnostic = "network_code=\(urlError.code.rawValue)"
        } else if let decodingError = error as? DecodingError {
            switch decodingError {
            case let .keyNotFound(key, context):
                diagnostic = "decode=missing_key path=\((context.codingPath + [key]).map(\.stringValue).joined(separator: "."))"
            case let .typeMismatch(type, context):
                diagnostic = "decode=type_mismatch type=\(String(describing: type)) path=\(context.codingPath.map(\.stringValue).joined(separator: "."))"
            case let .valueNotFound(type, context):
                diagnostic = "decode=missing_value type=\(String(describing: type)) path=\(context.codingPath.map(\.stringValue).joined(separator: "."))"
            case let .dataCorrupted(context):
                diagnostic = "decode=data_corrupted path=\(context.codingPath.map(\.stringValue).joined(separator: "."))"
            @unknown default:
                diagnostic = "decode=unknown"
            }
        } else {
            let nsError = error as NSError
            diagnostic = "domain=\(nsError.domain) code=\(nsError.code)"
        }
        logger.error("Group request failed. operation=\(operation, privacy: .public) \(diagnostic, privacy: .public)")
    }

    private func upsert(_ group: GroupDTO) {
        if let index = groups.firstIndex(where: { $0.id == group.id }) { groups[index] = group } else { groups.append(group) }
        groups = ordered(groups)
        persistCurrentState()
        errorMessage = nil
    }

    private func remove(_ group: GroupDTO) {
        groups.removeAll { $0.id == group.id }
        persistCurrentState()
    }

    private func ordered(_ groups: [GroupDTO]) -> [GroupDTO] {
        groups.sorted {
            if $0.lifecycle != $1.lifecycle { return $0.lifecycle != "archived" }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var isUITestSeedData: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-OutboundGroupNetworkUITest") { return false }
        #endif
        return ProcessInfo.processInfo.arguments.contains("-OutboundUITestSeedData")
    }

    private static func uiTestGroup(themeKey: String) -> GroupDTO {
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -2, to: now) ?? now
        let bruce = GroupPersonDTO(id: "ui-test-bruce", displayName: "Bruce Xia", avatarUrl: nil)
        let daniel = GroupPersonDTO(id: "ui-test-daniel", displayName: "Daniel Runner", avatarUrl: nil)
        let rina = GroupPersonDTO(id: "ui-test-rina", displayName: "Rina Runner", avatarUrl: nil)
        var fixture = GroupDTO(
            id: "ui-test-weekend-crew", name: "Bruce, Daniel, Rina's Group", lifecycle: "active", role: "owner",
            owner: bruce, resetWeekday: 1, timeZone: "America/Los_Angeles", memberLimit: 500,
            memberCount: 3, eligibleForToday: true,
            members: [
                GroupMemberDTO(id: "ui-test-group-bruce", user: bruce, role: "owner", isCurrentUser: true, commitment: .init(targetCount: 3, skipped: false), contributedCount: 1, recentActivity: .init(type: "running", title: "Golden Gate recovery run", startedAt: now.addingTimeInterval(-86_400), durationSecs: 1_740, distanceM: 4_600, elevationM: 38, avgPace: 378, avgHeartRate: 138, energyKilocalories: 315)),
                GroupMemberDTO(id: "ui-test-group-daniel", user: daniel, role: "member", isCurrentUser: false, commitment: .init(targetCount: 4, skipped: false), contributedCount: 2, recentActivity: .init(type: "running", title: "Easy neighborhood run", startedAt: now.addingTimeInterval(-172_800), durationSecs: 1_920, distanceM: 5_100, elevationM: 42, avgPace: 376, avgHeartRate: 144, energyKilocalories: 510)),
                GroupMemberDTO(id: "ui-test-group-rina", user: rina, role: "member", isCurrentUser: false, commitment: .init(targetCount: 4, skipped: false), contributedCount: 0, recentActivity: nil),
            ],
            upcomingFocus: .init(mode: "theme", focusConfigured: true, sharedTarget: nil, themeKey: themeKey, themeTitle: nil, themeNote: nil),
            week: .init(id: "ui-test-group-week", startsAt: start, endsAt: start.addingTimeInterval(7 * 86_400), focusMode: "theme", focusConfigured: true, sharedTarget: nil, themeKey: themeKey, themeTitle: nil, themeNote: nil, state: "open", contributedCount: 3, targetCount: nil),
            currentUserMuted: false, completionPresentationPending: false,
            cheers: [.init(id: "ui-test-cheer", senderUserId: bruce.id, recipientUserId: daniel.id, presetType: "encouragement", createdAt: now.addingTimeInterval(-3_600))],
            invitations: [],
            upcomingActivities: [
                .init(
                    id: "ui-test-group-activity",
                    title: "Saturday morning run",
                    startsAt: now.addingTimeInterval(86_400),
                    endsAt: now.addingTimeInterval(90_000),
                    locationName: "Golden Gate Park",
                    paceNote: "Easy and conversational",
                    status: "scheduled",
                    creator: bruce,
                    attendeeCount: 2,
                    currentUserGoing: true,
                    currentUserRole: "owner"
                ),
            ],
            recentMoments: [.init(id: "ui-test-moment", type: "cheer", createdAt: now.addingTimeInterval(-3_600), title: "encouragement")],
            history: []
        )
        fixture.canInvite = true
        return fixture
    }

    private func contributionMessage(_ receipt: GroupContributionReceipt) -> String {
        let contribution = receipt.primary
        let primaryMessage: String
        if let target = contribution.targetCount {
            primaryMessage = String(localized: "group.contribution.confirmed_progress", defaultValue: "You moved your Group forward. \(contribution.contributedCount) of \(target) activities complete this week.")
        } else {
            primaryMessage = String(localized: "group.contribution.confirmed", defaultValue: "You moved your Group forward.")
        }
        guard receipt.additionalGroupCount > 0 else { return primaryMessage }
        let additional = String(localized: "group.contribution.additional", defaultValue: "It also counted for \(receipt.additionalGroupCount) other Groups.")
        return "\(primaryMessage) \(additional)"
    }

    private func persistCurrentState() {
        guard let activeUserID else { return }
        defaults.set(try? encode(GroupListResponseDTO(groups: groups, nextCursor: nil, policy: .init(memberLimit: memberLimit))), forKey: cacheKey(activeUserID))
    }

    private func cacheKey(_ userID: String) -> String { cachePrefix + userID }
    private func encode<T: Encodable>(_ value: T) throws -> Data { let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; return try encoder.encode(value) }
    private func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? { guard let data else { return nil }; let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return try? decoder.decode(type, from: data) }
}

private extension String {
    var nilIfBlank: String? { let value = trimmingCharacters(in: .whitespacesAndNewlines); return value.isEmpty ? nil : value }
}
