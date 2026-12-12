#if OUTBOUND_ENABLE_SOCIAL
import SwiftUI

struct ActivityFeedView: View {
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var socialStore: SocialStore
    @EnvironmentObject private var socialRecognitionStore: SocialRecognitionStore
    let bottomContentInset: CGFloat
    @State private var selectedScope: SocialFeedScope = .squad
    @State private var showingRelayComposer = false
    @State private var selectedCommentPost: SocialFeedPost?
    @State private var routePrompt: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    socialCommandBar
                    if let socialHighlight = socialRecognitionStore.highlight {
                        SocialRecognitionCard(preview: socialHighlight)
                    }
                    crewPulseStrip
                    scopePicker
                    PrivacyControlCard(visibility: $socialStore.defaultVisibility)

                    if let latestActivity = activityStore.activities.first {
                        ShareLatestRunCard(
                            activity: latestActivity,
                            activityStore: activityStore,
                            isShared: socialRecognitionStore.sharedActivityIDs.contains(latestActivity.id)
                        ) {
                            toggleShared(latestActivity)
                        }
                    }

                    if let routePrompt {
                        SocialStatusCard(symbol: "arrow.triangle.turn.up.right.circle.fill", title: "Route prompt saved", message: routePrompt)
                    }

                    if !socialStore.reportedContentIDs.isEmpty || !socialStore.blockedPersonIDs.isEmpty {
                        SocialStatusCard(
                            symbol: "checkmark.shield.fill",
                            title: "Local safety controls active",
                            message: "\(socialStore.reportedContentIDs.count) report\(socialStore.reportedContentIDs.count == 1 ? "" : "s") and \(socialStore.blockedPersonIDs.count) block\(socialStore.blockedPersonIDs.count == 1 ? "" : "s") are hidden in this preview."
                        )
                    }

