import SwiftUI

struct SocialProfileLink<Label: View>: View {
    @Environment(\.socialDestinationAction) private var destinationAction
    @State private var presentedProfile: SharedAppDestination?
    @State private var leavesSourceAfterProfile = false
    @Environment(\.dismiss) private var dismissSource
    private let person: TogetherPersonDTO
    private let username: String?
    private let connection: SocialConnectionDTO?
    private let entrySource: String
    private let label: Label

    init(
        person: TogetherPersonDTO,
        username: String? = nil,
        connection: SocialConnectionDTO? = nil,
        entrySource: String,
        @ViewBuilder label: () -> Label
    ) {
        self.person = person
        self.username = username
        self.connection = connection
        self.entrySource = entrySource
        self.label = label()
    }

    init(
        person: SocialPersonDTO,
        connection: SocialConnectionDTO? = nil,
        entrySource: String,
        @ViewBuilder label: () -> Label
    ) {
        self.init(
            person: TogetherPersonDTO(
                id: person.id,
                displayName: person.displayName,
                avatarUrl: person.avatarUrl
            ),
            username: person.username,
            connection: connection,
            entrySource: entrySource,
            label: label
        )
    }

    var body: some View {
        Button {
            let destination = SharedAppDestination.runnerProfile(
                person,
                username: username,
                connection: connection,
                entrySource: entrySource
            )
            if let destinationAction { destinationAction(destination) }
            else { presentedProfile = destination }
        } label: {
            label.outboundTapTarget()
        }
        .buttonStyle(.plain)
        .fullScreenCover(item: $presentedProfile, onDismiss: {
            if leavesSourceAfterProfile {
                leavesSourceAfterProfile = false
                dismissSource()
            }
        }) { destination in
            SocialProfilePresentation(initialDestination: destination) {
                leavesSourceAfterProfile = true
                presentedProfile = nil
            }
        }
    }
}

/// Standalone avatar action. Row-wide profile buttons reuse SocialAvatar as their label content.
struct SocialProfileAvatar: View {
    let person: TogetherPersonDTO
    let entrySource: String
    var username: String? = nil
    var connection: SocialConnectionDTO? = nil
    var size: CGFloat = 40
    var onOpenProfile: ((TogetherPersonDTO) -> Void)? = nil

    init(person: TogetherPersonDTO, entrySource: String, size: CGFloat = 40, onOpenProfile: ((TogetherPersonDTO) -> Void)? = nil) {
        self.person = person
        self.entrySource = entrySource
        self.size = size
        self.onOpenProfile = onOpenProfile
    }

    init(person: GroupPersonDTO, entrySource: String, size: CGFloat = 40, onOpenProfile: ((TogetherPersonDTO) -> Void)? = nil) {
        self.init(person: TogetherPersonDTO(id: person.id, displayName: person.displayName, avatarUrl: person.avatarUrl),
                  entrySource: entrySource, size: size, onOpenProfile: onOpenProfile)
    }

    init(person: SocialPersonDTO, connection: SocialConnectionDTO? = nil, entrySource: String, size: CGFloat = 40) {
        self.person = TogetherPersonDTO(id: person.id, displayName: person.displayName, avatarUrl: person.avatarUrl)
        self.username = person.username
        self.connection = connection
        self.entrySource = entrySource
        self.size = size
    }

    var body: some View {
        if !person.hasProfileIdentity {
            avatar
        } else if let onOpenProfile {
            Button { onOpenProfile(person) } label: {
                profileLabel
            }
            .buttonStyle(.plain)
        } else {
            SocialProfileLink(person: person, username: username, connection: connection, entrySource: entrySource) {
                profileLabel
            }
        }
    }

    private var avatar: some View {
        SocialAvatar(name: person.displayName, avatarURL: person.avatarUrl, size: size)
    }

    private var profileLabel: some View {
        avatar
            .outboundTapTarget()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: String(localized: "social.profile.view_person", defaultValue: "View %@'s profile"), person.displayName))
    }
}

struct SocialProfileDestination: View {
    @EnvironmentObject private var socialStore: TogetherStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager

    let person: TogetherPersonDTO
    let username: String?
    let connection: SocialConnectionDTO?
    private var resolvedConnection: SocialConnectionDTO? {
        socialStore.profileConnection(personID: person.id)
    }
    let entrySource: String
    @State private var hasTrackedOpen = false
    @State private var isRemovingConnection = false
    @State private var toastMessage: String?

