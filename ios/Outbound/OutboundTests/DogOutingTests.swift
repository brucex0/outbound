import Foundation
import Testing
@testable import Outbound

@MainActor
struct DogOutingTests {
    private let calendar = PlanningCalendarContext.accountCalendar(timeZone: "America/Los_Angeles")

    @Test func previouslyArchivedProfileOffersReplacementUntilSetupAppears() throws {
        let beforeUpgrade = Data(#"{"dogs":[],"pendingProfileChanges":[],"profileRevision":"00000000-0000-0000-0000-000000000000","hasCreatedDog":true}"#.utf8)
        var settings = try JSONDecoder().decode(DogOutingSettings.self, from: beforeUpgrade)
        #expect(settings.needsReplacementSetup)
        settings.hasShownReplacementSetup = true
        let stored = try JSONEncoder().encode(settings)
        let reloaded = try JSONDecoder().decode(DogOutingSettings.self, from: stored)
        #expect(!reloaded.needsReplacementSetup)
        #expect(settings.hasDogHistory)
        #expect(!DogOutingSettings().needsReplacementSetup)
    }

    @Test func snapshotRoundTripsAndKeepsActivityTitle() throws {
        let activity = recorded(.walking, name: "  毛毛 🐶  ")
        let data = try JSONEncoder().encode(activity)
        let decoded = try JSONDecoder().decode(SavedActivity.self, from: data)
        #expect(decoded.dogs.map(\.name) == ["毛毛 🐶"])
        #expect(decoded.dogs.map(\.id) == activity.dogs.map(\.id))
        let wire = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let dogs = try #require(wire["dogs"] as? [[String: String]])
        #expect(dogs.first?["id"] == activity.dogs.first?.id.uuidString.lowercased())
        #expect(decoded.title == "Existing workout title")
        #expect(decoded.withPhotos([]).withRoute(nil).withSync(nil).dogs == activity.dogs)
        #expect(recorded(.walking, companion: nil, name: "Mochi").dogs.isEmpty)
        #expect(ActivityCompanionType.validDogName("Go\nDog") == nil)
        #expect(ActivityCompanionType.validDogName("Go\u{202E}Dog") == nil)
        #expect(ActivityCompanionType.validDogName(String(repeating: "a", count: 41)) == nil)
        #expect(ActivityCompanionType.validDogName("🐕‍🦺") == "🐕‍🦺")
    }

    @Test func recapCountsWalkAndRunOnceAndExcludesNonqualifyingActivities() {
        let localDate = date("2026-12-14T16:00:00Z")
        let now = date("2026-12-15T02:00:00Z")
        let session = UUID()
        let current = recorded(.walking, at: localDate, session: session)
        let synchronizedCopy = recorded(.walking, at: localDate, session: session, serverID: "server-walk")
        let imported = ActivitySourceMetadata(kind: .appleHealth, displayName: "Test", deviceName: nil,
                                              externalID: "test-import", importedAt: nil)
        let history = [
            synchronizedCopy, recorded(.running, at: localDate), recorded(.hiking, at: localDate),
            recorded(.running, at: localDate, companion: nil),
            recorded(.running, at: localDate, source: imported),
            recorded(.running, at: date("2026-12-14T04:00:00Z"))
        ]
        #expect(DogOutings.weeklyCount(in: history, including: current, now: now, calendar: calendar) == 2)
    }

    @Test func namedRecapUsesStableIdentityAcrossRename() {
        let day = date("2026-12-14T16:00:00Z")
        let now = date("2026-12-14T23:00:00Z")
        let dogID = UUID()
        let current = recorded(.walking, at: day, name: "Mochi", dogID: dogID)
        let preRename = recorded(.running, at: day, name: "Cookie", dogID: dogID)
        let unrelated = recorded(.walking, at: day, name: "Mochi")
        let unnamed = recorded(.walking, at: day)
        #expect(DogOutings.weeklyCount(in: [preRename, unrelated, unnamed], including: current,
                                     now: now, calendar: calendar) == 2)
    }

    @Test func reminderSkipsTodaysMatchingWalkAndKeepsFutureOccurrences() {
        let walk = recorded(.walking, at: date("2026-12-14T16:00:00Z"))
        let reminder = DogOutingReminder(sport: .walk, weekdays: [2], hour: 18)
        let now = date("2026-12-14T18:00:00Z")
        let dates = DogOutings.upcomingReminderDates(for: reminder, activities: [walk], now: now, calendar: calendar)
        #expect(!dates.contains { calendar.isDate($0, inSameDayAs: now) })
        #expect(dates.first == date("2026-12-22T02:00:00Z"))
        var runReminder = reminder
        runReminder.sport = .run
        #expect(DogOutings.upcomingReminderDates(for: runReminder, activities: [walk], now: now, calendar: calendar).first
                == date("2026-12-15T02:00:00Z"))
    }

    @Test func suggestionRequiresThreeDistinctDaysInOneSportAndTimeSlot() {
        let dates = ["2026-11-30T16:05:00Z", "2026-12-07T16:45:00Z", "2026-12-14T16:15:00Z"].map(date)
        let walks = dates.map { recorded(.walking, at: $0) }
        let now = date("2026-12-14T18:00:00Z")
        let tooFew = [walks[0], walks[0], walks[1], recorded(.running, at: dates[2])]
        #expect(DogOutings.suggestion(in: tooFew, now: now, calendar: calendar) == nil)
        let suggestion = DogOutings.suggestion(in: walks, now: now, calendar: calendar)
        #expect(suggestion?.sport == .walk)
        #expect(suggestion?.weekdays == [2])
        #expect(suggestion?.hour == 8)
    }

    private func recorded(_ type: ActivityType, at startedAt: Date? = nil, companion: ActivityCompanionType? = .dog,
                          name: String? = nil, dogID: UUID = UUID(), session: UUID? = nil, serverID: String? = nil,
                          source: ActivitySourceMetadata = .outboundRecorded) -> SavedActivity {
        let start = startedAt ?? date("2026-12-14T16:00:00Z")
        let id = UUID()
        let recording = session.map {
            ActivityRecordingSessionMetadata(sessionUUID: $0, origin: .iPhone, recordingDevice: .phoneOnly,
                                             healthKitOwnership: .phoneWriteBack, healthKitWorkoutExternalReference: nil)
        }
        let sync = serverID.map {
            SavedActivitySyncState(clientActivityId: id.uuidString, serverActivityId: $0, lastAttemptAt: nil,
                                   syncedAt: start, lastError: nil, localUpdatedAt: start)
        }
        let dogs = name.flatMap { DogIdentity(id: dogID, name: $0) }.map { [$0] } ?? []
        return SavedActivity(id: id, activityType: type, title: "Existing workout title", guideNudge: "", reflection: nil,
                             createdAt: start, startedAt: start, endedAt: start.addingTimeInterval(600), durationSecs: 600,
                             distanceM: 1000, avgPace: 600, companionType: companion, dogs: dogs, source: source,
                             recordingSession: recording, route: nil, photos: [], sync: sync)
    }

    private func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }
}
