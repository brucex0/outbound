import Foundation
import Testing
@testable import Outbound

struct GarminActivityImportTests {
    @MainActor @Test func canonicalGarminReadbackDecodesAndRetainsDistinctSource() throws {
        let data = Data(#"""
        {
          "activities": [{
            "id": "server-garmin-fixture", "clientActivityId": "21000000-0000-4000-8000-000000000001",
            "activityType": "running", "title": "Imported run",
            "startedAt": "2026-12-01T12:00:00Z", "endedAt": "2026-12-01T12:29:49Z",
            "durationSecs": 1789, "distanceM": 4976.83, "avgPace": 359.47, "elevationGainM": 16,
            "clientUpdatedAt": "2026-12-01T12:30:00Z", "createdAt": "2026-12-01T12:30:00Z",
            "updatedAt": "2026-12-01T12:30:00Z",
            "clientData": {
              "guideNudge": "", "recognitionBadgeIDs": [], "energyKilocalories": 300,
              "healthMetrics": {"averageHeartRateBPM": 144, "maxHeartRateBPM": 159, "heartRateSampleCount": 0},
              "source": {"kind": "garmin", "displayName": "Garmin Connect", "externalID": "synthetic-garmin-id"}
            }
          }], "hasMore": false
        }
        """#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let response = try decoder.decode(ActivitySyncListResponse.self, from: data)
        let activity = try #require(response.activities.first)
        #expect(activity.clientActivityId.flatMap(UUID.init(uuidString:)) != nil)
        #expect(activity.durationSecs == 1789)
        #expect(activity.distanceM == 4976.83)
        let extras = try #require(activity.clientData)
        #expect(extras.source.kind == .garmin)
        #expect(extras.source.kind != .garminViaHealth)
        #expect(extras.source.displayName == "Garmin Connect")
        #expect(extras.healthMetrics?.averageHeartRateBPM == 144)
        #expect(extras.healthMetrics?.maxHeartRateBPM == 159)
        #expect(extras.healthMetrics?.heartRateSampleCount == 0)
        let restored = try JSONDecoder().decode(ActivityClientExtras.self, from: JSONEncoder().encode(extras))
        #expect(restored.source == extras.source)
        #expect(restored.energyKilocalories == 300)
        #expect(restored.healthMetrics == extras.healthMetrics)
    }

    @MainActor @Test func directGarminHistoryDoesNotEnterCloudCoachingReference() throws {
        let template = try #require(GuideTemplate.fixtures.first)
        let persona = GuidePersona(template: template, voice: template.defaultVoice,
            intensity: .balanced, nudgeFrequency: .normal, coachingContract: .responsive)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func run(_ kind: ActivitySourceMetadata.Kind, pace: Double) -> SavedActivity {
            SavedActivity(id: UUID(), title: "Synthetic run", guideNudge: "", reflection: nil,
                createdAt: now, startedAt: now.addingTimeInterval(-1800), endedAt: now,
                durationSecs: 1800, distanceM: 1800 / pace * 1000, avgPace: pace,
                source: .init(kind: kind, displayName: "Synthetic", deviceName: nil, externalID: nil, importedAt: now),
                route: nil, photos: [], sync: nil)
        }
        let store = GuideStore()
        let direct = run(.garmin, pace: 200)
        #expect(store.coachingProfile(activities: [direct], persona: persona, now: now) == nil)
        let existingHealth = run(.garminViaHealth, pace: 400)
        let profile = try #require(store.coachingProfile(activities: [direct, existingHealth], persona: persona, now: now))
        #expect(profile.athlete.preferredPaceSecs == 400)
        #expect(profile.memorySnapshot.weeklyVolumeKm == 4.5)
    }
}