    var body: some View {
        SocialPersonProfileView(person: person, username: username)
            .safeAreaInset(edge: .bottom) {
                if resolvedConnection?.status == "pending", resolvedConnection?.direction == "incoming" {
                    HStack(spacing: OutboundSpacing.compact) {
                        Button("Decline", role: .destructive) {
                            Task { await removeConnection() }
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                        .frame(maxWidth: .infinity)
                        .disabled(isRemovingConnection)

                        Button("Accept") {
                            Task { await acceptConnection() }
                        }
                        .buttonStyle(OutboundButtonStyle(.primary))
                        .frame(maxWidth: .infinity)
                        .disabled(isRemovingConnection)
                    }
                    .padding(.horizontal, OutboundSpacing.screen)
                    .padding(.vertical, OutboundSpacing.compact)
                    .background(.bar)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let profile = socialStore.profilesByID[person.id], !socialStore.isOwnProfile(personID: person.id) {
                    if resolvedConnection == nil {
                        Button("Connect") {
                            Task { await requestConnection(profile.person) }
                        }
                        .buttonStyle(OutboundButtonStyle(.primary))
                        .disabled(isRemovingConnection)
                        .padding(.horizontal, OutboundSpacing.screen)
                        .padding(.vertical, OutboundSpacing.compact)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                    } else if resolvedConnection?.status == "pending", resolvedConnection?.direction == "outgoing" {
                        Text("Sent")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, OutboundSpacing.compact)
                            .frame(maxWidth: .infinity)
                            .background(.bar)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let connection = resolvedConnection, ["accepted", "connected"].contains(connection.status) {
                    ConnectedProfileActions(personID: person.id, connection: connection) { dismiss() }
                }
            }
        .overlay(alignment: .top) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.subheadline.weight(.semibold))
                    .padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .task(id: toastMessage) {
            guard toastMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(2.2)) } catch { return }
            toastMessage = nil
        }
        .onAppear {
            guard !hasTrackedOpen else { return }
            hasTrackedOpen = true
            Task {
                await analyticsManager?.track(.init(.socialProfileOpened, properties: [
                    .entrySource: .string(entrySource),
                ]))
            }
        }
    }

    private func requestConnection(_ person: SocialPersonDTO) async {
        guard !isRemovingConnection else { return }
        isRemovingConnection = true
        defer { isRemovingConnection = false }
        let result = await socialStore.requestConnection(to: SocialPersonSearchResultDTO(
            id: person.id, username: person.username, displayName: person.displayName,
            avatarUrl: person.avatarUrl, relationship: person.relationship))
        toastMessage = result
            ? String(localized: "Connection request sent")
            : String(localized: "Could not send the connection request. Try again.")
        await analyticsManager?.track(.init(.featureExposed, properties: [
            .feature: .string("profile_connection_request"),
            .result: .string(result ? "success" : "failure"),
        ]))
    }

    private func removeConnection() async {
        guard let connection = resolvedConnection, !isRemovingConnection else { return }
        isRemovingConnection = true
        defer { isRemovingConnection = false }
        if await socialStore.removeConnection(connection) {
            dismiss()
        } else {
            toastMessage = String(localized: "social.profile.action.failed", defaultValue: "Could not complete the action. Try again.")
        }
    }

    private func acceptConnection() async {
        guard let connection = resolvedConnection, !isRemovingConnection else { return }
        isRemovingConnection = true
        defer { isRemovingConnection = false }
        if !(await socialStore.acceptConnection(connection)) {
            toastMessage = String(localized: "social.profile.action.failed", defaultValue: "Could not complete the action. Try again.")
        }
    }
}

struct ConnectionLinkProfileDestination: View {
    @EnvironmentObject private var socialStore: TogetherStore
    @Environment(\.analyticsManager) private var analyticsManager
    @Environment(\.dismiss) private var dismiss

    let preview: ConnectionLinkProfilePreview
    @State private var relationship: SocialRelationshipDTO?
    @State private var isMutating = false
    @State private var toastMessage: String?
    @State private var toastIsError = false

    init(preview: ConnectionLinkProfilePreview) {
        self.preview = preview
        _relationship = State(initialValue: preview.person.relationship)
    }

    private var person: TogetherPersonDTO {
        TogetherPersonDTO(
            id: preview.person.id,
            displayName: preview.person.displayName,
            avatarUrl: preview.person.avatarUrl
        )
    }

    private var connection: SocialConnectionDTO? {
        guard let relationship else { return nil }
        return SocialConnectionDTO(
            id: relationship.id,
            status: relationship.status,
            direction: relationship.direction,
            person: SocialPersonDTO(
                id: preview.person.id,
                username: preview.person.username,
                displayName: preview.person.displayName,
                avatarUrl: preview.person.avatarUrl
            )
        )
    }

