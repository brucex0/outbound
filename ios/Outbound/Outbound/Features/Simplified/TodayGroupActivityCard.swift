import SwiftUI

// Concrete view boundaries keep SwiftUI generic metadata shallow when Today
// restores a cached group room during launch or foreground reconciliation.
struct TodayGroupActivityCard: View {
    let event: ActivityEventDTO
    let attendees: [TogetherPersonDTO]
    let isJoined: Bool
    let opensAfterDismissal: Bool
    let joinLabel: String
    let hasUnfinishedSession: Bool
    let isSharing: Bool
    let isLocationDisabled: Bool
    let onRetryRoute: (() -> Void)?
    let onMinimize: () -> Void
    let onOpenRoom: () -> Void
    let onDeferredOpen: () -> Void
    let onJoin: () -> Void
    let onSharingChange: (Bool) -> Void

    var body: some View {
        OutboundCard(style: .companion) {
            VStack(alignment: .leading, spacing: 8) {
                TodayGroupActivityHeader(event: event, isJoined: isJoined, onMinimize: onMinimize)
                TodayGroupActivitySummaryAction(
                    event: event, attendees: attendees,
                    opensAfterDismissal: opensAfterDismissal, onOpenRoom: onOpenRoom,
                    onDeferredOpen: onDeferredOpen)
                if event.kind == "adhoc", event.capabilities?.canInvite == true {
                    Button {
                        if opensAfterDismissal {
                            onDeferredOpen()
                        } else {
                            onOpenRoom()
                        }
                    } label: {
                        Label(String(localized: "common.invite", defaultValue: "Invite"), systemImage: "qrcode")
                            .outboundTapTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today.group.invite")
                }

                if event.kind != "adhoc", event.canParticipate == true || event.currentUserGoing == true {
                    Divider()
                    TodayGroupParticipationControls(
                        joinLabel: joinLabel, isJoined: isJoined,
                        hasUnfinishedSession: hasUnfinishedSession, isSharing: isSharing,
                        isLocationDisabled: isLocationDisabled, onJoin: onJoin, onSharingChange: onSharingChange
                    )
                }
                if let onRetryRoute {
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        Text(event.group != nil
                             ? String(localized: "today.group.route.failed", defaultValue: "Group route couldn’t be loaded. Your route is unchanged.", table: "TodayGroupRoute")
                             : String(localized: "today.activity.route.failed", defaultValue: "Activity route couldn’t be loaded. Your route is unchanged.", table: "TodayGroupRoute"))
                            .outboundTextStyle(.caption).foregroundStyle(.secondary)
                        Button(action: onRetryRoute) {
                            Label(event.group != nil
                                  ? String(localized: "today.group.route.retry", defaultValue: "Retry group route", table: "TodayGroupRoute")
                                  : String(localized: "today.activity.route.retry", defaultValue: "Retry activity route", table: "TodayGroupRoute"),
                                  systemImage: "arrow.clockwise")
                                .outboundTapTarget()
                        }.buttonStyle(OutboundButtonStyle(.quiet))
                            .accessibilityIdentifier("today.event.route.retry")
                    }
                }
            }
        }
    }
}

private struct TodayGroupActivityHeader: View {
    let event: ActivityEventDTO
    let isJoined: Bool
    let onMinimize: () -> Void

