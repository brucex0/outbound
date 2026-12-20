import Foundation
import Testing
@testable import Outbound

@MainActor
struct SocialFeedReactivityTests {
    private let boundary = Date(timeIntervalSince1970: 10_000)
    private let runner = TogetherPersonDTO(id: "runner", displayName: "Runner", avatarUrl: nil)

    @Test func scheduledOccurrenceMovesToPastAtItsOwnEnd() {
        let ending = event("occurrence-1", offset: -3_600, endsAt: boundary)
        let next = event("occurrence-2", offset: 86_400, endsAt: boundary.addingTimeInterval(90_000))
        let existing = event("older", offset: -86_400, status: "completed")
        let state = TogetherResponseDTO(upcomingRuns: [ending, next], pastEvents: [existing], groups: [], posts: [])

        let before = SocialEventSchedule(state: state, now: boundary.addingTimeInterval(-0.001))
        #expect(before.upcoming.map(\.id) == [ending.id, next.id])
        #expect(before.past.map(\.id) == [existing.id])

        let after = SocialEventSchedule(state: state, now: boundary)
        #expect(after.upcoming.map(\.id) == [next.id])
        #expect(after.past.map(\.id) == [ending.id, existing.id])
        #expect(after.past.first?.status == "reconciling")
        #expect(after.past.first?.canParticipate == false)
        #expect(after.past.first?.currentUserCanCancel == false)
        #expect(state.upcomingRuns.first?.status == "active")
    }

    @Test func canonicalPastStatusWinsAndUncertainEndsStayUpcoming() {
        let cached = event("one", offset: -3_600, endsAt: boundary)
        let cancelled = event("one", offset: -3_600, status: "cancelled")
        let noEnd = event("no-end", offset: -1_800)
        let openRoom = event("adhoc", offset: -1_800, endsAt: boundary, kind: "adhoc")
        let state = TogetherResponseDTO(upcomingRuns: [cached, noEnd, openRoom],
            pastEvents: [cancelled], groups: [], posts: [])

        let schedule = SocialEventSchedule(state: state, now: boundary.addingTimeInterval(86_400))
        #expect(schedule.upcoming.map(\.id) == [noEnd.id, openRoom.id])
        #expect(schedule.past.map(\.id) == [cancelled.id])
        #expect(schedule.past.first?.status == "cancelled")
    }

    @Test func confirmedPostUsesServerOrderAndDeduplicatesByCanonicalActivity() {
        let newest = post("z", activityID: "new", offset: 10, createdOffset: 0)
        let unrelated = post("m", activityID: "another", offset: 0, createdOffset: 30)
        let stale = post("a", activityID: "new", offset: 0, createdOffset: 20)
        let projected = SocialFeedPosts.inserting(newest, into: [unrelated, stale], nextCursor: "more")
        #expect(projected.map(\.id) == [newest.id, unrelated.id])
        #expect(SocialFeedPosts.inserting(newest, into: projected, nextCursor: "more") == projected)
    }

    @Test func oldUploadsKeepTheLoadedFeedRangeContiguous() {
        let loaded = post("m", activityID: "loaded", offset: 0, createdOffset: 0)
        let old = post("a", activityID: "old", offset: -100, createdOffset: 120)
        let tied = post("z", activityID: "tied", offset: 0, createdOffset: -20)
        #expect(SocialFeedPosts.inserting(old, into: [loaded], nextCursor: "more") == [loaded])
        #expect(SocialFeedPosts.inserting(old, into: [loaded], nextCursor: nil) == [loaded, old])
        #expect(SocialFeedPosts.inserting(tied, into: [loaded], nextCursor: "more") == [tied, loaded])
    }

    @Test func targetedLookupRequiresBothViewerAndCanonicalActivity() {
        let confirmed = post("post", activityID: "activity", offset: 0, createdOffset: 0)
        let foreign = post("foreign", activityID: "activity", offset: 0, createdOffset: 0, isCurrentUser: false)
        #expect(SocialFeedPosts.matches(confirmed, userID: runner.id, activityID: "activity"))
        #expect(!SocialFeedPosts.matches(confirmed, userID: "different", activityID: "activity"))
        #expect(!SocialFeedPosts.matches(confirmed, userID: runner.id, activityID: "different"))
        #expect(!SocialFeedPosts.matches(foreign, userID: runner.id, activityID: "activity"))
    }

    @Test func invalidatedPaginationRestartsAtTheSameCursor() {
        let inFlight = SocialFeedPageRequest(cursor: "more", revision: 1)
        let restarted = SocialFeedPageRequest(cursor: inFlight.cursor, revision: 2)
        #expect(inFlight != restarted)
        #expect(Set([inFlight, restarted]).count == 2)
    }

    private func event(_ id: String, offset: TimeInterval, endsAt: Date? = nil,
                       status: String = "active", kind: String = "scheduled") -> ActivityEventDTO {
        ActivityEventDTO(kind: kind, id: id, title: id, startsAt: boundary.addingTimeInterval(offset),
            endsAt: endsAt, locationName: nil, paceNote: nil, group: nil, creator: runner, groups: [],
            compatibility: nil, canParticipate: true, status: status, currentUserCanCancel: true)
    }

    private func post(_ id: String, activityID: String, offset: TimeInterval, createdOffset: TimeInterval,
                      isCurrentUser: Bool = true) -> TogetherPostDTO {
        TogetherPostDTO(id: id, caption: nil, createdAt: boundary.addingTimeInterval(createdOffset),
            isCurrentUser: isCurrentUser, user: runner,
            activity: TogetherActivityDTO(id: activityID, title: nil, startedAt: boundary.addingTimeInterval(offset),
                durationSecs: nil, distanceM: nil, avgPace: nil, route: nil),
            reactionCount: 0, cheers: [], currentUserCheered: false, commentCount: 0, comments: [])
    }
}