    var body: some View {
        SocialPersonProfileView(person: person, username: preview.person.username)
            .safeAreaInset(edge: .bottom) {
                if !preview.isSelf {
                    relationshipAction
                        .padding(.horizontal, OutboundSpacing.screen)
                        .padding(.vertical, OutboundSpacing.compact)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    Label(
                        toastMessage,
                        systemImage: toastIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
                    )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(toastIsError ? Color.red : Color.green)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
                        .padding(.top, 8)
                }
            }
            .task {
                await analyticsManager?.track(.init(.socialProfileOpened, properties: [
                    .entrySource: .string("connection_qr_code"),
                ]))
            }
            .task(id: toastMessage) {
                guard toastMessage != nil else { return }
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { return }
                toastMessage = nil
            }
    }

    @ViewBuilder
    private var relationshipAction: some View {
        switch (relationship?.status, relationship?.direction) {
        case ("accepted", _), ("connected", _):
            if let connection {
                ConnectedProfileActions(personID: person.id, connection: connection) { relationship = nil }
            }
        case ("pending", "outgoing"):
            Text("Sent")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        case ("pending", "incoming"):
            HStack(spacing: OutboundSpacing.compact) {
                Button("Decline", role: .destructive) { removeConnection() }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .frame(maxWidth: .infinity)
                    .disabled(isMutating)
                Button("Accept") { acceptConnection() }
                    .buttonStyle(OutboundButtonStyle(.primary))
                    .frame(maxWidth: .infinity)
                    .disabled(isMutating)
            }
        default:
            Button("Connect") { requestConnection() }
                .buttonStyle(OutboundButtonStyle(.primary))
                .disabled(isMutating)
        }
    }

    private func requestConnection() {
        guard !isMutating else { return }
        isMutating = true
        Task {
            let response = await socialStore.requestConnection(linkCode: preview.code)
            isMutating = false
            if let response {
                relationship = response.relationship
                toastIsError = false
                toastMessage = String(localized: "Connection request sent")
            } else {
                toastIsError = true
                toastMessage = String(localized: "Could not send the connection request. Try again.")
            }
            await analyticsManager?.track(.init(.connectionQRCodeRequestResult, properties: [
                .result: .string(response.map { analyticsResult($0.result) } ?? "failure"),
            ]))
        }
    }

    private func removeConnection() {
        guard !isMutating, let connection else { return }
        isMutating = true
        Task {
            let succeeded = await socialStore.removeConnection(connection)
            isMutating = false
            if succeeded {
                relationship = nil
            }
        }
    }

    private func acceptConnection() {
        guard !isMutating, let connection else { return }
        isMutating = true
        Task {
            let succeeded = await socialStore.acceptConnection(connection)
            isMutating = false
            if succeeded {
                relationship = SocialRelationshipDTO(id: connection.id, status: "accepted", direction: "incoming")
            }
        }
    }

    private func analyticsResult(_ result: String) -> String {
        switch result {
        case "requested", "already_pending", "incoming_pending", "already_connected", "self": result
        default: "unknown"
        }
    }
}

/// Shared by ordinary and QR profiles so connection safety actions stay visible.
private struct ConnectedProfileActions: View {
    @EnvironmentObject private var socialStore: TogetherStore
    @Environment(\.analyticsManager) private var analyticsManager
    let personID: String
    let connection: SocialConnectionDTO
    let onDisconnected: () -> Void
    @State private var confirmsDisconnect = false
    @State private var showsReportReasons = false
    @State private var isProcessing = false
    @State private var toast: String?

