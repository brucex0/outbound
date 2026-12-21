import CryptoKit
import ImageIO
import MapKit
import OSLog
import SwiftUI
import UIKit

struct SocialHomeView: View {
    private static let feedPageSize = 12
    let isSelected: Bool

    init(isSelected: Bool = true) {
        self.isSelected = isSelected
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var groupStore: GroupStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @EnvironmentObject private var recognitionStore: RecognitionStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore
    @EnvironmentObject private var pushNotifications: PushNotificationCoordinator
    @EnvironmentObject private var healthImportStore: HealthImportStore
    @State private var selectedCommentPost: TogetherPostDTO?
    @State private var selectedCheersPost: TogetherPostDTO?
    @State private var selectedFeatureTab: SocialFeatureTab = .feed
    @State private var visitedFeatureTabs: Set<SocialFeatureTab> = [.feed]
    @State private var hasLoadedHomeModules = false
    @State private var hasInitializedFeatureTab = false
    @State private var hasInteractedWithFeatureTabs = false
    @State private var exposedBadgeSignatures: Set<String> = []
    @State private var routeImportRequestID = 0
    @State private var isCreateActivityEventPresented = false
    @State private var isGroupCreationPresented = false
    @State private var showsNotifications = false
    @State private var showsConnections = false
    @State private var showsAddConnectionSheet = false
    @State private var showsActivityDiscovery = false
    @State private var toastMessage: String?
    @State private var postPendingReport: TogetherPostDTO?
    @State private var postPendingBlock: TogetherPostDTO?
    @State private var postPendingDeletion: TogetherPostDTO?
    @State private var postPendingMapVisibility: TogetherPostDTO?
    @State private var hasTrackedActiveNowExposure = false
    @State private var hasTrackedUpcomingExposure = false
    @State private var hasTrackedFirstFeedCard = false
    @State private var hasTrackedNotificationPromptExposure = false
    @State private var upcomingTime = Date.now
    @AppStorage("social.skipPostDeletionConfirmation") private var skipsPostDeletionConfirmation = false
    @StateObject private var liveCheerStore = LiveCheerStore()

    private var shouldShowConnectionPrompt: Bool {
        socialStore.hasLoadedConnections
            && acceptedConnections.isEmpty
    }

    private var acceptedConnections: [SocialConnectionDTO] {
        socialStore.connections
            .filter { $0.status == "accepted" }
            .sorted(by: SocialConnectionDTO.previewOrder)
    }

    private var activeConnections: [SocialConnectionDTO] {
        acceptedConnections.filter { $0.isInActiveWorkout == true }
    }

    private var incomingConnectionRequestCount: Int {
        socialStore.connections.filter { $0.status == "pending" && $0.direction == "incoming" }.count
    }

    private var tabBadges: [SocialFeatureTab: SocialTabBadge] {
        var badges: [SocialFeatureTab: SocialTabBadge] = [:]
        if socialStore.hasUnseenFeedPosts { badges[.feed] = .dot }
        if incomingConnectionRequestCount > 0 { badges[.people] = .count(incomingConnectionRequestCount) }
        let groupAttention = groupStore.invitations.filter { $0.status == "pending" }.count + groupStore.groups.reduce(0) { $0 + $1.unreadNoticeCount + $1.pendingRequestCount } + socialStore.discoverableGroups.reduce(0) { $0 + ($1.membershipRole == nil && $1.contextLabel == "pending" ? 1 : 0) }
        if groupAttention > 0 { badges[.groups] = .count(groupAttention) }
        return badges
    }

    // Render the existing Group mark once. A new image on every body update
    // would turn an unchanged menu into a different value snapshot.
    @MainActor private static let createGroupMenuImage: UIImage? = {
        let renderer = ImageRenderer(content: GroupMark()
            .foregroundStyle(.black)
            .frame(width: 18, height: 18))
        renderer.scale = 3
        return renderer.uiImage?.withRenderingMode(.alwaysTemplate)
    }()

    private var createMenuItems: [StableLaunchMenuItem] {
        [
            .init(id: "plan", title: String(localized: "social.create.plan", defaultValue: "Plan an activity"), symbol: "calendar.badge.plus"),
            .init(id: "person", title: String(localized: "social.create.person", defaultValue: "Add connection"), symbol: "person.badge.plus"),
            .init(id: "group", title: String(localized: "social.create.group", defaultValue: "Create Group"), image: Self.createGroupMenuImage),
            .init(id: "route", title: String(localized: "social.create.route", defaultValue: "Import a route"), symbol: "square.and.arrow.down"),
        ]
    }

    private func performCreateAction(_ action: String) {
        // StableActionMenu dispatches after the UIKit action turn, before these
        // state changes ask SwiftUI to present a sheet or destination.
        switch action {
        case "plan":
            isCreateActivityEventPresented = true
            trackUpcomingInteraction("plan")
        case "person": openAddConnection(entrySource: "social_create_menu")
        case "group":
            isGroupCreationPresented = true
        case "route":
            selectFeatureTab(.routes, entrySource: "create_menu")
            routeImportRequestID += 1
        default: break
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                SocialFeatureTabBar(
                    selection: selectedFeatureTab,
                    badges: tabBadges,
                    onSelect: { selectFeatureTab($0) }
                )
                if isSelected, pushNotifications.hasResolvedAuthorization, !pushNotifications.notificationsEnabled {
                    notificationPermissionPrompt
                }
                socialTabContent
            }
            .modifier(SocialEventClock(events: socialStore.state.upcomingRuns,
                isVisible: isSelected && selectedFeatureTab == .feed && !showsActivityDiscovery, now: $upcomingTime))
            .outboundInputBoundary(isActive: !showsNotifications && !showsConnections && !showsAddConnectionSheet && !isGroupCreationPresented && !isCreateActivityEventPresented && selectedCommentPost == nil && selectedCheersPost == nil && postPendingReport == nil && postPendingBlock == nil && postPendingDeletion == nil)
            .background(OutboundPalette.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ConnectionsButton()
                    GlobalConditionsButton()

                    StableActionMenu(
                        accessibilityLabel: String(localized: "social.create.menu", defaultValue: "Create or add"),
                        items: createMenuItems,
                        onAction: performCreateAction
                    ) {
                        Image(systemName: "plus.circle")
                    }

                    Button {
                        showsNotifications = true
                        trackSocialInboxOpened(entrySource: "social")
                    } label: {
                        NotificationCenterIcon(count: notificationCenterBadgeCount)
                    }
                    .accessibilityLabel(String(localized: "app.notifications.destination", defaultValue: "Notification Center"))
                    .accessibilityValue(notificationCenterAccessibilityValue(count: notificationCenterBadgeCount))
                }
            }
            .task {
                guard !hasLoadedHomeModules else { return }
                async let liveCheers: Void = liveCheerStore.refreshSessions()
                async let connectionsRefresh: Void = socialStore.refreshConnections()
                async let notificationsRefresh: Void = socialStore.refreshNotifications()
                async let groupRefresh: Void = groupStore.refresh()
                async let groupInvitations: Void = groupStore.refreshInvitations()
                _ = await (connectionsRefresh, notificationsRefresh, groupRefresh, groupInvitations, liveCheers)
                guard !Task.isCancelled else { return }
                hasLoadedHomeModules = true
            }
            .task(id: isSelected && scenePhase == .active) {
                guard isSelected, scenePhase == .active else { return }
                // Social stays mounted across tabs; refresh when selected and while visible.
                while !Task.isCancelled {
                    async let connections: Void = socialStore.refreshConnections(retainingLoadedPages: true)
                    async let live: Void = liveCheerStore.refreshSessions()
                    _ = await (connections, live)
                    guard !Task.isCancelled else { return }
                    if selectedFeatureTab == .feed { trackActiveNowExposureIfNeeded() }
                    do {
                        try await Task.sleep(for: .seconds(30))
                    } catch {
                        return
                    }
                }
            }
            .task(id: isSelected && scenePhase == .active) {
                guard isSelected, scenePhase == .active else { return }
                await socialStore.refresh()
            }
            .onChange(of: socialStore.hasLoadedConnections, initial: true) { _, loaded in
                guard loaded else { return }
                initializeFeatureTabIfNeeded()
            }
            .onChange(of: selectedFeatureTab) { _, tab in
                visitedFeatureTabs.insert(tab)
                guard tab == .feed else { return }
                trackFeedModuleExposuresIfNeeded()
            }
            .task(id: notificationPromptExposureKey) {
                if !isSelected || pushNotifications.notificationsEnabled {
                    hasTrackedNotificationPromptExposure = false
                }
                trackNotificationPromptExposureIfNeeded()
            }
            .onChange(of: badgeAnalyticsSignature, initial: true) { _, _ in
                trackNewBadgeExposures()
            }
            .onChange(of: groupStore.errorMessage) { _, message in
                guard let message else { return }
                toastMessage = message
                Task { await analyticsManager?.track(.init(.groupOperationFailed, properties: [.sourceType: .string("social_home"), .errorCategory: .string("api_unavailable")])) }
            }
            .onChange(of: groupStore.toastMessage) { _, message in
                guard let message else { return }
                toastMessage = message
                groupStore.clearToast()
            }
            .onChange(of: socialStore.errorMessage) { _, message in
                guard message != nil else { return }
                toastMessage = String(
                    localized: "social.error.refresh",
                    defaultValue: "Social couldn’t fully refresh. Pull down to try again."
                )
                Task {
                    await analyticsManager?.track(.init(.socialOperationFailed, properties: [
                        .sourceType: .string("social_home"),
                        .errorCategory: .string("api_unavailable"),
                    ]))
                }
            }
            .background {
                SocialActivityObservation(
                    sharedActivityIDs: socialStore.state.posts.filter(\.isCurrentUser).compactMap(\.activity?.id)
                )
            }
            .navigationDestination(isPresented: $showsNotifications) {
                SocialNotificationsView()
            }
            .navigationDestination(isPresented: $showsConnections) {
                SocialConnectionsView()
            }
            .navigationDestination(isPresented: $showsActivityDiscovery) {
                SocialActivityDiscoveryView(isVisible: isSelected)
            }
            .sheet(isPresented: $showsAddConnectionSheet) {
                AddConnectionSheet()
            }
            .fullScreenCover(isPresented: $isGroupCreationPresented) {
                NavigationStack { GroupCreateView() }
            }
            .onChange(of: appNavigationStore.sharedDestinations.last?.id) { previous, current in
                guard previous?.hasPrefix("social_activity_") == true, current == nil else { return }
                let count = socialStore.state.posts.count
                track(.activityFeedReturned, properties: [
                    .sourceType: .string("activity_detail"),
                    .countBucket: .string(ProductAnalyticsBucket.count(count)),
                    .pageDepthBucket: .string(ProductAnalyticsBucket.pageDepth(
                        Int(ceil(Double(count) / Double(Self.feedPageSize)))
                    )),
                ])
            }
            .onChange(of: pushNotifications.pendingNotificationID, initial: true) { _, notificationID in
                guard notificationID != nil else { return }
                if pushNotifications.pendingNotificationType == "connectionRequest" {
                    selectFeatureTab(.people, entrySource: "push")
                    trackPushOpen(type: "connection_request", destination: "people")
                    pushNotifications.consumePendingNotification()
                }
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    Label(toastMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: toastMessage)
            .task(id: toastMessage) {
                guard toastMessage != nil else { return }
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { return }
                toastMessage = nil
            }
            .task(id: socialStore.state.posts.map(\.id)) {
                trackActivityFeedLoaded()
            }
            .sheet(item: $selectedCommentPost) { post in
                SocialCommentsView(post: post)
            }
            .sheet(item: $selectedCheersPost) { post in
                SocialCheersListView(post: post)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $isCreateActivityEventPresented) {
                CreateActivityEventView()
                    .environmentObject(socialStore)
            }
            .confirmationDialog(
                String(localized: "social.report.reason.title", defaultValue: "Why are you reporting this post?"),
                isPresented: Binding(
                    get: { postPendingReport != nil },
                    set: { if !$0 { postPendingReport = nil } }
                ),
                titleVisibility: .visible
            ) {
                ForEach(SocialPostReportReason.allCases) { reason in
                    Button(reason.localizedLabel, role: .destructive) {
                        guard let post = postPendingReport else { return }
                        postPendingReport = nil
                        Task { await socialStore.reportPost(post, reason: reason.rawValue) }
                    }
                }
                Button(String(localized: "Cancel"), role: .cancel) { postPendingReport = nil }
            } message: {
                Text(String(localized: "social.report.confirmation", defaultValue: "Select a reason to confirm your private report."))
            }
            .alert(
                String(localized: "social.block.confirmation.title", defaultValue: "Block this person?"),
                isPresented: Binding(
                    get: { postPendingBlock != nil },
                    set: { if !$0 { postPendingBlock = nil } }
                )
            ) {
                Button(String(localized: "social.block", defaultValue: "Block person"), role: .destructive) {
                    guard let post = postPendingBlock else { return }
                    postPendingBlock = nil
                    Task { await socialStore.blockAuthor(of: post) }
                }
                Button(String(localized: "Cancel"), role: .cancel) { postPendingBlock = nil }
            } message: {
                Text(String(localized: "social.block.confirmation.message", defaultValue: "Blocking removes the connection and hides each person’s content."))
            }
            .background { postMapVisibilityAlert }
            .confirmationDialog(
                String(localized: "social.delete.post.confirmation.title", defaultValue: "Delete this post?"),
                isPresented: Binding(
                    get: { postPendingDeletion != nil },
                    set: { if !$0 { postPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(String(localized: "Delete post"), role: .destructive) {
                    deletePendingPost(skipFutureConfirmations: false)
                }
                Button(String(localized: "social.delete.post.dont.ask.again", defaultValue: "Delete and don’t ask again"), role: .destructive) {
                    deletePendingPost(skipFutureConfirmations: true)
                }
                Button(String(localized: "Cancel"), role: .cancel) { postPendingDeletion = nil }
            } message: {
                Text(String(localized: "social.delete.post.confirmation.message", defaultValue: "This removes the post from Social. Your saved activity is not deleted."))
            }
        }
    }

    private var postMapVisibilityAlert: some View {
        Color.clear
            .alert(
                String(localized: "social.post.map_visibility", defaultValue: "Map visibility"),
                isPresented: Binding(
                    get: { postPendingMapVisibility != nil },
                    set: { if !$0 { postPendingMapVisibility = nil } }
                ),
                presenting: postPendingMapVisibility
            ) { post in
                let isHidden = post.hideRouteEndpoints == true
                Button(isHidden
                    ? String(localized: "social.post.show_full_route", defaultValue: "Show full route")
                    : String(localized: "social.post.hide_route_ends", defaultValue: "Hide start and end")
                ) {
                    updateMapVisibility(for: post, hideRouteEndpoints: !isHidden)
                }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: { post in
                Text(post.hideRouteEndpoints == true
                    ? String(localized: "social.post.route_ends_hidden", defaultValue: "The area within 200 m of the start and end is hidden in this post.")
                    : String(localized: "social.post.route_ends_visible", defaultValue: "The full route, including its start and end, is visible in this post."))
            }
            .tint(.primary)
    }

    private var badgeAnalyticsSignature: String {
        SocialFeatureTab.allCases.compactMap { tab in
            tabBadges[tab].map { "\(tab.rawValue):\($0.analyticsKind)" }
        }.joined(separator: "|")
    }

    @ViewBuilder
    private var socialTabContent: some View {
        ZStack {
            tabLayer(.feed) { feedTab }
            tabLayer(.people) {
                SocialConnectionsView(
                    embedded: true,
                    isActive: isSelected && selectedFeatureTab == .people
                )
            }
            tabLayer(.groups) { groupsTab }
            tabLayer(.routes) {
                SocialRouteFinderView(importRequestID: routeImportRequestID, isActive: isSelected && selectedFeatureTab == .routes)
            }
        }
    }

    @ViewBuilder
    private func tabLayer<Content: View>(
        _ tab: SocialFeatureTab,
        @ViewBuilder content: () -> Content
    ) -> some View {
        // Retain visited tabs, including the SwiftUI feed scroll view.
        // Unvisited tabs should not start requests or lay out hidden lists/maps.
        if selectedFeatureTab == tab || visitedFeatureTabs.contains(tab) {
            content()
                .outboundInputBoundary(isActive: isSelected && selectedFeatureTab == tab)
                .opacity(selectedFeatureTab == tab ? 1 : 0)
                .allowsHitTesting(selectedFeatureTab == tab)
                .accessibilityHidden(selectedFeatureTab != tab)
        }
    }

    private var feedTab: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(feedRows) { row in
                    Group {
                        switch row {
                        case .header:
                            feedHeader
                        case .post(let post):
                            feedCard(post)
                        case let .pagination(request, isReady):
                            feedPagination(request, isReady: isReady)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 12)
        }
        .refreshable {
            await refreshFeed(clearUnseenBadge: true, resetFeed: true)
        }
    }

    private var feedRows: [SocialFeedRow] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var header = (try? encoder.encode(Array(prioritizedUpcomingRuns.prefix(3)))) ?? Data()
        header.append((try? encoder.encode(activeConnections)) ?? Data())
        header.append(Data(liveCheerStore.sessions.map { "\($0.id)|\($0.status)" }.joined(separator: ";").utf8))
        header.append(socialStore.state.posts.isEmpty ? 1 : 0)
        var rows: [SocialFeedRow] = [.header(header)]
        rows.append(contentsOf: socialStore.state.posts.map(SocialFeedRow.post))
        if let request = socialStore.nextFeedPage {
            rows.append(.pagination(request, isReady: !socialStore.isLoading))
        }
        return rows
    }

    private var groupsTab: some View {
        SocialGroupsView(embedded: true)
    }

    @ViewBuilder
    private var activeNowRail: some View {
        if !activeConnections.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(String(localized: "social.active_now.title", defaultValue: "Active now"))
                    .socialSectionLabel()
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(activeConnections) { connection in
                            activeConnectionLink(connection)
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .frame(height: 88)
            }
            .onAppear {
                guard hasInitializedFeatureTab, selectedFeatureTab == .feed else { return }
                trackActiveNowExposureIfNeeded()
            }
        }
    }

    private func activeConnectionLink(_ connection: SocialConnectionDTO) -> some View {
        let session = liveCheerStore.sessions.first { $0.runner.id == connection.person.id && $0.status == "active" }
        return VStack(spacing: 0) {
            SocialProfileAvatar(person: connection.person, connection: connection, entrySource: "social_active_now")
                .simultaneousGesture(TapGesture().onEnded { trackActiveNowInteraction("profile") })
            if let session {
                NavigationLink {
                    LiveCheerView(sessionID: session.id, entrySource: "social_active_now", initialSession: session)
                } label: {
                    activeConnectionName(connection, showsCheer: true)
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded { trackActiveNowInteraction("cheer") })
            } else {
                SocialProfileLink(person: connection.person, connection: connection, entrySource: "social_active_now") {
                    activeConnectionName(connection, showsCheer: false)
                }
                .simultaneousGesture(TapGesture().onEnded { trackActiveNowInteraction("profile") })
            }
        }
    }

    private func activeConnectionName(_ connection: SocialConnectionDTO, showsCheer: Bool) -> some View {
        HStack(spacing: 3) {
            Text(connection.firstName).font(.caption2.weight(.medium)).lineLimit(1)
            if showsCheer { Image(systemName: "waveform.circle.fill").font(.caption).foregroundStyle(OutboundPalette.companion) }
        }
        .frame(width: 72)
        .outboundTapTarget()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: String(localized: "social.active_now.person", defaultValue: "%@ is active now"), connection.person.displayName))
        .accessibilityHint(showsCheer
            ? String(localized: "social.active_now.cheer_hint", defaultValue: "Opens the live Cheer screen")
            : String(localized: "social.active_now.profile_hint", defaultValue: "Opens this person’s profile"))
    }

