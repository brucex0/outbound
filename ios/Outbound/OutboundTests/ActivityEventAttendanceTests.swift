import Foundation
import Testing
@testable import Outbound

struct ActivityEventAttendanceTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func scheduledAttendanceMovesFromCheckInToFinishToReadOnlyStatus() {
        var detail = event(kind: "scheduled")
        #expect(detail.attendanceAction(at: start) == .arrival(true))
        #expect(!detail.showsPersonalFinishedStatus)

        detail.currentUserArrivedAt = start
        #expect(detail.attendanceAction(at: start) == .finish)
        #expect(!detail.showsPersonalFinishedStatus)

        detail.currentUserFinishedAt = start
        #expect(detail.attendanceAction(at: start) == nil)
        #expect(detail.showsPersonalFinishedStatus)

        detail.status = "completed"
        #expect(detail.attendanceAction(at: start.addingTimeInterval(7200)) == nil)
        #expect(detail.showsPersonalFinishedStatus)

        detail.status = "cancelled"
        #expect(!detail.showsPersonalFinishedStatus)
    }

    @Test func withdrawnRSVPSuppressesPersonalFinishStatusAndActions() {
        var detail = event(kind: "scheduled", isGoing: false)
        detail.currentUserArrivedAt = start
        detail.currentUserFinishedAt = start
        #expect(detail.attendanceAction(at: start) == nil)
        #expect(!detail.showsPersonalFinishedStatus)
    }

    @Test func adHocCheckInStillOffersArrivalUndo() {
        var detail = event(kind: "adhoc")
        #expect(detail.attendanceAction(at: start) == .arrival(true))

        detail.currentUserArrivedAt = start
        #expect(detail.attendanceAction(at: start) == .arrival(false))
        #expect(!detail.showsPersonalFinishedStatus)
    }

    @Test func previewSharesThreeRowsAcrossNativeBrowserAndWeeklyAttendees() {
        let roster = ActivityEventRoster(
            participants: [participant("member"), participant("browser", isGuest: true)],
            weeklyGuests: [weeklyGuest("weekly-1"), weeklyGuest("weekly-2")]
        )
        let preview = roster.preview()
        #expect(roster.canExpand)
        #expect(preview.participants.map(\.id) == ["member", "browser"])
        #expect(preview.weeklyGuests.map(\.id) == ["weekly-1"])
        #expect(roster.weeklyGuests.map(\.id) == ["weekly-1", "weekly-2"])
    }

    @Test func previewKeepsAVisibleViewerAndPreservesExpandedOrder() {
        let roster = ActivityEventRoster(
            participants: [participant("organizer"), participant("browser", isGuest: true), participant("member"), participant("viewer")],
            weeklyGuests: [weeklyGuest("weekly")]
        )
        #expect(roster.preview(including: "viewer").participants.map(\.id) == ["organizer", "browser", "viewer"])
        #expect(roster.preview(including: "organizer").participants.map(\.id) == ["organizer", "browser", "member"])
        #expect(roster.preview(including: "not-visible").participants.map(\.id) == ["organizer", "browser", "member"])
        #expect(roster.preview(including: "viewer").weeklyGuests.isEmpty)
        #expect(roster.participants.map(\.id) == ["organizer", "browser", "member", "viewer"])
    }

    @Test func expansionDependsOnVisibleNamesRatherThanBackendCounts() {
        var detail = event(kind: "scheduled")
        detail.weeklyGuests = WeeklyRunGuestsDTO(invitationURL: nil, guestCount: 20,
                                                 guests: [weeklyGuest("1"), weeklyGuest("2"), weeklyGuest("3")])
        let roster = ActivityEventRoster(participants: detail.participants ?? [], weeklyGuests: detail.weeklyGuests?.guests ?? [])
        #expect(!roster.canExpand)
        #expect(roster.preview().weeklyGuests.map(\.id) == ["1", "2", "3"])
    }

    private func participant(_ id: String, isGuest: Bool = false) -> ActivityEventParticipantDTO {
        ActivityEventParticipantDTO(person: TogetherPersonDTO(id: id, displayName: id, avatarUrl: nil, isGuest: isGuest),
                                    status: "going", outcome: nil)
    }

    private func weeklyGuest(_ id: String) -> WeeklyRunGuestDTO { WeeklyRunGuestDTO(id: id, name: id) }

    private func event(kind: String, isGoing: Bool = true) -> ActivityEventDetailDTO {
        ActivityEventDetailDTO(
            kind: kind, id: "event", title: "Group run", startsAt: start,
            locationName: nil, paceNote: nil, group: nil,
            creator: TogetherPersonDTO(id: "creator", displayName: "Organizer", avatarUrl: nil),
            groups: [], attendeeCount: 1, currentUserGoing: isGoing, compatibility: nil,
            currentUserAttendanceMode: "in_person"
        )
    }
}
