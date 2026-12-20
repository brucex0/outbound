import SwiftUI

struct GroupCalendarView: View {
    @EnvironmentObject private var groupStore: GroupStore
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var selectedOccurrence: Occurrence?
    @State private var now = Date()

    let groupID: String

    static var title: String {
        String(localized: "Calendar", table: "GroupRecurrence", comment: "Group's chronological list of scheduled activities")
    }

    var body: some View {
        let days = days
        let clockSchedule = ClockSchedule(ends: GroupUpcomingActivities.agendaExpiryDates(activities), phase: scenePhase)
        NavigationStack {
            Group {
                if days.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "No upcoming activities", table: "GroupRecurrence"), systemImage: "calendar")
                    }
                    .accessibilityIdentifier("group.calendar.empty")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: OutboundSpacing.section) {
                            ForEach(days) { day in
                                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                    Text(day.date, format: dateFormat.weekday(.wide).month(.abbreviated).day())
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .accessibilityAddTraits(.isHeader)
                                        .accessibilityIdentifier("group.calendar.day")
                                    ForEach(day.activities, content: occurrenceRow)
                                }
                            }
                        }
                        .padding(OutboundSpacing.screen)
                    }
                }
            }
            .background(OutboundPalette.background)
            .navigationTitle(Self.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) { dismiss() }
                }
            }
            .navigationDestination(item: $selectedOccurrence) { occurrence in
                ActivityEventDetailView(run: occurrence.activity.activityEvent, entrySource: "group_calendar")
            }
        }
        .presentationDragIndicator(.visible)
        .task(id: clockSchedule) {
            guard clockSchedule.phase == .active else { return }
            // Expire the displayed rows at their known deadlines even while GroupStore refreshes.
            now = Date()
            for end in clockSchedule.ends where end > now {
                do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow))) }
                catch { return }
                guard !Task.isCancelled else { return }
                now = Date()
            }
        }
    }

    private var activities: [GroupActivityEventDTO] {
        groupStore.groups.first { $0.id == groupID }?.upcomingActivities ?? []
    }

    private var days: [GroupUpcomingActivities.Day] {
        var calendar = calendar
        calendar.timeZone = timeZone
        return GroupUpcomingActivities.agenda(activities, now: now, calendar: calendar)
    }

    private var dateFormat: Date.FormatStyle {
        .init(locale: locale, calendar: calendar, timeZone: timeZone)
    }

    private func occurrenceRow(_ activity: GroupActivityEventDTO) -> some View {
        Button {
            selectedOccurrence = Occurrence(activity: activity)
        } label: {
            HStack(spacing: OutboundSpacing.standard) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(activity.title).font(.headline).foregroundStyle(.primary)
                    Text(occurrenceTimeAndLocation(activity))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(groupOccurrenceAttendanceSummary(activity))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: OutboundSpacing.compact)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, OutboundSpacing.compact)
            .outboundTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("group.calendar.occurrence.\(activity.id)")
    }

    private func occurrenceTimeAndLocation(_ activity: GroupActivityEventDTO) -> String {
        let time = activity.startsAt.formatted(dateFormat.hour().minute())
        guard let location = activity.locationName, !location.isEmpty else { return time }
        return [time, location].joined(separator: " · ")
    }

    private struct ClockSchedule: Equatable {
        let ends: [Date]
        let phase: ScenePhase
    }

    // Keep the selected occurrence mounted when RSVP, editing or cancellation updates the agenda.
    private struct Occurrence: Hashable {
        let activity: GroupActivityEventDTO

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.activity.id == rhs.activity.id }

        func hash(into hasher: inout Hasher) { hasher.combine(activity.id) }
    }
}

func groupOccurrenceAttendanceSummary(_ activity: GroupActivityEventDTO) -> String {
    let count = String(localized: "group.activity.going_count", defaultValue: "\(activity.attendeeCount) going")
    return activity.currentUserGoing
        ? String(localized: "You’re going", table: "GroupRecurrence") + " · " + count
        : count
}
