import Foundation
import Testing
@testable import Outbound

@MainActor
struct GarminRaceRecommendationTests {
    @Test func directGarminCannotInfluenceRaceIntentSentToCloudCoaching() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func run(_ kind: ActivitySourceMetadata.Kind, seconds: Int) -> SavedActivity {
            SavedActivity(id: UUID(), title: "Synthetic run", guideNudge: "", reflection: nil,
                createdAt: date, startedAt: date.addingTimeInterval(-Double(seconds)), endedAt: date,
                durationSecs: seconds, distanceM: 5_000, avgPace: Double(seconds) / 5,
                source: .init(kind: kind, displayName: "Synthetic", deviceName: nil, externalID: nil, importedAt: date),
                route: nil, photos: [], sync: nil)
        }
        let direct = run(.garmin, seconds: 900)
        let day = date.addingTimeInterval(-86_400)
        #expect(ActivityCloudCoachingPolicy.completedActivity(in: [direct], from: day, until: date) == nil)
        let onlyGarmin = RacePlanRecommendation.make(distanceMeters: 5_000, activities: [direct])
        #expect(onlyGarmin.evidenceCount == 0)
        #expect(onlyGarmin.raceIntent.goalTimeSeconds == nil)
        #expect(onlyGarmin.raceIntent.targetPaceSecondsPerKilometer == nil)
        for kind in [ActivitySourceMetadata.Kind.outbound, .garminViaHealth] {
            let existing = run(kind, seconds: 1_800)
            #expect(ActivityCloudCoachingPolicy.completedActivity(in: [direct, existing], from: day, until: date)?.id == existing.id)
            #expect(ActivityCloudCoachingPolicy.completedActivity(in: [existing], from: date, until: date.addingTimeInterval(86_400)) == nil)
            let native = RacePlanRecommendation.make(distanceMeters: 5_000, activities: [existing])
            #expect(native.evidenceCount == 1)
            #expect(RacePlanRecommendation.make(distanceMeters: 5_000, activities: [direct, existing]) == native)
        }
    }
}
