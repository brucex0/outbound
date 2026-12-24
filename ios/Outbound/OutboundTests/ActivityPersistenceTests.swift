import CoreLocation
import Foundation
import Testing
import UIKit
@testable import Outbound

@Suite(.serialized)
struct ActivityPersistenceTests {

    @MainActor
    @Test func savePersistsPhotoMetadataAndJpegFile() async throws {
        let startedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let endedAt = startedAt.addingTimeInterval(900)
        let takenAt = startedAt.addingTimeInterval(300)
        let coordinate = CLLocationCoordinate2D(latitude: 37.3317, longitude: -122.0301)
        let metadata = PhotoMetadata(
            takenAt: takenAt,
            paceAtShot: 315,
            hrAtShot: 142,
            distAtShot: 1200,
            coordinate: coordinate,
            captureContext: .active
        )
        let summary = ActivitySummary(
            startedAt: startedAt,
            endedAt: endedAt,
            durationSecs: 900,
            distanceM: 3000,
            avgPace: 300,
            elevationGainM: 42,
            healthMetrics: ActivityHealthMetrics(
                averageHeartRateBPM: 145,
                maxHeartRateBPM: 158,
                heartRateSampleCount: 6
            ),
            trackPoints: [
                CLLocation(latitude: 37.3317, longitude: -122.0301),
                CLLocation(latitude: 37.3321, longitude: -122.0310)
            ]
        )

        let savedActivity = try await ActivityPersistence.shared.save(
            summary: summary,
            photos: [(makeTestImage(), metadata)],
            activityType: .running,
            title: "Photo Persistence Test",
            guideNudge: "Keep the cadence steady.",
            reflection: nil,
            goal: nil,
            energyKilocalories: nil,
            source: .outboundRecorded,
            gear: nil,
            manualEdits: nil,
            indoor: nil,
            cadence: nil,
            heartRateZones: nil,
            recordingSession: nil,
            activityEventID: nil,
            followedRoute: nil,
            recognitionBadgeIDs: [],
            companionType: nil
        )
        defer { Task { try? await ActivityPersistence.shared.delete(savedActivity) } }

        let reloadedActivity = try #require(
            await ActivityPersistence.shared.load().first { $0.id == savedActivity.id }
        )
        let savedPhoto = try #require(reloadedActivity.photos.first)
        let photoURL = ActivityPersistence.imageURL(for: savedPhoto)