    @ViewBuilder
    private var upcomingCarousel: some View {
        let upcoming = prioritizedUpcomingRuns
        if !upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    Text(String(localized: "social.upcoming", defaultValue: "Upcoming"))
                        .socialSectionLabel()
                    Spacer()
                    Button {
                        isCreateActivityEventPresented = true
                        trackUpcomingInteraction("plan")
                    } label: {
                        Label(String(localized: "social.upcoming.plan", defaultValue: "Plan"), systemImage: "plus")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .foregroundStyle(OutboundPalette.companion)

                    Button {
                        showsActivityDiscovery = true
                        trackUpcomingInteraction("see_all")
                    } label: {
                        Text(String(localized: "social.upcoming.see_all", defaultValue: "See all"))
                            .font(.caption.weight(.semibold))
                            .outboundTapTarget()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(OutboundPalette.companion)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(upcoming.prefix(3)) { run in
                            SharedActivityEventButton(event: run) {
                                upcomingCompactCard(run)
                            }
                            .simultaneousGesture(TapGesture().onEnded {
                                trackUpcomingInteraction("card")
                            })
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .frame(height: 118)
            }
            .onAppear {
                guard hasInitializedFeatureTab, selectedFeatureTab == .feed else { return }
                trackUpcomingExposureIfNeeded()
            }
        }
    }

    private var prioritizedUpcomingRuns: [ActivityEventDTO] {
        SocialEventSchedule(state: socialStore.state, now: upcomingTime).upcoming.sorted { lhs, rhs in
            let lhsPriority = upcomingPriority(lhs)
            let rhsPriority = upcomingPriority(rhs)
            return lhsPriority == rhsPriority ? lhs.startsAt < rhs.startsAt : lhsPriority < rhsPriority
        }
    }

    private func upcomingPriority(_ run: ActivityEventDTO) -> Int {
        if isActionRequired(run) { return 0 }
        if run.startsAt <= upcomingTime.addingTimeInterval(72 * 60 * 60) { return 1 }
        return 2
    }

    private func isActionRequired(_ run: ActivityEventDTO) -> Bool {
        run.source?.kind == "directInvitation" && run.currentUserGoing != true
    }

    private func upcomingCompactCard(_ run: ActivityEventDTO) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(run.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                .font(.caption.weight(.semibold))
                .foregroundStyle(OutboundPalette.companion)
                .lineLimit(1)
            Text(run.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            ActivityEventContextIndicators(event: run)
            Image(systemName: "person.2.wave.2")
                .foregroundStyle(OutboundPalette.companion)
                .accessibilityLabel(String(localized: "social.event.flexible_location", defaultValue: "Flexible attendance"))
            Label(
                String(localized: "social.upcoming.attendees", defaultValue: "\(run.attendeeCount ?? 0) going"),
                systemImage: "person.2"
            )
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(width: 226, height: 88, alignment: .topLeading)
        .padding(12)
        .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(OutboundPalette.companion.opacity(0.16), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func initializeFeatureTabIfNeeded() {
        guard !hasInitializedFeatureTab, !hasInteractedWithFeatureTabs else { return }
        hasInitializedFeatureTab = true
        selectedFeatureTab = acceptedConnections.isEmpty ? .people : .feed
        track(.socialTabExposed, properties: [
            .selectionType: .string(selectedFeatureTab.rawValue),
            .entrySource: .string("social_visit"),
        ])
        if selectedFeatureTab == .feed {
            trackFeedModuleExposuresIfNeeded()
        }
    }

    private func selectFeatureTab(
        _ tab: SocialFeatureTab,
        entrySource explicitEntrySource: String? = nil
    ) {
        hasInteractedWithFeatureTabs = true
        let entrySource = explicitEntrySource ?? (selectedFeatureTab == tab ? "reselect" : "tab_row")
        selectedFeatureTab = tab
        track(.socialTabExposed, properties: [
            .selectionType: .string(tab.rawValue),
            .entrySource: .string(entrySource),
        ])
        track(.socialTabSelected, properties: [
            .selectionType: .string(tab.rawValue),
            .entrySource: .string(entrySource),
        ])
        if let badge = tabBadges[tab] {
            track(.socialTabBadgeSelected, properties: [
                .selectionType: .string(tab.rawValue),
                .sourceType: .string(badge.analyticsKind),
            ])
        }
        if tab == .feed {
            trackFeedModuleExposuresIfNeeded()
            Task { await refreshFeed(clearUnseenBadge: true) }
        }
    }

    private func refreshFeed(clearUnseenBadge: Bool, resetFeed: Bool = false) async {
        let previousRevision = socialStore.homeRefreshRevision
        async let home: Void = socialStore.refresh(resetFeed: resetFeed)
        async let live: Void = liveCheerStore.refreshSessions()
        async let connections: Void = socialStore.refreshConnections(retainingLoadedPages: true)
        _ = await (home, live, connections)
        trackActiveNowExposureIfNeeded()
        guard clearUnseenBadge,
              socialStore.homeRefreshRevision > previousRevision,
              socialStore.hasUnseenFeedPosts else { return }
        socialStore.markNewestFeedPostViewed()
        track(.socialTabBadgeCleared, properties: [
            .selectionType: .string(SocialFeatureTab.feed.rawValue),
            .sourceType: .string("successful_refresh"),
        ])
    }

    private func trackNewBadgeExposures() {
        let currentSignatures = Set(SocialFeatureTab.allCases.compactMap { tab in
            tabBadges[tab].map { "\(tab.rawValue):\($0.analyticsKind)" }
        })
        exposedBadgeSignatures.formIntersection(currentSignatures)
        for tab in SocialFeatureTab.allCases {
            guard let badge = tabBadges[tab] else { continue }
            let signature = "\(tab.rawValue):\(badge.analyticsKind)"
            guard exposedBadgeSignatures.insert(signature).inserted else { continue }
            track(.socialTabBadgeExposed, properties: [
                .selectionType: .string(tab.rawValue),
                .sourceType: .string(badge.analyticsKind),
            ])
        }
    }

    private func trackActiveNowInteraction(_ selection: String) {
        track(.socialActiveNowSelected, properties: [
            .selectionType: .string(selection),
            .entrySource: .string("active_now"),
        ])
    }

    private func trackUpcomingInteraction(_ selection: String) {
        track(.socialUpcomingSelected, properties: [
            .selectionType: .string(selection),
            .entrySource: .string("feed"),
        ])
    }

    private func trackFeedModuleExposuresIfNeeded() {
        trackActiveNowExposureIfNeeded()
        trackUpcomingExposureIfNeeded()
        trackFirstFeedCardVisibilityIfNeeded()
    }

    private func trackActiveNowExposureIfNeeded() {
        guard !activeConnections.isEmpty, !hasTrackedActiveNowExposure else { return }
        hasTrackedActiveNowExposure = true
        track(.socialActiveNowExposed, properties: [
            .countBucket: .string(ProductAnalyticsBucket.count(activeConnections.count)),
        ])
    }

    private func trackUpcomingExposureIfNeeded() {
        let upcoming = prioritizedUpcomingRuns
        guard !upcoming.isEmpty, !hasTrackedUpcomingExposure else { return }
        hasTrackedUpcomingExposure = true
        track(.socialUpcomingExposed, properties: [
            .countBucket: .string(ProductAnalyticsBucket.count(upcoming.count)),
            .sourceType: .string(upcoming.contains(where: isActionRequired) ? "action_required" : "relevant"),
        ])
    }

    private func trackFirstFeedCardVisibilityIfNeeded() {
        guard let firstPost = socialStore.state.posts.first,
              !hasTrackedFirstFeedCard else { return }
        hasTrackedFirstFeedCard = true
        track(.socialFeedFirstCardVisible, properties: [
            .sourceType: .string(firstPost.isCurrentUser ? "self" : "connection"),
        ])
    }

    private func track(
        _ name: ProductEventName,
        properties: [ProductPropertyKey: AnalyticsValue]
    ) {
        Task { await analyticsManager?.track(.init(name, properties: properties)) }
    }

    private func liveCheerRow(name: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform.circle.fill")
            Text(String(format: String(localized: "social.cheer_live.named", defaultValue: "Cheer %@ on"), name))
        }
        .font(.headline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func trackPushOpen(type: String, destination: String) {
        Task {
            await analyticsManager?.track(.init(.pushNotificationOpened, properties: [
                .sourceType: .string(type),
                .selectionType: .string(destination),
            ]))
        }
    }

    private func photoCountLabel(for count: Int) -> String {
        let format = String(localized: "social.feed.photo_count", defaultValue: "%lld photos")
        return String.localizedStringWithFormat(format, count)
    }

    private func deletePendingPost(skipFutureConfirmations: Bool) {
        guard let post = postPendingDeletion else { return }
        if skipFutureConfirmations {
            skipsPostDeletionConfirmation = true
        }
        postPendingDeletion = nil
        Task { await socialStore.deletePost(post) }
    }

    private func trackSocialInboxOpened(entrySource: String) {
        Task {
            await analyticsManager?.track(.init(.socialInboxOpened, properties: [
                .entrySource: .string(entrySource),
            ]))
        }
    }

    private var notificationCenterBadgeCount: Int {
        socialStore.actionableNotificationCount + (healthImportStore.importCandidates.isEmpty ? 0 : 1)
    }

    private var notificationPromptExposureKey: String {
        "\(isSelected)-\(pushNotifications.hasResolvedAuthorization)-\(pushNotifications.notificationsEnabled)"
    }

    private var notificationPermissionPrompt: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(String(localized: "social.notifications.permission_primer_title", defaultValue: "Stay in the loop"))
                .font(.headline)
            Text(String(localized: "social.notifications.permission_body", defaultValue: "Get connection requests, Group invitations, Cheers, comments, and activity updates as they happen."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                Task { await pushNotifications.enableFromPrompt(entrySource: "social", analyticsManager: analyticsManager) }
            } label: {
                Text(String(localized: "social.notifications.permission_enable", defaultValue: "Turn on notifications"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(OutboundButtonStyle(.primary))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func trackNotificationPromptExposureIfNeeded() {
        guard isSelected,
              pushNotifications.hasResolvedAuthorization,
              !pushNotifications.notificationsEnabled,
              !hasTrackedNotificationPromptExposure
        else { return }
        hasTrackedNotificationPromptExposure = true
        Task {
            await analyticsManager?.track(.init(.pushNotificationPromptExposed, properties: [
                .entrySource: .string("social"),
            ]))
        }
    }

    private func incomingRequestCard(_ connection: SocialConnectionDTO) -> some View {
        OutboundCard(style: .companion) {
            HStack(spacing: OutboundSpacing.compact) {
                SocialProfileLink(person: connection.person, entrySource: "social_connection_request") {
                    HStack(spacing: OutboundSpacing.compact) {
                        SocialAvatar(name: connection.person.displayName, avatarURL: connection.person.avatarUrl)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(connection.person.displayName) wants to connect").font(.headline)
                            Text("@\(connection.person.username)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.primary)
                    .contentShape(Rectangle())
                }
                NavigationLink("Review") {
                    SocialConnectionsView()
                }
                .buttonStyle(OutboundButtonStyle(.primary))
            }
        }
    }

    private var connectionGrowthCard: some View {
        OutboundCard(style: .companion) {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text("Running is better with people who matter")
                    .font(.headline)
                Text("Connect with a few friends to make your activity feed and run plans more useful.")
                    .font(.subheadline)
                HStack {
                    Button(action: openConnections) {
                        Label("Find people", systemImage: "person.badge.plus")
                    }
                    .buttonStyle(OutboundButtonStyle(.primary))

                    Button {
                        Task { await shareReferral() }
                    } label: {
                        Label("Invite", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                }
            }
        }
    }

    private func openConnections() {
        showsConnections = true
        Task {
            await analyticsManager?.track(.init(.connectionsOpened, properties: [
                .entrySource: .string("social_home_preview"),
            ]))
        }
    }

    private func openAddConnection(entrySource: String = "social_home_add") {
        showsAddConnectionSheet = true
        Task {
            await analyticsManager?.track(.init(.connectionsOpened, properties: [
                .entrySource: .string(entrySource),
            ]))
        }
    }

    @ViewBuilder
    private var upcomingRuns: some View {
        HStack {
            Text(String(localized: "social.upcoming", defaultValue: "Upcoming")).socialSectionLabel()
            Spacer()
            SocialSectionHeaderAction(
                systemName: "plus",
                accessibilityLabel: String(localized: "social.create.plan", defaultValue: "Plan an activity"),
                action: { isCreateActivityEventPresented = true }
            )
            NavigationLink {
                SocialActivityDiscoveryView()
            } label: {
                SocialSectionHeaderIcon(systemName: "ellipsis")
            }
            .buttonStyle(.plain)
            .foregroundStyle(OutboundPalette.companion)
            .accessibilityLabel(String(localized: "social.upcoming.open", defaultValue: "Show all upcoming activities"))
        }
        if socialStore.state.upcomingRuns.isEmpty {
            OutboundCard {
                HStack(spacing: OutboundSpacing.compact) {
                    Image(systemName: "calendar.badge.plus")
                        .font(.title2)
                        .foregroundStyle(OutboundPalette.companion)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No upcoming runs")
                            .font(.headline)
                        Text("Group runs and plans from your connections will appear here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            ForEach(socialStore.state.upcomingRuns.prefix(2)) { run in
                OutboundCard {
                    ZStack(alignment: .topTrailing) {
                        SharedActivityEventButton(event: run) {
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                    Text(activityEventSourceLabel(run))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(run.title).font(.headline).foregroundStyle(.primary)
                                    ActivityEventContextIndicators(event: run)
                                    Text(run.startsAt.formatted(date: .abbreviated, time: .shortened) + locationSuffix(run.locationName))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    if let note = run.paceNote {
                                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.trailing, 44)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "person.2.wave.2")
                                        Text("\(run.attendeeCount ?? 0) participants")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(OutboundPalette.companion)
                                if let compatibility = run.compatibility {
                                    AIExplanationView(text: compatibility.explanation)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }

                        if let invitationURL = socialStore.latestInvitationURL {
                            ShareLink(item: String(localized: "Join me for a run on Plainstride: \(invitationURL.absoluteString)")) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .buttonStyle(SocialIconButtonStyle())
                            .accessibilityLabel("Share run invitation")
                        } else {
                            Button {
                                Task { await socialStore.invite(to: run) }
                            } label: {
                                Image(systemName: "person.badge.plus")
                            }
                            .buttonStyle(SocialIconButtonStyle())
                            .accessibilityLabel("Invite connections")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var pastActivityEvents: some View {
        if !socialStore.state.pastEvents.isEmpty {
            HStack {
                Text("PAST GROUP RUNS").socialSectionLabel()
                Spacer()
                if socialStore.state.pastEvents.count > 1 {
                    NavigationLink {
                        PastActivityEventsView(events: socialStore.state.pastEvents)
                    } label: {
                        Text("All")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(OutboundPalette.companion)
                }
            }
            PastActivityEventRow(event: socialStore.state.pastEvents[0])
        }
    }

    @ViewBuilder
    private var joinedGroups: some View {
        if !socialStore.state.groups.isEmpty {
            Text("YOUR GROUPS").socialSectionLabel()
            ForEach(socialStore.state.groups.prefix(3)) { group in
                NavigationLink {
                    SocialGroupsView()
                } label: {
                    OutboundCard {
                        HStack {
                            Image(systemName: "flag.fill").foregroundStyle(OutboundPalette.companion)
                            VStack(alignment: .leading) {
                                Text(group.name).font(.headline).foregroundStyle(.primary)
                                Text([group.city, group.role.map(localizedGroupRole)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            NavigationLink {
                SocialGroupsView()
            } label: {
                Label("Discover groups", systemImage: "person.3")
            }
            .buttonStyle(OutboundButtonStyle(.secondary))
        }
    }

    private var feedHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            activeNowRail.padding(.horizontal, OutboundSpacing.screen)
            upcomingCarousel.padding(.horizontal, OutboundSpacing.screen)
            Text("ACTIVITY FEED")
                .socialSectionLabel()
                .padding(.horizontal, OutboundSpacing.screen)
            if socialStore.state.posts.isEmpty {
                OutboundCard {
                    HStack(spacing: OutboundSpacing.compact) {
                        Image(systemName: "figure.run.circle")
                            .font(.title2)
                            .foregroundStyle(OutboundPalette.companion)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("No activity yet")
                                .font(.headline)
                            Text("New activities from you and your connections will appear here.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, OutboundSpacing.screen)
            }
        }
    }

    private func feedCard(_ post: TogetherPostDTO) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            HStack {
                // Keep profile navigation separate from the native
                // list row's selection and scroll-to-selection behavior.
                SocialProfileLink(person: post.user, entrySource: "activity_feed") {
                    HStack {
                        SocialAvatar(name: post.user.displayName, avatarURL: post.user.avatarUrl)
                        VStack(alignment: .leading) {
                            Text(post.user.displayName).font(.headline).foregroundStyle(.primary)
                            ActivityRecencyText(date: post.activityTimestamp)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Menu {
                    if post.isCurrentUser {
                        if post.hideRouteEndpoints != nil {
                            Button(String(localized: "social.post.map_visibility", defaultValue: "Map visibility")) {
                                postPendingMapVisibility = post
                            }
                            .disabled(socialStore.isSocialMutationPending)
                        }
                        Button("Delete post", role: .destructive) {
                            if skipsPostDeletionConfirmation {
                                Task { await socialStore.deletePost(post) }
                            } else {
                                postPendingDeletion = post
                            }
                        }
                    } else {
                        Button("Report post", role: .destructive) {
                            postPendingReport = post
                        }
                        Button("Block \(post.user.displayName)", role: .destructive) {
                            postPendingBlock = post
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Post actions")
            }
            .padding(.horizontal, OutboundSpacing.screen)
            .padding(.top, 8)
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text(post.activity?.title ?? String(localized: "Run"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, OutboundSpacing.screen)
                if let activity = post.activity {
                    if let companion = ActivityCompanionType(safeDecoding: activity.companionType) {
                        companion.savedPill(dogs: activity.dogs ?? [])
                            .padding(.horizontal, OutboundSpacing.screen)
                    }
                    let isRun = activity.type == nil || activity.type == "running" || activity.type == "trail_running"
                    if isRun, let attribution = activity.eventAttribution {
                        GroupActivityAttributionView(
                            activityType: activity.type ?? "running",
                            attribution: attribution,
                            presentation: .subtitle,
                            onOpenFailure: {
                                toastMessage = String(localized: "group.activity.open_error", table: "GroupActivity")
                            }
                        )
                        .padding(.horizontal, OutboundSpacing.screen)
                    }
                    if activity.isIndoor == true {
                        SocialIndoorRunLabel(isRunning: activity.type == nil || activity.type == "running")
                            .padding(.horizontal, OutboundSpacing.screen)
                            .onAppear {
                                track(.featureExposed, properties: [
                                    .feature: .string(activity.indoorArea != nil && activity.totalPhotoCount == 0 ? "social_indoor_area" : "social_indoor_run"),
                                    .sourceType: .string("social_feed"),
                                ])
                            }
                    }
                    if !isRun, let attribution = activity.eventAttribution {
                        GroupActivityAttributionView(activityType: activity.type ?? "running", attribution: attribution)
                            .padding(.horizontal, OutboundSpacing.screen)
                    }
                    SquarePreviewLayout {
                        ZStack(alignment: .bottom) {
                            SocialRoutePreviewImage(activity: activity, usesLocalPhotos: post.isCurrentUser)
                            HStack(spacing: 0) {
                                socialStat(activity.distanceM.map { measurementPreferences.unitSystem.distanceString(meters: $0, fractionDigits: 1) } ?? "—", "Distance")
                                socialStat(activity.durationSecs.map(socialDuration) ?? "—", "activity.metric.moving_time")
                                socialStat(activity.avgPace.map { $0.paceString(for: measurementPreferences.unitSystem) } ?? "—", "Pace")
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial.opacity(0.5))
                        }
                        .overlay(alignment: .topLeading) {
                            let milestones = milestones(for: activity, isCurrentUser: post.isCurrentUser)
                            if !milestones.isEmpty {
                                ActivityMilestoneCompactBanner(previews: milestones)
                                    .padding(12)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if activity.totalPhotoCount > 0 {
                                Text(photoCountLabel(for: activity.totalPhotoCount))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(.black.opacity(0.48), in: Capsule())
                                    .padding(12)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .clipped()
                }
            }
            if let caption = post.caption, !caption.isEmpty {
                Text(caption)
                    .font(.subheadline)
                    .padding(.horizontal, OutboundSpacing.screen)
            }
            OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact, centersItemsVertically: true) {
                Button {
                    Task { await toggleCheer(on: post) }
                } label: {
                    Image(systemName: post.currentUserCheered ? "heart.fill" : "heart")
                }
                .buttonStyle(SocialFeedActionButtonStyle(isActive: post.currentUserCheered))
                .disabled(socialStore.isSocialMutationPending)
                .accessibilityLabel(post.currentUserCheered ? "Remove cheer" : "Cheer")
                .accessibilityValue("\(post.reactionCount)")

                if post.reactionCount > 0 {
                    SocialCheerAvatarsButton(post: post) {
                        selectedCheersPost = post
                    }
                }

                Button {
                    selectedCommentPost = post
                } label: {
                    Label("\(post.commentCount)", systemImage: "bubble.left")
                }
                .buttonStyle(SocialFeedActionButtonStyle())
                .accessibilityLabel("Comments")
                .accessibilityValue("\(post.commentCount)")

            }
            .padding(.horizontal, OutboundSpacing.screen)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OutboundPalette.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture { openFeedActivity(post) }
        .accessibilityAction(named: String(localized: "Open activity")) {
            openFeedActivity(post)
        }
        .onAppear {
            guard post.id == socialStore.state.posts.first?.id,
                  hasInitializedFeatureTab,
                  selectedFeatureTab == .feed else { return }
            trackFirstFeedCardVisibilityIfNeeded()
        }
    }

    private func updateMapVisibility(for post: TogetherPostDTO, hideRouteEndpoints: Bool) {
        Task {
            let success = await socialStore.setPostMapVisibility(post, hideRouteEndpoints: hideRouteEndpoints)
            toastMessage = success
                ? String(localized: "social.post.map_visibility_saved", defaultValue: "Map visibility updated.")
                : String(localized: "social.post.map_visibility_failed", defaultValue: "Couldn’t update map visibility. Try again.")
            await analyticsManager?.track(.init(.socialPostMapVisibilityChanged, properties: [
                .selectionType: .string(hideRouteEndpoints ? "hide_endpoints" : "show_full_route"),
                .result: .string(success ? "success" : "failure")
            ]))
        }
    }

    private func openFeedActivity(_ post: TogetherPostDTO) {
        appNavigationStore.openSharedDestination(.socialActivity(post))
        track(.activityDetailOpened, properties: [.sourceType: .string("social_feed")])
    }

    private func feedPagination(_ request: SocialFeedPageRequest, isReady: Bool) -> some View {
        // The loader has its own cell, separate from activity cards.
        AutomaticPaginationRow(pageID: request, isReady: isReady) {
            guard let appendedCount = await socialStore.loadMorePosts(request) else {
                toastMessage = String(localized: "social.feed.load_more_failed")
                return
            }
            guard appendedCount > 0 else { return }
            let page = Int(ceil(
                Double(socialStore.state.posts.count) / Double(Self.feedPageSize)
            ))
            await analyticsManager?.track(.init(.paginatedListPageLoaded, properties: [
                .sourceType: .string("activity_feed"),
                .countBucket: .string(ProductAnalyticsBucket.count(appendedCount)),
                .pageDepthBucket: .string(ProductAnalyticsBucket.pageDepth(page))
            ]))
        }
    }

    private func trackActivityFeedLoaded() {
        let posts = socialStore.state.posts
        let sourceType: String
        let timestampSource: String
        if posts.isEmpty {
            sourceType = "empty"
            timestampSource = "empty"
        } else {
            sourceType = posts.contains(where: { !$0.isCurrentUser }) ? "connections" : "self_only"
            let exactTimestampCount = posts.filter { $0.activity?.startedAt != nil }.count
            if exactTimestampCount == posts.count {
                timestampSource = "activity_start"
            } else if exactTimestampCount == 0 {
                timestampSource = "post_created_fallback"
            } else {
                timestampSource = "mixed"
            }
        }
        Task {
            await analyticsManager?.track(.init(.activityFeedLoaded, properties: [
                .countBucket: .string(ProductAnalyticsBucket.count(posts.count)),
                .sourceType: .string(sourceType),
                .timestampSource: .string(timestampSource),
            ]))
        }
    }

    private func shareReferral() async {
        guard let url = await socialStore.referralInvitationURL() else { return }
        await SystemSharePresenter.present(activityItems: [
            String(localized: "Join me for a run on Plainstride: \(url.absoluteString)"),
        ])
    }

    private func milestones(for activity: TogetherActivityDTO, isCurrentUser: Bool) -> [ActivityRecognitionDisplay] {
        let sharedRecognitions: [ActivityRecognitionDisplay] = (activity.recognitions ?? []).compactMap { recognition in
            guard let display = recognitionStore.display(for: recognition.badgeId)
                    ?? socialRecognitionStore.display(for: recognition.badgeId) else { return nil }
            return ActivityRecognitionDisplay(
                id: display.id,
                title: display.title,
                symbolName: display.symbolName,
                guideLine: display.guideLine,
                earnedAt: recognition.earnedAt
            )
        }
        let locallyEarned = isCurrentUser
            ? UUID(uuidString: activity.id).map { recognitionStore.activityDisplays(for: $0) } ?? []
            : []
        var seen = Set<String>()
        return (sharedRecognitions + locallyEarned).filter { seen.insert($0.id).inserted }
    }

    private func toggleCheer(on post: TogetherPostDTO) async {
        let addsSupport = !post.currentUserCheered
        guard await socialStore.toggleCheer(on: post) else {
            toastMessage = String(localized: "Could not update cheer. Try again.")
            return
        }
        guard addsSupport else { return }
        _ = socialRecognitionStore.registerSupport(for: post.id)
    }

    private func locationSuffix(_ location: String?) -> String {
        location.map { " · \($0)" } ?? ""
    }

    private func activityEventSourceLabel(_ run: ActivityEventDTO) -> String {
        switch run.source?.kind {
        case "createdByYou":
            return String(localized: "Created by you")
        case "joined":
            return String(localized: "Joined · From \(run.creator.displayName)")
        case "directInvitation":
            return String(localized: "From \(run.creator.displayName) · Direct invitation")
        case "group":
            return String(localized: "From \(run.group?.name ?? run.creator.displayName) · Your group")
        case "connection":
            return String(localized: "From \(run.creator.displayName) · Your connection")
        default:
            return String(localized: "From \(run.creator.displayName)")
        }
    }

    private func socialStat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.subheadline.monospacedDigit().weight(.semibold))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func socialDuration(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainingSeconds = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
            : String(format: "%d:%02d", minutes, remainingSeconds)
    }

    private func localizedGroupRole(_ role: String) -> String {
        switch role.lowercased() {
        case "owner": String(localized: "Owner")
        case "admin": String(localized: "Admin")
        case "member": String(localized: "Member")
        default: role
        }
    }
}

enum SocialPostReportReason: String, CaseIterable, Identifiable {
    case harassment, hate, spam, sexual, violence, privacy, other

    var id: String { rawValue }

    var localizedLabel: String {
        switch self {
        case .harassment: String(localized: "social.report.reason.harassment", defaultValue: "Harassment")
        case .hate: String(localized: "social.report.reason.hate", defaultValue: "Hate speech")
        case .spam: String(localized: "social.report.reason.spam", defaultValue: "Spam")
        case .sexual: String(localized: "social.report.reason.sexual", defaultValue: "Sexual content")
        case .violence: String(localized: "social.report.reason.violence", defaultValue: "Violence")
        case .privacy: String(localized: "social.report.reason.privacy", defaultValue: "Privacy")
        case .other: String(localized: "social.report.reason.other", defaultValue: "Other")
        }
    }
}

private struct ActivityEventMeetingPointView: View {
    let coordinate: CLLocationCoordinate2D
    let locationName: String?

    private var coordinateText: String {
        String(
            format: String(
                localized: "social.event.location.coordinates.format",
                defaultValue: "%1$@, %2$@"
            ),
            locale: .autoupdatingCurrent,
            coordinate.latitude.coordinateString,
            coordinate.longitude.coordinateString
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let locationName {
                Text(locationName)
                    .font(.headline)
            }
            Map(
                position: .constant(.region(MKCoordinateRegion(
                    center: coordinate,
                    latitudinalMeters: 500,
                    longitudinalMeters: 500
                ))),
                interactionModes: [.pan, .zoom]
            ) {
                Annotation(
                    String(
                        localized: "social.event.location.map.meet_here",
                        defaultValue: "Meet here"
                    ),
                    coordinate: coordinate,
                    anchor: .bottom
                ) {
                    Image(systemName: "mappin")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(OutboundPalette.companion)
                        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(
                String(
                    localized: "social.event.location.map.detail_accessibility",
                    defaultValue: "Meeting point map"
                )
            )

            Label(coordinateText, systemImage: "location")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .accessibilityLabel(
                    String(
                        localized: "social.event.location.coordinates.accessibility",
                        defaultValue: "Exact coordinates"
                    )
                )
                .accessibilityValue(coordinateText)
        }
    }
}

private extension Double {
    var coordinateString: String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), self)
    }
}

/// Read locally saved photos without invalidating Social's toolbar/menu owner.
private struct SocialActivityObservation: View {
    let sharedActivityIDs: [String]
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore

    private var sharedPhotoActivities: [SavedActivity] {
        let ids = Set(sharedActivityIDs)
        return activityStore.activities.filter {
            !$0.photos.isEmpty && ids.contains($0.sync?.serverActivityId ?? $0.id.uuidString)
        }
    }

    var body: some View {
        let photoActivities = sharedPhotoActivities
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: photoActivities.map(\.id)) {
                for activity in photoActivities {
                    _ = socialRecognitionStore.registerPhotoFinish(for: activity)
                }
            }
    }
}

private struct SocialActivityDiscoveryView: View {
    var isVisible = true
    @EnvironmentObject private var socialStore: TogetherStore
    @State private var upcomingTime = Date.now

    var body: some View {
        let schedule = SocialEventSchedule(state: socialStore.state, now: upcomingTime)
        List {
            if schedule.upcoming.isEmpty {
                ContentUnavailableView(
                    "No activities to discover",
                    systemImage: "figure.run.circle",
                    description: Text("Plans from your connections and groups will appear here.")
                )
            } else {
                ForEach(schedule.upcoming) { activity in
                    SharedActivityEventButton(event: activity, entrySource: "social_discovery") {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(activity.title)
                                .font(.headline)
                            Text(activity.startsAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Image(systemName: "person.2.wave.2")
                                .accessibilityLabel("Flexible attendance")
                                .font(.caption)
                                .foregroundStyle(OutboundPalette.companion)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if !schedule.past.isEmpty {
                Section(String(localized: "social.activities.past", defaultValue: "Past activities")) {
                    ForEach(schedule.past) { event in
                        PastActivityEventRow(event: event)
                    }
                }
            }
        }
        .modifier(SocialEventClock(events: socialStore.state.upcomingRuns,
            isVisible: isVisible, now: $upcomingTime))
        .navigationTitle(String(localized: "social.upcoming", defaultValue: "Upcoming"))
        .refreshable { await socialStore.refresh() }
    }
}

private struct SocialGroupsView: View {
    @FocusState private var focusedInput: String?
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var groupStore: GroupStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var groupSearch = ""
    @State private var showsGroupCreation = false
    let embedded: Bool

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    private var joinedGroups: [SocialGroupDTO] {
        socialStore.discoverableGroups.filter { $0.membershipRole != nil }
    }

    private var discoveryGroups: [SocialGroupDTO] {
        socialStore.discoverableGroups.filter { $0.membershipRole == nil }
    }

    private var acceptedConnections: [SocialConnectionDTO] {
        socialStore.connections.filter { $0.status == "accepted" }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                if !groupStore.invitations.isEmpty {
                    Text(String(localized: "social.groups.invitations", defaultValue: "Invitations"))
                        .socialSectionLabel()
                    ForEach(groupStore.invitations) { invitation in
                        invitationCard(invitation)
                    }
                }

                Text(String(localized: "social.groups.yours", defaultValue: "Your groups"))
                    .socialSectionLabel()

                if joinedGroups.isEmpty {
                    if socialStore.hasLoadedConnections, !acceptedConnections.isEmpty {
                        firstGroupCard
                    } else {
                        Label(
                            String(localized: "social.groups.connect_first", defaultValue: "Connect with people to create a private Group."),
                            systemImage: "person.2"
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                    }
                } else {
                    ForEach(joinedGroups) { group in
                        groupRow(group)
                    }
                }

                Text(String(localized: "social.groups.discover", defaultValue: "Discover"))
                    .socialSectionLabel()

                TextField(String(localized: "social.groups.search", defaultValue: "Search Groups by name or city"), text: $groupSearch)
                    .outboundInputFocus($focusedInput, equals: "groupSearch")
                    .submitLabel(.search)
                    .inputSubmissionAnalytics(.groups)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        focusedInput = nil
                        Task {
                            await refresh()
                            if !groupSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                await analyticsManager?.track(.init(.groupDiscoverySearched, properties: [
                                    .entrySource: .string("groups"),
                                    .countBucket: .string(ProductAnalyticsBucket.count(discoveryGroups.count)),
                                ]))
                            }
                        }
                    }

                if discoveryGroups.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "binoculars")
                            .font(.title3)
                            .foregroundStyle(Color.primary)
                            .frame(width: 36, height: 36)
                            .background(OutboundPalette.surface, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "social.groups.discover.empty", defaultValue: "No public Groups nearby yet"))
                                .font(.subheadline.weight(.semibold))
                            Text(String(localized: "social.groups.discover.description", defaultValue: "Check back as more activity Groups become available."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                } else {
                    ForEach(discoveryGroups) { group in
                        groupRow(group)
                    }
                }
            }
            .padding(.horizontal, OutboundSpacing.screen)
            .padding(.vertical, 12)
        }
        .navigationTitle(embedded ? "" : String(localized: "Groups"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .onAppear {
            Task { await analyticsManager?.track(.init(.groupSectionExposed, properties: [.entrySource: .string(embedded ? "social_embedded" : "social_groups")])) }
        }
        .refreshable { await refresh() }
        .fullScreenCover(isPresented: $showsGroupCreation) { NavigationStack { GroupCreateView() } }
    }

    private var firstGroupCard: some View {
        Button { showsGroupCreation = true } label: {
            OutboundCard {
                HStack(spacing: 12) {
                    Image(systemName: "person.3.fill")
                        .font(.title3)
                        .foregroundStyle(Color.primary)
                        .frame(width: 38, height: 38)
                        .background(OutboundPalette.surface, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "social.groups.create_first.title", defaultValue: "Create your first Group"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(String(localized: "social.groups.create_first.detail", defaultValue: "Stay active with people you trust."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(OutboundPalette.companion)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("group.create.first")
    }

    @ViewBuilder
    private func groupRow(_ group: SocialGroupDTO) -> some View {
        if (group.groupType == "private" || group.trustPolicy == "trusted_private"),
           let groupDetail = groupStore.groups.first(where: { $0.id == group.id && $0.isDetailedPayload }) {
            NavigationLink {
                GroupDetailView(group: groupDetail)
            } label: {
                OutboundCard {
                    groupSummary(group, trailing: "chevron.right")
                }
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded {
                Task { await analyticsManager?.track(.init(.groupOpened, properties: [.entrySource: .string("groups"), .selectionType: .string("private"), .participantCountBucket: .string(ProductAnalyticsBucket.count(group.memberCount))])) }
            })
        } else if group.groupType == "private" || group.trustPolicy == "trusted_private" {
            NavigationLink { GroupDirectoryDetailView(groupID: group.id) } label: {
                OutboundCard { groupSummary(group, trailing: "chevron.right") }
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded {
                Task { await analyticsManager?.track(.init(.groupOpened, properties: [.entrySource: .string("groups"), .selectionType: .string(group.trustPolicy == "community" ? "community" : "private"), .participantCountBucket: .string(ProductAnalyticsBucket.count(group.memberCount))])) }
            })
        } else {
            NavigationLink { GroupDirectoryDetailView(groupID: group.id) } label: {
                OutboundCard {
                    VStack(alignment: .leading, spacing: 8) {
                        groupSummary(group, trailing: "chevron.right")
                        if let description = group.description, !description.isEmpty {
                            Text(description)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded {
                Task { await analyticsManager?.track(.init(.groupOpened, properties: [.entrySource: .string("groups"), .selectionType: .string(group.trustPolicy == "community" ? "community" : "private"), .participantCountBucket: .string(ProductAnalyticsBucket.count(group.memberCount))])) }
            })
        }
    }

    private func groupSummary(_ group: SocialGroupDTO, trailing: String? = nil) -> some View {
        HStack(spacing: 12) {
            Group {
                if group.trustPolicy == "community" {
                    CommunityGroupMark()
                } else {
                    GroupMark()
                }
            }
            .frame(width: 24, height: 24)
            .foregroundStyle(OutboundPalette.companion)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(groupDisplayName(group)).font(.headline)
                Text([group.groupType == "private" ? String(localized: "Private") : group.city, String(localized: "\(group.memberCount) members")].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if unreadNoticeCount(for: group) > 0 {
                Text(String(localized: "group.notices.unread", defaultValue: "Unread"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(OutboundPalette.surface, in: Capsule())
            }
            if let trailing {
                Image(systemName: trailing)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            } else if group.canJoin != false {
                Button(group.membershipRole == nil ? String(localized: "Join") : String(localized: "Leave")) {
                    Task {
                        let isJoining = group.membershipRole == nil
                        let updated = await socialStore.toggleMembership(in: group)
                        if updated {
                            await analyticsManager?.track(.init(.groupMembershipChanged, properties: [.entrySource: .string("groups"), .selectionType: .string(isJoining ? "join" : "leave"), .result: .string("success"), .participantCountBucket: .string(ProductAnalyticsBucket.count(group.memberCount))]))
                            if isJoining { _ = socialRecognitionStore.registerGroupJoin(groupID: group.id) }
                        }
                    }
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
            }
        }
    }

    private func unreadNoticeCount(for group: SocialGroupDTO) -> Int {
        groupStore.groups.first(where: { $0.id == group.id })?.unreadNoticeCount ?? 0
    }

    private func invitationCard(_ invitation: GroupInvitationDTO) -> some View {
        OutboundCard(style: .companion, contentPadding: 16) {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                NavigationLink {
                    GroupDirectoryDetailView(groupID: invitation.groupId, invitationID: invitation.id)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "group.invitation.title", defaultValue: "You’re invited to a Group"))
                            .font(.headline)
                        Text(String(
                            format: String(localized: "group.invitation.from", defaultValue: "%@ invited you to %@"),
                            invitation.sender.displayName,
                            invitation.group.name
                        ))
                            .font(.subheadline)
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("group.invitation.open.\(invitation.id)")
                .simultaneousGesture(TapGesture().onEnded {
                    Task { await analyticsManager?.track(.init(.groupOpened, properties: [
                        .entrySource: .string("invitation"),
                        .selectionType: .string("invited"),
                    ])) }
                })
                HStack {
                    if invitation.status != "awaiting_approval" {
                    Button(String(localized: "group.invitation.accept", defaultValue: "Accept")) {
                        Task {
                            if await groupStore.accept(invitation) {
                                let joined = groupStore.groups.first(where: { $0.id == invitation.groupId })
                                if joined == nil { await analyticsManager?.track(.init(.groupMembershipRequestSubmitted, properties: [.sourceType: .string("member_invitation")])) }
                                await analyticsManager?.track(.init(.groupInvitationAccepted, properties: [
                                    .entrySource: .string("social"),
                                    .participantCountBucket: .string(ProductAnalyticsBucket.count(joined?.memberCount ?? 0))
                                ]))
                            }
                        }
                    }
                    .buttonStyle(OutboundButtonStyle(.primary))
                    } else {
                        Text(String(localized: "Waiting for membership approval", table: "GroupMembership"))
                    }
                    Button(invitation.status == "awaiting_approval" ? String(localized: "Withdraw request", table: "GroupMembership") : String(localized: "group.invitation.decline", defaultValue: "Decline")) {
                        Task {
                            if await groupStore.decline(invitation) {
                                await analyticsManager?.track(.init(.groupInvitationDeclined, properties: [.entrySource: .string("social")]))
                            }
                        }
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                }
            }
        }
    }

    private func refresh() async {
        async let groups: Void = socialStore.refreshGroups(query: groupSearch)
        async let privateGroups: Void = groupStore.refresh()
        async let invitations: Void = groupStore.refreshInvitations()
        _ = await (groups, privateGroups, invitations)
    }

    private func groupDisplayName(_ group: SocialGroupDTO) -> String {
        let normalized = group.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let duplicates = socialStore.discoverableGroups.filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
        }
        guard duplicates.count > 1 else { return group.name }
        if let contextLabel = group.contextLabel, !contextLabel.isEmpty {
            return "\(group.name) · \(contextLabel)"
        }
        if let matchedGroup = groupStore.groups.first(where: { $0.id == group.id }) {
            return "\(group.name) · \(matchedGroup.owner.displayName)"
        }
        return group.city.map { "\(group.name) · \($0)" } ?? group.name
    }
}

struct ActivityEventDetailView: View {
    @StateObject private var locationNotice = LiveLocationSharingNotice()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @EnvironmentObject private var activityFlowStore: ActivityFlowStore
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore
    @EnvironmentObject private var liveGroupStore: LiveGroupStore
    @EnvironmentObject private var groupStore: GroupStore
    let run: ActivityEventDTO
    var entrySource = "social_upcoming"
    var invitation: LiveGroupInvitation? = nil
    @Binding var isInvitationSubmitting: Bool
    var onInvitationJoined: ((ActivityEventDetailDTO) -> Void)? = nil

    init(run: ActivityEventDTO, entrySource: String = "social_upcoming", invitation: LiveGroupInvitation? = nil,
         isInvitationSubmitting: Binding<Bool> = .constant(false), onInvitationJoined: ((ActivityEventDetailDTO) -> Void)? = nil) {
        self.run = run
        self.entrySource = entrySource
        self.invitation = invitation
        _isInvitationSubmitting = isInvitationSubmitting
        self.onInvitationJoined = onInvitationJoined
    }

    private var isReviewingInvitation: Bool { invitation != nil && detail == nil }
    private var summaryRosterNames: [String] {
        if isReviewingInvitation { return Array((invitation?.context?.review?.rosterPreview ?? []).prefix(3)) }
        return Array((detail?.participants ?? []).prefix(3).map(\.person.displayName))
    }
    @State private var detail: ActivityEventDetailDTO?
    @State private var detailRevision = 0
    private var displayedEvent: ActivityEventDTO { detail?.activityEvent ?? run }
    @State private var isConnectionPickerPresented = false
    @State private var selectedConnectionIDs: Set<String> = []
    @State private var isInviting = false
    @State private var isAttendanceChoicePresented = false
    @State private var invitationToDelete: ActivityEventPendingInvitationDTO?
    @State private var deletingInvitationIDs: Set<String> = []
    @State private var isLocationPermissionPromptPresented = false
    @State private var isActivityStartPendingPermission = false
    @State private var isEditPresented = false
    @State private var isCancelConfirmationPresented = false
    @State private var isCancelling = false
    @State private var isGuestLinkUpdating = false
    @State private var cancellationToast: String?
    @State private var isUpdatingAttendance = false
    @State private var pendingAttendanceAction: ActivityEventAttendanceAction?
    @State private var isAwaitingAttendanceRefresh = false
    @State private var rsvpRecoveryAccount: ActivityAccountContext?
    @StateObject private var startLocationManager = LocationManager()
    @State private var showAllParticipants = false
    private var results: ActivityEventResultDTO? { socialStore.resultsByActivityEventID[run.id] }
    private var isCreator: Bool { displayedEvent.currentUserRole == "owner" }
    private var participantIDs: Set<String> { Set(detail?.participants?.map(\.person.id) ?? []) }
    private var invitedUserIDs: Set<String> { Set(detail?.invitedUserIds ?? []) }
    private var visiblePendingInvitations: [ActivityEventPendingInvitationDTO] {
        let goingIDs = participantIDs
        let goingNames = Set((detail?.participants ?? []).filter { $0.person.isGuest != true }
            .map { $0.person.displayName.lowercased() })
        return (detail?.pendingInvitations ?? []).filter {
            !goingIDs.contains($0.recipient.id)
                && !goingNames.contains($0.recipient.displayName.lowercased())
        }
    }
    private var eventEndsAt: Date? { displayedEvent.endsAt }

    private var isCancelled: Bool { displayedEvent.status == "cancelled" }
    private var canShareOccurrence: Bool {
        displayedEvent.creator.id == AuthStore.currentUserId
            && displayedEvent.kind != "adhoc"
            && displayedEvent.status == "scheduled"
            && displayedEvent.startsAt > Date()
    }
    private var canShareWeeklySeries: Bool {
        guard let weeklyGuests = detail?.weeklyGuests else { return false }
        return weeklyGuests.seriesEligible ?? true
    }
    private var canShowInvitationQRCode: Bool { canShareOccurrence || canShareWeeklySeries }
    private var invitationQRCodeLink: some View {
        NavigationLink {
            ActivityShareView(event: displayedEvent, weeklyEligible: canShareWeeklySeries, weeklyEnabled: detail?.weeklyGuests?.invitationURL != nil, occurrenceEligible: canShareOccurrence, socialStore: socialStore)
        } label: {
            Label(String(localized: "activity.share.title", table: "WeeklyRunGuests"), systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier("activity.invite.qr")
    }
    @MainActor private func updateGuestLink(enabled: Bool) async {
        guard !isGuestLinkUpdating else { return }
        detailRevision += 1
        isGuestLinkUpdating = true
        defer { detailRevision += 1; isGuestLinkUpdating = false }
        let result = await socialStore.setWeeklyRunGuestLink(id: run.id, enabled: enabled)
        if let result { detail?.weeklyGuests = result }
        else { cancellationToast = String(localized: "weekly_guests.failed", table: "WeeklyRunGuests") }
        await analyticsManager?.track(.init(.featureExposed, properties: [
            .feature: .string("weekly_run_guest_link"),
            .result: .string(result == nil ? "failure" : enabled ? "enabled" : "revoked")
        ]))
    }

    private var canCancelActivity: Bool {
        (displayedEvent.currentUserCanCancel ?? isCreator) && displayedEvent.status == "scheduled"
            && displayedEvent.startsAt > Date()
            && (detail?.seriesId == nil || (detail?.startedCount ?? 0) == 0)
    }

    var body: some View {
        if invitation == nil {
            detailContent.navigationTitle(displayedEvent.title)
        } else {
            // The invitation presenter owns its stable title through Join.
            detailContent
        }
    }

    private var detailContent: some View {
        List {
            if invitation != nil {
                Section {
                    ActivityEventSummaryView(event: displayedEvent, review: invitation?.context?.review, rosterNames: summaryRosterNames)
                }.listRowSeparator(.hidden)
            }
            if isReviewingInvitation, let invitation {
                Section {
                    LiveGroupJoinConsentView(store: liveGroupStore, invite: invitation.invite,
                                             initialContext: invitation.context, showsSummary: false,
                                             isSubmitting: $isInvitationSubmitting) { accepted in
                        detailRevision += 1
                        detail = accepted
                        onInvitationJoined?(accepted)
                    }
                }.listRowSeparator(.hidden)
            } else {

            if let detail, detail.kind != "adhoc" { personalAttendance(for: detail) }
            if invitation != nil { liveMapRows }
            if isCancelled {
                Section {
                    Label(String(localized: "social.event.cancelled", table: "ActivityCancellation"), systemImage: "calendar.badge.minus")
                    Text(String(localized: "social.event.cancelled.detail", table: "ActivityCancellation"))
                        .foregroundStyle(.secondary)
                }
            }
            if LiveGroupCoachEntry.canOpen(displayedEvent) {
                Section {
                    LiveGroupCoachEntry(event: displayedEvent, entrySource: "event")
                }
            }
            Section {
                if invitation == nil {
                    LabeledContent("Created by", value: displayedEvent.creator.displayName)
                    LabeledContent("When", value: displayedEvent.startsAt.formatted(date: .abbreviated, time: .shortened))
                        .accessibilityIdentifier("activity.event.when")
                    if let pace = displayedEvent.paceNote { LabeledContent("Pace / note", value: pace) }
                }
                if let recurrence = detail?.recurrence {
                    LabeledContent(String(localized: "Repeats", table: "GroupRecurrence"), value: groupRecurrenceSummary(recurrence))
                }
                if let eventEndsAt {
                    LabeledContent("Duration", value: activityDurationLabel(from: displayedEvent.startsAt, to: eventEndsAt))
                        .accessibilityIdentifier("activity.event.duration")
                    LabeledContent("Scheduled end", value: eventEndsAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Results close", value: eventEndsAt.addingTimeInterval(ActivityEventTiming.reconciliationWindow).formatted(date: .abbreviated, time: .shortened))
                }
            }
            if let location = displayedEvent.locationName, invitation == nil || displayedEvent.meetupCoordinate != nil {
                Section {
                    if detail?.participationMode == "hybrid" {
                        Label("Join virtually or meet at:", systemImage: "person.2.wave.2")
                            .font(.headline)
                    } else {
                        Label("Meet at:", systemImage: "mappin.and.ellipse")
                            .font(.headline)
                    }
                    if let coordinate = displayedEvent.meetupCoordinate {
                        ActivityEventMeetingPointView(
                            coordinate: coordinate,
                            locationName: location
                        )
                    } else {
                        Text(location)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Location")
                }
            } else if detail?.participationMode == "hybrid" {
                Section {
                    Label("Join virtually", systemImage: "wifi")
                        .font(.headline)
                }
            }
            if let route = detail?.route {
                Section(String(localized: "record.setup.route", defaultValue: "Route")) {
                    RoutePreviewMap(points: route.directedPoints, showsEndpoints: true)
                        .frame(height: 200)
                        .accessibilityLabel(String(localized: "group.event.route.preview", defaultValue: "Event route preview", table: "GroupEventRoute"))
                    Text(route.name).font(.headline)
                    if let attribution = route.attribution { Text(attribution).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if let compatibility = displayedEvent.compatibility {
                Section("Fit") { AIExplanationView(text: compatibility.explanation) }
            }
            if !displayedEvent.groups.isEmpty {
                Section("Options") {
                    ForEach(displayedEvent.groups) { option in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(option.label).font(.headline)
                            if let distance = option.distanceMeters {
                                Text(MeasurementUnitSystem.metric.distanceString(meters: distance, fractionDigits: 1))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let detail, detail.kind == "adhoc" { personalAttendance(for: detail) }
            if invitation == nil { liveMapRows }
            if let going = displayedEvent.attendeeCount,
               displayedEvent.kind != "adhoc" || detail?.participants?.isEmpty == false {
                let participants = detail?.participants ?? []
                let isAdhoc = displayedEvent.kind == "adhoc"
                let weeklyGuests = detail?.weeklyGuests?.guests ?? []
                let roster = ActivityEventRoster(participants: participants, weeklyGuests: isAdhoc ? [] : weeklyGuests)
                let visibleRoster = showAllParticipants ? roster : roster.preview(including: isAdhoc ? nil : AuthStore.currentUserId)
                Section {
                    if !isAdhoc {
                        HStack(spacing: OutboundSpacing.compact) {
                            attendanceTotals(going: going, arrived: displayedEvent.arrivedCount, finished: displayedEvent.finishedCount)
                            if roster.canExpand {
                                Spacer(minLength: 0)
                                rosterExpansionButton
                            }
                        }
                    }
                    ForEach(visibleRoster.participants) { participant in
                        participantRow(participant)
                    }
                    ForEach(isAdhoc ? weeklyGuests : visibleRoster.weeklyGuests) { guest in
                        LabeledContent(guest.name, value: String(localized: "activity.share.guest", table: "WeeklyRunGuests"))
                    }
                    if !isCancelled, let results, results.status != "scheduled",
                       detail?.participants?.contains(where: { $0.startedAt != nil && $0.person.id == AuthStore.currentUserId }) == true, detail?.currentUserOutcome == nil {
                        Button("I joined without recording") {
                            Task { _ = await socialStore.markActivityEventWithoutRecording(id: run.id) }
                        }
                    }
                } header: {
                    if isAdhoc {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(String(format: String(localized: "%lld of %lld arrived", table: "GroupArrival"),
                                            displayedEvent.arrivedCount ?? participants.filter { $0.arrivedAt != nil && $0.status == "going" }.count, going))
                                Text(String(format: String(localized: "group.activity.counts", table: "GroupActivity"),
                                            going, detail?.startedCount ?? 0,
                                            participants.filter { $0.outcome == "completed" || $0.outcome == "no_recording" }.count))
                            }
                            Spacer()
                            if roster.canExpand {
                                Button(showAllParticipants ? "Less" : "More") { showAllParticipants.toggle() }
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }
            }
            if !isCancelled, isCreator, !visiblePendingInvitations.isEmpty {
                Section("Pending invitations") {
                    ForEach(visiblePendingInvitations) { invitation in
                        HStack(spacing: 12) {
                            SocialProfileAvatar(person: invitation.recipient, entrySource: "activity_pending_invitation")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(invitation.recipient.displayName)
                                Text("Awaiting response")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                invitationToDelete = invitation
                            } label: {
                                if deletingInvitationIDs.contains(invitation.id) {
                                    ProgressView()
                                } else {
                                    Image(systemName: "trash")
                                }
                            }
                            .buttonStyle(.borderless)
                            .disabled(deletingInvitationIDs.contains(invitation.id))
                            .accessibilityLabel("Delete invitation for \(invitation.recipient.displayName)")
                        }
                    }
                }
            }
            Section {
                if displayedEvent.kind == "adhoc", liveGroupStore.currentEvent?.id == run.id, liveGroupStore.hasOpenRoom {
                    if liveGroupStore.canManageRoom {
                        LiveGroupEndRunButton(store: liveGroupStore) { liveGroupStore.end() }
                    } else {
                        Button(String(localized: "run_together.leave", defaultValue: "Leave run"), role: .destructive) {
                            liveGroupStore.leaveRoom()
                            dismiss()
                        }
                    }
                } else if !isCreator && !isAwaitingAttendanceRefresh && ["scheduled", "active"].contains(displayedEvent.status ?? "scheduled") {
                    Button {
                        guard let detail else { return }
                        if detail.currentUserGoing {
                            updateAttendance(attendanceMode: nil)
                        } else {
                            isAttendanceChoicePresented = true
                        }
                    } label: {
                        Label(detail?.currentUserGoing == true ? String(localized: "Leave run") : String(localized: "group.activity.join", table: "GroupActivity"),
                              systemImage: detail?.currentUserGoing == true ? "calendar.badge.minus" : "calendar.badge.checkmark")
                    }
                    .disabled(detail == nil || isUpdatingAttendance || pendingAttendanceAction != nil)
                }

                if canCancelActivity {
                    Button {
                        selectedConnectionIDs.removeAll()
                        isConnectionPickerPresented = true
                    } label: {
                        Label("Invite connections", systemImage: "person.badge.plus")
                    }
                }
                if canShowInvitationQRCode && (!canCancelActivity || !canShareOccurrence) {
                    invitationQRCodeLink
                }
                // The legacy cache is not event-keyed. Invitation details never
                // offer a cached link that may belong to a different run.
                if invitation == nil, !isCancelled, let invitationURL = socialStore.latestInvitationURL {
                    ShareLink(item: String(localized: "Join me for a run on Plainstride: \(invitationURL.absoluteString)")) {
                        Label("Share invitation", systemImage: "square.and.arrow.up")
                    }
                }
            }
            if canCancelActivity {
                Section {
                    Button(role: .destructive) {
                        isCancelConfirmationPresented = true
                    } label: {
                        Label(String(localized: "social.event.cancel", table: "ActivityCancellation"), systemImage: "calendar.badge.minus")
                    }
                    .disabled(isCancelling || detail == nil)
                }
            }
            }
        }
        .overlay(alignment: .top) {
            if let cancellationToast {
                Text(cancellationToast)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
                    .padding(.horizontal, 16)
                    .allowsHitTesting(false)
            }
        }
        .task(id: cancellationToast) {
            guard cancellationToast != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            cancellationToast = nil
        }
        .confirmationDialog(String(localized: "social.event.cancel.title", table: "ActivityCancellation"), isPresented: $isCancelConfirmationPresented, titleVisibility: .visible) {
            if detail?.seriesId != nil {
                Button(String(localized: "Cancel this activity", table: "GroupRecurrence"), role: .destructive) { cancelActivity(scope: "this") }
                Button(String(localized: "Cancel this and following activities", table: "GroupRecurrence"), role: .destructive) { cancelActivity(scope: "following") }
                Button(String(localized: "Cancel entire series", table: "GroupRecurrence"), role: .destructive) { cancelActivity(scope: "series") }
            } else {
            Button(String(localized: "social.event.cancel", table: "ActivityCancellation"), role: .destructive) {
                cancelActivity()
            }
            }
            Button(String(localized: "social.event.keep", table: "ActivityCancellation"), role: .cancel) {}
        } message: {
            Text(String(localized: "social.event.cancel.message", table: "ActivityCancellation"))
        }
        .toolbar {
            if canCancelActivity {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isEditPresented = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .accessibilityLabel("Edit activity")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if canStartActivity {
                Button {
                    startActivity()
                } label: {
                    Label(
                        String(localized: "social.event.start", defaultValue: "Start activity"),
                        systemImage: "figure.run"
                    )
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                }
                .buttonStyle(OutboundButtonStyle(.primary))
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .alert(
            String(localized: "record.location.permission.title", defaultValue: "Enable location"),
            isPresented: $isLocationPermissionPromptPresented
        ) {
            Button(String(localized: "record.location.permission.enable", defaultValue: "Enable location")) {
                enableEventLocation()
            }
            Button(String(localized: "common.close", defaultValue: "Close"), role: .cancel) {
                isActivityStartPendingPermission = false
            }
        } message: {
            Text(String(
                localized: "record.location.permission.message",
                defaultValue: "Outdoor activities need location to map your route and record pace. Grant access to start, or turn it on in Settings if it was denied before."
            ))
        }
        .onChange(of: startLocationManager.authorizationStatus) { _, _ in
            continuePendingEventStartIfReady()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            startLocationManager.refreshForForeground()
            continuePendingEventStartIfReady()
        }
        .sheet(isPresented: $isEditPresented) {
            if let detail {
                CreateActivityEventView(editingActivity: detail, onUpdated: { updated in
                    detailRevision += 1
                    self.detail = updated
                    groupStore.reconcileActivityEvent(updated)
                    if updated.startsAt <= Date() {
                        Task { await socialStore.loadActivityEventResults(id: run.id) }
                    }
                }) {
                    isEditPresented = false
                }
            }
        }
        .confirmationDialog("Choose attendance", isPresented: $isAttendanceChoicePresented, titleVisibility: .visible) {
            Button(displayedEvent.locationName ?? String(localized: "Meet in person")) {
                join(attendanceMode: "in_person")
            }
            if detail?.participationMode == "hybrid" {
                Button("Join virtually") {
                    join(attendanceMode: "virtual")
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete invitation?", isPresented: Binding(
            get: { invitationToDelete != nil },
            set: { if !$0 { invitationToDelete = nil } }
        ), presenting: invitationToDelete) { invitation in
            Button("Delete invitation", role: .destructive) {
                deleteInvitation(invitation)
            }
            Button("Cancel", role: .cancel) {}
        } message: { invitation in
            Text("\(invitation.recipient.displayName) will no longer be able to accept this invitation.")
        }
        .task {
            await analyticsManager?.track(.init(.activityEventDetailOpened, properties: [
                .entrySource: .string(entrySource),
            ]))
        }
        .task(id: pendingAttendanceAction) { [pendingAttendanceAction] in
            if let action = pendingAttendanceAction { await updatePersonalAttendance(action) }
        }
        .task(id: isReviewingInvitation) {
            // A forwardable invitation must never fetch private event detail before Join.
            guard !isReviewingInvitation else { return }
            await refreshDetail()
            if displayedEvent.startsAt <= Date() { await socialStore.loadActivityEventResults(id: run.id) }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                await refreshDetail()
                if displayedEvent.startsAt <= Date() { await socialStore.loadActivityEventResults(id: run.id) }
            }
        }
        .sheet(isPresented: $isConnectionPickerPresented) {
            NavigationStack {
                List {
                    if canShowInvitationQRCode {
                        Section { invitationQRCodeLink }
                    }
                    ForEach(socialStore.connections.filter { $0.status == "accepted" }) { connection in
                        let isGoing = participantIDs.contains(connection.person.id)
                        let isInvited = invitedUserIDs.contains(connection.person.id)
                        let isUnavailable = isGoing || isInvited
                        SocialProfileSelectionRow(person: connection.person, entrySource: "member_invite_picker", isEnabled: !isUnavailable) {
                            if selectedConnectionIDs.contains(connection.person.id) {
                                selectedConnectionIDs.remove(connection.person.id)
                            } else if !isUnavailable {
                                selectedConnectionIDs.insert(connection.person.id)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(connection.person.displayName).foregroundStyle(.primary)
                                    Text(isGoing ? String(localized: "Going") : isInvited ? String(localized: "Sent") : "@\(connection.person.username)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: isUnavailable ? "checkmark.circle.fill" : selectedConnectionIDs.contains(connection.person.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isUnavailable ? .secondary : selectedConnectionIDs.contains(connection.person.id) ? OutboundPalette.companion : .secondary)
                            }
                        }

                        .accessibilityLabel(isGoing ? "\(connection.person.displayName), going" : isInvited ? "\(connection.person.displayName), already invited" : "Select \(connection.person.displayName)")
                    }
                }
                .navigationTitle("Invite friends")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { isConnectionPickerPresented = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            Task {
                                isInviting = true
                                if await socialStore.inviteConnections(Array(selectedConnectionIDs), toActivityEvent: run.id) {
                                    detail = await socialStore.activityEventDetail(id: run.id)
                                    isConnectionPickerPresented = false
                                }
                                isInviting = false
                            }
                        } label: {
                            if isInviting { ProgressView() } else { Text("Invite") }
                        }
                        .disabled(isInviting || selectedConnectionIDs.isEmpty)
                    }
                }
                .task {
                    await socialStore.refreshConnections()
                    await socialStore.loadRemainingConnections()
                }
            }
        }
    }

    @ViewBuilder private var liveMapRows: some View {
        if canManageActivityLiveMap {
            Toggle(String(localized: "group.activity.share_location", table: "GroupActivity"),
                   isOn: Binding(get: { isSharingLiveMapForThisActivity }, set: { enabled in
                if enabled != isSharingLiveMapForThisActivity { toggleActivityLiveMapSharing() }
            }))
            .accessibilityIdentifier("activity.event.share_location")
            .liveLocationSharingNotice(locationNotice, contextID: displayedEvent.id)
            .disabled(liveGroupStore.isJoining || hasDifferentActiveLiveMap)

            if isSharingLiveMapForThisActivity {
                Text(liveGroupStore.statusSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let message = liveGroupStore.lastErrorMessage {
                Text(message)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
    }


    private func refreshDetail() async {
        guard !isReviewingInvitation, !isGuestLinkUpdating, !isUpdatingAttendance, pendingAttendanceAction == nil else { return }
        let account = ActivityAccountBoundary.current
        let revision = detailRevision
        guard let updated = await socialStore.activityEventDetail(id: run.id), updated.id == run.id,
              revision == detailRevision, !Task.isCancelled, account == ActivityAccountBoundary.current else { return }
        let isOpening = detail == nil
        let recoveringRSVP = rsvpRecoveryAccount == account
        detail = updated
        isAwaitingAttendanceRefresh = false
        rsvpRecoveryAccount = nil
        if entrySource == "group_calendar", isOpening || recoveringRSVP {
            groupStore.reconcileCalendarAttendance(updated, account: account, recoveringRSVP: recoveringRSVP)
        } else if recoveringRSVP {
            groupStore.reconcileActivityEvent(updated)
        }
    }

    private var canParticipateInActivity: Bool {
        // Explicit server authorization wins. Older/cached payloads still carry
        // authoritative owner/RSVP state; missing capability is not a denial.
        if let allowed = displayedEvent.canParticipate { return allowed }
        return isCreator || displayedEvent.creator.id == AuthStore.currentUserId
            || (displayedEvent.currentUserGoing ?? false)
    }

    private var canManageActivityLiveMap: Bool {
        guard !isReviewingInvitation else { return false }
        let status = displayedEvent.status ?? "scheduled"
        let eligible = canParticipateInActivity
        return eligible
            && ["scheduled", "active"].contains(status)
    }

    private var isSharingLiveMapForThisActivity: Bool {
        liveGroupStore.isSharing
            && liveGroupStore.activeSession?.activityEventId == run.id
    }

    private var hasDifferentActiveLiveMap: Bool {
        liveGroupStore.isSharing && !isSharingLiveMapForThisActivity
    }

    private func toggleActivityLiveMapSharing() {
        if isSharingLiveMapForThisActivity {
            liveGroupStore.leave()
            return
        }

        locationNotice.request(isValid: { canManageActivityLiveMap && !liveGroupStore.isSharing && !liveGroupStore.isJoining }) {
            Task {
                await analyticsManager?.track(.init(.groupRunJoinAttempted))
                await liveGroupStore.joinActivityEvent(run.id)
                if isSharingLiveMapForThisActivity {
                    await analyticsManager?.track(.init(.groupRunJoined, properties: [
                        .participantCountBucket: .string(ProductAnalyticsBucket.count(liveGroupStore.participants.count))
                    ]))
                }
            }
        }
    }

    private var canStartActivity: Bool {
        guard !isReviewingInvitation, canParticipateInActivity else { return false }
        let status = displayedEvent.status ?? "scheduled"
        return ["scheduled", "active"].contains(status)
            && (Calendar.current.isDateInToday(displayedEvent.startsAt) || status == "active")
    }

    private func startActivity() {
        if activityFlowStore.hasUnfinishedSession {
            presentActivityStart()
            return
        }
        startLocationManager.refreshForForeground()
        guard startLocationManager.isLocationPermissionGranted else {
            isActivityStartPendingPermission = true
            isLocationPermissionPromptPresented = true
            return
        }
        presentActivityStart()
    }

    private func presentActivityStart() {
        isActivityStartPendingPermission = false
        // Every entry point opens the one app-owned flow, including re-entry
        // while another activity is paused, reviewing, saving, or celebrating.
        appNavigationStore.closeAllSharedDestinations()
        dismiss()
        appNavigationStore.prepareActivityEvent(
            displayedEvent, attendanceMode: detail?.currentUserAttendanceMode, startImmediately: true
        )
    }

    private func continuePendingEventStartIfReady() {
        guard isActivityStartPendingPermission,
              isLocationPermissionPromptPresented == false,
              startLocationManager.isLocationPermissionGranted
        else { return }
        presentActivityStart()
    }

    private func enableEventLocation() {
        let locationManager = startLocationManager
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestPermission()
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    @ViewBuilder private func personalAttendance(for detail: ActivityEventDetailDTO) -> some View {
        if detail.kind != "adhoc", isAwaitingAttendanceRefresh {
            EmptyView()
        } else if detail.showsPersonalFinishedStatus {
            Section {
                Label(String(localized: "Finished"), systemImage: "checkmark.circle.fill")
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("activity.attendance.finished")
            }
        } else if detail.currentUserGoing, detail.currentUserAttendanceMode == "in_person" {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let action = detail.attendanceAction(at: context.date)
                let isAdhoc = detail.kind == "adhoc"
                let shownAction = action ?? (isAdhoc && detail.status != "cancelled" ? .arrival(detail.currentUserArrivedAt == nil) : nil)
                if let shownAction {
                    Section {
                        if isAdhoc, detail.currentUserArrivedAt != nil {
                            Label(String(localized: "Arrived", table: "GroupArrival"), systemImage: "checkmark.circle.fill")
                        }
                        Button {
                            guard pendingAttendanceAction == nil, !isUpdatingAttendance, !isAwaitingAttendanceRefresh,
                                  self.detail?.attendanceAction(at: .now) == shownAction else { return }
                            detailRevision += 1
                            pendingAttendanceAction = shownAction
                        } label: {
                            Text(attendanceActionTitle(shownAction, isAdhoc: isAdhoc))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .outboundTapTarget()
                        }
                        .buttonStyle(.borderless)
                        .disabled(action == nil || pendingAttendanceAction != nil || isUpdatingAttendance || isAwaitingAttendanceRefresh)
                        .accessibilityIdentifier(attendanceActionIdentifier(shownAction))
                    }
                }
            }
        }
    }

    private func attendanceActionIdentifier(_ action: ActivityEventAttendanceAction) -> String {
        switch action {
        case .arrival: "activity.arrival.checkin"
        case .finish: "activity.attendance.finish"
        }
    }

    private func attendanceActionTitle(_ action: ActivityEventAttendanceAction, isAdhoc: Bool) -> String {
        switch action {
        case .arrival(true) where isAdhoc: String(localized: "Check in", table: "GroupArrival")
        case .arrival(true): String(localized: "I’m here", table: "GroupArrival")
        case .arrival(false): String(localized: "Undo check-in", table: "GroupArrival")
        case .finish: String(localized: "I’m done", table: "GroupArrival")
        }
    }

    private func attendanceTotals(going: Int, arrived: Int?, finished: Int?) -> some View {
        let summary = if let arrived, let finished {
            String(localized: "event.attendance.totals", defaultValue: "Going \(going) · Arrived \(arrived) · Finished \(finished)", table: "GroupArrival")
        } else {
            String(localized: "event.attendance.going", defaultValue: "Going \(going)", table: "GroupArrival")
        }
        return Text(summary)
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("activity.attendance.totals")
    }

    private var rosterExpansionButton: some View {
        Button {
            showAllParticipants.toggle()
            if showAllParticipants {
                Task {
                    await analyticsManager?.track(.init(.featureExposed, properties: [
                        .feature: .string("activity_event_roster"), .result: .string("opened")
                    ]))
                }
            }
        } label: {
            Text(showAllParticipants
                 ? String(localized: "event.attendance.roster.less", defaultValue: "Less", table: "GroupArrival")
                 : String(localized: "See all"))
        }
        .buttonStyle(OutboundButtonStyle(.quiet))
        .accessibilityIdentifier("activity.attendance.roster.expansion")
    }

    private func participantRow(_ participant: ActivityEventParticipantDTO) -> some View {
        let isAdhoc = displayedEvent.kind == "adhoc"
        let result = results?.participants.first { $0.person.id == participant.person.id }
        return HStack(spacing: 10) {
            SocialProfileAvatar(person: participant.person, entrySource: "group_activity_participants")
                .accessibilityHidden(participant.person.isGuest == true)
            VStack(alignment: .leading, spacing: 2) {
                Text(participant.person.displayName)
                if participant.person.isGuest == true {
                    Text(String(localized: "activity.share.guest", table: "WeeklyRunGuests"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if participant.finishedAt != nil {
                    Label(String(localized: "Finished"), systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.secondary)
                } else if participant.arrivedAt != nil {
                    Label(String(localized: "Arrived", table: "GroupArrival"), systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if participant.person.isGuest != true {
                    let hasRecordingOutcome = participant.outcome == "completed" || participant.outcome == "no_recording"
                    if hasRecordingOutcome {
                        if isAdhoc, participant.finishedAt == nil {
                            Text(String(localized: "group.activity.finished", table: "GroupActivity"))
                                .font(.caption).foregroundStyle(.secondary)
                        } else if !isAdhoc, result?.result == nil, result?.outcome != "no_recording" {
                            Text(participant.outcome == "completed"
                                 ? String(localized: "group.activity.recorded", table: "GroupActivity")
                                 : String(localized: "group.activity.no_activity_saved", table: "GroupActivity"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else if participant.isRecording == true {
                        Text(String(localized: "group.activity.recording", table: "GroupActivity"))
                            .font(.caption).foregroundStyle(.secondary)
                    } else if participant.finishedAt == nil {
                        Text(participant.startedAt == nil ? String(localized: "group.activity.not_started", table: "GroupActivity")
                             : String(localized: "group.activity.started", table: "GroupActivity"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let result {
                    Text(resultLabel(result, isAdhoc: isAdhoc))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: attendanceIcon(participant.attendanceMode))
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(attendanceLabel(participant.attendanceMode))
        }
    }

    private func resultLabel(_ participant: ActivityEventResultParticipantDTO, isAdhoc: Bool) -> String {
        if let result = participant.result {
            let distance = MeasurementUnitSystem.metric.distanceString(meters: result.distanceM ?? 0, fractionDigits: 1)
            if isAdhoc { return String(localized: "Completed · \(distance)") }
            return String(localized: "group.activity.recorded_distance", defaultValue: "Recorded · \(distance)", table: "GroupActivity")
        }
        switch participant.outcome {
        case "no_recording":
            return isAdhoc ? String(localized: "Finished · No activity saved")
                : String(localized: "group.activity.no_activity_saved", table: "GroupActivity")
        case "did_not_participate": return String(localized: "Couldn't participate")
        default: return String(localized: "Waiting for result")
        }
    }

    private func activityDurationLabel(from start: Date, to end: Date) -> String {
        let totalMinutes = max(0, Int(end.timeIntervalSince(start) / 60))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 { return String(localized: "\(minutes) min") }
        if minutes == 0 { return String(localized: "\(hours) hr") }
        return String(localized: "\(hours) hr \(minutes) min")
    }

    private func join(attendanceMode: String) {
        updateAttendance(attendanceMode: attendanceMode)
    }

    private func updatePersonalAttendance(_ action: ActivityEventAttendanceAction) async {
        defer { pendingAttendanceAction = nil }
        let account = ActivityAccountBoundary.current
        let revision = detailRevision
        guard !Task.isCancelled, detail?.attendanceAction(at: .now) == action else { return }
        guard let result = await socialStore.changeActivityEventAttendance(id: run.id, action: action),
              !Task.isCancelled, account == ActivityAccountBoundary.current else { return }

        let saved: Bool
        switch result {
        case .failed:
            guard revision == detailRevision else { return }
            saved = false
        case let .saved(updated):
            saved = true
            if let updated, revision == detailRevision {
                detail = updated
            } else {
                // The owner’s next fresh read will restore the correct action.
                isAwaitingAttendanceRefresh = true
            }
        }

        let refreshFeedback = isAwaitingAttendanceRefresh ? String(localized: "group.event.attendance.refresh_failed") : nil
        switch action {
        case let .arrival(arrived):
            cancellationToast = refreshFeedback ?? (saved
                ? String(localized: arrived ? "You’re checked in." : "Check-in undone.", table: "GroupArrival")
                : String(localized: "Could not update check-in. Try again.", table: "GroupArrival"))
            await analyticsManager?.track(.init(.activityEventArrivalChanged, properties: [
                .selectionType: .string(arrived ? "arrive" : "undo"), .result: .string(saved ? "success" : "failure")
            ]))
        case .finish:
            cancellationToast = refreshFeedback ?? (saved
                ? String(localized: "You’re marked finished.", table: "GroupArrival")
                : String(localized: "Could not update finish. Try again.", table: "GroupArrival"))
            await analyticsManager?.track(.init(.activityEventFinishChanged, properties: [
                .selectionType: .string("finish"), .result: .string(saved ? "success" : "failure")
            ]))
        }
    }

    private func updateAttendance(attendanceMode: String?) {
        guard let detail, !isUpdatingAttendance, !isAwaitingAttendanceRefresh, pendingAttendanceAction == nil else { return }
        detailRevision += 1
        let isJoining = !detail.currentUserGoing
        let account = ActivityAccountBoundary.current
        isUpdatingAttendance = true
        Task {
            defer { isUpdatingAttendance = false }
            guard let result = await socialStore.toggleRSVP(for: detail, attendanceMode: attendanceMode),
                  !Task.isCancelled, account == ActivityAccountBoundary.current else { return }

            let saved: Bool
            switch result {
            case .failed:
                saved = false
                cancellationToast = String(localized: "group.activity.rsvp_error", table: "GroupActivity")
            case let .saved(updated):
                saved = true
                if let updated {
                    self.detail = updated
                    groupStore.reconcileActivityEvent(updated)
                    cancellationToast = String(localized: isJoining ? "group.activity.joined" : "group.activity.left", table: "GroupActivity")
                } else {
                    if detail.kind != "adhoc" { rsvpRecoveryAccount = account }
                    isAwaitingAttendanceRefresh = true
                    cancellationToast = String(localized: "group.event.attendance.refresh_failed")
                    if entrySource == "group_calendar", detail.kind != "adhoc", let groupID = detail.group?.id {
                        let revision = detailRevision
                        // Calendar observes GroupStore even after this detail closes.
                        Task { [groupStore] in
                            guard account == ActivityAccountBoundary.current,
                                  await groupStore.refreshGroup(id: groupID),
                                  account == ActivityAccountBoundary.current,
                                  revision == detailRevision,
                                  groupStore.groups.first(where: { $0.id == groupID })?.upcomingActivities.contains(where: {
                                      $0.id == detail.id && $0.currentUserGoing == isJoining
                                  }) == true else { return }
                            // Calendar is current. The next detail read still restores its controls.
                            rsvpRecoveryAccount = nil
                        }
                    }
                }
                if isJoining { _ = socialRecognitionStore.registerGroupJoin(groupID: "run:\(run.id)") }
            }
            await analyticsManager?.track(.init(.activityEventRSVPResult, properties: [
                .entrySource: .string(entrySource),
                .selectionType: .string(isJoining ? "join" : "leave"),
                .result: .string(saved ? "success" : "failure")
            ]))
        }
    }

    private func cancelActivity(scope: String = "this") {
        guard !isCancelling else { return }
        isCancelling = true
        Task {
            let updated = await socialStore.cancelActivityEvent(id: run.id, scope: scope)
            if detail?.seriesId != nil { await analyticsManager?.track(.init(.activityEventSeriesChanged, properties: [.selectionType: .string(scope), .result: .string(updated == nil ? "failure" : "success")])) }
            await analyticsManager?.track(.init(.activityEventCancellationResult, properties: [
                .entrySource: .string(entrySource),
                .groupRunEnabled: .boolean(displayedEvent.group != nil),
                .result: .string(updated == nil ? "failure" : "success"),
            ]))
            if let updated {
                detail = updated
                cancellationToast = String(localized: "social.event.cancel.success", table: "ActivityCancellation")
                groupStore.reconcileActivityEvent(updated)
            } else {
                cancellationToast = String(localized: "social.event.cancel.failure", table: "ActivityCancellation")
                if let current = await socialStore.activityEventDetail(id: run.id) { detail = current }
            }
            isCancelling = false
        }
    }

    private func deleteInvitation(_ invitation: ActivityEventPendingInvitationDTO) {
        deletingInvitationIDs.insert(invitation.id)
        Task {
            if let updatedDetail = await socialStore.deleteActivityEventInvitation(id: invitation.id, activityEventID: run.id) {
                detail = updatedDetail
            }
            deletingInvitationIDs.remove(invitation.id)
        }
    }

    private func attendanceLabel(_ mode: String?) -> String {
        switch mode {
        case "virtual": String(localized: "Join from anywhere")
        case "in_person": displayedEvent.locationName ?? String(localized: "Meet in person")
        default: String(localized: "Meet up or join from anywhere")
        }
    }

    private func attendanceIcon(_ mode: String?) -> String {
        switch mode {
        case "virtual": "wifi"
        case "in_person": "mappin.and.ellipse"
        default: "person.2.wave.2"
        }
    }
}

private struct PastActivityEventsView: View {
    let events: [ActivityEventDTO]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: OutboundSpacing.standard) {
                ForEach(events) { event in
                    PastActivityEventRow(event: event)
                }
            }
            .padding(OutboundSpacing.screen)
        }
        .background(OutboundPalette.background)
        .navigationTitle("Past activities")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ActivityEventContextIndicators: View {
    let event: ActivityEventDTO
    var attendanceMode: String? = nil
    var iconOnly = false

    private var indicators: [(label: String, icon: String)] {
        var values: [(label: String, icon: String)] = []
        if event.group != nil || event.source?.kind == "group" {
            values.append((String(localized: "Group run", defaultValue: "Group run"), "person.3.fill"))
        } else if let companionLabel {
            values.append((companionLabel, "person.2.fill"))
        }
        if attendanceMode == "virtual" {
            values.append((String(localized: "Virtual", defaultValue: "Virtual"), "wifi"))
        }
        return values
    }

    private var companionLabel: String? {
        switch event.source?.kind {
        case "connection", "directInvitation", "joined", "invitation":
            return String(
                format: String(localized: "social.event.with_person", defaultValue: "With %@"),
                locale: .autoupdatingCurrent,
                event.creator.displayName
            )
        case "createdByYou":
            return (event.attendeeCount ?? 0) > 1
                ? String(localized: "With others", defaultValue: "With others")
                : nil
        default:
            return (event.attendeeCount ?? 0) > 1
                ? String(localized: "With others", defaultValue: "With others")
                : nil
        }
    }

    var body: some View {
        if indicators.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: 6) {
                ForEach(Array(indicators.enumerated()), id: \.offset) { _, indicator in
                    if iconOnly {
                        Image(systemName: indicator.icon)
                            .font(.headline)
                            .foregroundStyle(OutboundPalette.companion)
                            .accessibilityLabel(indicator.label)
                    } else {
                        Label(indicator.label, systemImage: indicator.icon)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(OutboundPalette.companion)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(indicators.map(\.label).joined(separator: ", "))
        }
    }
}

private struct PastActivityEventRow: View {
    let event: ActivityEventDTO

    var body: some View {
        SharedActivityEventButton(event: event, entrySource: "social_past_activity") {
            OutboundCard {
                HStack(spacing: OutboundSpacing.compact) {
                    Image(systemName: "person.2.fill")
                        .foregroundStyle(OutboundPalette.companion)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.title).font(.headline).foregroundStyle(.primary)
                        ActivityEventContextIndicators(event: event)
                        Text(event.startsAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(event.status == "cancelled" ? String(localized: "social.event.cancelled", table: "ActivityCancellation") : event.status == "reconciling" ? String(localized: "Collecting participant results") : String(localized: "View shared results"))
                            .font(.caption.weight(.semibold)).foregroundStyle(OutboundPalette.companion)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

struct SocialNotificationsView: View {
    var showsDismissButton = false
    var initialNotificationID: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var pushNotifications: PushNotificationCoordinator
    @EnvironmentObject private var groupStore: GroupStore
    @EnvironmentObject private var healthImportStore: HealthImportStore
    @State private var selectedNotification: SocialNotificationDTO?
    /// A companion preview promises one destination per presentation. Pushed
    /// destinations can re-run this view's task on the way back, so never
    /// deliver the same initial route twice.
    @State private var didRouteInitialNotification = false

    private var presentationItems: [NotificationCenterPresentationItem] {
        NotificationPresentationPolicy.items(from: socialStore.notifications)
    }

    var body: some View {
        List {
            if presentationItems.isEmpty && healthImportStore.importCandidates.isEmpty {
                ContentUnavailableView("No notifications", systemImage: "bell", description: Text("Connection requests, Cheers, comments, and run invitations appear here."))
            } else {
                ForEach(NotificationCenterTier.allCases) { tier in
                    let items = presentationItems.filter { $0.presentation.tier == tier }
                    if !items.isEmpty || (tier == .needsYou && !healthImportStore.importCandidates.isEmpty) {
                        Section(tier.localizedTitle) {
                            if tier == .needsYou {
                                ForEach(items.filter { $0.presentation.urgencyRank == 0 }) { item in
                                    notificationButton(item)
                                }
                                if !healthImportStore.importCandidates.isEmpty {
                                    healthImportButton
                                }
                                ForEach(items.filter { $0.presentation.urgencyRank != 0 }) { item in
                                    notificationButton(item)
                                }
                            } else {
                                ForEach(items) { item in
                                    notificationButton(item)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(String(localized: "app.notifications.destination", defaultValue: "Notification Center"))
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(String(localized: "common.close", defaultValue: "Close"))
                    .accessibilityIdentifier("NotificationCenterCloseButton")
                }
            }
        }
        .navigationDestination(item: $selectedNotification) { notification in
            notificationDestination(notification)
        }
        .task {
            if !healthImportStore.importCandidates.isEmpty {
                await analyticsManager?.track(.init(.featureExposed, properties: [
                    .feature: .string("health_import_notification_center_item"),
                ]))
            }
            // Companion previews already refer to a loaded durable inbox item.
            // Deliver the promised destination immediately, even on a slow refresh.
            let cachedInitial = initialNotificationID.flatMap { id in socialStore.notifications.first { $0.id == id } }
            if let cachedInitial, !didRouteInitialNotification {
                didRouteInitialNotification = true
                openNotification(cachedInitial)
            }
            await socialStore.refreshNotifications()
            if !didRouteInitialNotification,
               let notificationID = initialNotificationID ?? pushNotifications.pendingNotificationID,
               let notification = socialStore.notifications.first(where: { $0.id == notificationID }) {
                if initialNotificationID != nil { didRouteInitialNotification = true }
                openNotification(notification)
                if initialNotificationID == nil {
                    pushNotifications.consumePendingNotification()
                }
            } else if initialNotificationID == nil, pushNotifications.pendingNotificationID != nil {
                pushNotifications.consumePendingNotification()
            }
            await trackCenterExposure()
            await socialStore.markNotificationsRead()
            await pushNotifications.clearAppIconBadge()
        }
        .refreshable { await socialStore.refreshNotifications() }
    }

    private var healthImportNotificationDetail: String {
        String(
            format: String(
                localized: "health.import.notification.detail",
                defaultValue: "Ready to review: %d"
            ),
            locale: .autoupdatingCurrent,
            healthImportStore.importCandidates.count
        )
    }

    private var healthImportButton: some View {
        Button {
            Task {
                await analyticsManager?.track(.init(.notificationActionSelected, properties: [
                    .section: .string(NotificationCenterTier.needsYou.analyticsValue),
                    .category: .string("health_import"),
                    .selectionType: .string("batched"),
                    .countBucket: .string(ProductAnalyticsBucket.count(healthImportStore.importCandidates.count)),
                ]))
            }
            healthImportStore.isReviewPresented = true
        } label: {
            HStack(alignment: .top, spacing: OutboundSpacing.compact) {
                Image(systemName: "heart.text.clipboard.fill")
                    .font(.title3)
                    .foregroundStyle(Color.primary)
                    .frame(width: 36, height: 36)
                    .background(OutboundPalette.surface, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "health.import.notification.title", defaultValue: "New Apple Health workouts"))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(healthImportNotificationDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .outboundTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityHint(String(localized: "health.import.notification.hint", defaultValue: "Review and choose which workouts to import."))
        .swipeActions {
            if healthImportStore.hasDismissibleCandidates {
                Button(role: .destructive) {
                    healthImportStore.dismissCandidates()
                } label: {
                    Label(String(localized: "common.dismiss", defaultValue: "Dismiss"), systemImage: "xmark")
                }
            }
        }
    }

    private func notificationButton(_ item: NotificationCenterPresentationItem) -> some View {
        HStack(alignment: .top, spacing: OutboundSpacing.compact) {
            if let actor = item.primary.actor {
                SocialProfileAvatar(person: actor, entrySource: "notification_actor")
            } else {
                SocialAvatar(name: "Plainstride", avatarURL: nil)
            }
            Button {
            Task {
                await analyticsManager?.track(.init(.notificationActionSelected, properties: [
                    .section: .string(item.presentation.tier.analyticsValue),
                    .category: .string(item.presentation.category.rawValue),
                    .selectionType: .string(item.notifications.count > 1 ? "aggregated" : "single"),
                    .countBucket: .string(ProductAnalyticsBucket.count(item.notifications.count)),
                ]))
            }
            openNotification(item.primary)
        } label: {
            HStack(alignment: .top, spacing: OutboundSpacing.compact) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(localizedGroupNotificationMessage(item.primary))
                        .font(item.hasUnread ? .body.weight(.semibold) : .body)
                        .foregroundStyle(.primary)
                    if item.additionalCount > 0 {
                        Text(String(
                            format: String(localized: "safety.inbox.additional_count", defaultValue: "%d more"),
                            locale: .autoupdatingCurrent,
                            item.additionalCount
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Text(item.primary.createdAt.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .outboundTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityHint(notificationAccessibilityHint(item.primary))
        }
    }

    private func openNotification(_ notification: SocialNotificationDTO) {
        if NotificationPresentationPolicy.presentation(for: notification.type, objectID: notification.objectId).destination == .liveCheer,
           let sessionID = notification.objectId {
            appNavigationStore.presentLiveCheer(sessionID: sessionID, entrySource: "notification_inbox")
        } else {
            selectedNotification = notification
        }
    }

    private func trackCenterExposure() async {
        await analyticsManager?.track(.init(.notificationCenterOpened, properties: [
            .countBucket: .string(ProductAnalyticsBucket.count(presentationItems.count + (healthImportStore.importCandidates.isEmpty ? 0 : 1))),
        ]))
        for tier in NotificationCenterTier.allCases {
            let itemCount = presentationItems.count { $0.presentation.tier == tier }
                + (tier == .needsYou && !healthImportStore.importCandidates.isEmpty ? 1 : 0)
            guard itemCount > 0 else { continue }
            await analyticsManager?.track(.init(.notificationSectionExposed, properties: [
                .section: .string(tier.analyticsValue),
                .countBucket: .string(ProductAnalyticsBucket.count(itemCount)),
            ]))
        }
    }

    @ViewBuilder
    private func notificationDestination(_ notification: SocialNotificationDTO) -> some View {
        switch NotificationPresentationPolicy.presentation(for: notification.type, objectID: notification.objectId).destination {
        case .liveCheer:
            SocialNotificationDetailView(notification: notification)
        case .connections:
            SocialConnectionsView()
        case .post:
            SocialNotificationActivityView(notification: notification)
        case .runInvitation:
            SocialRunInvitationActionView(notification: notification)
        case .activityEvent:
            if let runID = notification.objectId,
               let run = (socialStore.state.upcomingRuns + socialStore.state.pastEvents).first(where: { $0.id == runID }) {
                ActivityEventDetailView(run: run)
            } else {
                SocialNotificationDetailView(notification: notification)
            }
        case .groupInvitation:
            GroupNotificationInvitationView(notification: notification)
        case .group:
            if let groupID = notification.objectId,
               let group = groupStore.groups.first(where: { $0.id == groupID && $0.isDetailedPayload }) {
                GroupDetailView(group: group)
            } else if let groupID = notification.objectId {
                GroupDirectoryDetailView(groupID: groupID)
            } else {
                SocialNotificationDetailView(notification: notification)
            }
        case .generic:
            SocialNotificationDetailView(notification: notification)
        }
    }

    private func notificationAccessibilityHint(_ notification: SocialNotificationDTO) -> String {
        switch NotificationPresentationPolicy.presentation(for: notification.type, objectID: notification.objectId).destination {
        case .liveCheer: return String(localized: "Opens the live activity")
        case .connections: return String(localized: "Opens Connections")
        case .post: return String(localized: "Opens the activity")
        case .runInvitation: return String(localized: "Opens the invitation")
        case .activityEvent: return String(localized: "Opens the group run")
        case .groupInvitation: return String(localized: "group.notification.open_invitation", defaultValue: "Opens the Group invitation")
        case .group: return String(localized: "group.notification.open", defaultValue: "Opens the Group")
        case .generic: return String(localized: "Opens notification details")
        }
    }
}

private struct GroupNotificationInvitationView: View {
    @EnvironmentObject private var groupStore: GroupStore
    let notification: SocialNotificationDTO
    @State private var resolvedInvitation: GroupInvitationDTO?
    @State private var isLoading = true

    var body: some View {
        Group {
            if let invitation = resolvedInvitation {
                GroupDirectoryDetailView(groupID: invitation.groupId, invitationID: invitation.id)
            } else if isLoading {
                ProgressView(String(localized: "group.loading", defaultValue: "Loading Group…"))
            } else {
                ContentUnavailableView(
                    String(localized: "group.invitation.unavailable.title", defaultValue: "Group invitation unavailable"),
                    systemImage: "envelope.badge",
                    description: Text(String(localized: "group.invitation.unavailable.detail", defaultValue: "This invitation may have expired or been cancelled, or you may no longer have access."))
                )
            }
        }
        .task {
            await groupStore.refreshInvitations()
            resolvedInvitation = groupStore.invitations.first { $0.id == notification.objectId }
            isLoading = false
        }
    }
}

private struct SocialNotificationActivityView: View {
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let notification: SocialNotificationDTO
    @State private var selectedCommentPost: TogetherPostDTO?

    private var post: TogetherPostDTO? {
        guard let postID = notification.objectId else { return nil }
        return socialStore.state.posts.first { $0.id == postID }
    }

    var body: some View {
        ScrollView {
            if let post {
                OutboundCard {
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        HStack(spacing: OutboundSpacing.compact) {
                            SocialProfileAvatar(person: post.user, entrySource: "notification_activity")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(post.user.displayName).font(.headline)
                                ActivityRecencyText(date: post.activityTimestamp)
                            }
                        }

                        Text(post.activity?.title ?? String(localized: "Run")).font(.headline)
                        if let activity = post.activity {
                            if let attribution = activity.eventAttribution {
                                GroupActivityAttributionView(activityType: activity.type ?? "running", attribution: attribution)
                            }
                            SquarePreviewLayout {
                                ZStack(alignment: .bottom) {
                                    SocialRoutePreviewImage(activity: activity, usesLocalPhotos: post.isCurrentUser)
                                    HStack(spacing: 0) {
                                        stat(activity.distanceM.map { measurementPreferences.unitSystem.distanceString(meters: $0, fractionDigits: 1) } ?? "—", String(localized: "Distance"))
                                        stat(activity.durationSecs.map(duration) ?? "—", String(localized: "activity.metric.moving_time", defaultValue: "Moving Time"))
                                        stat(activity.avgPace.map { $0.paceString(for: measurementPreferences.unitSystem) } ?? "—", "Pace")
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(.ultraThinMaterial.opacity(0.5))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .clipped()
                        }
                        if let caption = post.caption, !caption.isEmpty { Text(caption).font(.subheadline) }
                        Button {
                            selectedCommentPost = post
                        } label: {
                            Label("View \(post.commentCount) comments", systemImage: "bubble.left")
                        }
                        .buttonStyle(OutboundButtonStyle(.primary))
                    }
                }
                .padding(OutboundSpacing.screen)
            } else {
                ContentUnavailableView(
                    "Activity unavailable",
                    systemImage: "figure.run",
                    description: Text("This activity may have been removed or is no longer shared with you.")
                )
                .padding(.top, 80)
            }
        }
        .background(OutboundPalette.background)
        .navigationTitle(notification.type == "comment" ? "Comment" : "Cheer")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if post == nil { await socialStore.refresh() }
        }
        .sheet(item: $selectedCommentPost) { SocialCommentsView(post: $0) }
    }

    private func duration(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        return hours > 0 ? "\(hours):\(String(format: "%02d", minutes))" : "\(minutes) min"
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.subheadline.weight(.semibold))
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SocialRunInvitationActionView: View {
    @EnvironmentObject private var socialStore: TogetherStore
    @Environment(\.dismiss) private var dismiss
    let notification: SocialNotificationDTO

    var body: some View {
        List {
            Section {
                Label(localizedGroupNotificationMessage(notification), systemImage: "figure.run")
                LabeledContent("Received", value: notification.createdAt.formatted(date: .abbreviated, time: .shortened))
            }
            Section {
                Button {
                    accept(attendanceMode: "in_person")
                } label: {
                    Label("Meet in person", systemImage: "mappin.and.ellipse")
                }
                Button {
                    accept(attendanceMode: "virtual")
                } label: {
                    Label("Join from anywhere", systemImage: "wifi")
                }
            }
        }
        .navigationTitle("Run invitation")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func accept(attendanceMode: String) {
        Task {
            await socialStore.acceptRunInvitation(notification, attendanceMode: attendanceMode)
            dismiss()
        }
    }
}

private struct SocialNotificationDetailView: View {
    let notification: SocialNotificationDTO

    var body: some View {
        List {
            Label(localizedGroupNotificationMessage(notification), systemImage: "bell")
            LabeledContent("Received", value: notification.createdAt.formatted(date: .abbreviated, time: .shortened))
        }
        .navigationTitle("Notification")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SocialCommentsView: View {
    @FocusState private var focusedInput: String?
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore
    @Environment(\.dismiss) private var dismiss
    let post: TogetherPostDTO
    @State private var draft = ""
    @State private var failedDraft: String?
    @State private var toastMessage: String?

    private var comments: [TogetherCommentDTO] {
        socialStore.commentsByPostID[post.id] ?? post.comments
    }

    private func sendComment() {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        focusedInput = nil
        let body = draft
        draft = ""
        Task {
            if await socialStore.addComment(body, to: post) {
                _ = socialRecognitionStore.registerSupport(for: post.id)
            } else {
                failedDraft = body
                toastMessage = String(localized: "Comment failed to post. Tap to try again.")
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if comments.isEmpty {
                    ContentUnavailableView("No comments yet", systemImage: "bubble.left", description: Text("Add the first bit of encouragement."))
                } else {
                    ForEach(comments) { comment in
                        HStack(alignment: .top, spacing: 12) {
                            SocialProfileAvatar(person: comment.author, entrySource: "social_comment")
                                .environment(\.socialDestinationAction, nil)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(comment.author.displayName).font(.subheadline.weight(.semibold))
                                    Text(comment.createdAt.formatted(.relative(presentation: .named)))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(comment.body)
                            }
                            Spacer()
                            Menu {
                                Button("Report comment", role: .destructive) {
                                    Task { await socialStore.reportComment(comment) }
                                }
                                if comment.canDelete {
                                    Button("Delete comment", role: .destructive) {
                                        Task { await socialStore.deleteComment(comment, from: post) }
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .outboundTapTarget()
                            }
                            .accessibilityLabel("Comment actions")
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    TextField(String(localized: "Add a comment…"), text: $draft)
                        .outboundInputFocus($focusedInput, equals: "draft")
                        .submitLabel(.send)
                        .inputSubmissionAnalytics(.comments)
                        .onSubmit { sendComment() }
                        .textFieldStyle(.roundedBorder)
                    Button {
                        sendComment()
                    } label: {
                        Image(systemName: "paperplane.fill")
                    }
                    .buttonStyle(SocialIconButtonStyle())
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Post comment")
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle("\(String(localized: "Comments")) (\(comments.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(String(localized: "Close comments"))
                }
            }
            .task { await socialStore.loadComments(for: post) }
            .overlay(alignment: .top) {
                if let toastMessage {
                    Button {
                        if let failedDraft { draft = failedDraft }
                        self.toastMessage = nil
                    } label: {
                        Label(toastMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                            .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
            }
        }
    }
}

struct SocialConnectionsView: View {
    @EnvironmentObject private var socialStore: TogetherStore
    @Environment(\.analyticsManager) private var analyticsManager
    let startsAdding: Bool
    let embedded: Bool
    let isActive: Bool
    @State private var searchQuery = ""
    @State private var paginationToast: String?
    @State private var searchToast: String?
    @State private var lastRequestedSearchQuery: String?
    @State private var autocompleteResults: [SocialPersonSearchResultDTO] = []
    @State private var autocompleteFrame: CGRect = .null
    @State private var isAutocompleteLoading = false
    @State private var autocompleteFailed = false
    @State private var submittedSearchQuery = ""
    @State private var showsSearchResults = false
    @State private var showsQRCode = false
    @State private var showsScanner = false
    @FocusState private var isSearchFocused: Bool

    init(
        startsAdding: Bool = false,
        embedded: Bool = false,
        isActive: Bool = true
    ) {
        self.startsAdding = startsAdding
        self.embedded = embedded
        self.isActive = isActive
    }

    private static let pageSize = 20

    private var incomingRequests: [SocialConnectionDTO] {
        socialStore.connections.filter { $0.status == "pending" && $0.direction == "incoming" }
    }

    private var outgoingRequests: [SocialConnectionDTO] {
        socialStore.connections.filter { $0.status == "pending" && $0.direction == "outgoing" }
    }

    private var acceptedConnections: [SocialConnectionDTO] {
        socialStore.connections
            .filter { $0.status == "accepted" }
            .sorted(by: SocialConnectionDTO.previewOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            peopleSearchField
            Divider()
            ZStack(alignment: .top) {
                connectionsList
                if showsAutocomplete {
                    autocompleteDropdown
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .named("social.people.listBounds"))
                        } action: { autocompleteFrame = $0 }
                        .zIndex(1)
                }
            }
            // The List fills this container from the same top-leading origin;
            // its observer and the floating panel therefore share local bounds.
            .coordinateSpace(name: "social.people.listBounds")
        }
        .onChange(of: isActive) { _, active in
            if !active { isSearchFocused = false }
        }
        .onDisappear { isSearchFocused = false }
        .navigationTitle(embedded ? "" : startsAdding
            ? String(localized: "social.create.person", defaultValue: "Add connection")
            : String(localized: "Connections"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embedded {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showsScanner = true
                        } label: {
                            Label(String(localized: "Scan QR code", table: "ConnectionQRCode"), systemImage: "qrcode.viewfinder")
                        }

                        Button {
                            showsQRCode = true
                        } label: {
                            Label("Show my QR code", systemImage: "qrcode")
                        }

                        Button {
                            Task { await inviteByLink() }
                        } label: {
                            Label("Invite by link", systemImage: "square.and.arrow.up")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add connection")
                }
            }
        }
        .task {
            if startsAdding {
                await Task.yield()
                isSearchFocused = true
            }
            await socialStore.refreshConnections()
            await socialStore.refreshBlocks()
        }
        .outboundInputBoundary(isActive: !showsQRCode)
        .navigationDestination(isPresented: $showsQRCode) {
            SocialConnectionQRCodeView()
        }
        .outboundInputBoundary(isActive: !showsSearchResults)
        .navigationDestination(isPresented: $showsSearchResults) {
            SocialPeopleSearchResultsView(initialQuery: submittedSearchQuery)
        }
        .outboundInputBoundary(isActive: !showsScanner)
        .fullScreenCover(isPresented: $showsScanner) {
            SocialConnectionQRScannerView()
        }
        .task(id: searchQuery) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await performAutocompleteSearch()
        }
        .overlay(alignment: .top) {
            if let message = searchToast ?? paginationToast {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: paginationToast)
        .animation(.snappy, value: searchToast)
        .task(id: paginationToast) {
            guard paginationToast != nil else { return }
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            paginationToast = nil
        }
        .task(id: searchToast) {
            guard searchToast != nil else { return }
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            searchToast = nil
        }
    }

    private var peopleSearchField: some View {
        HStack(spacing: OutboundSpacing.compact) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search name or username", text: $searchQuery)
                .outboundInputFocus($isSearchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .inputSubmissionAnalytics(.people)
                .onSubmit { openSubmittedSearch() }
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    autocompleteResults = []
                    autocompleteFailed = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, OutboundSpacing.screen)
        .frame(minHeight: 52)
        .background(.bar)
    }

    private var showsAutocomplete: Bool {
        isSearchFocused && !TogetherStore.normalizedPeopleSearchQuery(searchQuery).isEmpty
    }

    private var autocompleteDropdown: some View {
        VStack(spacing: 0) {
            if isAutocompleteLoading && autocompleteResults.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .accessibilityLabel(String(localized: "Searching for people"))
            } else if autocompleteFailed {
                Button {
                    Task { await performAutocompleteSearch(force: true) }
                } label: {
                    Label(String(localized: "Search failed. Try again."), systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .outboundTapTarget()
                }
                .buttonStyle(.plain)
            } else if autocompleteResults.isEmpty {
                Text(String(localized: "No people found"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 52)
            } else {
                ForEach(Array(autocompleteResults.prefix(5).enumerated()), id: \.element.id) { index, person in
                    SocialPeopleSearchRow(person: person, compact: true) { succeeded in
                        await handleSearchMutation(succeeded: succeeded)
                    }
                    if index < min(autocompleteResults.count, 5) - 1 {
                        Divider().padding(.leading, 58)
                    }
                }
                Button {
                    openSubmittedSearch()
                } label: {
                    HStack {
                        Text(String(localized: "See all results"))
                        Spacer()
                        Image(systemName: "arrow.right")
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, OutboundSpacing.standard)
                    .frame(minHeight: 46)
                    .outboundTapTarget()
                }
                .buttonStyle(.plain)
            }
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
        .padding(.horizontal, OutboundSpacing.screen)
        .padding(.top, 8)
    }

    private var connectionsList: some View {
        List {
            if !incomingRequests.isEmpty {
                Section("Requests") {
                    ForEach(incomingRequests) { connection in
                        connectionRow(connection) {
                            Button {
                                Task { await socialStore.acceptConnection(connection) }
                            } label: {
                                Image(systemName: "checkmark")
                            }
                            .buttonStyle(SocialIconButtonStyle())
                            .disabled(socialStore.pendingConnectionIDs.contains(connection.id))
                            .accessibilityLabel("Accept connection request")

                            Button(role: .destructive) {
                                Task { await socialStore.removeConnection(connection) }
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(SocialIconButtonStyle(tint: .red))
                            .disabled(socialStore.pendingConnectionIDs.contains(connection.id))
                            .accessibilityLabel("Decline connection request")
                        }
                    }
                }
            }

            if !acceptedConnections.isEmpty {
                Section("Connections") {
                    ForEach(acceptedConnections) { connection in
                        connectionRow(connection) {
                            EmptyView()
                        }
                    }
                }
            }

            if socialStore.hasLoadedConnections && acceptedConnections.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(
                            String(localized: "social.people.empty.title", defaultValue: "Find your people"),
                            systemImage: "person.2.circle"
                        )
                        .font(.headline)
                        Text(String(localized: "social.people.empty.description", defaultValue: "Connect with friends to share activities, plan runs, and cheer each other on."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Button {
                            isSearchFocused = true
                            trackDiscoveryAction("find_people")
                        } label: {
                            Label(String(localized: "social.people.find", defaultValue: "Find people"), systemImage: "magnifyingglass")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(OutboundButtonStyle(.primary))

                        Button {
                            trackDiscoveryAction("invite_friend")
                            Task { await inviteByLink() }
                        } label: {
                            Label(String(localized: "social.people.invite", defaultValue: "Invite a friend"), systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))

                        Button {
                            showsScanner = true
                            trackDiscoveryAction("scan_qr")
                        } label: {
                            Label(String(localized: "social.people.scan", defaultValue: "Scan QR"), systemImage: "qrcode.viewfinder")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                    }
                    .padding(.vertical, 8)
                }
            }

            if !outgoingRequests.isEmpty {
                Section("Sent") {
                    ForEach(outgoingRequests) { connection in
                        connectionRow(connection) {
                            Button(role: .destructive) {
                                Task { await socialStore.removeConnection(connection) }
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(SocialIconButtonStyle(tint: .red))
                            .disabled(socialStore.pendingConnectionIDs.contains(connection.id))
                            .accessibilityLabel("Cancel connection request")
                        }
                    }
                }
            }

            if let cursor = socialStore.nextConnectionsCursor {
                Section {
                    AutomaticPaginationRow(pageID: cursor, isReady: !socialStore.isConnectionsLoading) {
                        await loadMoreConnections()
                    }
                }
            }

            if !socialStore.blocks.isEmpty {
                Section("Blocked") {
                    ForEach(socialStore.blocks) { block in
                        HStack {
                            SocialAvatar(name: block.person.displayName, avatarURL: block.person.avatarUrl)
                            Text(block.person.displayName)
                            Spacer()
                            Button {
                                Task { await socialStore.unblock(block) }
                            } label: {
                                Image(systemName: "person.crop.circle.badge.checkmark")
                            }
                            .buttonStyle(SocialIconButtonStyle())
                            .accessibilityLabel("Unblock \(block.person.displayName)")
                        }
                    }
                }
            }

        }
        // The search field lives above the List, so automatic dismissal is not
        // sufficient. Keep native dragging available even for a short list.
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.always, axes: .vertical)
        // Observe the full List bounds, including blank collection-view space,
        // without competing with native rows, refresh or autocomplete controls.
        .outboundDismissKeyboardOnOutsideTap(
            isEnabled: isActive && isSearchFocused,
            dismissOnDownwardDrag: true,
            excludingFrame: showsAutocomplete ? autocompleteFrame : .null
        ) { isSearchFocused = false }
        .accessibilityIdentifier("social.people.connections")
        .refreshable { await socialStore.refreshConnections() }
        .overlay {
            if socialStore.isConnectionsLoading && socialStore.connections.isEmpty {
                ProgressView()
            }
        }
    }

    private func trackDiscoveryAction(_ selection: String) {
        Task {
            await analyticsManager?.track(.init(.socialDiscoveryActionSelected, properties: [
                .selectionType: .string(selection),
                .entrySource: .string("people_empty"),
            ]))
        }
    }

    private func performAutocompleteSearch(force: Bool = false) async {
        let normalizedQuery = TogetherStore.normalizedPeopleSearchQuery(searchQuery)
        guard !normalizedQuery.isEmpty else {
            lastRequestedSearchQuery = nil
            autocompleteResults = []
            autocompleteFailed = false
            await socialStore.searchPeople("")
            return
        }
        // A task cancelled by a raw-text edit may have the same normalized query.
        guard force || isAutocompleteLoading || normalizedQuery != lastRequestedSearchQuery else { return }
        lastRequestedSearchQuery = normalizedQuery
        isAutocompleteLoading = true
        autocompleteFailed = false

        let result = await socialStore.searchPeople(normalizedQuery)
        let outcome: SocialPeopleSearchOutcome?
        switch result {
        case .completed(let completed): outcome = completed
        case .failed: outcome = nil
        case .superseded: return
        }
        guard !Task.isCancelled,
              lastRequestedSearchQuery == normalizedQuery,
              TogetherStore.normalizedPeopleSearchQuery(searchQuery) == normalizedQuery else { return }

        isAutocompleteLoading = false
        autocompleteFailed = outcome == nil
        if outcome != nil {
            autocompleteResults = socialStore.peopleResults
        }

        if outcome == nil {
            lastRequestedSearchQuery = nil
        }
        await analyticsManager?.track(.init(.connectionsSearchCompleted, properties: [
            .sourceType: .string("autocomplete"),
            .inputScript: .string(Self.searchInputScript(normalizedQuery)),
            .queryLengthBucket: .string(ProductAnalyticsBucket.count(normalizedQuery.count)),
            .countBucket: .string(ProductAnalyticsBucket.count(outcome?.count ?? 0)),
            .matchMode: .string(outcome?.matchMode ?? "unavailable"),
            .result: .string(outcome == nil ? "failure" : "success")
        ]))
    }

    private func openSubmittedSearch() {
        isSearchFocused = false
        let normalizedQuery = TogetherStore.normalizedPeopleSearchQuery(searchQuery)
        guard !normalizedQuery.isEmpty else { return }
        submittedSearchQuery = normalizedQuery
        showsSearchResults = true
    }

    private func handleSearchMutation(succeeded: Bool) async {
        searchToast = succeeded
            ? String(localized: "Connection updated")
            : String(localized: "Could not update connection. Try again.")
        if succeeded {
            lastRequestedSearchQuery = nil
            await performAutocompleteSearch(force: true)
        }
    }

    nonisolated private static func searchInputScript(_ query: String) -> String {
        let meaningfulScalars = query.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        }
        let hasHan = meaningfulScalars.contains { $0.properties.isIdeographic }
        let hasNonHan = meaningfulScalars.contains { !$0.properties.isIdeographic }
        if hasHan && hasNonHan { return "mixed" }
        if hasHan { return "han" }
        if meaningfulScalars.allSatisfy(\.isASCII) { return "latin" }
        return "other"
    }

    private func loadMoreConnections() async {
        guard let appendedCount = await socialStore.loadMoreConnections() else {
            paginationToast = String(
                localized: "social.connections.load_more_failed",
                defaultValue: "Could not load more connections. Try again."
            )
            return
        }
        guard appendedCount > 0 else { return }
        let page = Int(ceil(Double(socialStore.connections.count) / Double(Self.pageSize)))
        await analyticsManager?.track(.init(.paginatedListPageLoaded, properties: [
            .sourceType: .string("connections"),
            .countBucket: .string(ProductAnalyticsBucket.count(appendedCount)),
            .pageDepthBucket: .string(ProductAnalyticsBucket.pageDepth(page))
        ]))
    }

    private func connectionRow<Actions: View>(
        _ connection: SocialConnectionDTO,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(spacing: OutboundSpacing.compact) {
            SocialProfileLink(
                person: connection.person,
                connection: connection,
                entrySource: "connections"
            ) {
                HStack(spacing: OutboundSpacing.compact) {
                    SocialAvatar(name: connection.person.displayName, avatarURL: connection.person.avatarUrl)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(connection.person.displayName).font(.headline).foregroundStyle(.primary)
                        Text("@\(connection.person.username)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            actions()
        }
    }

    private func inviteByLink() async {
        guard let url = await socialStore.referralInvitationURL() else { return }
        isSearchFocused = false
        await SystemSharePresenter.present(activityItems: [
            String(localized: "Join me for a run on Plainstride: \(url.absoluteString)"),
        ])
    }

}

struct AddConnectionSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SocialConnectionsView(startsAdding: true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(String(localized: "Close"))
                    }
                }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

private struct SocialPeopleSearchResultsView: View {
    @EnvironmentObject private var socialStore: TogetherStore
    @Environment(\.analyticsManager) private var analyticsManager
    @State private var query: String
    @State private var results: [SocialPersonSearchResultDTO] = []
    @State private var isLoading = false
    @State private var searchFailed = false
    @State private var toastMessage: String?
    @State private var lastRequestedQuery: String?
    @State private var hasPerformedInitialSearch = false
    @FocusState private var isSearchFocused: Bool

    init(initialQuery: String) {
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: OutboundSpacing.compact) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search name or username", text: $query)
                    .outboundInputFocus($isSearchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .inputSubmissionAnalytics(.people)
                    .onSubmit {
                        isSearchFocused = false
                        Task { await search(trigger: "submitted", force: true) }
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                        results = []
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, OutboundSpacing.screen)
            .frame(minHeight: 52)
            .background(.bar)

            Divider()

            List(results) { person in
                SocialPeopleSearchRow(person: person, compact: false) { succeeded in
                    toastMessage = succeeded
                        ? String(localized: "Connection updated")
                        : String(localized: "Could not update connection. Try again.")
                    if succeeded { await search(trigger: "submitted", force: true) }
                }
            }
            .listStyle(.plain)
            .overlay {
                if isLoading && results.isEmpty {
                    ProgressView().accessibilityLabel(String(localized: "Searching for people"))
                } else if searchFailed {
                    ContentUnavailableView {
                        Label(String(localized: "Search failed"), systemImage: "wifi.exclamationmark")
                    } actions: {
                        Button("Try again") { Task { await search(trigger: "submitted", force: true) } }
                    }
                } else if !TogetherStore.normalizedPeopleSearchQuery(query).isEmpty && results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if TogetherStore.normalizedPeopleSearchQuery(query).isEmpty {
                    ContentUnavailableView(
                        String(localized: "Search for people"),
                        systemImage: "person.2",
                        description: Text(String(localized: "Enter a name or username."))
                    )
                }
            }
        }
        .navigationTitle(String(localized: "Search people"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: query) {
            let trigger = hasPerformedInitialSearch ? "autocomplete" : "submitted"
            if hasPerformedInitialSearch {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            await search(trigger: trigger, force: !hasPerformedInitialSearch)
            hasPerformedInitialSearch = true
        }
        .overlay(alignment: .top) {
            if let toastMessage {
                Label(toastMessage, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
                    .padding(.top, 8)
            }
        }
        .task(id: toastMessage) {
            guard toastMessage != nil else { return }
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    private func search(trigger: String, force: Bool = false) async {
        let normalizedQuery = TogetherStore.normalizedPeopleSearchQuery(query)
        guard !normalizedQuery.isEmpty else {
            lastRequestedQuery = nil
            results = []
            searchFailed = false
            return
        }
        // Reissue an in-flight query when a raw-text edit cancels its task.
        guard force || isLoading || normalizedQuery != lastRequestedQuery else { return }
        lastRequestedQuery = normalizedQuery
        isLoading = true
        searchFailed = false

        let result = await socialStore.searchPeople(normalizedQuery)
        let outcome: SocialPeopleSearchOutcome?
        switch result {
        case .completed(let completed): outcome = completed
        case .failed: outcome = nil
        case .superseded: return
        }
        guard !Task.isCancelled,
              lastRequestedQuery == normalizedQuery,
              TogetherStore.normalizedPeopleSearchQuery(query) == normalizedQuery else { return }
        isLoading = false
        searchFailed = outcome == nil
        if let outcome {
            results = socialStore.peopleResults
            await analyticsManager?.track(.init(.connectionsSearchCompleted, properties: [
                .sourceType: .string(trigger),
                .inputScript: .string(Self.searchInputScript(normalizedQuery)),
                .queryLengthBucket: .string(ProductAnalyticsBucket.count(normalizedQuery.count)),
                .countBucket: .string(ProductAnalyticsBucket.count(outcome.count)),
                .matchMode: .string(outcome.matchMode),
                .result: .string("success")
            ]))
        } else {
            lastRequestedQuery = nil
            await analyticsManager?.track(.init(.connectionsSearchCompleted, properties: [
                .sourceType: .string(trigger),
                .inputScript: .string(Self.searchInputScript(normalizedQuery)),
                .queryLengthBucket: .string(ProductAnalyticsBucket.count(normalizedQuery.count)),
                .countBucket: .string(ProductAnalyticsBucket.count(0)),
                .matchMode: .string("unavailable"),
                .result: .string("failure")
            ]))
        }
    }

    nonisolated private static func searchInputScript(_ query: String) -> String {
        let meaningfulScalars = query.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let hasHan = meaningfulScalars.contains { $0.properties.isIdeographic }
        let hasNonHan = meaningfulScalars.contains { !$0.properties.isIdeographic }
        if hasHan && hasNonHan { return "mixed" }
        if hasHan { return "han" }
        if meaningfulScalars.allSatisfy(\.isASCII) { return "latin" }
        return "other"
    }
}

private struct SocialPeopleSearchRow: View {
    @EnvironmentObject private var socialStore: TogetherStore
    let person: SocialPersonSearchResultDTO
    let compact: Bool
    let onMutation: (Bool) async -> Void
    @State private var isMutating = false

    private var socialPerson: SocialPersonDTO {
        SocialPersonDTO(id: person.id, username: person.username, displayName: person.displayName, avatarUrl: person.avatarUrl)
    }

    private var connection: SocialConnectionDTO? {
        guard let relationship = person.relationship else { return nil }
        return SocialConnectionDTO(
            id: relationship.id,
            status: relationship.status,
            direction: relationship.direction,
            person: socialPerson
        )
    }

    var body: some View {
        HStack(spacing: OutboundSpacing.compact) {
            SocialProfileLink(
                person: socialPerson,
                connection: connection,
                entrySource: compact ? "connections_autocomplete" : "connections_search_results"
            ) {
                HStack(spacing: OutboundSpacing.compact) {
                    SocialAvatar(name: person.displayName, avatarURL: person.avatarUrl)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.displayName).font(.headline).foregroundStyle(.primary)
                        Text("@\(person.username)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            relationshipAction
        }
        .padding(.horizontal, compact ? OutboundSpacing.standard : 0)
        .frame(minHeight: 56)
        .disabled(isMutating)
        .opacity(isMutating ? 0.6 : 1)
    }

    @ViewBuilder
    private var relationshipAction: some View {
        switch (person.relationship?.status, person.relationship?.direction) {
        case ("accepted", _):
            Text("Connected")
                .font(.caption)
                .foregroundStyle(.secondary)
        case ("pending", "outgoing"):
            if compact {
                Text("Sent").font(.caption).foregroundStyle(.secondary)
            } else if let connection {
                Button(role: .destructive) { mutate { await socialStore.removeConnection(connection) } } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(SocialIconButtonStyle(tint: .red))
                .accessibilityLabel(String(localized: "Cancel connection request"))
            }
        case ("pending", "incoming"):
            if let connection {
                Button { mutate { await socialStore.acceptConnection(connection) } } label: {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(SocialIconButtonStyle())
                .accessibilityLabel(String(localized: "Accept connection request"))
                if !compact {
                    Button(role: .destructive) { mutate { await socialStore.removeConnection(connection) } } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(SocialIconButtonStyle(tint: .red))
                    .accessibilityLabel(String(localized: "Decline connection request"))
                }
            }
        default:
            Button { mutate { await socialStore.requestConnection(to: person) } } label: {
                Image(systemName: "person.badge.plus")
            }
            .buttonStyle(SocialIconButtonStyle())
            .accessibilityLabel(String(localized: "Connect with \(person.displayName)"))
        }
    }

    private func mutate(_ operation: @escaping () async -> Bool) {
        guard !isMutating else { return }
        isMutating = true
        Task {
            let succeeded = await operation()
            isMutating = false
            await onMutation(succeeded)
        }
    }
}

struct SocialPersonProfileView: View {
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore
    @EnvironmentObject private var recognitionStore: RecognitionStore
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @Environment(\.socialDestinationAction) private var destinationAction
    let person: TogetherPersonDTO
    var username: String? = nil
    private var canReadActivities: Bool { socialStore.canReadProfileActivities(personID: person.id) }
    private var sharedRecognitions: [RecognitionAwardDTO] {
        canReadActivities ? socialStore.profilesByID[person.id]?.recognitions ?? [] : []
    }
    @State private var profileLoadFailed = false

    @Environment(\.analyticsManager) private var analyticsManager
    @State private var posts: [TogetherPostDTO] = []
    @State private var nextCursor: String?
    @State private var isLoadingPosts = false
    @State private var hasLoadedPosts = false
    @State private var toastMessage: String?
    private static let logger = Logger(subsystem: "plainstride.outbound", category: "SocialProfile")

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                VStack(spacing: OutboundSpacing.compact) {
                    SocialAvatar(name: person.displayName, avatarURL: person.avatarUrl)
                        .scaleEffect(2)
                        .frame(width: 80, height: 80)
                    Text(person.displayName).font(.title2.weight(.semibold))
                    if let username { Text("@\(username)").font(.subheadline).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, OutboundSpacing.standard)

                if !sharedRecognitions.isEmpty {
                    Text(String(localized: "social.profile.milestones", defaultValue: "MILESTONES"))
                        .socialSectionLabel()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: OutboundSpacing.compact) {
                            ForEach(sharedRecognitions, id: \.id) { award in
                                let display = recognitionDisplay(for: award.badgeId)
                                VStack(spacing: 6) {
                                    Image(systemName: display.symbolName)
                                        .font(.headline)
                                        .foregroundStyle(Color.primary)
                                        .frame(width: 42, height: 42)
                                        .background(OutboundPalette.surface, in: Circle())
                                    Text(display.title)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.center)
                                        .lineLimit(2)
                                }
                                .frame(width: 86)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }

                Text("RECENT ACTIVITIES").socialSectionLabel()
                if socialStore.profilesByID[person.id] == nil && !canReadActivities {
                    if profileLoadFailed || socialStore.unavailableProfileIDs.contains(person.id) {
                        OutboundCard {
                            Text(String(localized: "social.profile.load_failed", defaultValue: "Could not load this profile. Pull to refresh and try again."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } else if !canReadActivities {
                    OutboundCard {
                        Text(String(localized: "social.profile.connection_required", defaultValue: "Connect to see shared activities."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .task {
                        await analyticsManager?.track(.init(.featureExposed, properties: [
                            .feature: .string("profile_activities_restricted"),
                        ]))
                    }
                } else if isLoadingPosts && posts.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if hasLoadedPosts && posts.isEmpty {
                    OutboundCard {
                        Text("No shared activities yet.").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(posts) { post in
                        Button {
                            if let destinationAction { destinationAction(.socialActivity(post)) }
                            else { appNavigationStore.openSharedDestination(.socialActivity(post)) }
                            Task {
                                await analyticsManager?.track(.init(.activityDetailOpened, properties: [
                                    .sourceType: .string("friend_profile")
                                ]))
                            }
                        } label: {
                            OutboundCard {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if let recognition = post.activity?.recognitions?.first,
                                           let milestone = recognitionStore.display(for: recognition.badgeId)
                                                ?? socialRecognitionStore.display(for: recognition.badgeId) {
                                            RecognitionPill(preview: milestone, compact: true)
                                        }
                                        Text(post.activity?.title ?? String(localized: "Run")).font(.headline).foregroundStyle(.primary)
                                        Text((post.activity?.startedAt ?? post.createdAt).formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                if canReadActivities, let cursor = nextCursor {
                    AutomaticPaginationRow(pageID: cursor) {
                        await loadPosts(cursor: cursor)
                    }
                }

            }
            .padding(OutboundSpacing.screen)
        }
        .background(OutboundPalette.background)
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await refreshProfile()
            if canReadActivities { await loadPosts() }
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
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
        .task(id: "\(person.id):\(socialStore.profileSessionRevision)") {
            await refreshProfile()
        }
        .task(id: "\(person.id):\(socialStore.profileSessionRevision):\(canReadActivities)") {
            posts = []
            nextCursor = nil
            hasLoadedPosts = false
            toastMessage = nil
            guard canReadActivities else { return }
            // Only authorized profiles may use the feed as an immediate/offline fallback.
            posts = socialStore.state.posts.filter { $0.user.id == person.id }
            await loadPosts()
        }
    }

    private func refreshProfile() async {
        profileLoadFailed = false
        do {
            try await socialStore.refreshProfile(personID: person.id)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError),
                  (error as? URLError)?.code != .cancelled else { return }
            logFailure(error, operation: "identity")
            profileLoadFailed = true
            toastMessage = String(localized: "social.profile.load_failed", defaultValue: "Could not load this profile. Pull to refresh and try again.")
        }
    }

    private func loadPosts(cursor: String? = nil) async {
        guard canReadActivities, !isLoadingPosts else { return }
        let sessionRevision = socialStore.profileSessionRevision
        isLoadingPosts = true
        defer { isLoadingPosts = false }
        do {
            let page = try await APIClient.shared.fetchSocialPosts(userID: person.id, cursor: cursor)
            try Task.checkCancellation()
            guard sessionRevision == socialStore.profileSessionRevision, canReadActivities else { return }
            socialStore.cacheProfilePosts(page.posts)
            if cursor == nil { posts = [] }
            let existingIDs = Set(posts.map(\.id))
            let appended = page.posts.filter { !existingIDs.contains($0.id) }
            posts.append(contentsOf: appended)
            nextCursor = page.nextFeedCursor
            hasLoadedPosts = true
            await analyticsManager?.track(.init(.paginatedListPageLoaded, properties: [
                .sourceType: .string("friend_profile"),
                .countBucket: .string(ProductAnalyticsBucket.count(appended.count)),
                .pageDepthBucket: .string(ProductAnalyticsBucket.pageDepth(max(1, Int(ceil(Double(posts.count) / 12.0)))))
            ]))
        } catch {
            guard !Task.isCancelled, !(error is CancellationError),
                  (error as? URLError)?.code != .cancelled else { return }
            guard sessionRevision == socialStore.profileSessionRevision, canReadActivities else { return }
            logFailure(error, operation: "activities")
            if case APIError.http(let status, _, _) = error, status == 404 {
                posts = []
                nextCursor = nil
                // A connection may have changed since the profile was opened.
                await refreshProfile()
                guard canReadActivities else { return }
            }
            toastMessage = String(localized: "social.feed.load_more_failed")
        }
    }

    private func logFailure(_ error: Error, operation: String) {
        guard !Task.isCancelled, !(error is CancellationError),
              (error as? URLError)?.code != .cancelled else { return }
        if case APIError.http(let status, _, _) = error {
            Self.logger.error("Profile \(operation, privacy: .public) failed HTTP=\(status, privacy: .public)")
        } else {
            let code = (error as NSError).code
            Self.logger.error("Profile \(operation, privacy: .public) failed code=\(code, privacy: .public)")
        }
    }

    private func recognitionDisplay(for badgeID: String) -> (title: String, symbolName: String) {
        if let primaryID = RecognitionBadgeID(rawValue: badgeID) {
            let definition = RecognitionStore.definition(for: primaryID)
            return (definition.title, definition.symbolName)
        }
        if let socialID = SocialRecognitionBadgeID(rawValue: badgeID) {
            let preview = socialRecognitionStore.preview(for: socialID)
            return (preview.title, preview.symbolName)
        }
        return (String(localized: "recognition.title", defaultValue: "Recognition"), "sparkles")
    }
}

struct SocialActivityDetailView: View {
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore
    @EnvironmentObject private var recognitionStore: RecognitionStore
    let post: TogetherPostDTO
    @State private var showsComments = false
    @State private var showsCheers = false
    @State private var toastMessage: String?
    @State private var fullPhotoMetadata: [TogetherActivityPhotoDTO]?
    @State private var isLoadingPhotos = true

    private var currentPost: TogetherPostDTO {
        socialStore.state.posts.first(where: { $0.id == post.id }) ?? socialStore.profilePostsByID[post.id] ?? post
    }

    @ViewBuilder
    var body: some View {
        if let activity = currentPost.activity {
            ActivityDetailView(
                activity: activity.savedActivity(
                    postCreatedAt: currentPost.createdAt,
                    photosOverride: fullPhotoMetadata,
                    hidePhotoCoordinates: currentPost.hideRouteEndpoints == true,
                    localPhotosOverride: currentPost.isCurrentUser ? activityStore.activities.first(where: { $0.sync?.serverActivityId == activity.id })?.photos : nil
                ),
                eventAttribution: activity.eventAttribution,
                usesStoredActivity: false,
                hasRecordedRouteTiming: false,
                sharedRouteSplits: activity.route?.splits,
                showsShareControl: currentPost.isCurrentUser,
                showsEditControl: false,
                showsPrivateDetails: false,
                routePublicationActivityID: currentPost.isCurrentUser ? activity.id : nil,
                supplementalContent: AnyView(socialCard),
                bottomContent: AnyView(socialCompanionCard),
                photoPlaceholderCount: isLoadingPhotos
                    ? max(0, activity.totalPhotoCount - (activity.photos?.count ?? 0))
                    : 0,
                socialIndoorArea: activity.indoorArea
            )
            .environmentObject(recognitionStore)
            .environmentObject(socialRecognitionStore)
            .sheet(isPresented: $showsCheers) {
                SocialCheersListView(post: currentPost)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showsComments) {
                SocialCommentsView(post: currentPost)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .task(id: [currentPost.id, String(describing: currentPost.hideRouteEndpoints)]) {
                await loadAllPhotos(for: currentPost)
            }
        } else {
            ContentUnavailableView(
                String(localized: "Activity unavailable"),
                systemImage: "figure.run",
                description: Text(String(localized: "This shared activity is no longer available."))
            )
        }
    }

    private var socialCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            milestoneSection
            SocialProfileLink(person: currentPost.user, entrySource: "social_activity_detail") {
                HStack(spacing: 12) {
                    SocialAvatar(name: currentPost.user.displayName, avatarURL: currentPost.user.avatarUrl)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(currentPost.user.displayName).font(.headline).foregroundStyle(.primary)
                        ActivityRecencyText(date: currentPost.activityTimestamp)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(12)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }

            if let caption = currentPost.caption, !caption.isEmpty {
                Text(caption).font(.body)
            }

            socialActionBar

        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private var milestoneSection: some View {
        let previews = activityMilestones
        if !previews.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(String(
                    localized: "recognition.activity.section_title",
                    defaultValue: "Milestones earned"
                ))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

                ForEach(previews.prefix(3)) { preview in
                    HStack(spacing: 8) {
                        Image(systemName: preview.symbolName)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.orange)
                            .frame(width: 18)
                        Text(preview.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
                if previews.count > 3 {
                    Text("+\(previews.count - 3)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var activityMilestones: [ActivityRecognitionDisplay] {
        let sharedPreviews: [ActivityRecognitionDisplay] = (currentPost.activity?.recognitions ?? []).compactMap { recognition in
            guard let display = recognitionStore.display(for: recognition.badgeId)
                    ?? socialRecognitionStore.display(for: recognition.badgeId) else { return nil }
            return ActivityRecognitionDisplay(
                id: display.id,
                title: display.title,
                symbolName: display.symbolName,
                guideLine: display.guideLine,
                earnedAt: recognition.earnedAt
            )
        }
        let locallyEarned = currentPost.isCurrentUser
            ? currentPost.activity.flatMap { UUID(uuidString: $0.id) }.map { recognitionStore.activityDisplays(for: $0) } ?? []
            : []
        var seen = Set<String>()
        return (sharedPreviews + locallyEarned).filter { seen.insert($0.id).inserted }
    }

    private var socialActionBar: some View {
        OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact, centersItemsVertically: true) {
            Button {
                Task { await toggleCheer() }
            } label: {
                Image(systemName: currentPost.currentUserCheered ? "heart.fill" : "heart")
            }
            .buttonStyle(SocialFeedActionButtonStyle(isActive: currentPost.currentUserCheered))
            .disabled(socialStore.isSocialMutationPending)
            .accessibilityLabel(currentPost.currentUserCheered ? String(localized: "Remove cheer") : String(localized: "Cheer"))
            .accessibilityValue("\(currentPost.reactionCount)")

            if currentPost.reactionCount > 0 {
                SocialCheerAvatarsButton(post: currentPost) {
                    showsCheers = true
                }
            }

            Button { showsComments = true } label: {
                Label("\(currentPost.commentCount)", systemImage: "bubble.left")
            }
            .buttonStyle(SocialFeedActionButtonStyle())
            .accessibilityLabel(String(localized: "Comments"))
            .accessibilityValue("\(currentPost.commentCount)")

        }
    }

    private var socialCompanionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                Text(String(localized: "activity.social.companion.title", defaultValue: "Great hustle."))
                    .font(.subheadline.weight(.semibold))
                Text(String(localized: "activity.guide.companion", defaultValue: "Your companion"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.orange)

            Text(String(localized: "\(currentPost.user.displayName) put in a strong effort. Send a cheer to keep the momentum going!"))
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(Color.orange.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }

    private func toggleCheer() async {
        let addsSupport = !currentPost.currentUserCheered
        guard await socialStore.toggleCheer(on: currentPost) else {
            withAnimation { toastMessage = String(localized: "Could not update cheer. Try again.") }
            return
        }
        if addsSupport { _ = socialRecognitionStore.registerSupport(for: currentPost.id) }
    }

    private func loadAllPhotos(for post: TogetherPostDTO) async {
        fullPhotoMetadata = nil
        guard let activity = post.activity,
              activity.totalPhotoCount > (activity.photos?.count ?? 0) else {
            isLoadingPhotos = false
            return
        }
        isLoadingPhotos = true
        do {
            let response = try await APIClient.shared.fetchSocialPostPhotos(postID: post.id)
            guard !Task.isCancelled else { return }
            fullPhotoMetadata = response.photos
        } catch {
            fullPhotoMetadata = activity.photos
        }
        isLoadingPhotos = false
    }
}

private struct ActivityMilestoneCompactBanner: View {
    let previews: [ActivityRecognitionDisplay]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(previews.prefix(2)) { preview in
                HStack(spacing: 5) {
                    Image(systemName: preview.symbolName)
                        .font(.caption2.weight(.bold))
                    Text(preview.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
            }
            if previews.count > 2 {
                Text("+\(previews.count - 2)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(previews.map(\.title).joined(separator: ", "))
    }
}

private extension TogetherActivityDTO {
    func savedActivity(postCreatedAt: Date, photosOverride: [TogetherActivityPhotoDTO]? = nil, hidePhotoCoordinates: Bool = false, localPhotosOverride: [SavedPhoto]? = nil) -> SavedActivity {
        let duration = max(0, durationSecs ?? 0)
        let resolvedStartedAt = startedAt ?? postCreatedAt.addingTimeInterval(TimeInterval(-duration))
        let resolvedEndedAt = endedAt ?? resolvedStartedAt.addingTimeInterval(TimeInterval(duration))
        let coordinates = isIndoor == true ? [] : route?.coordinates ?? []
        // These timestamps satisfy the map adapter only; the preview has no recorded timing.
        // Social detail must not derive splits or pace coloring from them.
        let routePoints = coordinates.enumerated().compactMap { index, coordinate -> SavedRoutePoint? in
            guard coordinate.count >= 2 else { return nil }
            let progress = coordinates.count > 1 ? Double(index) / Double(coordinates.count - 1) : 0
            let fallbackTimestamp = resolvedStartedAt.addingTimeInterval(TimeInterval(duration) * progress)
            return SavedRoutePoint(
                timestamp: fallbackTimestamp,
                latitude: coordinate[1],
                longitude: coordinate[0],
                altitude: nil,
                verticalAccuracy: nil
            )
        }
        let savedPhotos = (photosOverride ?? photos ?? []).compactMap { photo -> SavedPhoto? in
            guard let clientPhotoID = UUID(uuidString: photo.clientPhotoId),
                  let url = (photo.url ?? photo.thumbnailUrl).map({ APIClient.shared.mediaURL($0) }) else { return nil }
            let coordinate = photo.latitude.flatMap { latitude in
                photo.longitude.map { longitude in
                    SavedCoordinate(latitude: latitude, longitude: longitude)
                }
            }
            return SavedPhoto(
                id: clientPhotoID,
                takenAt: photo.takenAt,
                paceAtShot: photo.paceAtShot,
                hrAtShot: photo.hrAtShot,
                distAtShot: photo.distAtShot ?? 0,
                coordinate: coordinate,
                captureContext: photo.captureContext.flatMap(PhotoCaptureContext.init(rawValue:)) ?? .active,
                relativePath: url.absoluteString,
                remotePhotoId: photo.id,
                remoteUploadedAt: photo.takenAt,
                remoteThumbnailURL: photo.thumbnailUrl.map { APIClient.shared.mediaURL($0).absoluteString }
            )
        }
        return SavedActivity(
            id: UUID(uuidString: id) ?? UUID(),
            activityType: type.flatMap(ActivityType.init(rawValue:)) ?? .running,
            title: title ?? String(localized: "Activity"),
            guideNudge: "",
            reflection: nil,
            createdAt: postCreatedAt,
            startedAt: resolvedStartedAt,
            endedAt: resolvedEndedAt,
            durationSecs: duration,
            distanceM: max(0, distanceM ?? 0),
            avgPace: avgPace,
            elevationGainM: elevationM,
            energyKilocalories: energyKilocalories,
            companionType: ActivityCompanionType(safeDecoding: companionType),
            dogs: dogs ?? [],
            indoor: isIndoor == true ? ActivityIndoorMetadata(isIndoor: true, mode: nil) : nil,
            route: routePoints.isEmpty ? nil : SavedRoute(points: routePoints),
            photos: (localPhotosOverride ?? savedPhotos).map { photo in
                guard isIndoor == true || hidePhotoCoordinates else { return photo }
                return SavedPhoto(id: photo.id, takenAt: photo.takenAt, paceAtShot: photo.paceAtShot,
                                  hrAtShot: photo.hrAtShot, distAtShot: photo.distAtShot,
                                  coordinate: nil, captureContext: photo.captureContext,
                                  relativePath: photo.relativePath, remotePhotoId: photo.remotePhotoId,
                                  remoteUploadedAt: photo.remoteUploadedAt,
                                  remoteThumbnailURL: photo.remoteThumbnailURL, isImported: photo.isImported)
            },
            sync: nil
        )
    }

}

struct SocialCheerAvatarsButton: View {
    let post: TogetherPostDTO
    let action: () -> Void

    private var displayedCheerers: [SocialPersonDTO] {
        Array(post.cheers.prefix(3))
    }

    var body: some View {
        OutboundWrappingFlow(horizontalSpacing: 0, verticalSpacing: 0, centersItemsVertically: true) {
            ForEach(displayedCheerers) { cheerer in
                SocialProfileAvatar(person: cheerer, entrySource: "social_cheer_preview", size: 24)
            }
            Button(action: action) {
                HStack(spacing: 6) {
                    if post.reactionCount > displayedCheerers.count {
                        Text("+\(post.reactionCount - displayedCheerers.count)")
                            .font(.caption2.weight(.semibold))
                    }
                    Text("\(post.reactionCount)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(.primary)
                .outboundTapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "activity.social.cheer_count", defaultValue: "Cheers"))
            .accessibilityValue("\(post.reactionCount)")
            .accessibilityHint(String(localized: "activity.social.cheer_count.hint", defaultValue: "Shows the full list of people who cheered"))
        }
    }

}

struct SocialCheersListView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var socialStore: TogetherStore
    let post: TogetherPostDTO

    private var currentPost: TogetherPostDTO {
        socialStore.state.posts.first { $0.id == post.id }
            ?? socialStore.profilePostsByID[post.id]
            ?? post
    }

    var body: some View {
        NavigationStack {
            Group {
                if currentPost.cheers.isEmpty {
                    ContentUnavailableView(
                        String(localized: "activity.social.cheer_count", defaultValue: "Cheers"),
                        systemImage: "heart",
                        description: Text(String(localized: "activity.social.cheers.empty", defaultValue: "No cheers yet. Be the first to send one."))
                    )
                } else {
                    List(currentPost.cheers) { cheerer in
                        SocialProfileLink(person: cheerer, entrySource: "social_activity_cheers") {
                            HStack(spacing: 12) {
                                SocialAvatar(name: cheerer.displayName, avatarURL: cheerer.avatarUrl)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cheerer.displayName).font(.subheadline.weight(.semibold))
                                    if !cheerer.username.isEmpty {
                                        Text("@\(cheerer.username)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(String(localized: "activity.social.cheer_count", defaultValue: "Cheers"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(String(localized: "Close", defaultValue: "Close"))
                }
            }
        }
        .environment(\.socialDestinationAction, nil)
    }
}

struct SocialAvatar: View {
    let name: String
    let avatarURL: String?
    var size: CGFloat = 40
    @StateObject private var loader: AvatarImageLoader

    init(name: String, avatarURL: String?, size: CGFloat = 40) {
        self.name = name
        self.avatarURL = avatarURL
        self.size = size
        _loader = StateObject(wrappedValue: AvatarImageLoader(url: avatarURL))
    }

    var body: some View {
        Group {
            if let image = loader.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Circle()
                        .fill(OutboundPalette.avatarSurface)
                        .overlay { Circle().strokeBorder(OutboundPalette.primaryText.opacity(0.12), lineWidth: 1) }
                    Text(initials).font(.caption.weight(.semibold)).foregroundStyle(Color.primary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel(name)
        .task(id: avatarURL) { await loader.load(url: avatarURL) }
    }

    private var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }
}

private struct SocialRoutePreviewImage: View {
    @EnvironmentObject private var activityStore: ActivityStore
    let activity: TogetherActivityDTO
    var usesLocalPhotos = false

    @State private var image: UIImage?

    private var primaryPhotoURL: URL? {
        if usesLocalPhotos, let local = activityStore.activities.first(where: {
            $0.sync?.serverActivityId == activity.id || $0.id.uuidString.caseInsensitiveCompare(activity.id) == .orderedSame
        }) {
            return local.photos.first.flatMap { activityStore.imageURL(for: $0) }
        }
        return activity.photos?.first?.thumbnailUrl.map(APIClient.shared.mediaURL(_:))
    }

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let primaryPhotoURL {
                    LocalImageView(url: primaryPhotoURL, maxPixelSize: 720) {
                        mapFallback
                    }
                    .id(primaryPhotoURL)
                } else {
                    mapFallback
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            primaryPhotoURL == nil
                ? (activity.indoorArea != nil ? String(localized: "social.indoor.approximate_area", defaultValue: "Approximate area", table: "SocialIndoor") : (activity.isIndoor == true ? String(localized: "social.indoor.workout", defaultValue: "Indoor workout", table: "SocialIndoor") : String(localized: "Activity route preview")))
                : String(localized: "Activity photo preview")
        )
        // The compact server polyline is already a content identity. Hashing and
        // decoding it belongs in the cache actor, not every main-thread layout.
        .task(id: activity.id + "|" + (activity.route?.encodedPolyline ?? "") + "|" + (primaryPhotoURL?.absoluteString ?? "")) {
            guard primaryPhotoURL == nil, activity.isIndoor != true else { image = nil; return }
            guard let preview = await SocialRoutePreviewCache.shared.image(for: activity),
                  !Task.isCancelled else { return }
            image = preview
        }
    }

    @ViewBuilder
    private var mapFallback: some View {
        if activity.isIndoor == true {
            if let area = activity.indoorArea {
                SocialIndoorAreaMap(area: area)
            } else {
                IndoorWorkoutPlaceholder(isRunning: activity.type == nil || activity.type == "running")
            }
        } else if let image {
            Image(uiImage: image).resizable().scaledToFit()
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        LinearGradient(
            colors: [OutboundPalette.companion.opacity(0.28), OutboundPalette.background],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(OutboundPalette.companion.opacity(0.65))
        }
    }
}

private struct SquarePreviewLayout: Layout {
    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let side = proposal.width ?? proposal.height ?? 0
        return CGSize(width: side, height: side)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let squareProposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: squareProposal)
        }
    }
}

private actor SocialRoutePreviewCache {
    static let shared = SocialRoutePreviewCache()

    private static let imageSize = CGSize(width: 720, height: 720)
    private static let maxRoutePoints = 360
    private static let memoryLimit = 12

    private var memory: [String: UIImage] = [:]
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var generationTail: Task<Void, Never> = Task {}

    static func cacheKey(for activity: TogetherActivityDTO) -> String {
        let coordinates = activity.route?.coordinates ?? []
        let stride = max(1, Int(ceil(Double(coordinates.count) / Double(maxRoutePoints))))
        let sampledCoordinates = coordinates.enumerated().compactMap { index, coordinate in
            index.isMultiple(of: stride) || index == coordinates.count - 1
                ? coordinate
                : nil
        }
        let routeSignature = sampledCoordinates.map { coordinate in
            coordinate.prefix(2).map { String(format: "%.6f", $0) }.joined(separator: ",")
        }.joined(separator: ";")
        let raw = "v6|\(activity.id)|\(coordinates.count)|\(routeSignature)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func image(for activity: TogetherActivityDTO) async -> UIImage? {
        let key = Self.cacheKey(for: activity)
        if let image = memory[key] { return image }
        if let data = Self.readCachedData(for: key),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceShouldCacheImmediately: true,
               kCGImageSourceThumbnailMaxPixelSize: Int(Self.imageSize.width),
           ] as CFDictionary) {
            let image = UIImage(cgImage: decoded)
            remember(image, for: key)
            return image
        }
        if let task = inFlight[key] { return await task.value }

        let previous = generationTail
        let task = Task<UIImage?, Never> { [weak self] in
            _ = await previous.value
            guard let self else { return nil }
            return await self.generate(activity: activity, key: key)
        }
        inFlight[key] = task
        generationTail = Task { _ = await task.value }
        let image = await task.value
        inFlight[key] = nil
        return image
    }

    private func generate(activity: TogetherActivityDTO, key: String) async -> UIImage? {
        let coordinates = (activity.route?.coordinates ?? []).compactMap { value -> CLLocationCoordinate2D? in
            guard value.count >= 2,
                  value[0].isFinite,
                  value[1].isFinite,
                  (-180...180).contains(value[0]),
                  (-90...90).contains(value[1]) else { return nil }
            return CLLocationCoordinate2D(latitude: value[1], longitude: value[0])
        }
        guard coordinates.count > 1 else { return nil }

        let stride = max(1, Int(ceil(Double(coordinates.count) / Double(Self.maxRoutePoints))))
        let route = coordinates.enumerated().compactMap { index, coordinate in
            index.isMultiple(of: stride) || index == coordinates.count - 1
                ? coordinate
                : nil
        }

        let options = MKMapSnapshotter.Options()
        options.size = Self.imageSize
        options.scale = 1
        options.mapType = .standard
        options.pointOfInterestFilter = .excludingAll
        options.showsBuildings = false
        // Fit the route to the snapshot's aspect ratio before adding breathing room.
        // Passing an independently padded MKCoordinateRegion lets MapKit adjust the
        // region again for the image size, which can place the final point outside
        // the rendered image on tall or asymmetric routes.
        options.mapRect = Self.mapRect(for: route, size: Self.imageSize)
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }

        let projectedRoute = route.map(snapshot.point(for:))
        // imageSize is a pixel budget, not a device-scaled point budget.
        // Twelve decoded 720px previews cost roughly 24MB, even on a 3x device.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: Self.imageSize, format: format)
        let image = renderer.image { context in
            snapshot.image.draw(in: CGRect(origin: .zero, size: Self.imageSize))
            let path = CGMutablePath()
            for (index, point) in projectedRoute.enumerated() {
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.cgContext.addPath(path)
            context.cgContext.setStrokeColor(UIColor.white.withAlphaComponent(0.92).cgColor)
            context.cgContext.setLineWidth(14)
            context.cgContext.setLineCap(.round)
            context.cgContext.setLineJoin(.round)
            context.cgContext.strokePath()
            context.cgContext.addPath(path)
            context.cgContext.setStrokeColor(UIColor.systemOrange.cgColor)
            context.cgContext.setLineWidth(8)
            context.cgContext.strokePath()
        }
        guard let data = image.jpegData(compressionQuality: 0.82) else { return nil }
        remember(image, for: key)
        Self.writeCachedData(data, for: key)
        return image
    }

    private static func mapRect(for coordinates: [CLLocationCoordinate2D], size: CGSize) -> MKMapRect {
        let rect = coordinates.reduce(MKMapRect.null) { rect, coordinate in
            let point = MKMapPoint(coordinate)
            return rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }

        guard !rect.isNull, rect.width > 0, rect.height > 0,
              size.width > 0, size.height > 0 else { return rect }

        // Fit the camera to the area above the stats strip. Leave projected
        // coordinates untouched: transforming only the line detaches it from
        // the roads and paths in the snapshot beneath it.
        let drawingBounds = CGRect(x: 24, y: 24, width: size.width - 48, height: size.height - 184)
        let mapUnitsPerPoint = max(
            rect.width / drawingBounds.width,
            rect.height / drawingBounds.height
        ) * 1.12
        let width = mapUnitsPerPoint * size.width
        let height = mapUnitsPerPoint * size.height
        return MKMapRect(
            x: rect.midX - drawingBounds.midX * mapUnitsPerPoint,
            y: rect.midY - drawingBounds.midY * mapUnitsPerPoint,
            width: width,
            height: height
        )
    }

    private func remember(_ image: UIImage, for key: String) {
        memory[key] = image
        if memory.count > Self.memoryLimit, let oldest = memory.keys.first {
            memory.removeValue(forKey: oldest)
        }
    }

    private static func cacheDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("SocialRoutePreviews", isDirectory: true)
    }

    private static func readCachedData(for key: String) -> Data? {
        guard let directory = cacheDirectory() else { return nil }
        return try? Data(contentsOf: directory.appendingPathComponent("\(key).jpg"))
    }

    private static func writeCachedData(_ data: Data, for key: String) {
        guard let directory = cacheDirectory() else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent("\(key).jpg"), options: .atomic)
    }
}

private struct SocialMilestoneCard: View {
    let preview: SocialRecognitionPreview

    var body: some View {
        OutboundCard {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.orange, .yellow],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: preview.symbolName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 42, height: 42)
                .shadow(color: .orange.opacity(0.22), radius: 7, y: 3)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Milestone unlocked")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.orange)
                    Text(preview.title)
                        .font(.headline)
                    Text(preview.guideLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SocialFeedActionButtonStyle: ButtonStyle {
    var isActive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isActive ? Color.pink : Color.secondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(
                (isActive ? Color.pink : OutboundPalette.companion)
                    .opacity(configuration.isPressed ? 0.18 : 0.08),
                in: Capsule()
            )
            .contentShape(Capsule())
    }
}

private struct SocialIconButtonStyle: ButtonStyle {
    var tint: Color = OutboundPalette.companion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(tint.opacity(configuration.isPressed ? 0.2 : 0.1), in: Circle())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension Text {
    func socialSectionLabel() -> some View {
        font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }
}

func localizedGroupNotificationMessage(_ notification: SocialNotificationDTO) -> String {
    let actorName = notification.actor?.displayName ?? String(localized: "group.notification.someone", defaultValue: "Someone")
    switch notification.type {
    case "connectionRequest":
        return String(format: String(localized: "social.notification.request", defaultValue: "%@ wants to connect."), actorName)
    case "connectionAccepted":
        return String(format: String(localized: "social.notification.connected", defaultValue: "%@ accepted your connection request."), actorName)
    case "invitationAccepted":
        return String(format: String(localized: "social.notification.invitation_accepted", defaultValue: "%@ accepted your activity invitation."), actorName)
    case "cheer":
        return String(format: String(localized: "social.notification.cheered", defaultValue: "%@ cheered your activity."), actorName)
    case "comment":
        return String(format: String(localized: "social.notification.commented", defaultValue: "%@ commented on your activity."), actorName)
    case "liveCheerInvitation":
        return String(format: String(localized: "social.notification.live_cheer", defaultValue: "%@ invited you to cheer them on."), actorName)
    case "activityEventJoined":
        // The current API stores the event title inside its message. Strip only
        // the known envelope; never translate the participant or event name.
        let prefix = "\(notification.actor?.displayName ?? "") joined "
        if notification.actor != nil, notification.message.hasPrefix(prefix) {
            var title = String(notification.message.dropFirst(prefix.count))
            if title.hasSuffix(".") { title.removeLast() }
            return String(format: String(localized: "social.notification.joined", defaultValue: "%@ joined %@."), actorName, title)
        }
        // Preserve the original event information when an older envelope cannot be parsed.
        return notification.message
    case "groupJoinRequest":
        return String(localized: "A Group membership request is ready for review.", table: "GroupMembership")
    case "groupJoinRequestApproved":
        return String(localized: "Your Group membership request was approved.", table: "GroupMembership")
    case "groupJoinRequestDenied":
        return String(localized: "Your Group membership request was declined.", table: "GroupMembership")
    case "groupInvitation":
        return String(format: String(localized: "group.notification.invitation", defaultValue: "%@ invited you to a Group."), actorName)
    case "groupInvitationAccepted":
        return String(format: String(localized: "group.notification.accepted", defaultValue: "%@ joined your Group."), actorName)
    case "groupCheer":
        return String(format: String(localized: "group.notification.cheer", defaultValue: "%@ sent you a Cheer."), actorName)
    case "groupWeeklyGoalCompleted":
        let suffix = " completed this week’s focus."
        if notification.message.hasSuffix(suffix) {
            let groupName = String(notification.message.dropLast(suffix.count))
            return String(format: String(localized: "social.notification.weekly_complete", defaultValue: "%@ completed this week’s focus."), groupName)
        }
        return String(localized: "group.notification.weekly_complete", defaultValue: "Your Group completed this week’s theme.")
    case "groupOwnershipTransferred":
        return String(format: String(localized: "group.notification.ownership", defaultValue: "%@ made you the Group owner."), actorName)
    default:
        return notification.message
    }
}

private enum SocialFeedRow: Identifiable, Equatable {
    case header(Data)
    case post(TogetherPostDTO)
    case pagination(SocialFeedPageRequest, isReady: Bool)

    var id: String {
        switch self {
        case .header: "feed_header"
        case .post(let post): "post_" + post.id
        case .pagination: "feed_pagination"
        }
    }
}