    var body: some View {
        HStack {
            Button(String(localized: "social.profile.disconnect", defaultValue: "Disconnect"), role: .destructive) {
                confirmsDisconnect = true
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
            Spacer()
            Button(String(localized: "social.profile.report", defaultValue: "Report"), role: .destructive) {
                showsReportReasons = true
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
        }
        .disabled(isProcessing)
        .padding(.horizontal, OutboundSpacing.screen)
        .padding(.vertical, OutboundSpacing.compact)
        .background(.bar)
        .alert("Remove connection?", isPresented: $confirmsDisconnect) {
            Button(String(localized: "social.profile.disconnect", defaultValue: "Disconnect"), role: .destructive) {
                isProcessing = true
                Task {
                    let success = await socialStore.removeConnection(connection)
                    await analyticsManager?.track(.init(.socialConnectionRemoved, properties: [.result: .string(success ? "success" : "failure")]))
                    isProcessing = false
                    if success { onDisconnected() }
                    else { toast = String(localized: "social.profile.action.failed", defaultValue: "Could not complete the action. Try again.") }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Are you sure you want to remove \(connection.person.displayName) from your connections?")
        }
        .confirmationDialog(String(localized: "social.profile.report.reason", defaultValue: "Why are you reporting this person?"), isPresented: $showsReportReasons, titleVisibility: .visible) {
            ForEach(SocialPostReportReason.allCases) { reason in
                Button(reason.localizedLabel, role: .destructive) {
                    isProcessing = true
                    Task {
                        let success = await socialStore.reportPerson(id: personID, reason: reason.rawValue)
                        await analyticsManager?.track(.init(.socialContentReported, properties: [.result: .string(success ? "success" : "failure")]))
                        isProcessing = false
                        toast = success
                            ? String(localized: "social.profile.report.sent", defaultValue: "Report submitted")
                            : String(localized: "social.profile.action.failed", defaultValue: "Could not complete the action. Try again.")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(String(localized: "social.report.confirmation", defaultValue: "Select a reason to confirm your private report."))
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).font(.subheadline).padding(12).background(.regularMaterial, in: Capsule()).offset(y: -55)
            }
        }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            toast = nil
        }
    }
}

private struct SocialDestinationActionKey: EnvironmentKey {
    static let defaultValue: ((SharedAppDestination) -> Void)? = nil
}

extension EnvironmentValues {
    var socialDestinationAction: ((SharedAppDestination) -> Void)? {
        get { self[SocialDestinationActionKey.self] }
        set { self[SocialDestinationActionKey.self] = newValue }
    }
}

extension TogetherPersonDTO {
    var hasProfileIdentity: Bool {
        isGuest != true && !id.hasPrefix("guest:")
            && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !["system", "current-user"].contains(id)
    }
}

/// A profile opened from a sheet keeps that sheet and its draft mounted below it.
/// Nested activity/profile destinations share this owner; app launch commands still use the root store.
private struct SocialProfilePresentation: View {
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @Environment(\.dismiss) private var dismiss
    @State private var destinations: [SharedAppDestination]
    let onRootHandoff: () -> Void

    init(initialDestination: SharedAppDestination, onRootHandoff: @escaping () -> Void) {
        self.onRootHandoff = onRootHandoff
        _destinations = State(initialValue: [initialDestination])
    }

    var body: some View {
        NavigationStack {
            if let destination = destinations.last {
                SharedAppDestinationContent(destination: destination)
                    .id(destination.id)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                if destinations.count > 1 { destinations.removeLast() }
                                else { dismiss() }
                            } label: {
                                Label(String(localized: "Back"), systemImage: "chevron.left")
                            }
                        }
                    }
            }
        }
        .environment(\.socialDestinationAction, { destinations.append($0) })
        .onChange(of: appNavigationStore.pendingActivityEvent?.id) { _, value in
            if value != nil { destinations.removeAll(); onRootHandoff() }
        }
        .onChange(of: appNavigationStore.pendingLiveCheerPresentation) { _, value in
            if value != nil { destinations.removeAll(); onRootHandoff() }
        }
    }
}

struct SharedAppDestinationContent: View {
    let destination: SharedAppDestination
    var body: some View {
        switch destination {
        case .weeklyStreakProgress: RunnerProgressView(entrySource: "today")
        case .savedActivity(let activity): ActivityDetailView(activity: activity)
        case .socialActivity(let post): SocialActivityDetailView(post: post)
        case .plannedActivity(let event, let source): ActivityEventDetailView(run: event, entrySource: source).id(event.id)
        case .runnerProfile(let person, let username, let connection, let source):
            SocialProfileDestination(person: person, username: username, connection: connection, entrySource: source)
        }
    }
}

/// Keep selection and profile as sibling controls, including when selection is unavailable.
struct SocialProfileSelectionRow<Label: View>: View {
    let person: SocialPersonDTO
    let entrySource: String
    var isEnabled = true
    var selectionAccessibility: (identifier: String, value: String)? = nil
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        HStack(spacing: OutboundSpacing.compact) {
            SocialProfileAvatar(person: person, entrySource: entrySource)
                .environment(\.socialDestinationAction, nil)
            Button(action: action) {
                label().frame(maxWidth: .infinity).outboundTapTarget()
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .accessibilityIdentifier(selectionAccessibility?.identifier ?? "", isEnabled: selectionAccessibility != nil)
            .accessibilityValue(selectionAccessibility?.value ?? "", isEnabled: selectionAccessibility != nil)
        }
    }
}