        #expect(reloadedActivity.photos.count == 1)
        #expect(savedPhoto.relativePath == "\(savedActivity.id.uuidString)/photos/photo-01.jpg")
        #expect(savedPhoto.takenAt == takenAt)
        #expect(savedPhoto.paceAtShot == 315)
        #expect(savedPhoto.hrAtShot == 142)
        #expect(savedPhoto.distAtShot == 1200)
        #expect(savedPhoto.coordinate?.latitude == coordinate.latitude)
        #expect(savedPhoto.coordinate?.longitude == coordinate.longitude)
        #expect(reloadedActivity.elevationGainM == 42)
        #expect(reloadedActivity.healthMetrics?.averageHeartRateBPM == 145)
        #expect(reloadedActivity.healthMetrics?.maxHeartRateBPM == 158)
        #expect(reloadedActivity.healthMetrics?.heartRateSampleCount == 6)
        #expect(FileManager.default.fileExists(atPath: photoURL.path(percentEncoded: false)))
        #expect(UIImage(contentsOfFile: photoURL.path(percentEncoded: false)) != nil)
    }

    @Test func saveStoresRouteOutsideManifestAndRoundTripsSidecar() async throws {
        let startedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let summary = ActivitySummary(
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(60),
            durationSecs: 60,
            distanceM: 500,
            avgPace: 120,
            trackPoints: [
                CLLocation(latitude: 37.3317, longitude: -122.0301),
                CLLocation(latitude: 37.3321, longitude: -122.0310),
                CLLocation(latitude: 37.3330, longitude: -122.0320),
            ]
        )
        let saved = try await ActivityPersistence.shared.save(
            summary: summary,
            photos: [],
            activityType: .running,
            title: "Route Sidecar Test",
            guideNudge: "",
            reflection: nil,
            goal: nil,
            energyKilocalories: nil,
            source: .outboundRecorded,
            gear: nil,
            manualEdits: nil,
            indoor: nil,
            cadence: nil,
            heartRateZones: nil,
            recordingSession: nil,
            activityEventID: nil,
            followedRoute: nil,
            recognitionBadgeIDs: [],
            companionType: nil
        )
        defer { Task { try? await ActivityPersistence.shared.delete(saved) } }

        let manifestURL = URL.applicationSupportDirectory
            .appendingPathComponent("Outbound/Activities/activities.json")
        let manifest = try String(contentsOf: manifestURL)
        let sidecarURL = URL.applicationSupportDirectory
            .appendingPathComponent("Outbound/Activities/\(saved.id.uuidString)/route.bin")
        #expect(!manifest.contains("\"points\""))
        #expect(FileManager.default.fileExists(atPath: sidecarURL.path))
        #expect(try Data(contentsOf: sidecarURL).count < manifest.utf8.count)

        let restored = try #require(await ActivityPersistence.shared.load().first { $0.id == saved.id })
        #expect(restored.routePoints.count == saved.routePoints.count)
        #expect(abs(restored.routePoints[1].latitude - saved.routePoints[1].latitude) < 0.000001)
    }

    @Test func privateJournalSurvivesRefreshAndCanonicalAdoption() async throws {
        let persistence = ActivityPersistence.shared
        let source = try await saveJournalFixture(persistence)
        let targetEntry = ActivityJournalEntry(note: "Early ferry", tags: ["Travel", "Boston"])
        let target = try await saveJournalFixture(persistence, journal: targetEntry)
        defer {
            Task {
                try? await persistence.delete(source)
                try? await persistence.delete(target)
            }
        }

        let baseline = try #require(await persistence.uploadSnapshot(for: source.id))
        #expect(try await persistence.snapshot().journalEntries[source.id] == nil)
        #expect(try await persistence.snapshot().journalEntries[target.id] == targetEntry)
        let sourceEntry = ActivityJournalEntry(note: "Rain at mile twenty", tags: ["travel", "Marathon"])
        try await persistence.updateJournal(sourceEntry, for: source.id)
        let journalOnly = try #require(await persistence.uploadSnapshot(for: source.id))
        #expect(journalOnly.generation == baseline.generation)
        #expect(journalOnly.activity.sync == baseline.activity.sync)
        let uploaded = try JSONEncoder().encode(ActivityClientExtras(from: journalOnly.activity))
        #expect(!String(decoding: uploaded, as: UTF8.self).contains(sourceEntry.note))

        let targetSynced = target.withSync(SavedActivitySyncState(
            clientActivityId: target.id.uuidString,
            serverActivityId: "synthetic-canonical",
            lastAttemptAt: nil,
            syncedAt: Date(),
            lastError: nil,
            localUpdatedAt: nil
        ))
        try await persistence.replaceOrInsert(targetSynced)
        let targetGeneration = try #require(await persistence.generation(for: target.id))
        let refreshed = try await persistence.applyRemoteBaseline(targetSynced, expectedGeneration: targetGeneration)
        #expect(refreshed)
        #expect(try await persistence.snapshot().journalEntries[target.id] == targetEntry)

        let canonicalGeneration = try #require(await persistence.generation(for: target.id))
        let receipt = ActivityReconciliationReceipt(planningRevision: 0, statisticsRevision: 0, completion: nil)
        let adopted = try await persistence.adoptCanonical(targetSynced, replacing: source, generation: baseline.generation,
            canonicalGeneration: canonicalGeneration, receipt: receipt)
        #expect(adopted?.id == target.id)
        let adoptedJournals = try await persistence.snapshot().journalEntries
        #expect(adoptedJournals[source.id] == nil)
        #expect(adoptedJournals[target.id] == ActivityJournalEntry(
            note: "Early ferry\n\nRain at mile twenty", tags: ["Travel", "Boston", "Marathon"]
        ))

        try await persistence.updateJournal(ActivityJournalEntry(), for: target.id)
        #expect(try await persistence.snapshot().journalEntries[target.id] == nil)
        try await persistence.updateJournal(targetEntry, for: target.id)
        try await persistence.delete(target)
        #expect(try await persistence.snapshot().journalEntries[target.id] == nil)
    }

    private func saveJournalFixture(_ persistence: ActivityPersistence, journal: ActivityJournalEntry? = nil) async throws -> SavedActivity {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let summary = ActivitySummary(startedAt: start, endedAt: start.addingTimeInterval(900), durationSecs: 900,
            distanceM: 3000, avgPace: 300, trackPoints: [])
        return try await persistence.save(
            summary: summary, photos: [], activityType: .running, title: "Journal persistence test",
            guideNudge: "", reflection: nil, goal: nil, energyKilocalories: nil, source: .outboundRecorded,
            gear: nil, manualEdits: nil, indoor: nil, cadence: nil, heartRateZones: nil,
            recordingSession: nil, activityEventID: nil, followedRoute: nil, recognitionBadgeIDs: [],
            companionType: nil, journal: journal
        )
    }

    @MainActor
    private func makeTestImage() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        return renderer.image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(origin: .zero, size: CGSize(width: 8, height: 8)))
        }
    }
}