    var body: some View {
        HStack(spacing: OutboundSpacing.compact) {
            Button {
                onMinimize()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(OutboundIconButtonStyle())
            .accessibilityLabel(String(localized: "today.group.minimize", defaultValue: "Minimize"))
            .accessibilityIdentifier("today.group.minimize")
            Text(
                event.kind == "adhoc"
                    ? String(localized: "run_together.setup_title", defaultValue: "Run together")
                    : isJoined
                        ? String(
                            localized: "today.group.joined", defaultValue: "Joined", table: "GroupActivity")
                        : String(localized: "today.group_activity", defaultValue: "TODAY'S GROUP ACTIVITY")
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
}

private struct TodayGroupActivitySummaryAction: View {
    let event: ActivityEventDTO
    let attendees: [TogetherPersonDTO]
    let opensAfterDismissal: Bool
    let onOpenRoom: () -> Void
    let onDeferredOpen: () -> Void

    var body: some View {
        if opensAfterDismissal {
            Button {
                onDeferredOpen()
            } label: {
                TodayGroupActivitySummary(event: event, attendees: attendees)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.group.card")
            .accessibilityHint(
                String(localized: "social.event.open_details", defaultValue: "Opens activity details"))
        } else if event.kind == "adhoc" {
            Button {
                onOpenRoom()
            } label: {
                TodayGroupActivitySummary(event: event, attendees: attendees)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.group.card")
            .accessibilityHint(
                String(
                    localized: "run_together.chip_hint", defaultValue: "Opens the run lobby and invitations"))
        } else {
            SharedActivityEventButton(event: event, entrySource: "today_primary") {
                TodayGroupActivitySummary(event: event, attendees: attendees)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.group.card")
            .accessibilityHint(
                String(localized: "social.event.open_details", defaultValue: "Opens activity details"))
        }
    }
}

private struct TodayGroupActivitySummary: View {
    let event: ActivityEventDTO
    let attendees: [TogetherPersonDTO]
    @ScaledMetric(relativeTo: .caption) private var attendeeAvatarSize: CGFloat = 28

    var body: some View {
        HStack(alignment: .top, spacing: OutboundSpacing.compact) {
            summaryContent
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .outboundTapTarget()
    }

    private var summaryContent: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            ActivityEventSummaryContent(
                showsAttendanceIcon: false, title: event.title,
                startsAt: event.startsAt, locationName: event.locationName, note: event.paceNote)
            if let group = event.group {
                Text(group.name).font(.subheadline).foregroundStyle(.primary)
            }
            HStack(spacing: OutboundSpacing.compact) {
                HStack(spacing: -6) {
                    ForEach(Array(attendees.prefix(3))) { person in
                        SocialAvatar(
                            name: person.displayName, avatarURL: person.avatarUrl, size: attendeeAvatarSize)
                    }
                }
                if let count = event.attendeeCount {
                    Label(
                        String(localized: "social.upcoming.attendees", defaultValue: "\(count) going"),
                        systemImage: "person.2"
                    )
                    .font(.caption).foregroundStyle(.primary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .outboundTapTarget()
    }

}

private struct TodayGroupParticipationControls: View {
    let joinLabel: String
    let isJoined: Bool
    let hasUnfinishedSession: Bool
    let isSharing: Bool
    let isLocationDisabled: Bool
    let onJoin: () -> Void
    let onSharingChange: (Bool) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                joinButton
                Spacer(minLength: 0)
                locationToggle(compact: true)
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 0) {
                joinButton
                locationToggle()
            }
        }
        .font(.subheadline)
    }

    private var joinButton: some View {
        Button {
            onJoin()
        } label: {
            Label(
                joinLabel,
                systemImage: isJoined ? "person.crop.circle.badge.minus" : "person.crop.circle.badge.plus"
            )
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(joinLabel)
        .accessibilityIdentifier("today.group.join")
        .accessibilityValue(isJoined ? "1" : "0")
        .disabled(hasUnfinishedSession)
    }

    private func locationToggle(compact: Bool = false) -> some View {
        Toggle(
            String(localized: "group.activity.share_location_short", table: "GroupActivity"),
            isOn: Binding(get: { isSharing }, set: onSharingChange)
        )
        .fixedSize(horizontal: compact, vertical: true)
        .frame(minHeight: 44)
        .accessibilityLabel(String(localized: "group.activity.share_location", table: "GroupActivity"))
        .accessibilityIdentifier("today.group.shareLocation")
        .disabled(isLocationDisabled)
    }

}