                    feedRows
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .safeAreaInset(edge: .bottom) {
                Color.clear
                    .frame(height: bottomContentInset)
                    .allowsHitTesting(false)
            }
            .background(Color(.systemGroupedBackground))
            .connectionsToolbar()
            .navigationTitle(String(localized: "social.title", defaultValue: "Social"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingRelayComposer = true } label: {
                        Image(systemName: "person.badge.plus")
                    }
                    .accessibilityLabel(String(localized: "social.invite_runner", defaultValue: "Invite Runner"))
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button { } label: {
                        Image(systemName: "bell.badge")
                    }
                    .accessibilityLabel(String(localized: "social.notifications", defaultValue: "Notifications"))
                }
            }
            .sheet(isPresented: $showingRelayComposer) {
                RelayComposerSheet { routeLabel, windowLabel, audienceLabel in
                    socialStore.createRelay(routeLabel: routeLabel, windowLabel: windowLabel, audienceLabel: audienceLabel)
                    _ = socialRecognitionStore.toggleGroupMembership(groupID: "relay-preview")
                }
            }
            .sheet(item: $selectedCommentPost) { post in
                CommentThreadSheet(
                    post: post,
                    comments: socialStore.comments(for: post.id)
                ) { text in
                    socialStore.addComment(text, to: post.id)
                }
            }
        }
    }

    private var socialCommandBar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "social.crew_pulse", defaultValue: "Crew Pulse"))
                        .font(.title3.bold())
                    Text(String(localized: "social.running_now", defaultValue: "4 running now"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button { showingRelayComposer = true } label: {
                    Label(String(localized: "social.start_relay", defaultValue: "Start Relay"), systemImage: "bolt.fill")
                        .font(.subheadline.bold())
                }
                .buttonStyle(OutboundButtonStyle(.primary))
            }

            HStack(spacing: 10) {
                SocialMetricPill(value: "12", label: String(localized: "social.metric.active", defaultValue: "active"), symbol: "figure.run")
                SocialMetricPill(value: "8", label: String(localized: "social.metric.cheers", defaultValue: "cheers"), symbol: "hands.clap.fill")
                SocialMetricPill(value: "3", label: String(localized: "social.metric.invites", defaultValue: "invites"), symbol: "link")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var crewPulseStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(SocialSeed.people) { person in
                    CrewPulseAvatar(person: person)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var scopePicker: some View {
        Picker(String(localized: "social.scope", defaultValue: "Social Scope"), selection: $selectedScope) {
            ForEach(SocialFeedScope.allCases) { scope in
                Text(scope.rawValue).tag(scope)
            }
        }
        .pickerStyle(.segmented)
    }

    // Keep all feed entries as direct children of the outer lazy stack. Nested lazy stacks
    // create a second layout/cache boundary and make scrolling noticeably less smooth.
    @ViewBuilder
    private var feedRows: some View {
        switch selectedScope {
        case .squad:
            squadFeedRows
        case .groups:
            groupsAndChallengesRows
        case .rivals:
            rivalBoardRows
        }
    }

    @ViewBuilder
    private var squadFeedRows: some View {
        ForEach(socialStore.relayInvites) { invite in
            RelayInviteCard(invite: invite)
        }

        ForEach(SocialSeed.feedPosts) { post in
            if !socialStore.blockedPersonIDs.contains(post.author.id) && !socialStore.reportedContentIDs.contains(post.id) {
                SocialFeedPostCard(
                    post: post,
                    isCheered: socialStore.cheeredPostIDs.contains(post.id),
                    commentCount: socialStore.commentCount(for: post),
                    onCheer: {
                        toggleCheer(for: post)
                    },
                    onComment: {
                        selectedCommentPost = post
                    },
                    onRunRoute: {
                        routePrompt = "\(post.activity.routeName) is queued as a route idea for your next start."
                    },
                    onReport: {
                        socialStore.reportContent(post.id)
                    },
                    onBlock: {
                        socialStore.blockPerson(post.author.id)
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var groupsAndChallengesRows: some View {
        ForEach(SocialSeed.groups) { group in
            SocialGroupCard(
                group: group,
                isJoined: socialRecognitionStore.joinedGroupIDs.contains(group.id)
            ) {
                toggleGroup(group)
            }
        }

        ForEach(SocialSeed.challenges) { challenge in
            SocialChallengeCard(
                challenge: challenge,
                isJoined: socialStore.joinedChallengeIDs.contains(challenge.id)
            ) {
                socialStore.toggleChallenge(challenge.id)
            }
        }
    }

    @ViewBuilder
    private var rivalBoardRows: some View {
        RivalryHeaderCard(hasClaimedEdge: socialRecognitionStore.claimedRivalEdge) {
            _ = socialRecognitionStore.claimRivalEdge()
        }

        ForEach(SocialSeed.rivals) { rival in
            RivalRow(rival: rival)
        }
    }

    private func toggleCheer(for post: SocialFeedPost) {
        if socialStore.toggleCheer(for: post.id) {
            _ = socialRecognitionStore.registerCheer(for: post.id)
        }
    }

    private func toggleGroup(_ group: SocialGroup) {
        _ = socialRecognitionStore.toggleGroupMembership(groupID: group.id)
    }

    private func toggleShared(_ activity: SavedActivity) {
        _ = socialRecognitionStore.toggleShare(for: activity)
    }
}
private struct SocialMetricPill: View {
    let value: String
    let label: String
    let symbol: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.caption.bold())
                .foregroundStyle(.orange)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.callout.bold())
                    .monospacedDigit()
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct PrivacyControlCard: View {
    @Binding var visibility: SocialVisibility

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Default visibility", systemImage: "lock.shield.fill")
                    .font(.subheadline.bold())
                Spacer()
                Text("Local preview")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }

            Picker("Default visibility", selection: $visibility) {
                ForEach(SocialVisibility.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct SocialStatusCard: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(.green)
                .frame(width: 34, height: 34)
                .background(.green.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.bold())
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct CrewPulseAvatar: View {
    let person: SocialPerson

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                AvatarCircle(initials: person.initials, tint: person.tint, size: 58)
                    .overlay {
                        Circle()
                            .stroke(person.isRunning ? Color.green : Color.clear, lineWidth: 3)
                    }

                Circle()
                    .fill(person.isRunning ? Color.green : Color(.systemGray3))
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Color(.systemGroupedBackground), lineWidth: 2))
            }

            Text(person.firstName)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .frame(width: 68)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: person.isRunning ? "social.person.running" : "social.person.offline", defaultValue: "\(person.firstName), \(person.isRunning ? "running" : "offline")"))
    }
}

private struct ShareLatestRunCard: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let activity: SavedActivity
    let activityStore: ActivityStore
    let isShared: Bool
    let onToggleShare: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            thumbnail

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                    Text(isShared ? String(localized: "social.shared_with_squad", defaultValue: "Shared with Squad") : String(localized: "social.ready_to_share", defaultValue: "Ready to Share"))
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                }

                Text(activity.title)
                    .font(.headline)
                    .lineLimit(1)

                HStack(spacing: 10) {
                    SocialStat(symbol: "figure.run", value: measurementPreferences.unitSystem.distanceString(meters: activity.distanceM))
                    SocialStat(symbol: "timer", value: activity.durationSecs.formatted())
                    if let pace = activity.avgPace {
                        SocialStat(symbol: "speedometer", value: pace.paceString(for: measurementPreferences.unitSystem))
                    }
                }
            }

            Spacer(minLength: 0)

            Button(isShared ? String(localized: "social.posted", defaultValue: "Posted") : String(localized: "social.share", defaultValue: "Share")) {
                onToggleShare()
            }
            .font(.subheadline.bold())
            .buttonStyle(.borderedProminent)
            .tint(isShared ? .green : .orange)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let photo = activity.photos.first, let url = activityStore.imageURL(for: photo) {
            LocalImageView(url: url, maxPixelSize: 128) {
                Color.orange.opacity(0.18)
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            RouteMiniTile()
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct RelayInviteCard: View {
    let invite: SocialRelayInvite

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "bolt.fill")
                .font(.title3.bold())
                .foregroundStyle(.green)
                .frame(width: 42, height: 42)
                .background(.green.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 5) {
                Text(String(localized: "social.relay.created", defaultValue: "Relay invite created"))
                    .font(.headline)
                Text("\(invite.routeLabel) - \(invite.windowLabel) - \(invite.audienceLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            LiveBadge()
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct SocialFeedPostCard: View {
    let post: SocialFeedPost
    let isCheered: Bool
    let commentCount: Int
    let onCheer: () -> Void
    let onComment: () -> Void
    let onRunRoute: () -> Void
    let onReport: () -> Void
    let onBlock: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AvatarCircle(initials: post.author.initials, tint: post.author.tint, size: 44)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(post.author.fullName)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        if post.isLive {
                            LiveBadge()
                        }
                    }

                    Text(post.context)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Menu {
                    Button(String(localized: "social.post.report", defaultValue: "Report post"), systemImage: "exclamationmark.bubble") {
                        onReport()
                    }
                    Button(String(localized: "social.post.block", defaultValue: "Block \(post.author.firstName)"), systemImage: "person.crop.circle.badge.xmark", role: .destructive) {
                        onBlock()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(Color(.tertiarySystemGroupedBackground), in: Circle())
                        .outboundTapTarget()
                }
                .accessibilityLabel(String(localized: "social.post.options", defaultValue: "Post options"))
            }

            Text(post.caption)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)

            RoutePreviewCard(post: post)

            HStack(spacing: 10) {
                SocialActionButton(
                    title: isCheered ? String(localized: "social.cheered", defaultValue: "Cheered") : String(localized: "social.cheer", defaultValue: "Cheer"),
                    symbol: "hands.clap.fill",
                    isActive: isCheered,
                    action: onCheer
                )

                SocialActionButton(title: "\(commentCount)", symbol: "bubble.left.fill", isActive: false, action: onComment)
                SocialActionButton(title: String(localized: "social.run_it", defaultValue: "Run it"), symbol: "arrow.triangle.turn.up.right.circle.fill", isActive: false, action: onRunRoute)

                Spacer()

                Text("\(post.cheers + (isCheered ? 1 : 0))")
                    .font(.caption.bold())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct RoutePreviewCard: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let post: SocialFeedPost

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: post.gradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RouteLineShape()
                .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .padding(18)

            HStack(spacing: 10) {
                SocialStat(symbol: "figure.run", value: post.activity.distanceText(unitSystem: measurementPreferences.unitSystem))
                SocialStat(symbol: "timer", value: post.activity.duration)
                SocialStat(symbol: "speedometer", value: post.activity.paceText(unitSystem: measurementPreferences.unitSystem))
            }
            .padding(10)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(10)
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            Text(post.activity.routeName)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(.black.opacity(0.28), in: Capsule())
                .padding(10)
        }
    }
}

private struct SocialGroupCard: View {
    let group: SocialGroup
    let isJoined: Bool
    let onToggleJoin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: group.symbol)
                    .font(.title3)
                    .foregroundStyle(group.tint)
                    .frame(width: 42, height: 42)
                    .background(group.tint.opacity(0.14), in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text(group.name)
                        .font(.headline)
                    Text(group.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Button(isJoined ? "Joined" : "Join") {
                    onToggleJoin()
                }
                .font(.subheadline.bold())
                .buttonStyle(.bordered)
                .tint(isJoined ? .green : .orange)
            }

            HStack(spacing: 12) {
                AvatarStack(initials: group.memberInitials, tint: group.tint)
                Text("\(group.memberCount) runners")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(group.nextRun)
                    .font(.caption.bold())
                    .foregroundStyle(group.tint)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct SocialChallengeCard: View {
    let challenge: SocialChallenge
    let isJoined: Bool
    let onToggleJoin: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color(.systemGray5), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: challenge.progress)
                    .stroke(challenge.tint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(challenge.progress * 100))%")
                    .font(.caption.bold())
                    .monospacedDigit()
            }
            .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 5) {
                Text(challenge.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(challenge.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(challenge.reward)
                    .font(.caption.bold())
                    .foregroundStyle(challenge.tint)
            }

            Spacer(minLength: 0)

            Button(isJoined ? "Joined" : "Join") {
                onToggleJoin()
            }
            .font(.caption.bold())
            .buttonStyle(.bordered)
            .tint(isJoined ? .green : challenge.tint)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct RivalryHeaderCard: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let hasClaimedEdge: Bool
    let onClaimEdge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "social.rival.weekly_loop", defaultValue: "Weekly Loop"))
                        .font(.headline)
                    Text(String(localized: "social.rival.behind_maya", defaultValue: "You are \(measurementPreferences.unitSystem.distanceString(meters: 1800, fractionDigits: 1)) behind Maya"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "flag.checkered")
                    .font(.title2)
                    .foregroundStyle(.blue)
            }

            ProgressView(value: 0.78)
                .tint(.blue)

            Button(hasClaimedEdge ? String(localized: "social.rival.edge_logged", defaultValue: "Edge logged") : String(localized: "social.rival.log_edge", defaultValue: "Log this week's edge")) {
                onClaimEdge()
            }
            .font(.caption.bold())
            .buttonStyle(.bordered)
            .tint(hasClaimedEdge ? .green : .blue)
            .disabled(hasClaimedEdge)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct SocialRecognitionCard: View {
    let preview: SocialRecognitionPreview

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: preview.symbolName)
                .font(.headline.weight(.bold))
                .foregroundStyle(.orange)
                .frame(width: 38, height: 38)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(preview.title)
                    .font(.subheadline.bold())
                Text(preview.guideLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct RivalRow: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let rival: SocialRival

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rival.rank)")
                .font(.headline.monospacedDigit())
                .frame(width: 28)
                .foregroundStyle(.secondary)

            AvatarCircle(initials: rival.person.initials, tint: rival.person.tint, size: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(rival.person.fullName)
                    .font(.subheadline.bold())
                Text(rival.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text(rival.weeklyDistanceText(unitSystem: measurementPreferences.unitSystem))
                    .font(.subheadline.bold())
                Text(rival.deltaText(unitSystem: measurementPreferences.unitSystem))
                    .font(.caption)
                    .foregroundStyle(rival.delta.hasPrefix("+") ? .green : .secondary)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct SocialActionButton: View {
    let title: String
    let symbol: String
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .buttonStyle(.bordered)
        .tint(isActive ? .orange : .secondary)
    }
}

private struct SocialStat: View {
    let symbol: String
    let value: String

    var body: some View {
        Label(value, systemImage: symbol)
            .font(.caption.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }
}

private struct AvatarCircle: View {
    let initials: String
    let tint: Color
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.33, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
            }
    }
}

private struct AvatarStack: View {
    let initials: [String]
    let tint: Color

    var body: some View {
        HStack(spacing: -10) {
            ForEach(Array(initials.prefix(4)), id: \.self) { item in
                AvatarCircle(initials: item, tint: tint, size: 28)
                    .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 2))
            }
        }
    }
}

private struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(.green)
                .frame(width: 6, height: 6)
            Text("LIVE")
                .font(.caption2.bold())
        }
        .foregroundStyle(.green)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.green.opacity(0.12), in: Capsule())
    }
}

private struct RouteMiniTile: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.orange.opacity(0.7), .blue.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RouteLineShape()
                .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .padding(10)
        }
    }
}

private struct RouteLineShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.midY + rect.height * 0.22))
        path.addCurve(
            to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.22),
            control1: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.maxY),
            control2: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.minY)
        )
        path.addCurve(
            to: CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.midY - rect.height * 0.18),
            control1: CGPoint(x: rect.maxX - rect.width * 0.25, y: rect.minY + rect.height * 0.42),
            control2: CGPoint(x: rect.maxX - rect.width * 0.24, y: rect.maxY - rect.height * 0.18)
        )
        return path
    }
}

private struct CommentThreadSheet: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    let post: SocialFeedPost
    let comments: [SocialComment]
    let onSend: (String) -> Void
    @State private var draft = ""

    private func sendComment() {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        focusedInput = nil
        onSend(draft)
        draft = ""
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    Section {
                        Text(post.caption)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    } header: {
                        Text(post.author.fullName)
                    }

                    Section(String(localized: "social.thread", defaultValue: "Thread")) {
                        if comments.isEmpty {
                            Text(String(localized: "social.no_comments", defaultValue: "No comments yet."))
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(comments) { comment in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(comment.authorName)
                                        .font(.caption.bold())
                                    Text(comment.text)
                                        .font(.subheadline)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }

                HStack(spacing: 10) {
                    TextField(String(localized: "social.add_comment", defaultValue: "Add a comment"), text: $draft)
                        .outboundInputFocus($focusedInput, equals: "draft")
                        .submitLabel(.send)
                        .inputSubmissionAnalytics(.comments)
                        .onSubmit { sendComment() }
                        .textFieldStyle(.roundedBorder)

                    Button {
                        sendComment()
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.headline)
                    }
                    .buttonStyle(OutboundButtonStyle(.primary))
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(12)
                .background(.bar)
            }
            .connectionsToolbar()
            .navigationTitle(String(localized: "social.comments.title", defaultValue: "Comments"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.done", defaultValue: "Done")) { dismiss() }
                }
            }
        }
    }
}

