import SwiftUI
import PhotosUI

private func groupMemberCountLabel(_ count: Int) -> String {
    if count == 1 {
        return String(localized: "group.members.count.one", defaultValue: "1 member")
    }
    return String(localized: "group.members.count", defaultValue: "\(count) members")
}

private func groupMemberPriority(_ role: String) -> Int {
    switch role {
    case "owner": 0
    case "admin": 1
    default: 2
    }
}

struct GroupDirectoryDetailView: View {
    @EnvironmentObject private var groupStore: GroupStore
    let groupID: String
    var invitationID: String? = nil
    @State private var loadFailed = false
    @State private var isLoading = true
    @State private var feedback: String?

    private var loadedGroup: GroupDTO? { groupStore.invitationPreviews[groupID] ?? groupStore.groups.first(where: { $0.id == groupID && $0.isDetailedPayload }) }

    var body: some View {
        Group {
            if isLoading {
                ProgressView(String(localized: "group.loading", defaultValue: "Loading Group…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if loadFailed {
                VStack(spacing: OutboundSpacing.standard) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(groupStore.unavailableGroupIDs.contains(groupID)
                        ? String(localized: "group.invitation.unavailable.title", defaultValue: "Group invitation unavailable")
                        : String(localized: "group.loading.failed.title", defaultValue: "This Group couldn’t load"))
                        .font(.headline)
                    Text(groupStore.unavailableGroupIDs.contains(groupID)
                        ? String(localized: "group.invitation.unavailable.detail", defaultValue: "This invitation may have expired or been cancelled, or you may no longer have access.")
                        : String(localized: "group.loading.failed.detail", defaultValue: "Check your connection, then try again."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(String(localized: "group.loading.retry", defaultValue: "Try again")) {
                        Task { await loadGroup() }
                    }
                    .buttonStyle(OutboundButtonStyle(.primary))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(OutboundSpacing.screen)
            } else if let group = loadedGroup {
                if group.invitationPreview, let invitation = group.pendingInvitation {
                    GroupInvitationPreviewView(group: group, invitation: invitation, reload: loadGroup, showFeedback: { feedback = $0 })
                } else {
                    GroupDetailView(group: group)
                }
            }
        }
        .task { await loadGroup() }
        .overlay(alignment: .top) {
            if let feedback {
                Text(feedback)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .task(id: feedback) {
            guard feedback != nil else { return }
            // Cancellation is expected when feedback changes or this destination closes.
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            feedback = nil
        }
    }

    @MainActor
    private func loadGroup() async {
        isLoading = true
        loadFailed = false
        loadFailed = !(await groupStore.refreshGroup(id: groupID, invitationID: invitationID))
        isLoading = false
    }
}

private struct GroupInvitationPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var groupStore: GroupStore
    let group: GroupDTO
    let invitation: GroupInvitationDTO
    let reload: @MainActor () async -> Void
    let showFeedback: (String) -> Void
    @State private var responding = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                OutboundCard(style: .companion) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.trustPolicy == "community"
                            ? String(localized: "group.community", defaultValue: "Community Group")
                            : String(localized: "group.private", defaultValue: "Private Group"))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(group.name).font(.title2.bold())
                        Text(groupMemberCountLabel(group.memberCount)).foregroundStyle(.secondary)
                        Text(String(format: String(localized: "group.invitation.organizer", defaultValue: "Organized by %@"), group.owner.displayName))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let description = group.description, !description.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "group.about", defaultValue: "About")).font(.headline)
                        Text(description)
                    }
                }
                Text(String(localized: "group.invitation.title", defaultValue: "You’re invited to a Group")).font(.headline)
                Text(String(format: String(localized: "group.invitation.from", defaultValue: "%@ invited you to %@"), invitation.sender.displayName, group.name))
                Text(invitation.status == "awaiting_approval"
                    ? String(localized: "You accepted this invitation. An owner or admin must approve your membership before you can see Group details.", table: "GroupMembership")
                    : invitation.approvalRequired == true
                        ? String(localized: "Accept this invitation to request membership. An owner or admin will review your request.", table: "GroupMembership")
                        : String(localized: "group.invitation.preview.detail", defaultValue: "Accept to join this Group and see the details available to members."))
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack {
                    if invitation.status == "awaiting_approval" {
                        Text(String(localized: "Waiting for membership approval", table: "GroupMembership"))
                            .accessibilityIdentifier("group.membership.pending")
                    } else {
                    Button(String(localized: "group.invitation.accept", defaultValue: "Accept")) { respond(accept: true) }
                        .buttonStyle(OutboundButtonStyle(.primary))
                        .accessibilityIdentifier("group.invitation.preview.accept")
                    }
                    Button(invitation.status == "awaiting_approval" ? String(localized: "Withdraw request", table: "GroupMembership") : String(localized: "group.invitation.decline", defaultValue: "Decline")) { respond(accept: false) }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                        .accessibilityIdentifier("group.invitation.preview.decline")
                    if responding { ProgressView() }
                }
                .disabled(responding)
            }
            .padding(OutboundSpacing.screen)
        }
        .background(OutboundPalette.background)
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await analyticsManager?.track(.init(.featureExposed, properties: [.feature: .string("group_invitation_preview")]))
        }
    }

    private func respond(accept: Bool) {
        guard !responding else { return }
        responding = true
        Task { @MainActor in
            let succeeded = accept ? await groupStore.accept(invitation) : await groupStore.decline(invitation)
            responding = false
            if succeeded {
                showFeedback(accept
                    ? (groupStore.invitationPreviews[group.id]?.pendingInvitation?.status == "awaiting_approval" ? String(localized: "Waiting for membership approval", table: "GroupMembership") : String(localized: "group.toast.joined", defaultValue: "You joined the Group."))
                    : String(localized: "group.toast.declined", defaultValue: "Invitation declined."))
                if accept {
                    if groupStore.invitationPreviews[group.id]?.pendingInvitation?.status == "awaiting_approval" {
                        await analyticsManager?.track(.init(.groupMembershipRequestSubmitted, properties: [.sourceType: .string("member_invitation")]))
                    }
                    let count = groupStore.groups.first(where: { $0.id == group.id })?.memberCount ?? group.memberCount
                    await analyticsManager?.track(.init(.groupInvitationAccepted, properties: [
                        .entrySource: .string("group_invitation_preview"),
                        .participantCountBucket: .string(ProductAnalyticsBucket.count(count))
                    ]))
                } else {
                    await analyticsManager?.track(.init(.groupInvitationDeclined, properties: [.entrySource: .string("group_invitation_preview")]))
                    dismiss()
                }
            } else {
                await analyticsManager?.track(.init(.groupOperationFailed, properties: [
                    .sourceType: .string("group_invitation_preview"), .errorCategory: .string("api_unavailable")
                ]))
                showFeedback(String(localized: "group.error.operation", defaultValue: "That Group update didn’t go through. Try again."))
                // Revalidate after a failed decision so revoked/expired invitations lose their actions.
                await reload()
            }
        }
    }
}

struct GroupCompactCard: View {
    let group: GroupDTO
    let isPrimary: Bool
    var displayName: String? = nil

    var body: some View {
        OutboundCard(style: .companion) {
            GroupCompactContent(group: group, isPrimary: isPrimary, displayName: displayName)
        }
    }
}

struct GroupCompactContent: View {
    @Environment(\.outboundTheme) private var theme
    let group: GroupDTO
    let isPrimary: Bool
    var displayName: String? = nil
    var isSingleRow = false
    var showsNavigationIndicator = true

