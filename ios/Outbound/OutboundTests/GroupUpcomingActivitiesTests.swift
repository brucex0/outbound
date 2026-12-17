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
