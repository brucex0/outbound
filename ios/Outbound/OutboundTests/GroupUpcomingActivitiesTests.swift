import Foundation
import Testing
@testable import Outbound

struct GroupUpcomingActivitiesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func event(_ id: String, start: Double, end: Double? = nil, status: String = "scheduled", series: String? = nil, family: String? = nil, going: Bool = false, count: Int = 1) -> GroupActivityEventDTO {
        .init(id: id, title: "Same title", startsAt: now.addingTimeInterval(start), endsAt: end.map { now.addingTimeInterval($0) }, locationName: nil, paceNote: nil, status: status, creator: .init(id: "owner", displayName: "Owner", avatarUrl: nil), attendeeCount: count, currentUserGoing: going, currentUserRole: "viewer", seriesId: series, seriesFamilyId: family)
    }
    @Test func chronologicalFamiliesKeepExactDateRSVPAndIndependentOneOffs() {
        let rows = GroupUpcomingActivities.rows([
            event("later", start: 300, series: "edited-series", family: "family", going: true, count: 7),
            event("one-off", start: 200),
            event("next", start: 100, series: "original-series", family: "family", count: 2),
            event("different-family", start: 250, series: "other"),
            event("same-title-one-off", start: 400),
        ], now: now)
        #expect(rows.map(\.id) == ["next", "one-off", "different-family", "same-title-one-off"])
        #expect(rows[0].laterDates.map(\.id) == ["later"])
        #expect(rows[0].next.attendeeCount == 2)
        #expect(!rows[0].next.currentUserGoing)
        #expect(rows[0].laterDates[0].attendeeCount == 7)
        #expect(rows[0].laterDates[0].currentUserGoing)
    }
    @Test func startedOccurrenceStaysUntilEndThenRollsForward() {
        let events = [event("active", start: -60, end: 60, status: "active", series: "series"), event("later", start: 300, end: 360, series: "series")]
        #expect(GroupUpcomingActivities.rows(events, now: now).map(\.id) == ["active"])
        #expect(GroupUpcomingActivities.rows(events, now: now.addingTimeInterval(60)).map(\.id) == ["later"])
        #expect(GroupUpcomingActivities.nextExpiry(events, now: now) == now.addingTimeInterval(60))
    }
    @Test func cancellationAndCompletedStatesRollForwardWithoutDroppingOneOffs() {
        let rows = GroupUpcomingActivities.rows([event("cancelled", start: 10, status: "cancelled", series: "series"), event("ended", start: -100, end: -1, series: "series"), event("completed", start: -60, status: "completed", series: "series"), event("next", start: 100, series: "series"), event("old-one-off", start: -200, end: -100)], now: now)
        #expect(rows.map(\.id) == ["old-one-off", "next"])
    }
    @Test func agendaKeepsEveryEligibleOccurrenceOnItsLocalStartDay() throws {
        let calendarZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = calendarZone
        let anchor = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 0)))
        let midnight = anchor.timeIntervalSince(now)
        let dayBefore = calendar.startOfDay(for: anchor.addingTimeInterval(-60))
        let events = [
            event("edited-date", start: midnight + 120, end: midnight + 3600, series: "edited", family: "shared", going: true, count: 7),
            event("cancelled", start: midnight + 1, end: midnight + 3600, status: "cancelled"),
            event("active", start: midnight - 60, end: midnight + 60, status: "active", series: "original", family: "shared"),
            event("one-off", start: midnight + 60, end: midnight + 3600),
            event("ended-one-off", start: midnight - 3600, end: midnight),
            event("completed", start: midnight, end: midnight + 3600, status: "completed"),
            event("separate-series", start: midnight + 120, series: "different"),
        ]

        let agenda = GroupUpcomingActivities.agenda(events, now: anchor, calendar: calendar)
        #expect(agenda.map(\.date) == [dayBefore, anchor])
        #expect(agenda.map { $0.activities.map(\.id) } == [["active"], ["one-off", "edited-date", "separate-series"]])
        let selected = try #require(agenda.last?.activities.first { $0.id == "edited-date" })
        #expect(selected.currentUserGoing)
        #expect(selected.attendeeCount == 7)

        let afterExpiry = GroupUpcomingActivities.agenda(events, now: anchor.addingTimeInterval(60), calendar: calendar)
        #expect(afterExpiry.map(\.date) == [anchor])
        #expect(GroupUpcomingActivities.agendaExpiryDates(events) == [anchor, anchor.addingTimeInterval(60), anchor.addingTimeInterval(3600)])
        #expect(GroupUpcomingActivities.nextExpiry([events[3]], now: anchor) == nil)
    }

    @Test func oldCachedPayloadMissingIdentityStaysUngrouped() throws {
        let original = event("legacy", start: 100)
        let encoded = try JSONEncoder().encode(original)
        var payload = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        payload.removeValue(forKey: "seriesId")
        payload.removeValue(forKey: "seriesFamilyId")
        let decoded = try JSONDecoder().decode(GroupActivityEventDTO.self, from: JSONSerialization.data(withJSONObject: payload))
        #expect(decoded.seriesId == nil)
        #expect(decoded.seriesFamilyId == nil)
        #expect(GroupUpcomingActivities.rows([decoded, event("other", start: 200)], now: now).count == 2)
    }
}