private struct RelayComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onCreate: (String, String, String) -> Void
    @State private var selectedRoute = "Neighborhood Loop"
    @State private var selectedWindow = "Lunch Window"
    @State private var selectedAudience = "Squad Only"

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text(String(localized: "social.relay.intro", defaultValue: "Invite runners into a shared route, live pace board, and finish-line thread."))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                RelayOptionPicker(
                    symbol: "location.fill",
                    title: String(localized: "social.relay.route", defaultValue: "Route"),
                    options: ["Neighborhood Loop", "Waterfront Out-and-Back", "Track Ladder"],
                    selection: $selectedRoute
                )
                RelayOptionPicker(
                    symbol: "clock.fill",
                    title: String(localized: "social.relay.window", defaultValue: "Window"),
                    options: ["Lunch Window", "After Work", "Weekend Morning"],
                    selection: $selectedWindow
                )
                RelayOptionPicker(
                    symbol: "person.2.fill",
                    title: String(localized: "social.relay.audience", defaultValue: "Audience"),
                    options: ["Squad Only", "Group Members", "Rivals"],
                    selection: $selectedAudience
                )

                Spacer()

                Button {
                    onCreate(selectedRoute, selectedWindow, selectedAudience)
                    dismiss()
                } label: {
                    Label(String(localized: "social.relay.create", defaultValue: "Create Relay"), systemImage: "bolt.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                }
                .buttonStyle(OutboundButtonStyle(.primary))
            }
            .padding(20)
            .connectionsToolbar()
            .navigationTitle(String(localized: "social.relay.new", defaultValue: "New Relay"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "common.done", defaultValue: "Done")) { dismiss() }
                }
            }
        }
    }
}

private struct RelayOptionPicker: View {
    let symbol: String
    let title: String
    let options: [String]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(.orange)
                .frame(width: 38, height: 38)
                .background(.orange.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.bold())
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }
                .labelsHidden()
            }

            Spacer()
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

#endif