    var body: some View {
        Group {
            if isSingleRow {
                singleRowContent
            } else {
                detailedContent
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var singleRowContent: some View {
        HStack(spacing: OutboundSpacing.compact) {
            groupIcon
                .foregroundStyle(theme.heroForegroundColor)
                .frame(width: 34, height: 34)
                .background(theme.heroForegroundColor.opacity(0.14), in: Circle())

            HStack(spacing: 4) {
                Text(displayName ?? group.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(verbatim: "(\(group.memberCount))")
                    .fixedSize()
            }
            .font(.headline)
            .foregroundStyle(theme.heroForegroundColor)

            Spacer(minLength: 16)

            unreadNoticeBadge

            if !group.upcomingActivities.isEmpty {
                Image(systemName: "calendar.badge.clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.heroForegroundColor)
                    .accessibilityHidden(true)
            }

            compactProgress
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(displayName ?? group.name), \(groupMemberCountLabel(group.memberCount)), \(statusText)\(group.unreadNoticeCount > 0 ? ", \(String(localized: "group.notices.unread", defaultValue: "Unread"))" : "")"
        )
    }

    private var detailedContent: some View {
        HStack(spacing: OutboundSpacing.standard) {
            groupIcon
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .background(OutboundPalette.surface, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(displayName ?? group.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                    if isPrimary { Image(systemName: "star.fill").font(.caption2).foregroundStyle(OutboundPalette.companion) }
                }
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            unreadNoticeBadge
            if showsNavigationIndicator {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var unreadNoticeBadge: some View {
        if group.unreadNoticeCount > 0 {
            Text(String(localized: "group.notices.unread", defaultValue: "Unread"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(OutboundPalette.surface, in: Capsule())
                .accessibilityLabel(String(localized: "group.notices.unread", defaultValue: "Unread"))
        }
    }

    @ViewBuilder
    private var groupIcon: some View {
        if group.lifecycle == "archived" {
            Image(systemName: "archivebox")
                .font(.title2)
        } else if group.trustPolicy == "community" {
            CommunityGroupMark()
                .frame(width: 22, height: 22)
        } else {
            GroupMark()
                .frame(width: 22, height: 22)
        }
    }

    @ViewBuilder
    private var compactProgress: some View {
        let contributedCount = group.week.contributedCount
        if let targetCount = group.week.targetCount, targetCount > 0 {
            HStack(spacing: 6) {
                ProgressView(
                    value: Double(min(contributedCount, targetCount)),
                    total: Double(targetCount)
                )
                .progressViewStyle(.linear)
                .tint(theme.heroForegroundColor)
                .frame(width: 38)

                Text(verbatim: "\(contributedCount)/\(targetCount)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(theme.heroForegroundColor)
            }
        } else {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.group.fill")
                Text(verbatim: "\(contributedCount)")
                    .monospacedDigit()
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(theme.heroForegroundColor)
        }
    }

    private var statusText: String {
        if group.lifecycle == "archived" { return String(localized: "group.status.archived", defaultValue: "Archived") }
        if group.lifecycle == "awaiting_members" { return String(localized: "group.status.awaiting", defaultValue: "Waiting for someone to join") }
        if let activity = group.upcomingActivities.first {
            return String(
                localized: "group.next_activity_format",
                defaultValue: "Next: \(activity.title) · \(activity.startsAt.formatted(date: .abbreviated, time: .shortened))"
            )
        }
        let personalCount = group.members.first(where: \.isCurrentUser)?.contributedCount ?? 0
        if let themeTitle = GroupThemeCatalog.displayTitle(key: group.week.themeKey, customTitle: group.week.themeTitle) {
            return personalCount > 0
                ? String(localized: "group.today.theme_progress", defaultValue: "\(themeTitle) · You moved \(personalCount) times")
                : themeTitle
        }
        if !group.week.focusConfigured {
            return personalCount > 0
                ? String(localized: "group.today.personal_contribution", defaultValue: "You contributed \(personalCount) this week")
                : String(localized: "group.today.plan_activity", defaultValue: "Plan something active together")
        }
        if group.week.focusMode == "none" {
            return personalCount > 0
                ? String(localized: "group.today.personal_contribution", defaultValue: "You contributed \(personalCount) this week")
                : String(localized: "group.today.no_target", defaultValue: "No numeric goal · Move together")
        }
        if let target = group.week.targetCount {
            return String(localized: "group.today.progress", defaultValue: "You: \(personalCount) · Together: \(group.week.contributedCount) of \(target)")
        }
        return String(localized: "group.theme.choose", defaultValue: "Choose a weekly theme")
    }
}

private enum GroupCreationPurpose: String { case activities, motivation }
private enum GroupCreationStep {
    case activities, access, details
    var isFinal: Bool { self == .details }
}

/// Draft-only setup state. The store is mutated only by the final Create action.
private struct GroupCreationDraft {
    var purpose: GroupCreationPurpose?
    var name = ""
    var description = ""
    var city = ""
    var activityInterests: Set<String> = []
    private var communityInviteIDs: Set<String> = []
    private var privateInviteIDs: Set<String> = []
    var selectedIDs: Set<String> {
        get { purpose == .activities ? communityInviteIDs : privateInviteIDs }
        set {
            if purpose == .activities { communityInviteIDs = newValue }
            else { privateInviteIDs = newValue }
        }
    }
    var hasPersonalDraft: Bool {
        !name.isEmpty || !description.isEmpty || !city.isEmpty || !communityInviteIDs.isEmpty || !privateInviteIDs.isEmpty
    }
    var visibility: String?
    var joinPolicy: String?
    // Both creation endpoints share the same server-side key namespace.
    let communityCreationKey = UUID().uuidString
    let privateCreationKey = UUID().uuidString
}

struct GroupCreateView: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var groupStore: GroupStore
    @EnvironmentObject private var socialStore: TogetherStore
    @State private var draft = GroupCreationDraft()
    @State private var step: GroupCreationStep = .activities
    @State private var showsDiscardConfirmation = false
    @State private var validationMessage: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var loadingPhoto = false
    @State private var setupFeedback: String?
    @State private var createdGroup: GroupDTO?
    @State private var isSubmitting = false

    private var name: String { draft.name }
    private var description: String { draft.description }
    private var city: String { draft.city }
    private var activityInterests: Set<String> { draft.activityInterests }
    private var selectedIDs: Set<String> { draft.selectedIDs }
    private var visibility: String? { draft.visibility }
    private var joinPolicy: String? { draft.joinPolicy }
    private var preparingCommunityPhoto: Bool { draft.purpose == .activities && loadingPhoto }
    private var runClub: Bool { draft.purpose == .activities && activityInterests == ["running"] }
    private var supportingInk: Color { OutboundPalette.primaryText.opacity(0.80) }
    private var connections: [SocialConnectionDTO] { socialStore.connections.filter { $0.status == "accepted" } }
    private var inviteLimit: Int { draft.purpose == .activities ? 99 : max(1, groupStore.memberLimit - 1) }
    private let steps: [GroupCreationStep] = [.activities, .access, .details]
    private var stepTitle: String {
        switch step {
        case .activities: String(localized: "Activity", table: "GroupSetup")
        case .access: String(localized: "Who can join?", table: "GroupSetup")
        case .details: String(localized: "Group details", table: "GroupSetup")
        }
    }
    private var canContinue: Bool {
        switch step {
        case .activities: true
        case .access: draft.purpose == .motivation || (draft.purpose == .activities && visibility != nil && joinPolicy != nil)
        case .details: draft.purpose == .motivation ? !selectedIDs.isEmpty && selectedIDs.count <= inviteLimit : !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        Group {
            if let createdGroup {
                GroupCreatedView(group: createdGroup, runClub: runClub, retryPhoto: draft.purpose == .activities && photoData != nil ? { await retryPhoto(for: createdGroup) } : nil, uploadingPhoto: isSubmitting)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { closeButton } }
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                            Text(stepTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                            stepContent.disabled(isSubmitting)
                        }.padding(OutboundSpacing.screen).id("group.setup.top")
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .outboundDismissKeyboardOnOutsideTap { focusedInput = nil }
                    .background(OutboundPalette.background)
                    .safeAreaInset(edge: .bottom) {
                        VStack(spacing: OutboundSpacing.compact) {
                            if let validationMessage {
                                Text(validationMessage).font(.subheadline).foregroundStyle(.red)
                                    .multilineTextAlignment(.center)
                                    .accessibilityIdentifier("group.setup.validation")
                            }
                            Button { advance() } label: {
                                if isSubmitting { ProgressView() }
                                else { Text(step.isFinal ? String(localized: "Create", table: "GroupSetup") : String(localized: "Continue", table: "GroupSetup")) }
                            }
                            .buttonStyle(OutboundButtonStyle(.primary))
                            .accessibilityIdentifier(step.isFinal ? "group.setup.create" : "group.setup.continue")
                            .disabled(isSubmitting)
                        }
                        .frame(maxWidth: .infinity).padding(.horizontal, OutboundSpacing.screen).padding(.vertical, 10).background(.bar)
                    }
                    .onChange(of: step) { _, _ in scroll.scrollTo("group.setup.top", anchor: .top) }
                    .onChange(of: canContinue && !preparingCommunityPhoto) { _, ready in
                        if ready { validationMessage = nil }
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden()
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(String(localized: "\(steps.firstIndex(of: step).map { $0 + 1 } ?? 1) of 3", table: "GroupSetup"))
                            .font(.subheadline).foregroundStyle(supportingInk)
                            .accessibilityIdentifier("group.setup.progress")
                    }
                    if step != .activities {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { goBack() } label: { Image(systemName: "chevron.left") }
                                .accessibilityLabel(String(localized: "Back", table: "GroupSetup"))
                                .accessibilityIdentifier("group.setup.back").disabled(isSubmitting)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) { closeButton }
                }

            }
        }
        .interactiveDismissDisabled()
        .alert(String(localized: "Discard this draft?", table: "GroupSetup"), isPresented: $showsDiscardConfirmation) {
            Button(String(localized: "Keep editing", table: "GroupSetup"), role: .cancel) { }
            Button(String(localized: "Discard draft", table: "GroupSetup"), role: .destructive) { dismiss() }
        }
        .overlay(alignment: .top) {
            if let setupFeedback { Text(setupFeedback).padding().background(.regularMaterial, in: Capsule()).allowsHitTesting(false) }
        }
        .task(id: setupFeedback) {
            guard setupFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            setupFeedback = nil
        }
        .task(id: photoItem) {
            guard let photoItem else { loadingPhoto = false; return }
            loadingPhoto = true
            let data = await GroupProfilePhoto.load(photoItem)
            guard !Task.isCancelled else { return }
            loadingPhoto = false
            if let data { photoData = data }
            else if draft.purpose == .activities { setupFeedback = String(localized: "Photo couldn’t load. Choose another photo.", table: "GroupSetup") }
        }
        .task {
            await analyticsManager?.track(.init(.groupCreationStarted, properties: [.entrySource: .string("social")]))
            if socialStore.connections.isEmpty { await socialStore.refreshConnections() }
            await socialStore.loadRemainingConnections()
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .activities:
            Text(String(localized: "Choose any activities your Group enjoys. You can leave this blank.", table: "GroupSetup")).font(.subheadline).foregroundStyle(supportingInk)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(["running", "walking", "hiking", "cycling", "swimming", "strength", "mixed"], id: \.self) { interest in
                    Button {
                        if draft.activityInterests.contains(interest) { draft.activityInterests.remove(interest) } else { draft.activityInterests.insert(interest) }
                    } label: { Text(GroupSetupLabels.interest(interest)).frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(OutboundButtonStyle(.choice(isSelected: activityInterests.contains(interest))))
                    .accessibilityIdentifier("group.setup.interest.\(interest)")
                }
            }
        case .details:
            if draft.purpose == .activities { communityFields }
            else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "group.create.name", defaultValue: "Name your Group · Optional"))
                        .font(.headline)
                    TextField(text: limited($draft.name, to: 80), prompt: Text(String(localized: "group.create.name_placeholder", defaultValue: "Weekend energy, Family movers…")).foregroundStyle(supportingInk)) {
                        Text(String(localized: "group.create.name_placeholder", defaultValue: "Weekend energy, Family movers…"))
                    }
                        .accessibilityIdentifier("group.setup.name")
                        .outboundInputFocus($focusedInput, equals: "name")
                        .submitLabel(.done)
                        .inputSubmissionAnalytics(.groups)
                        .onSubmit { focusedInput = nil }
                        .textInputAutocapitalization(.words)
                        .padding(12)
                        .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text(String(localized: "group.create.name_help", defaultValue: "Leave it blank and Plainstride will suggest a name."))
                        .font(.caption)
                        .foregroundStyle(supportingInk)
                }

                Text(String(localized: "group.create.closeness", defaultValue: "Made for the family and friends who know you best.")).font(.subheadline).foregroundStyle(supportingInk)
            }
            if draft.purpose == .activities {
                connectionPicker(title: String(localized: "group.create.community.invite", defaultValue: "Invite people now (optional)"))
            } else {
                privateInvitations
            }
        case .access:
            accessChoices
        }
    }

    @ViewBuilder
    private var privateInvitations: some View {
        if connections.isEmpty {
            Text(String(localized: "Add a connection in Social before creating a private Group.", table: "GroupSetup")).font(.subheadline).foregroundStyle(supportingInk)
        } else {
            Text(String(localized: "group.create.people_help", defaultValue: "Choose at least one friend or family member. You can invite more later.")).font(.subheadline).foregroundStyle(supportingInk)
            connectionPicker(title: String(localized: "group.create.people", defaultValue: "Who helps you keep moving?"))
        }
    }

    private var closeButton: some View {
        Button {
            focusedInput = nil
            if createdGroup == nil && (draft.hasPersonalDraft || photoItem != nil || photoData != nil || loadingPhoto) {
                showsDiscardConfirmation = true
            } else { dismiss() }
        } label: { Image(systemName: "xmark") }
        .accessibilityLabel(String(localized: "Close", table: "GroupSetup"))
        .accessibilityIdentifier("group.setup.close")
        .disabled(isSubmitting)
    }

    private var accessChoices: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            accessChoice("open", title: String(localized: "Open", table: "GroupSetup"), detail: String(localized: "People join after choosing Join.", table: "GroupSetup"))
            accessChoice("request", title: String(localized: "Approval required", table: "GroupSetup"), detail: String(localized: "An owner or admin reviews each request.", table: "GroupSetup"))
            accessChoice("private", title: String(localized: "Private · Invite-only", table: "GroupSetup"), detail: String(localized: "Qualifying workouts are shared with accepted connections you invite and trust.", table: "GroupSetup"))
            if draft.purpose == .activities {
                GroupSetupAccessFields(visibility: $draft.visibility, joinPolicy: $draft.joinPolicy, showsJoinPolicy: false)
            }
        }
    }

    private func accessChoice(_ value: String, title: String, detail: String) -> some View {
        let selected = value == "private" ? draft.purpose == .motivation : draft.purpose == .activities && joinPolicy == value
        return Button {
            draft.purpose = value == "private" ? .motivation : .activities
            if value != "private" { draft.joinPolicy = value }
            validationMessage = nil
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark") }
            }.outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.choice(isSelected: selected)))
        .accessibilityIdentifier("group.setup.\(value)")
    }

    private func advance() {
        guard !isSubmitting else { return }
        guard canContinue, !preparingCommunityPhoto else {
            if preparingCommunityPhoto { validationMessage = String(localized: "Wait for your photo to finish loading.", table: "GroupSetup") }
            else if step == .access {
                validationMessage = draft.purpose == nil
                    ? String(localized: "Choose who can join.", table: "GroupSetup")
                    : String(localized: "Choose Listed or Unlisted.", table: "GroupSetup")
            }
            else if draft.purpose == .activities {
                validationMessage = String(localized: "Enter a Group name to continue.", table: "GroupSetup")
                focusedInput = "name"
            } else { validationMessage = String(localized: "Choose at least one accepted connection to invite.", table: "GroupSetup") }
            return
        }
        focusedInput = nil
        validationMessage = nil
        if step.isFinal {
            // Claim submission synchronously so repeated taps cannot schedule concurrent requests.
            isSubmitting = true
            Task { await create() }
            return
        }
        if step == .access {
            let selection = draft.purpose == .motivation ? "motivation" : (runClub ? "run_club" : "activities")
            Task { await analyticsManager?.track(.init(.groupTemplateSelected, properties: [.selectionType: .string(selection)])) }
        }
        if let index = steps.firstIndex(of: step), index + 1 < steps.count { step = steps[index + 1] }
    }

    private func goBack() {
        guard !isSubmitting, let index = steps.firstIndex(of: step), index > 0 else { return }
        focusedInput = nil
        validationMessage = nil
        step = steps[index - 1]
    }

    private var communityFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "group.create.community.required", defaultValue: "Name your community" )).font(.headline)
            TextField(text: limited($draft.name, to: 80), prompt: Text(String(localized: "group.create.community.name_placeholder", defaultValue: "Saturday hikers")).foregroundStyle(supportingInk)) {
                Text(String(localized: "group.create.community.name_placeholder", defaultValue: "Saturday hikers"))
            }
                .accessibilityIdentifier("group.setup.name")
                .outboundInputFocus($focusedInput, equals: "name")
                .submitLabel(.next)
                .inputSubmissionAnalytics(.groups)
                .onSubmit { focusedInput = "description" }
                .textInputAutocapitalization(.words)
                .padding(12)
                .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            TextField(text: limited($draft.description, to: 500), prompt: Text(String(localized: "group.create.community.description_placeholder", defaultValue: "What should people know?")).foregroundStyle(supportingInk), axis: .vertical) {
                Text(String(localized: "group.create.community.description_placeholder", defaultValue: "What should people know?"))
            }
                .outboundInputFocus($focusedInput, equals: "description")
                .lineLimit(3...6)
                .padding(12)
                .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            TextField(text: limited($draft.city, to: 120), prompt: Text(String(localized: "group.create.community.city_placeholder", defaultValue: "City (optional)")).foregroundStyle(supportingInk)) {
                Text(String(localized: "group.create.community.city_placeholder", defaultValue: "City (optional)"))
            }
                .outboundInputFocus($focusedInput, equals: "city")
                .submitLabel(.done)
                .inputSubmissionAnalytics(.groups)
                .onSubmit { focusedInput = nil }
                .padding(12)
                .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            PhotosPicker(selection: $photoItem, matching: .images, preferredItemEncoding: .current) {
                Label(String(localized: "Group photo (optional)", table: "GroupSetup"), systemImage: "photo")
            }.buttonStyle(OutboundButtonStyle(.secondary))
            if loadingPhoto { ProgressView() }
            if let photoData, let photo = UIImage(data: photoData) {
                Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 180)
                Button(String(localized: "Remove photo", table: "GroupSetup")) { self.photoData = nil; photoItem = nil }
                    .buttonStyle(OutboundButtonStyle(.secondary))
            }
        }
    }

    private func limited(_ input: Binding<String>, to maxUnits: Int) -> Binding<String> {
        Binding(get: { input.wrappedValue }, set: { value in
            var units = 0
            input.wrappedValue = String(value.prefix { character in
                units += String(character).utf16.count
                return units <= maxUnits
            })
        })
    }

    private func connectionPicker(title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ForEach(connections) { connection in
                let id = connection.person.id
                let isSelected = selectedIDs.contains(id)
                SocialProfileSelectionRow(
                    person: connection.person,
                    entrySource: "member_invite_picker",
                    isEnabled: isSelected || selectedIDs.count < inviteLimit,
                    selectionAccessibility: (
                        identifier: "group.create.connection.\(id)",
                        value: isSelected ? String(localized: "group.connection.selected", defaultValue: "Selected") : String(localized: "group.connection.unselected", defaultValue: "Not selected")
                    )
                ) {
                    toggle(id)
                } label: {
                    HStack {
                        Text(connection.person.displayName).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func groupTypeMark(purpose: GroupCreationPurpose) -> some View {
        if purpose == .activities {
            CommunityGroupMark()
        } else {
            GroupMark()
        }
    }

    private func toggle(_ id: String) { if draft.selectedIDs.contains(id) { draft.selectedIDs.remove(id) } else if draft.selectedIDs.count < inviteLimit { draft.selectedIDs.insert(id) } }

    private func create() async {
        guard isSubmitting, canContinue, step.isFinal else { return }
        focusedInput = nil
        isSubmitting = true
        defer { isSubmitting = false }
        let result: GroupDTO?
        if draft.purpose == .activities {
            guard let visibility, let joinPolicy else { return }
            result = await groupStore.setupCommunity(name: name, description: description, city: city, interests: Array(activityInterests), members: Array(selectedIDs), visibility: visibility, joinPolicy: joinPolicy, key: draft.communityCreationKey)
        } else {
            result = await groupStore.create(name: name, activityInterests: Array(activityInterests), memberUserIDs: Array(selectedIDs), idempotencyKey: draft.privateCreationKey)
        }
        if let created = result {
            createdGroup = await uploadPhoto(for: created) ?? created
            if draft.purpose == .activities, let visibility, let joinPolicy {
                await analyticsManager?.track(.init(.groupMembershipPolicyChanged, properties: [.sourceType: .string("community_setup"), .selectionType: .string(joinPolicy), .changeType: .string(visibility), .result: .string("success")]))
            }
            await analyticsManager?.track(.init(.groupCreationCompleted, properties: [.entrySource: .string("social"), .participantCountBucket: .string(ProductAnalyticsBucket.count(selectedIDs.count + 1))]))
            if !selectedIDs.isEmpty {
                await analyticsManager?.track(.init(.groupInvitationSent, properties: [.entrySource: .string("creation"), .participantCountBucket: .string(ProductAnalyticsBucket.count(selectedIDs.count)), .result: .string("success")]))
            }
        } else {
            setupFeedback = String(localized: "This Group couldn’t be created. Check your connection and try again.", table: "GroupSetup")
            await analyticsManager?.track(.init(.groupCreationFailed, properties: [.entrySource: .string("social"), .errorCategory: .string("api_unavailable")]))
        }
    }

    private func retryPhoto(for group: GroupDTO) async {
        guard !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        if let updated = await uploadPhoto(for: group) { createdGroup = updated }
    }

    private func uploadPhoto(for group: GroupDTO) async -> GroupDTO? {
        guard draft.purpose == .activities, let photoData else { return nil }
        if let updated = await groupStore.updateCommunityImage(group, data: photoData) {
            self.photoData = nil
            setupFeedback = nil
            return updated
        }
        setupFeedback = String(localized: "Group created, but the photo couldn’t upload.", table: "GroupSetup")
        return nil
    }
}

private struct GroupCreatedView: View {
    @EnvironmentObject private var groupStore: GroupStore
    @EnvironmentObject private var socialStore: TogetherStore
    let group: GroupDTO
    var runClub = false
    var retryPhoto: (() async -> Void)?
    var uploadingPhoto = false
    @State private var showsFocus = false

    private var current: GroupDTO { groupStore.groups.first(where: { $0.id == group.id }) ?? group }
    private var invitedPeople: [GroupPersonDTO] {
        [current.owner] + current.invitations.compactMap(\.recipient)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "heart.group.fill")
                    .font(.system(size: 66))
                    .foregroundStyle(OutboundPalette.companion)
                VStack(spacing: 8) {
                    Text(String(localized: "group.created.title", defaultValue: "A healthier week starts together."))
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                    Text(current.trustPolicy == "community" ? String(localized: "Your Group is ready. Plan an activity or share it with your community.", table: "GroupSetup") : String(localized: "group.created.detail", defaultValue: "Your invitations are on the way. When someone joins, activities can begin building shared momentum."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: OutboundSpacing.compact) {
                        ForEach(invitedPeople) { person in
                            SocialProfileAvatar(person: person, entrySource: "group_created")
                                .overlay(Circle().stroke(OutboundPalette.background, lineWidth: 2))
                        }
                    }
                }
                if current.trustPolicy == "community" {
                    Text(String(localized: "group.created.community_detail", defaultValue: "This community Group keeps member workouts private. Share updates and plan activities together."))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let retryPhoto {
                        Button {
                            Task { await retryPhoto() }
                        } label: {
                            Label(String(localized: "Retry photo upload", table: "GroupSetup"), systemImage: "photo")
                                .outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                        .disabled(uploadingPhoto)
                    }
                    VStack(spacing: 10) {
                        NavigationLink {
                            CreateActivityEventView(sourceGroupID: current.id, runClubPreset: runClub, onCompleted: {
                                Task { await groupStore.refreshGroup(id: current.id) }
                            })
                            .environmentObject(socialStore)
                        } label: {
                            Text(runClub ? String(localized: "Plan first run", table: "GroupSetup") : String(localized: "group.created.plan_activity", defaultValue: "Plan an activity")).frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("group.setup.plan_first")
                        }.buttonStyle(OutboundButtonStyle(.primary))
                        NavigationLink { GroupDetailView(group: current) } label: {
                            Text(String(localized: "group.created.post_update", defaultValue: "Post an update")).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(OutboundButtonStyle(.secondary))
                        NavigationLink { CommunityGroupShareView(group: current) } label: {
                            Label(String(localized: "Share Group", table: "GroupSetup"), systemImage: "square.and.arrow.up").outboundTapTarget()
                        }.buttonStyle(OutboundButtonStyle(.secondary))
                    }
                } else {
                    VStack(spacing: 0) {
                        createdBenefit(icon: "figure.mixed.cardio", text: String(localized: "group.created.benefit_activity", defaultValue: "Walking, running, riding, hiking, and swimming all count."))
                        Divider().padding(.leading, 48)
                        createdBenefit(icon: "heart.fill", text: String(localized: "group.created.benefit_cheer", defaultValue: "Notice the effort and send a Cheer."))
                        Divider().padding(.leading, 48)
                        createdBenefit(icon: "chart.xyaxis.line", text: String(localized: "group.created.benefit_details", defaultValue: "See the workout behind the progress and celebrate it together."))
                    }
                    .padding(.horizontal, 14)
                    .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    VStack(spacing: 10) {
                        Button(String(localized: "group.created.choose_focus", defaultValue: "Choose a weekly theme")) { showsFocus = true }
                            .buttonStyle(OutboundButtonStyle(.primary)).frame(maxWidth: .infinity, minHeight: 50)
                        NavigationLink { GroupDetailView(group: current) } label: { Text(String(localized: "group.created.open", defaultValue: "Open Group")).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(OutboundButtonStyle(.secondary))
                        Text(String(localized: "group.created.focus_optional", defaultValue: "A numeric goal is optional. You can simply encourage each other."))
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }
            .padding(OutboundSpacing.screen)
        }
        .background(OutboundPalette.background)
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsFocus) { NavigationStack { GroupFocusEditor(group: current) } }
    }

    private func createdBenefit(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(OutboundPalette.companion).frame(width: 28)
            Text(text).font(.subheadline)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 54)
    }
}

struct GroupDetailView: View {
    @EnvironmentObject private var liveGroupStore: LiveGroupStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsLeaveConfirmation = false
    @State private var isLeaving = false
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var groupStore: GroupStore
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let group: GroupDTO
    @State private var showsPlanActivity = false
    @State private var showsFocus = false
    @State private var showsNoticeComposer = false
    @State private var showsInvite = false
    @State private var showsMembers = false
    @State private var showsMemberInvite = false
    @State private var memberPendingRemoval: GroupMemberDTO?
    @State private var upcomingNow = Date()
    @State private var futureDatesSelection: GroupUpcomingActivity?
    @State private var showsCalendar = false

    private var upcomingRows: [GroupUpcomingActivity] {
        GroupUpcomingActivities.rows(current.upcomingActivities, now: upcomingNow)
    }

    private var current: GroupDTO { groupStore.groups.first(where: { $0.id == group.id }) ?? group }

    private var canBrowseCalendar: Bool {
        guard let observedGroup = groupStore.groups.first(where: { $0.id == group.id }),
              observedGroup.isDetailedPayload else { return false }
        return observedGroup.capabilities.scheduledActivities || !observedGroup.upcomingActivities.isEmpty
    }

    private var orderedMembers: [GroupMemberDTO] {
        current.members.enumerated().sorted {
            let leftPriority = groupMemberPriority($0.element.role)
            let rightPriority = groupMemberPriority($1.element.role)
            return leftPriority == rightPriority ? $0.offset < $1.offset : leftPriority < rightPriority
        }.map(\.element)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                header
                if current.trustPolicy == "community" {
                    if current.role == "owner" || current.role == "admin" {
                        NavigationLink { CommunityGroupShareView(group: current) } label: {
                            Label(String(localized: "Share Group", table: "GroupSetup"), systemImage: "square.and.arrow.up").outboundTapTarget()
                        }.buttonStyle(OutboundButtonStyle(.secondary))
                    }
                    communityOverview
                } else {
                    if canBrowseCalendar || !upcomingRows.isEmpty { upcomingActivitiesSection }
                    focusCard
                    membersSection
                    if !current.invitations.isEmpty { pendingInvitationsSection }
                    if canPlanActivity { planActivityButton }
                    if !current.recentMoments.isEmpty { momentsSection }
                }
            }
            .padding(OutboundSpacing.screen)
        }
        .background(OutboundPalette.background)
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if current.role == "member" || current.role == "admin" {
                Menu {
                    Button(String(localized: "Leave group", table: "GroupArrival"), role: .destructive) { showsLeaveConfirmation = true }
                } label: { Image(systemName: "ellipsis").outboundTapTarget() }
                .accessibilityLabel(String(localized: "Group options", table: "GroupArrival"))
                .disabled(isLeaving)
            }
            if current.role == "owner" || current.role == "admin" {
                NavigationLink { GroupManagementView(group: current) } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel(String(localized: "group.management", defaultValue: "Group settings"))
            }
        }
        .confirmationDialog(String(localized: "Leave this group?", table: "GroupArrival"), isPresented: $showsLeaveConfirmation, titleVisibility: .visible) {
            Button(String(localized: "Leave group", table: "GroupArrival"), role: .destructive) {
                guard !isLeaving else { return }
                isLeaving = true
                Task {
                    defer { isLeaving = false }
                    let sharedEvent = if let eventID = liveGroupStore.activeSession?.activityEventId {
                        await socialStore.activityEventDetail(id: eventID)
                    } else { nil as ActivityEventDetailDTO? }
                    if await groupStore.leave(current) {
                        track(.groupMemberLeft, [.participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount))])
                        if sharedEvent?.group?.id == current.id {
                            liveGroupStore.leave()
                        }
                        await socialStore.refresh()
                        dismiss()
                    }
                }
            }
            Button(String(localized: "Cancel", table: "GroupArrival"), role: .cancel) {}
        } message: {
            Text(String(localized: "You’ll lose access to group content and leave upcoming group activities. Your personal recordings will be kept.", table: "GroupArrival"))
        }
        .sheet(isPresented: $showsPlanActivity, onDismiss: refreshAfterPlanning) {
            CreateActivityEventView(
                sourceGroupID: current.id,
                onCompleted: {
                    track(.groupPlanActivityCompleted, [.participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount)), .result: .string("success")])
                }
            )
            .environmentObject(socialStore)
        }
        .sheet(isPresented: $showsFocus) { NavigationStack { GroupFocusEditor(group: current) } }
        .sheet(isPresented: $showsNoticeComposer) { CommunityNoticeComposer(group: current) }
        .sheet(isPresented: $showsMembers) { fullMembersSheet }
        .sheet(item: $futureDatesSelection) { selection in
            futureDatesSheet(selection)
        }
        .sheet(isPresented: $showsCalendar) {
            GroupCalendarView(groupID: group.id, now: $upcomingNow)
        }
        .onChange(of: canBrowseCalendar) { _, canBrowse in
            if !canBrowse { showsCalendar = false }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                upcomingNow = Date()
                Task { await groupStore.refreshGroup(id: current.id) }
            }
        }
        .task(id: current.upcomingActivities.map { "\($0.id):\($0.status):\($0.endsAt?.timeIntervalSince1970 ?? 0)" }) {
            // Clock updates must not change this task's identity and cancel its refresh.
            upcomingNow = Date()
            while let expiry = GroupUpcomingActivities.nextExpiry(current.upcomingActivities, now: upcomingNow) {
                do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) }
                catch { return } // Navigation cancels this screen's one expiry task.
                upcomingNow = Date()
                await groupStore.refreshGroup(id: current.id)
                guard !Task.isCancelled else { return }
                upcomingNow = Date()
            }
        }
        .task {
            upcomingNow = Date()
            await groupStore.refreshGroup(id: current.id)
            if current.trustPolicy == "community", current.unreadNoticeCount > 0 {
                _ = await groupStore.markNoticesRead(in: current)
            }
            track(.groupProgressOpened, [.entrySource: .string("group_detail"), .selectionType: .string(current.week.focusMode), .participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount))])
        }
    }

    private var upcomingActivitiesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: OutboundSpacing.standard) {
                Text(String(localized: "group.up_next", defaultValue: "UP NEXT"))
                    .socialSectionLabel()
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if canBrowseCalendar {
                    Button {
                        showsCalendar = true
                        track(.featureExposed, [.feature: .string("group_calendar"), .result: .string("opened")])
                    } label: {
                        Text(GroupCalendarView.title)
                            .font(.subheadline.weight(.semibold))
                            .outboundTapTarget()
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                    .controlSize(.small)
                    .accessibilityIdentifier("group.calendar.open")
                }
            }
            ForEach(upcomingRows) { row in
                OutboundCard {
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        NavigationLink {
                            ActivityEventDetailView(run: row.next.activityEvent, entrySource: "group_up_next")
                        } label: {
                            HStack(spacing: OutboundSpacing.standard) {
                                Image(systemName: "calendar.badge.clock")
                                    .font(.title2)
                                    .foregroundStyle(Color.primary)
                                    .frame(width: 42, height: 42)
                                    .background(OutboundPalette.surface, in: Circle())
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.next.title).font(.headline).foregroundStyle(.primary)
                                    Text(upcomingActivitySummary(row.next))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .outboundTapTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("group.upcoming.\(row.next.id)")
                        if !row.laterDates.isEmpty {
                            Button {
                                futureDatesSelection = row
                                track(.featureExposed, [.feature: .string("group_future_dates"), .result: .string("opened")])
                            } label: {
                                Text(String(localized: "Future dates", table: "GroupRecurrence"))
                                    .font(.subheadline.weight(.semibold))
                                    .outboundTapTarget()
                            }
                            .buttonStyle(OutboundButtonStyle(.secondary))
                            .accessibilityLabel(String(localized: "Future dates for \(row.next.title)", table: "GroupRecurrence"))
                            .accessibilityIdentifier("group.future_dates.\(row.next.id)")
                        }
                    }
                }
            }
        }
    }

    private func futureDatesSheet(_ selection: GroupUpcomingActivity) -> some View {
        // Re-derive from the observed Group so date-specific RSVP/cancellations update in place.
        let family = selection.next.seriesFamilyId ?? selection.next.seriesId
        let dates = GroupUpcomingActivities.rows(current.upcomingActivities, now: upcomingNow)
            .first { ($0.next.seriesFamilyId ?? $0.next.seriesId) == family }
            .map { [$0.next] + $0.laterDates } ?? []
        let laterDates = dates.filter { activity in
            activity.id != selection.next.id && activity.startsAt >= selection.next.startsAt
        }
        return NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    Text(selection.next.title).font(.headline)
                    if laterDates.isEmpty {
                        Text(String(localized: "No future dates", table: "GroupRecurrence"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(laterDates) { activity in
                        NavigationLink {
                            ActivityEventDetailView(run: activity.activityEvent, entrySource: "group_future_dates")
                        } label: {
                            HStack(spacing: OutboundSpacing.standard) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(activity.startsAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.body).foregroundStyle(.primary)
                                    Text(groupOccurrenceAttendanceSummary(activity))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .outboundTapTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("group.future_date.\(activity.id)")
                    }
                }
                .padding(OutboundSpacing.screen)
            }
            .background(OutboundPalette.background)
            .navigationTitle(String(localized: "Future dates", table: "GroupRecurrence"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) { futureDatesSelection = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var planActivityButton: some View {
        Button { showsPlanActivity = true; track(.groupPlanActivityStarted, [.entrySource: .string("group_detail"), .participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount))]) } label: {
            Label(String(localized: "group.plan_activity", defaultValue: "Plan an activity"), systemImage: "calendar.badge.plus")
                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(OutboundButtonStyle(.primary))
        .accessibilityIdentifier("group.plan.activity")
    }

    private var canInviteMembers: Bool {
        current.canInvite && current.lifecycle != "archived" && current.memberCount + current.invitations.count < current.memberLimit
    }

    private var canPlanActivity: Bool {
        current.lifecycle != "archived" && current.capabilities.scheduledActivities && current.role != nil &&
            (current.role == "owner" || current.role == "admin" || current.memberActivityCreation)
    }

    private var inviteMembersIconButton: some View {
        Button { showsInvite = true } label: {
            Image(systemName: "person.badge.plus")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "group.invite.more", defaultValue: "Invite connections"))
        .accessibilityIdentifier("group.invite.members")
        .sheet(isPresented: $showsInvite) {
            GroupInviteView(group: current, entrySource: "group_detail")
        }
    }

    private var communityOverview: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            if current.role == nil,
               !current.members.contains(where: \.isCurrentUser),
               current.joinPolicy != "invite_only" {
                Button {
                    Task {
                        let joining = current.joinPolicy == "open"
                        let succeeded = await groupStore.requestMembership(in: current)
                        if succeeded && !joining { track(.groupMembershipRequestSubmitted, [.sourceType: .string("self_join")]) }
                        track(.groupMembershipChanged, [
                            .entrySource: .string("group_detail"),
                            .selectionType: .string(joining ? "join" : "request"),
                            .result: .string(succeeded ? "success" : "failure"),
                            .participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount)),
                        ])
                    }
                } label: {
                    let isPending = current.joinPolicy == "request" && current.pendingRequest?.status == "pending"
                    let title = isPending
                        ? String(localized: "group.join.pending", defaultValue: "Request pending")
                        : current.joinPolicy == "open"
                            ? String(localized: "group.join.open", defaultValue: "Join Group")
                            : String(localized: "group.join.request", defaultValue: "Request to join")
                    Label(title, systemImage: "person.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(OutboundButtonStyle(.primary))
                .disabled(current.joinPolicy == "request" && current.pendingRequest?.status == "pending")
            }
            if let description = current.description, !description.isEmpty {
                OutboundCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "group.about", defaultValue: "About")).font(.headline)
                        Text(description).font(.subheadline).foregroundStyle(.secondary)
                        Text(String(localized: "group.join_policy", defaultValue: current.joinPolicy == "request" ? "Request to join" : current.joinPolicy == "open" ? "Anyone can join" : "Invitation only"))
                            .outboundTextStyle(.caption).fontWeight(.semibold).foregroundStyle(Color.primary)
                    }
                }
            }
            if !current.notices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(String(localized: "group.notices", defaultValue: "NOTICES")).socialSectionLabel()
                        Spacer()
                        if current.unreadNoticeCount > 0 { Text(String(localized: "group.notices.unread", defaultValue: "Unread")).outboundTextStyle(.caption).fontWeight(.semibold).foregroundStyle(Color.primary) }
                    }
                    ForEach(current.notices) { notice in
                        OutboundCard {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack { if notice.pinned { Image(systemName: "pin.fill") }; Text(notice.title ?? String(localized: "group.notice.update", defaultValue: "Group update")).font(.headline); Spacer(); Text(notice.publishedAt, style: .date).font(.caption).foregroundStyle(.secondary) }
                                Text(notice.body).font(.subheadline)
                            }
                        }
                    }
                    if current.unreadNoticeCount > 0,
                       current.role != nil || current.members.contains(where: \.isCurrentUser) {
                        Button(String(localized: "group.notices.mark_read", defaultValue: "Mark notices read")) {
                            Task { _ = await groupStore.markNoticesRead(in: current) }
                        }
                        .font(.caption)
                    }
                }
            }
            if canBrowseCalendar || !upcomingRows.isEmpty { upcomingActivitiesSection }
            if current.role != nil || current.members.contains(where: \.isCurrentUser) {
                communityMembersSection
            }
            if current.role == "owner" || current.role == "admin" {
                Button { showsNoticeComposer = true } label: { Label(String(localized: "group.notice.publish", defaultValue: "Post an update"), systemImage: "megaphone") }
                    .buttonStyle(OutboundButtonStyle(.secondary))
            }
            if canPlanActivity { planActivityButton }
        }
    }

    private var communityMembersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "group.members", defaultValue: "MEMBERS")).socialSectionLabel()
                Spacer()
                if canInviteMembers { inviteMembersIconButton }
            }
            memberSummaryCard
        }
    }

    private var memberSummaryCard: some View {
        OutboundCard {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(orderedMembers.prefix(3)) { member in
                            HStack(spacing: 6) {
                                SocialProfileAvatar(person: member.user, entrySource: "group_members_preview", size: 30)
                                Text(firstName(member.user.displayName))
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                Button(action: showAllMembers) {
                    Text(String(localized: "group.members.more_action", defaultValue: "More"))
                        .font(.subheadline.weight(.semibold))
                }
                .fixedSize()
            }
            .frame(minHeight: 40)
        }
    }

    private var fullMembersSheet: some View {
        NavigationStack {
            List {
                ForEach(orderedMembers) { member in
                    HStack(alignment: .top, spacing: 12) {
                        SocialProfileAvatar(person: member.user, entrySource: "group_members_directory")
                            .environment(\.socialDestinationAction, nil)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(member.user.displayName).font(.headline)
                                Spacer(minLength: 8)
                                if member.role != "member" {
                                    Text(member.role.capitalized).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if current.trustPolicy == "community" {
                                Text(member.role.capitalized).font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(memberStatus(member)).font(.caption).foregroundStyle(.secondary)
                                if let activity = member.recentActivity {
                                    Text("\(activityTitle(activity)) · \(activitySummary(activity))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                        if current.trustPolicy != "community", !member.isCurrentUser {
                            memberCheerMenu(member)
                        }
                        if current.lifecycle != "archived" && canRemove(member) {
                            Menu {
                                if current.role == "owner" {
                                    Button(member.role == "admin" ? String(localized: "group.role.demote", defaultValue: "Make member") : String(localized: "group.role.promote", defaultValue: "Make admin")) {
                                        Task { _ = await groupStore.setRole(member.role == "admin" ? "member" : "admin", for: member, in: current) }
                                    }
                                    Button(String(localized: "group.transfer", defaultValue: "Transfer ownership")) {
                                        Task {
                                            if await groupStore.transferOwnership(of: current, to: member) != nil {
                                                track(.groupOwnershipTransferred, [.participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount))])
                                            }
                                        }
                                    }
                                }
                                Button(String(localized: "group.remove_member", defaultValue: "Remove member"), role: .destructive) {
                                    memberPendingRemoval = member
                                }
                            } label: {
                                Image(systemName: "ellipsis").outboundTapTarget()
                            }
                            .accessibilityLabel(String(localized: "group.member.actions", defaultValue: "Member actions"))
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(OutboundPalette.background)
                }
                if !current.invitations.isEmpty {
                    Section(String(localized: "group.invitations.pending", defaultValue: "Pending invitations")) {
                        ForEach(current.invitations) { invitation in
                            HStack {
                                Text(invitation.recipient?.displayName ?? String(localized: "group.invitation.pending_person", defaultValue: "Invited person"))
                                Spacer()
                                Button(String(localized: "group.invitation.cancel", defaultValue: "Cancel"), role: .destructive) {
                                    Task {
                                        if await groupStore.cancel(invitation, in: current) != nil {
                                            track(.groupInvitationCancelled, [.entrySource: .string("group_members")])
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .background(OutboundPalette.background)
            .navigationTitle(String(localized: "group.members.manage", defaultValue: "Members"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if canInviteMembers {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showsMemberInvite = true } label: {
                            Image(systemName: "person.badge.plus").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(String(localized: "group.invite.more", defaultValue: "Invite connections"))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.done", defaultValue: "Done")) { showsMembers = false }
                }
            }
            .sheet(isPresented: $showsMemberInvite) {
                GroupInviteView(group: current, entrySource: "group_members")
                    .environmentObject(groupStore)
                    .environmentObject(socialStore)
            }
            .confirmationDialog(
                String(localized: "group.member.remove_confirm_title", defaultValue: "Remove this member?"),
                isPresented: Binding(get: { memberPendingRemoval != nil }, set: { if !$0 { memberPendingRemoval = nil } }),
                titleVisibility: .visible
            ) {
                Button(String(localized: "group.remove_member", defaultValue: "Remove member"), role: .destructive) {
                    guard let member = memberPendingRemoval else { return }
                    Task {
                        if await groupStore.removeMember(member, from: current) != nil {
                            track(.groupMemberRemoved, [.participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount))])
                        }
                        memberPendingRemoval = nil
                    }
                }
                Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) { memberPendingRemoval = nil }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func firstName(_ displayName: String) -> String {
        displayName.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? displayName
    }

    private func showAllMembers() {
        showsMembers = true
        track(.groupMembersOpened, [
            .entrySource: .string("group_detail"),
            .participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount)),
        ])
    }

    private func canRemove(_ member: GroupMemberDTO) -> Bool {
        guard !member.isCurrentUser, member.role != "owner" else { return false }
        return current.role == "owner" || (current.role == "admin" && member.role == "member")
    }

    private func refreshAfterPlanning() {
        Task {
            await socialStore.refresh()
            await groupStore.refreshGroup(id: current.id)
        }
    }

    private var header: some View {
        OutboundCard(style: .companion) {
            VStack(alignment: .leading, spacing: 12) {
                if let imageURL = current.imageUrl.flatMap(URL.init(string:)) {
                    AsyncImage(url: imageURL) { image in image.resizable().scaledToFit() } placeholder: { Color.clear }
                        .frame(maxHeight: 180)
                        .clipShape(RoundedRectangle(cornerRadius: OutboundRadius.control))
                        .accessibilityHidden(true)
                }
                HStack(spacing: 8) {
                    Text(current.trustPolicy == "community" ? String(localized: "group.community", defaultValue: "Community Group") : String(localized: "group.private", defaultValue: "Private Group"))
                    if current.featured { Text(String(localized: "group.featured", defaultValue: "Featured")) }
                    if current.organizationVerificationState == "verified" { Text(String(localized: "group.verified", defaultValue: "Verified")) }
                }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(current.description ?? String(localized: "group.detail.inspiration", defaultValue: "Building a positive life, one activity at a time."))
                    .font(.headline)
                if current.trustPolicy == "community",
                   let city = current.city?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !city.isEmpty {
                    Label(city, systemImage: "mappin.and.ellipse")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text(groupMemberCountLabel(current.memberCount)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var focusCard: some View {
        OutboundCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(String(localized: "group.weekly_theme", defaultValue: "Weekly Theme")).font(.headline)
                    Spacer()
                    if current.role == "owner" {
                        Button(!current.week.focusConfigured
                            ? String(localized: "group.focus.choose_action", defaultValue: "Choose")
                            : String(localized: "common.edit", defaultValue: "Edit")) {
                            showsFocus = true
                        }
                        .accessibilityIdentifier("group.theme.edit")
                    } else if current.week.focusConfigured && ["theme", "personal_targets"].contains(current.week.focusMode) {
                        Button(current.members.first(where: \.isCurrentUser)?.commitment?.targetCount == nil
                            ? String(localized: "group.commitment.set", defaultValue: "Set my goal")
                            : String(localized: "group.commitment.edit", defaultValue: "Edit my goal")) {
                            showsFocus = true
                        }
                    }
                }
                if !current.week.focusConfigured {
                    Text(current.role == "owner"
                        ? String(localized: "group.theme.unconfigured.owner", defaultValue: "Choose a shared intention for the week.")
                        : String(localized: "group.theme.unconfigured.member", defaultValue: "The Group owner hasn’t chosen this week’s theme yet."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } else if let themeTitle = GroupThemeCatalog.displayTitle(key: current.week.themeKey, customTitle: current.week.themeTitle) {
                    Label(themeTitle, systemImage: GroupThemeCatalog.definition(for: current.week.themeKey)?.systemImage ?? "sparkles")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(OutboundPalette.companion)
                    if let detail = GroupThemeCatalog.displayDetail(key: current.week.themeKey, customNote: current.week.themeNote), !detail.isEmpty {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(String(localized: "group.theme.activity_count", defaultValue: "\(current.week.contributedCount) activities together this week"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let commitment = current.members.first(where: \.isCurrentUser)?.commitment?.targetCount {
                        let contributedCount = current.members.first(where: \.isCurrentUser)?.contributedCount ?? 0
                        Text(commitmentProgress(contributedCount: contributedCount, target: commitment, includesLabel: true))
                            .font(.subheadline.weight(.semibold))
                    }
                } else if current.week.focusMode == "none" {
                    Text(String(localized: "group.focus.none.detail", defaultValue: "No numeric goal this week. Cheer each other on or plan something active."))
                } else if let target = current.week.targetCount {
                    ProgressView(value: min(Double(current.week.contributedCount) / Double(max(target, 1)), 1)).tint(OutboundPalette.companion)
                    Text(String(localized: "group.progress.format", defaultValue: "\(current.week.contributedCount) of \(target) activities this week")).font(.subheadline).foregroundStyle(.secondary)
                }
                nextWeekThemePreview
            }
        }
    }

    @ViewBuilder
    private var nextWeekThemePreview: some View {
        let focus = current.upcomingFocus
        let differsFromCurrent = focus.themeKey != current.week.themeKey || focus.themeTitle != current.week.themeTitle || focus.themeNote != current.week.themeNote
        if focus.focusConfigured, differsFromCurrent,
           let title = GroupThemeCatalog.displayTitle(key: focus.themeKey, customTitle: focus.themeTitle) {
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text(String(localized: "group.theme.next_week", defaultValue: "Next week"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Label(title, systemImage: GroupThemeCatalog.definition(for: focus.themeKey)?.systemImage ?? "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(OutboundPalette.companion)
                if let detail = GroupThemeCatalog.displayDetail(key: focus.themeKey, customNote: focus.themeNote), !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var membersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "group.members", defaultValue: "MEMBERS")).socialSectionLabel()
                Spacer()
                if canInviteMembers { inviteMembersIconButton }
            }
            memberSummaryCard
        }
    }

    private func memberCheerMenu(_ member: GroupMemberDTO) -> some View {
        Menu {
            ForEach(["encouragement", "celebration", "support"], id: \.self) { preset in
                if let existing = existingCheer(to: member, preset: preset) {
                    Button(String(format: String(localized: "group.cheer.remove_format", defaultValue: "Remove %@"), cheerTitle(preset)), role: .destructive) {
                        Task {
                            if await groupStore.removeCheer(existing, from: current) != nil {
                                track(.groupCheerRemoved, [.selectionType: .string(preset)])
                            }
                        }
                    }
                } else {
                    Button(cheerTitle(preset)) {
                        Task {
                            if await groupStore.sendCheer(group: current, member: member, presetType: preset) {
                                track(.groupCheerSent, [.selectionType: .string(preset)])
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "heart").frame(width: 44, height: 44)
        }
        .accessibilityLabel(String(localized: "group.cheer", defaultValue: "Send a Cheer"))
    }

    private var pendingInvitationsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "group.invitations.pending", defaultValue: "Pending invitations"))
                .socialSectionLabel()
            ForEach(current.invitations) { invitation in
                OutboundCard {
                    HStack(spacing: 12) {
                        if let recipient = invitation.recipient {
                            SocialProfileAvatar(person: recipient, entrySource: "group_pending_invitation")
                            Text(recipient.displayName).font(.headline)
                        } else {
                            Image(systemName: "person.crop.circle.badge.clock")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text(String(localized: "group.invitation.pending_person", defaultValue: "Invited person"))
                                .font(.headline)
                        }
                        Spacer()
                        Text(invitation.status == "awaiting_approval" ? String(localized: "Waiting for membership approval", table: "GroupMembership") : String(localized: "group.invitation.status.pending", defaultValue: "Invited"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private var momentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "group.moments", defaultValue: "RECENT MOMENTS")).socialSectionLabel()
            OutboundCard {
                ForEach(current.recentMoments) { moment in
                    NavigationLink {
                        momentDetails(moment)
                    } label: {
                        HStack {
                            Image(systemName: moment.type == "cheer" ? "heart.fill" : moment.type == "completed_activity" ? "checkmark.group.fill" : "sparkles")
                                .foregroundStyle(OutboundPalette.companion)
                            Text(momentText(moment)).font(.subheadline).foregroundStyle(.primary)
                            Spacer()
                            Text(moment.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func momentDetails(_ moment: GroupMomentDTO) -> some View {
        ScrollView {
            OutboundCard {
                VStack(alignment: .leading, spacing: 16) {
                    Text(momentText(moment)).font(.title2.bold())
                    Text(current.name).font(.headline)
                    Text(moment.createdAt.formatted(date: .complete, time: .shortened))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if moment.type == "completed_activity", moment.id.hasPrefix("event:") {
                        GroupMomentResultsView(eventID: String(moment.id.dropFirst("event:".count)))
                    }
                    if moment.type == "cheer" {
                        Text(cheerTitle(moment.title ?? "encouragement")).font(.headline)
                        if let cheer = current.cheers.first(where: { "cheer:\($0.id)" == moment.id }),
                           let sender = current.members.first(where: { $0.user.id == cheer.senderUserId }),
                           let recipient = current.members.first(where: { $0.user.id == cheer.recipientUserId }) {
                            HStack {
                                Text(sender.user.displayName)
                                Image(systemName: "arrow.right")
                                Text(recipient.user.displayName)
                            }
                            .font(.subheadline)
                        }
                    } else if moment.type == "weekly_completion",
                              moment.id == "completion:\(current.week.id)",
                              let title = GroupThemeCatalog.displayTitle(key: current.week.themeKey, customTitle: current.week.themeTitle) {
                        Text(title).font(.headline)
                        if let note = current.week.themeNote, !note.isEmpty { Text(note) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(OutboundSpacing.screen)
        }
        .background(OutboundPalette.background)
        .navigationTitle(String(localized: "group.moment.details", defaultValue: "Moment details"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let type = ["cheer", "completed_activity", "weekly_completion"].contains(moment.type) ? moment.type : "other"
            track(.groupMomentOpened, [.entrySource: .string("group_detail"), .selectionType: .string(type)])
        }
    }

    private func upcomingActivitySummary(_ activity: GroupActivityEventDTO) -> String {
        var parts = [activity.startsAt.formatted(date: .abbreviated, time: .shortened)]
        if let locationName = activity.locationName, !locationName.isEmpty {
            parts.append(locationName)
        }
        parts.append(groupOccurrenceAttendanceSummary(activity))
        return parts.joined(separator: " · ")
    }

    private func memberStatus(_ member: GroupMemberDTO) -> String {
        if member.commitment?.skipped == true { return String(localized: "group.commitment.skipping", defaultValue: "Skipping this week") }
        if let target = member.commitment?.targetCount {
            return commitmentProgress(contributedCount: member.contributedCount, target: target, includesLabel: false)
        }
        return String(localized: "group.member.contributed", defaultValue: "Contributed \(member.contributedCount)")
    }
    private func commitmentProgress(contributedCount: Int, target: Int, includesLabel: Bool) -> String {
        let completedCount = min(contributedCount, target)
        let extraCount = max(0, contributedCount - target)
        if extraCount > 0 {
            return includesLabel
                ? String(localized: "group.commitment.progress.extra", defaultValue: "Your commitment: \(completedCount) of \(target) · \(extraCount) extra")
                : String(localized: "group.member.progress.extra", defaultValue: "\(completedCount) of \(target) · \(extraCount) extra")
        }
        return includesLabel
            ? String(localized: "group.commitment.progress", defaultValue: "Your commitment: \(completedCount) of \(target)")
            : String(localized: "group.member.progress", defaultValue: "\(completedCount) of \(target)")
    }
    private func activityTypeTitle(_ type: String) -> String {
        switch type {
        case "cycling": return String(localized: "group.activity.ride", defaultValue: "Ride")
        case "hiking": return String(localized: "group.activity.hike", defaultValue: "Hike")
        case "walking": return String(localized: "group.activity.walk", defaultValue: "Walk")
        case "swimming": return String(localized: "group.activity.swim", defaultValue: "Swim")
        default: return String(localized: "group.activity.run", defaultValue: "Run")
        }
    }
    private func activityTitle(_ activity: GroupActivitySummaryDTO) -> String {
        let title = activity.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? activityTypeTitle(activity.type) : title
    }
    private func activitySummary(_ activity: GroupActivitySummaryDTO) -> String {
        var parts = [activity.startedAt.formatted(date: .abbreviated, time: .shortened)]
        if let distance = activity.distanceM, distance > 0 {
            parts.append(measurementPreferences.unitSystem.distanceString(meters: distance, fractionDigits: 1))
        }
        if let elevation = activity.elevationM, elevation > 0 {
            parts.append(measurementPreferences.unitSystem.elevationString(meters: elevation))
        }
        if let duration = activity.durationSecs, duration > 0 {
            let hours = duration / 3_600
            let minutes = max(1, (duration % 3_600) / 60)
            parts.append(hours > 0
                ? String(localized: "group.activity.duration.hours_minutes", defaultValue: "\(hours) hr \(minutes) min")
                : String(localized: "group.activity.duration.minutes", defaultValue: "\(minutes) min"))
        }
        if let pace = activity.avgPace, pace > 0 {
            parts.append(pace.paceString(for: measurementPreferences.unitSystem))
        }
        if let heartRate = activity.avgHeartRate, heartRate > 0 {
            parts.append(String(localized: "group.activity.heart_rate", defaultValue: "\(heartRate) bpm"))
        }
        if let calories = activity.energyKilocalories, calories > 0 {
            parts.append(String(localized: "group.activity.calories", defaultValue: "\(calories) cal"))
        }
        return parts.joined(separator: " · ")
    }
    private func cheerTitle(_ preset: String) -> String {
        switch preset {
        case "celebration": return String(localized: "group.cheer.celebration", defaultValue: "Celebrate")
        case "support": return String(localized: "group.cheer.support", defaultValue: "Support")
        default: return String(localized: "group.cheer.encouragement", defaultValue: "Keep going")
        }
    }
    private func existingCheer(to member: GroupMemberDTO, preset: String) -> GroupCheerDTO? {
        guard let currentUserID = current.members.first(where: \.isCurrentUser)?.user.id else { return nil }
        return current.cheers.first { $0.senderUserId == currentUserID && $0.recipientUserId == member.user.id && $0.presetType == preset }
    }

    private func momentText(_ moment: GroupMomentDTO) -> String {
        switch moment.type {
        case "completed_activity": return moment.title ?? String(localized: "group.moment.activity_completed", defaultValue: "Activity completed")
        case "weekly_completion": return String(localized: "group.moment.completed", defaultValue: "Weekly theme completed")
        default: return String(localized: "group.moment.cheer", defaultValue: "A Cheer was sent")
        }
    }
    private func track(_ event: ProductEventName, _ properties: [ProductPropertyKey: AnalyticsValue]) { Task { await analyticsManager?.track(.init(event, properties: properties)) } }
}

struct GroupFocusEditor: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var groupStore: GroupStore
    let group: GroupDTO
    @State private var selectedThemeKey: String
    @State private var customTitle: String
    @State private var customNote: String
    @State private var personalTarget: Int
    @State private var apply = "now"
    @State private var hasCommitment: Bool
    @State private var isSaving = false

    init(group: GroupDTO) {
        self.group = group
        let ownCommitment = group.members.first(where: \.isCurrentUser)?.commitment
        _selectedThemeKey = State(initialValue: group.week.themeKey ?? "")
        _customTitle = State(initialValue: group.week.themeTitle ?? "")
        _customNote = State(initialValue: group.week.themeNote ?? "")
        _personalTarget = State(initialValue: ownCommitment?.targetCount ?? 3)
        _hasCommitment = State(initialValue: ownCommitment?.targetCount != nil && ownCommitment?.skipped != true)
    }

    private var current: GroupDTO { groupStore.groups.first(where: { $0.id == group.id }) ?? group }
    private var recommendations: [GroupThemeDefinition] { GroupThemeCatalog.recommendations(for: current) }
    private var recommendationIDs: Set<String> { Set(recommendations.map(\.id)) }

    var body: some View {
        Form {
            if group.role == "owner" {
                Section(String(localized: "group.theme.recommended", defaultValue: "Recommended for your Group")) {
                    ForEach(recommendations) { theme in
                        themeButton(theme)
                    }
                }
                Section(String(localized: "group.theme.browse", defaultValue: "More themes")) {
                    ForEach(GroupThemeCatalog.all.filter { !recommendationIDs.contains($0.id) }) { theme in
                        themeButton(theme)
                    }
                    Button {
                        selectedThemeKey = "custom"
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "pencil.line")
                                .frame(width: 28)
                                .foregroundStyle(OutboundPalette.companion)
                            Text(String(localized: "group.theme.custom.action", defaultValue: "Write your own"))
                                .foregroundStyle(.primary)
                            Spacer()
                            if selectedThemeKey == "custom" {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(OutboundPalette.companion)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                }
                if selectedThemeKey == "custom" {
                    Section(String(localized: "group.theme.custom.section", defaultValue: "Custom theme")) {
                        TextField(String(localized: "group.theme.custom.title", defaultValue: "Theme title"), text: $customTitle)
                            .outboundInputFocus($focusedInput, equals: "customTitle")
                            .submitLabel(.next)
                            .inputSubmissionAnalytics(.groups)
                            .onSubmit { focusedInput = "customNote" }
                            .onChange(of: customTitle) { _, value in customTitle = String(value.prefix(50)) }
                        TextField(String(localized: "group.theme.custom.note", defaultValue: "Supporting note · Optional"), text: $customNote, axis: .vertical)
                            .outboundInputFocus($focusedInput, equals: "customNote")
                            .lineLimit(2...4)
                            .onChange(of: customNote) { _, value in customNote = String(value.prefix(120)) }
                        if customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(String(localized: "group.theme.custom.required", defaultValue: "Add a short title before closing."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section { Picker(String(localized: "group.focus.apply", defaultValue: "Apply"), selection: $apply) { Text(String(localized: "group.apply.now", defaultValue: "Now")).tag("now"); Text(String(localized: "group.apply.next", defaultValue: "Next week")).tag("next_week") } }
            }
            if canEditCommitment {
                Section(String(localized: "group.commitment.mine", defaultValue: "My commitment")) {
                    Toggle(String(localized: "group.commitment.enable", defaultValue: "Set a personal commitment"), isOn: $hasCommitment)
                    if hasCommitment {
                        targetPresets(selection: $personalTarget)
                        Stepper(String(localized: "group.commitment.count", defaultValue: "\(personalTarget) activities"), value: $personalTarget, in: 1...100)
                    }
                    Text(String(localized: "group.commitment.optional", defaultValue: "This is optional and belongs only to you."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(group.role == "owner"
            ? String(localized: "group.weekly_theme", defaultValue: "Weekly Theme")
            : String(localized: "group.commitment.mine", defaultValue: "My commitment"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "group.focus.save", defaultValue: "Save")) {
                    Task { if await saveDraftIfNeeded() { dismiss() } }
                }
                .disabled(isSaving)
                .accessibilityIdentifier("group.focus.save")
            }
        }
        .interactiveDismissDisabled(hasUnsavedChanges || isSaving)
    }

    private func themeButton(_ theme: GroupThemeDefinition) -> some View {
        Button {
            selectedThemeKey = theme.id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: theme.systemImage)
                    .frame(width: 28)
                    .foregroundStyle(OutboundPalette.companion)
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(theme.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if selectedThemeKey == theme.id {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(OutboundPalette.companion)
                }
            }
            .frame(minHeight: 52)
        }
        .accessibilityIdentifier("group.theme.option.\(theme.id)")
    }

    private func targetPresets(selection: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "group.focus.suggestions", defaultValue: "Suggestions"))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                ForEach([2, 3, 4, 5], id: \.self) { value in
                    Button("\(value)") { selection.wrappedValue = value }
                        .buttonStyle(OutboundButtonStyle(.choice(isSelected: selection.wrappedValue == value)))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(String(localized: "group.focus.preset_accessibility", defaultValue: "\(value) activities"))
                }
            }
        }
    }

    private var canEditCommitment: Bool {
        if group.role == "owner", apply == "now", !selectedThemeKey.isEmpty { return true }
        return current.week.focusConfigured && ["theme", "personal_targets"].contains(current.week.focusMode)
    }

    private var hasUnsavedChanges: Bool {
        let originalCommitment = group.members.first(where: \.isCurrentUser)?.commitment
        let originalHasCommitment = originalCommitment?.targetCount != nil && originalCommitment?.skipped != true
        let normalizedTitle = selectedThemeKey == "custom" ? customTitle.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let trimmedNote = customNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNote = selectedThemeKey == "custom" && !trimmedNote.isEmpty ? trimmedNote : nil
        let validTheme = !selectedThemeKey.isEmpty && (selectedThemeKey != "custom" || !(normalizedTitle ?? "").isEmpty)
        let focusChanged = group.role == "owner" && validTheme && (
            selectedThemeKey != group.week.themeKey ||
            normalizedTitle != group.week.themeTitle ||
            normalizedNote != group.week.themeNote ||
            apply != "now"
        )
        let supportsCommitment = group.role == "owner" && apply == "now" && validTheme
            ? true
            : current.week.focusConfigured && ["theme", "personal_targets"].contains(current.week.focusMode)
        let commitmentChanged = supportsCommitment && (
            hasCommitment != originalHasCommitment ||
            (hasCommitment && personalTarget != originalCommitment?.targetCount)
        )
        return focusChanged || commitmentChanged
    }

    @MainActor
    private func saveDraftIfNeeded() async -> Bool {
        focusedInput = nil
        let draftThemeKey = selectedThemeKey
        let draftCustomTitle = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let draftCustomNote = customNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let draftPersonalTarget = personalTarget
        let draftApply = apply
        let draftHasCommitment = hasCommitment
        let originalCommitment = group.members.first(where: \.isCurrentUser)?.commitment
        let originalHasCommitment = originalCommitment?.targetCount != nil && originalCommitment?.skipped != true
        let normalizedTitle = draftThemeKey == "custom" ? draftCustomTitle : nil
        let normalizedNote = draftThemeKey == "custom" && !draftCustomNote.isEmpty ? draftCustomNote : nil
        let hasValidThemeDraft = !draftThemeKey.isEmpty && (draftThemeKey != "custom" || !draftCustomTitle.isEmpty)
        let focusChanged = group.role == "owner" && hasValidThemeDraft && (
            draftThemeKey != group.week.themeKey ||
            normalizedTitle != group.week.themeTitle ||
            normalizedNote != group.week.themeNote ||
            draftApply != "now"
        )
        let intendedCurrentSupportsCommitment = group.role == "owner" && draftApply == "now" && hasValidThemeDraft
            ? true
            : current.week.focusConfigured && ["theme", "personal_targets"].contains(current.week.focusMode)
        let commitmentChanged = intendedCurrentSupportsCommitment && (
            draftHasCommitment != originalHasCommitment ||
            (draftHasCommitment && draftPersonalTarget != originalCommitment?.targetCount)
        )
        guard focusChanged || commitmentChanged else { return true }
        guard !isSaving else { return false }
        if draftThemeKey == "custom", draftCustomTitle.isEmpty { return false }

        let groupSnapshot = current
        isSaving = true
        defer { isSaving = false }
        if focusChanged {
            guard await groupStore.updateFocus(group: groupSnapshot, themeKey: draftThemeKey, customTitle: normalizedTitle, customNote: normalizedNote, apply: draftApply) != nil else { return false }
            await analyticsManager?.track(.init(.groupThemeChanged, properties: [.selectionType: .string(draftThemeKey == "custom" ? "custom" : "curated"), .sourceType: .string(draftApply)]))
        }
        guard commitmentChanged else { return true }
        guard await groupStore.updateCommitment(group: groupSnapshot, targetCount: draftHasCommitment ? draftPersonalTarget : nil, skipped: false, clear: !draftHasCommitment) != nil else { return false }
        await analyticsManager?.track(.init(.groupTargetChanged, properties: [.selectionType: .string(draftHasCommitment ? "target" : "cleared"), .targetBucket: .string(ProductAnalyticsBucket.count(draftPersonalTarget)), .sourceType: .string("now")]))
        return true
    }
}

private struct CommunityNoticeComposer: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var groupStore: GroupStore
    let group: GroupDTO
    @State private var title = ""
    @State private var noticeBody = ""
    @State private var pinned = false

    var form: some View {
        Form {
            TextField(String(localized: "group.notice.title", defaultValue: "Title (optional)"), text: $title)
                .outboundInputFocus($focusedInput, equals: "title")
                .submitLabel(.next)
                .inputSubmissionAnalytics(.groups)
                .onSubmit { focusedInput = "noticeBody" }
            TextField(String(localized: "group.notice.body", defaultValue: "Write an update"), text: $noticeBody, axis: .vertical)
                .outboundInputFocus($focusedInput, equals: "noticeBody")
                .lineLimit(5...10)
            Toggle(String(localized: "group.notice.pin", defaultValue: "Pin this notice"), isOn: $pinned)
        }
    }

    var bodyView: some View {
        NavigationStack {
            form
                .navigationTitle(String(localized: "group.notice.publish", defaultValue: "Post an update"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "common.publish", defaultValue: "Publish")) {
                            Task {
                                guard !noticeBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                                focusedInput = nil
                                if await groupStore.publishNotice(group: group, title: title, body: noticeBody, pinned: pinned) != nil { dismiss() }
                            }
                        }
                        .disabled(noticeBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
    }

    var body: some View { bodyView }
}

struct GroupManagementView: View {
    @FocusState private var focusedInput: String?
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var groupStore: GroupStore
    @Environment(\.dismiss) private var dismiss
    let group: GroupDTO
    @State private var name: String
    @State private var city: String
    @State private var resetWeekday: Int
    @State private var timeZone: String
    @State private var calendarApply = "next_week"
    @State private var notificationMuted: Bool
    @State private var allowMembersToPlanActivities: Bool
    @State private var showsArchiveConfirmation = false
    @State private var savedName: String
    @State private var savedCity: String
    @State private var savedResetWeekday: Int
    @State private var savedTimeZone: String
    @State private var savedCalendarApply = "next_week"
    @State private var savedNotificationMuted: Bool
    @State private var savedAllowMembersToPlanActivities: Bool
    @State private var isSaving = false

    init(group: GroupDTO) {
        self.group = group
        _name = State(initialValue: group.name)
        _city = State(initialValue: group.city ?? "")
        _resetWeekday = State(initialValue: group.resetWeekday)
        _timeZone = State(initialValue: group.timeZone)
        _notificationMuted = State(initialValue: group.currentUserMuted)
        _allowMembersToPlanActivities = State(initialValue: group.memberActivityCreation)
        _savedName = State(initialValue: group.name)
        _savedCity = State(initialValue: group.city ?? "")
        _savedResetWeekday = State(initialValue: group.resetWeekday)
        _savedTimeZone = State(initialValue: group.timeZone)
        _savedNotificationMuted = State(initialValue: group.currentUserMuted)
        _savedAllowMembersToPlanActivities = State(initialValue: group.memberActivityCreation)
    }
    private var current: GroupDTO { groupStore.groups.first(where: { $0.id == group.id }) ?? group }

    var body: some View {
        Form {
            Section {
                if current.role == "owner" {
                    NavigationLink(String(localized: "group.weekly_theme", defaultValue: "Weekly Theme")) { GroupFocusEditor(group: current) }
                } else if current.week.focusConfigured && ["theme", "personal_targets"].contains(current.week.focusMode) {
                    NavigationLink(String(localized: "group.commitment.mine", defaultValue: "My commitment")) { GroupFocusEditor(group: current) }
                }
                Toggle(String(localized: "group.notifications.mute", defaultValue: "Mute optional notifications"), isOn: $notificationMuted)
            }

            if current.role == "owner" || current.role == "admin" {
                Section {
                    NavigationLink {
                        GroupMembershipSettingsView(group: current)
                    } label: {
                        Label(String(localized: "Membership and invitations", table: "GroupMembership"), systemImage: "person.badge.key")
                        if current.pendingRequestCount > 0 { Text(current.pendingRequestCount.formatted()).badge(current.pendingRequestCount) }
                    }
                    .accessibilityIdentifier("group.membership.settings")
                }
                Section(String(localized: "group.management.owner", defaultValue: "Owner controls")) {
                    TextField(String(localized: "group.create.name", defaultValue: "Name"), text: $name)
                        .outboundInputFocus($focusedInput, equals: "name")
                        .submitLabel(.next)
                        .inputSubmissionAnalytics(.groups)
                        .onSubmit { focusedInput = "city" }
                    TextField(String(localized: "group.base_location", defaultValue: "Base location"), text: $city)
                        .outboundInputFocus($focusedInput, equals: "city")
                        .submitLabel(.done)
                        .inputSubmissionAnalytics(.groups)
                        .onSubmit { focusedInput = nil }
                    Toggle(String(localized: "group.allow_members_plan_activities", defaultValue: "Allow Members to plan activities"), isOn: $allowMembersToPlanActivities)
                }
                Section(String(localized: "group.week.settings", defaultValue: "Group week")) {
                    Picker(String(localized: "group.reset_day", defaultValue: "Reset day"), selection: $resetWeekday) {
                        ForEach(1...7, id: \.self) { Text(isoWeekdayName($0)).tag($0) }
                    }
                    TextField(String(localized: "group.timezone", defaultValue: "Time zone"), text: $timeZone)
                        .outboundInputFocus($focusedInput, equals: "timeZone")
                        .submitLabel(.done)
                        .inputSubmissionAnalytics(.groups)
                        .onSubmit { focusedInput = nil }
                    Picker(String(localized: "group.focus.apply", defaultValue: "Apply"), selection: $calendarApply) {
                        Text(String(localized: "group.apply.now", defaultValue: "Now")).tag("now")
                        Text(String(localized: "group.apply.next", defaultValue: "Next week")).tag("next_week")
                    }
                }
                Section {
                    if current.lifecycle == "archived" {
                        Button(String(localized: "group.reactivate", defaultValue: "Reactivate Group")) {
                            Task { if await groupStore.reactivate(current) != nil { track(.groupReactivated, [.participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount))]) } }
                        }
                    } else {
                        Button(String(localized: "group.archive", defaultValue: "Archive Group"), role: .destructive) { showsArchiveConfirmation = true }
                    }
                }
            }
        }
        .navigationTitle(String(localized: "group.management", defaultValue: "Group settings"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "group.focus.save", defaultValue: "Save")) {
                    Task { await saveDraftIfNeeded() }
                }
                .disabled(isSaving || !hasUnsavedChanges)
            }
        }
        .outboundInputBoundary(isActive: !showsArchiveConfirmation)
        .confirmationDialog(String(localized: "Archive this Group?", table: "GroupMembership"), isPresented: $showsArchiveConfirmation, titleVisibility: .visible) {
            Button(String(localized: "group.archive", defaultValue: "Archive Group"), role: .destructive) {
                Task { if await groupStore.archive(current) { track(.groupArchived, [.participantCountBucket: .string(ProductAnalyticsBucket.count(current.memberCount))]) } }
            }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) { }
        } message: {
            Text(String(localized: "Archiving stops new invitations, updates, and activities. You can reactivate this Group later.", table: "GroupMembership"))
        }
        .interactiveDismissDisabled(hasUnsavedChanges || isSaving)
    }

    private var hasUnsavedChanges: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines) != savedName ||
            city.trimmingCharacters(in: .whitespacesAndNewlines) != savedCity ||
            resetWeekday != savedResetWeekday ||
            timeZone.trimmingCharacters(in: .whitespacesAndNewlines) != savedTimeZone ||
            calendarApply != savedCalendarApply ||
            notificationMuted != savedNotificationMuted
            || allowMembersToPlanActivities != savedAllowMembersToPlanActivities
    }

    @MainActor
    private func saveDraftIfNeeded() async {
        focusedInput = nil
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCity = city.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTimeZone = timeZone.trimmingCharacters(in: .whitespacesAndNewlines)
        let draftResetWeekday = resetWeekday
        let draftCalendarApply = calendarApply
        let draftNotificationMuted = notificationMuted
        let draftAllowMembersToPlanActivities = allowMembersToPlanActivities
        let nameChanged = trimmedName != savedName
        let cityChanged = trimmedCity != savedCity
        let calendarChanged = draftResetWeekday != savedResetWeekday || trimmedTimeZone != savedTimeZone || draftCalendarApply != savedCalendarApply
        let notificationsChanged = draftNotificationMuted != savedNotificationMuted
        let memberActivityCreationChanged = draftAllowMembersToPlanActivities != savedAllowMembersToPlanActivities
        guard nameChanged || cityChanged || calendarChanged || notificationsChanged || memberActivityCreationChanged, !isSaving else { return }

        let groupSnapshot = current
        isSaving = true
        defer { isSaving = false }
        if nameChanged || cityChanged || memberActivityCreationChanged {
            let detailsUpdated = await groupStore.updateDetails(group: groupSnapshot, name: nameChanged ? trimmedName : nil, city: cityChanged ? .some(trimmedCity) : nil, memberActivityCreation: memberActivityCreationChanged ? draftAllowMembersToPlanActivities : nil)
            if detailsUpdated != nil {
                if cityChanged {
                    savedCity = trimmedCity
                    await analyticsManager?.track(.init(.groupLocationChanged))
                }
                if nameChanged {
                    savedName = trimmedName
                    await analyticsManager?.track(.init(.groupNameChanged))
                }
                if memberActivityCreationChanged {
                    savedAllowMembersToPlanActivities = draftAllowMembersToPlanActivities
                }
            }
            if memberActivityCreationChanged {
                await analyticsManager?.track(.init(.groupMembershipPolicyChanged, properties: [.sourceType: .string("group_settings"), .selectionType: .string(draftAllowMembersToPlanActivities ? "enabled" : "disabled"), .changeType: .string("member_activity_creation"), .result: .string(detailsUpdated == nil ? "failure" : "success")]))
            }
        }
        if calendarChanged, await groupStore.updateCalendar(group: groupSnapshot, resetWeekday: draftResetWeekday, timeZone: trimmedTimeZone, apply: draftCalendarApply) != nil {
            savedResetWeekday = draftResetWeekday
            savedTimeZone = trimmedTimeZone
            savedCalendarApply = draftCalendarApply
            await analyticsManager?.track(.init(.groupCalendarChanged, properties: [.sourceType: .string(draftCalendarApply)]))
        }
        if notificationsChanged, await groupStore.setMuted(groupSnapshot, muted: draftNotificationMuted) {
            savedNotificationMuted = draftNotificationMuted
            await analyticsManager?.track(.init(.groupNotificationsChanged, properties: [.selectionType: .string(draftNotificationMuted ? "muted" : "unmuted")]))
        }
    }

    private func isoWeekdayName(_ isoWeekday: Int) -> String {
        Calendar.current.weekdaySymbols[isoWeekday % 7]
    }
    private func track(_ event: ProductEventName, _ properties: [ProductPropertyKey: AnalyticsValue]) { Task { await analyticsManager?.track(.init(event, properties: properties)) } }
}

private struct GroupInviteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var groupStore: GroupStore
    @EnvironmentObject private var socialStore: TogetherStore
    let group: GroupDTO
    var entrySource = "group_settings"
    @State private var selected: Set<String> = []
    @State private var isSending = false
    private var eligible: [SocialConnectionDTO] {
        let existing = Set(group.members.map { $0.user.id })
        let pending = Set(group.invitations.compactMap { $0.recipient?.id })
        return socialStore.connections.filter {
            $0.status == "accepted" && !existing.contains($0.person.id) && !pending.contains($0.person.id)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if group.canShareInvitationLink {
                    Section {
                        NavigationLink {
                            SocialInvitationQRCodeView(subject: group.name, source: "group") {
                                await groupStore.createInviteLink(for: group)
                            }
                        } label: {
                            Label(String(localized: "Show QR code", table: "SocialInvitationQR"), systemImage: "qrcode")
                        }
                        .accessibilityIdentifier("group.invite.qr")
                    }
                }
                ForEach(eligible) { connection in
                    SocialProfileSelectionRow(person: connection.person, entrySource: "member_invite_picker", isEnabled: selected.contains(connection.person.id) || selected.count < max(0, group.memberLimit - group.memberCount - group.invitations.count)) {
                        if selected.contains(connection.person.id) {
                            selected.remove(connection.person.id)
                        } else {
                            selected.insert(connection.person.id)
                        }
                    } label: {
                        HStack {
                            Text(connection.person.displayName).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: selected.contains(connection.person.id) ? "checkmark.circle.fill" : "circle")
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityIdentifier("group.invite.connection.\(connection.person.id)")
                    .accessibilityValue(selected.contains(connection.person.id)
                        ? String(localized: "group.connection.selected", defaultValue: "Selected")
                        : String(localized: "group.connection.unselected", defaultValue: "Not selected"))

                }
                if eligible.isEmpty {
                    Text(String(localized: "group.invite.empty.title", defaultValue: "No connections to invite"))
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(String(localized: "group.invite.more", defaultValue: "Invite connections"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close", defaultValue: "Close")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "group.invitation.send", defaultValue: "Send")) {
                        Task {
                            isSending = true
                            if let outcome = await groupStore.invite(Array(selected), to: group) {
                                await analyticsManager?.track(.init(.groupInvitationSent, properties: [.entrySource: .string(entrySource), .participantCountBucket: .string(ProductAnalyticsBucket.count(outcome.sentCount)), .result: .string(outcome.rejectedCount == 0 ? "success" : "partial_failure")]))
                                dismiss()
                            }
                            isSending = false
                        }
                    }
                    .disabled(selected.isEmpty || isSending)
                    .accessibilityIdentifier("group.invite.send")
                }
            }
            .task { await socialStore.loadRemainingConnections() }
        }
    }
}

struct GroupCompletionCelebrationView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let group: GroupDTO
    let onDismiss: () -> Void
    var body: some View {
        ZStack {
            OutboundPalette.background.ignoresSafeArea()
            VStack(spacing: 20) {
                if reduceMotion {
                    Image(systemName: "sparkles")
                        .font(.system(size: 58))
                        .foregroundStyle(OutboundPalette.companion)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 58))
                        .foregroundStyle(OutboundPalette.companion)
                        .symbolEffect(.bounce, options: .repeat(2))
                }
                Text(String(localized: "group.celebration.title", defaultValue: "Your Group completed the week"))
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                Text(group.name).font(.title3).foregroundStyle(.secondary)
                Button(String(localized: "group.celebration.continue", defaultValue: "Keep it going"), action: onDismiss)
                    .buttonStyle(OutboundButtonStyle(.primary))
                    .frame(minHeight: 44)
            }
            .padding(32)
        }
    }
}
