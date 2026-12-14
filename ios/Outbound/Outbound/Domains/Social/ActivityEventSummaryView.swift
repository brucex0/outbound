import SwiftUI

/// The run's identity stays in the same place while invitation consent changes.
/// Roster names must come from the authorized preview or authenticated detail,
/// never the cached feed or an unrelated live room.
struct ActivityEventSummaryView: View {
    let event: ActivityEventDTO
    var review: ActivityInvitationReviewDTO? = nil
    var rosterNames: [String] = []
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @ScaledMetric(relativeTo: .body) private var inviterAvatarSize = 32.0

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            Text(event.title).outboundTextStyle(.title)
                .accessibilityIdentifier("run.invitation.title")
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                if event.kind == "adhoc" {
                    Label(String(localized: "run_together.review.open_now", defaultValue: "Happening now"), systemImage: "dot.radiowaves.left.and.right")
                } else {
                    Label(event.startsAt.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                        .accessibilityIdentifier("activity.event.when")
                }
                Label(String.localizedStringWithFormat(
                    (event.attendeeCount ?? 0) == 1
                        ? String(localized: "run_together.review.one_participant", defaultValue: "%lld participant")
                        : String(localized: "run_together.review.participant_count", defaultValue: "%lld participants"),
                    Int64(event.attendeeCount ?? 0)), systemImage: "person.2")
                    .accessibilityIdentifier("run.invitation.participants")
                if !rosterNames.isEmpty {
                    Text(rosterNames.prefix(3).joined(separator: ", "))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("run.invitation.roster_preview")
                }
            }.outboundTextStyle(.supporting)
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                if let review {
                    HStack(spacing: OutboundSpacing.compact) {
                        SocialProfileAvatar(person: review.inviter, entrySource: "run_invitation_review", size: inviterAvatarSize)
                        VStack(alignment: .leading) {
                            Text(review.inviter.displayName)
                            Text(String(localized: "run_together.review.invited_by", defaultValue: "Invited you"))
                                .outboundTextStyle(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let group = review.groupName { Text(group) }
                    if let organizer = review.organizer, organizer.id != review.inviter.id {
                        Text(String.localizedStringWithFormat(String(localized: "run_together.review.organizer", defaultValue: "Organized by %@"), organizer.displayName))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    LabeledContent("Created by", value: event.creator.displayName)
                }
                let sport = SportType(activityType: event.activityType.flatMap(ActivityType.init(rawValue:)))
                Label(sport.displayName, systemImage: sport.systemImage)
                if let meetup = review?.meetupName ?? event.locationName {
                    Label(meetup, systemImage: "mappin.and.ellipse")
                }
                if let review {
                    ForEach(Array(review.options.enumerated()), id: \.offset) { _, option in
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: OutboundSpacing.compact) { optionContent(option) }
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) { optionContent(option) }
                        }
                    }
                }
                if let note = review?.note ?? event.paceNote { Text(note).foregroundStyle(.secondary) }
            }.outboundTextStyle(.supporting)
        }
        .padding(.vertical, OutboundSpacing.compact)
    }

    @ViewBuilder private func optionContent(_ option: ActivityInvitationReviewDTO.Option) -> some View {
        Text(option.label)
        if let distance = option.distanceMeters {
            Text(measurementPreferences.unitSystem.distanceString(meters: distance, fractionDigits: 1))
                .foregroundStyle(.secondary)
        }
        if let minimum = option.paceMinSeconds, let maximum = option.paceMaxSeconds {
            Text("\(minimum.paceString(for: measurementPreferences.unitSystem)) – \(maximum.paceString(for: measurementPreferences.unitSystem))")
                .foregroundStyle(.secondary)
        }
    }
}

extension ActivityInvitationReviewDTO {
    /// A display-only projection. It deliberately grants no joined capabilities.
    func previewEvent(kind: String) -> ActivityEventDTO {
        ActivityEventDTO(kind: kind, id: eventId, title: title, activityType: activityType,
                         startsAt: startsAt, endsAt: endsAt, locationName: meetupName, paceNote: note,
                         group: nil, creator: organizer ?? inviter, groups: [], compatibility: nil,
                         attendeeCount: participantCount, canParticipate: false, currentUserGoing: false,
                         status: kind == "adhoc" ? "active" : "scheduled")
    }
}
