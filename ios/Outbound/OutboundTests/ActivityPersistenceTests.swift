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

    @Test func privateStartAreaSurvivesRefreshAdoptionAndRejectsLateInference() async throws {
        let persistence = ActivityPersistence.shared
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let location = CLLocation(coordinate: .init(latitude: 37.3317654, longitude: -122.0301798),
                                  altitude: 0, horizontalAccuracy: 12, verticalAccuracy: -1, timestamp: start)
        let indoor = ActivityIndoorMetadata(isIndoor: true, mode: nil, workoutLocation: .init(location))
        let source = try await saveJournalFixture(persistence, indoor: indoor)
        let target = try await saveJournalFixture(persistence)
        defer {
            Task {
                try? await persistence.delete(source)
                try? await persistence.delete(target)
            }
        }
        let generation = try #require(await persistence.generation(for: source.id))
        let coordinate = try #require(source.startAreaCoordinate)
        let inferred = ActivityStartArea(city: "Cupertino", origin: .inferred, modifiedAt: start)
        let wrongCoordinate = try #require(ActivityStartCoordinate(.init(latitude: 37.3321, longitude: -122.0310)))
        #expect(try await persistence.storeInferredStartArea(inferred, for: source.id, coordinate: wrongCoordinate) == false)
        #expect(try await persistence.storeInferredStartArea(inferred, for: source.id, coordinate: coordinate))
        let clear = ActivityStartArea(origin: .cleared, modifiedAt: start.addingTimeInterval(1))
        try await persistence.updatePrivateDetails(startArea: .init(baseline: inferred, value: clear), for: source.id)
        #expect(try await persistence.storeInferredStartArea(inferred, for: source.id, coordinate: coordinate) == false)
        #expect(try await persistence.generation(for: source.id) == generation)

        let synced = target.withSync(.init(clientActivityId: target.id.uuidString, serverActivityId: "synthetic-start-area",
                                         lastAttemptAt: nil, syncedAt: start, lastError: nil, localUpdatedAt: nil))
        let manual = ActivityStartArea(city: "Redwood City", origin: .manual, modifiedAt: start)
        try await persistence.updatePrivateDetails(startArea: .init(baseline: nil, value: manual), for: target.id)
        try await persistence.replaceOrInsert(synced)
        let baselineGeneration = try #require(await persistence.generation(for: target.id))
        #expect(try await persistence.applyRemoteBaseline(synced, expectedGeneration: baselineGeneration))
        #expect(try await persistence.snapshot().startAreas[target.id] == manual)
        let canonicalGeneration = try #require(await persistence.generation(for: target.id))
        let receipt = ActivityReconciliationReceipt(planningRevision: 0, statisticsRevision: 0, completion: nil)
        let adopted = try await persistence.adoptCanonical(synced, replacing: source, generation: generation,
                                                          canonicalGeneration: canonicalGeneration, receipt: receipt)
        #expect(adopted?.id == target.id)
        #expect(try await persistence.snapshot().startAreas[source.id] == nil)
        #expect(try await persistence.snapshot().startAreas[target.id] == clear)

        let replacement = ActivityStartArea(city: "Palo Alto", origin: .manual)
        try await persistence.updatePrivateDetails(startArea: .init(baseline: clear, value: replacement), for: source.id)
        #expect(try await persistence.snapshot().startAreas[target.id] == replacement)
        let upload = try #require(await persistence.uploadSnapshot(for: target.id))
        let clientExtras = try JSONEncoder().encode(ActivityClientExtras(from: upload.activity))
        #expect(!String(decoding: clientExtras, as: UTF8.self).contains("Palo Alto"))
        try await persistence.delete(synced)
        #expect(try await persistence.snapshot().startAreas[target.id] == nil)
    }

    @Test func staleStartAreaDraftPreservesPersistedRouteAndOtherEdits() async throws {
        let persistence = ActivityPersistence.shared
        let stale = try await saveJournalFixture(persistence)
        let source = try await saveJournalFixture(persistence)
        defer {
            Task {
                try? await persistence.delete(source)
                try? await persistence.delete(stale)
            }
        }
        #expect(!stale.hasRoute)
        let start = stale.startedAt
        let route = SavedRoute.original(from: [[
            CLLocation(latitude: 37.3317, longitude: -122.0301),
            CLLocation(latitude: 37.3321, longitude: -122.0310)
        ]])
        let synced = stale.withSync(.init(clientActivityId: stale.id.uuidString, serverActivityId: "synthetic-route-race",
                                        lastAttemptAt: nil, syncedAt: start, lastError: nil, localUpdatedAt: nil))
        try await persistence.replaceOrInsert(synced)
        let targetGeneration = try #require(await persistence.generation(for: stale.id))
        let sourceGeneration = try #require(await persistence.generation(for: source.id))
        let receipt = ActivityReconciliationReceipt(planningRevision: 0, statisticsRevision: 0, completion: nil)
        let adopted = try await persistence.adoptCanonical(synced.withRoute(route), replacing: source,
            generation: sourceGeneration, canonicalGeneration: targetGeneration, receipt: receipt)
        #expect(adopted?.id == stale.id)
        let hydrated = try #require(await persistence.load().first { $0.id == stale.id })
        let savedRoute = try #require(hydrated.route)
        let coordinate = try #require(hydrated.startAreaCoordinate)
        let inferred = ActivityStartArea(city: "Cupertino", origin: .inferred, modifiedAt: start)
        #expect(try await persistence.storeInferredStartArea(inferred, for: stale.id, coordinate: coordinate))

        let areaDraft = ActivityStartAreaEdit(baseline: nil, value: .init(city: "Other city", origin: .manual))
        let journal = ActivityJournalEntry(note: "Keep this edit", tags: ["Morning"])
        let ignoredAdoptedArea = try await persistence.updatePrivateDetails(
            journal: .init(baseline: .init(), draft: journal), startArea: areaDraft, for: source.id
        )
        #expect(ignoredAdoptedArea == nil)
        #expect(try await persistence.snapshot().journalEntries[stale.id] == journal)
        #expect(try await persistence.snapshot().startAreas[stale.id] == inferred)

        let edited = SavedActivity(id: stale.id, title: "Edited title", guideNudge: stale.guideNudge,
            reflection: stale.reflection, createdAt: stale.createdAt, startedAt: start, endedAt: stale.endedAt,
            durationSecs: stale.durationSecs, distanceM: stale.distanceM, avgPace: stale.avgPace, route: stale.route,
            photos: stale.photos, sync: stale.sync)
        let saved = try await persistence.replaceMetadata(edited, journal: nil, startArea: areaDraft)
        #expect(saved.savedStartArea == nil)
        #expect(saved.activity.route == savedRoute)
        let final = try await persistence.snapshot()
        let reloaded = try #require(final.activities.first { $0.id == stale.id })
        #expect(reloaded.title == edited.title)
        #expect(reloaded.route == savedRoute)
        #expect(final.startAreas[stale.id] == inferred)
        #expect(final.journalEntries[stale.id] == journal)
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
        try await persistence.updateJournal(ActivityJournalEdit(baseline: .init(), draft: sourceEntry), for: source.id)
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
        let adoptedSnapshot = try await persistence.snapshot()
        #expect(adoptedSnapshot.journalAdoptedIDs[source.id] == target.id)
        #expect(adoptedSnapshot.journalEntries[source.id] == nil)
        let merged = try #require(adoptedSnapshot.journalEntries[target.id])
        #expect(merged == ActivityJournalEntry(
            note: "Early ferry\n\nRain at mile twenty", tags: ["Travel", "Boston", "Marathon"]
        ))

        // A stale target editor may have opened before canonical adoption combined the journals.
        let targetDraft = ActivityJournalEntry(note: "Took the early ferry", tags: ["Travel", "Boston", "Ferry"])
        let targetEdit = ActivityJournalEdit(baseline: targetEntry, draft: targetDraft)
        do {
            try await persistence.replace(targetSynced, journal: targetEdit)
            Issue.record("A stale target editor replaced the merged journal")
        } catch ActivityJournalWriteConflict.changed(let latest) {
            #expect(latest == merged)
        }
        #expect(try await persistence.snapshot().journalEntries[target.id] == merged)
        #expect(try await persistence.generation(for: target.id) == baseline.generation)

        // An editor opened on the old source can still address the journal, while a mixed
        // metadata/photo save is rejected before writing to the canonical activity.
        let sourceDraft = ActivityJournalEntry(note: "Rain eased at mile twenty", tags: ["travel", "Marathon"])
        let sourceEdit = ActivityJournalEdit(baseline: sourceEntry, draft: sourceDraft)
        do {
            try await persistence.replace(source, journal: sourceEdit)
            Issue.record("Mixed edits were accepted after the source was removed")
        } catch ActivityJournalWriteConflict.activityMerged {}
        do {
            try await persistence.updateJournal(sourceEdit, for: source.id)
            Issue.record("A stale source editor replaced the merged journal")
        } catch ActivityJournalWriteConflict.changed(let latest) {
            #expect(latest == merged)
        }

        let reviewedTarget = targetEdit.reviewDraft(including: merged)
        try await persistence.updateJournal(ActivityJournalEdit(baseline: merged, draft: reviewedTarget), for: target.id)
        let reviewedSource = sourceEdit.reviewDraft(including: reviewedTarget)
        try await persistence.updateJournal(ActivityJournalEdit(baseline: reviewedTarget, draft: reviewedSource), for: source.id)
        #expect(try await persistence.snapshot().journalEntries[target.id] == ActivityJournalEntry(
            note: "Took the early ferry\n\nRain eased at mile twenty", tags: ["travel", "Marathon", "Boston", "Ferry"]
        ))
        #expect(try await persistence.generation(for: target.id) == baseline.generation)

        try await persistence.updateJournal(ActivityJournalEdit(baseline: reviewedSource, draft: .init()), for: target.id)
        #expect(try await persistence.snapshot().journalEntries[target.id] == nil)
        try await persistence.updateJournal(ActivityJournalEdit(baseline: .init(), draft: targetEntry), for: target.id)
        try await persistence.delete(target)
        let deletedSnapshot = try await persistence.snapshot()
        #expect(deletedSnapshot.journalEntries[target.id] == nil)
        #expect(deletedSnapshot.journalAdoptedIDs[source.id] == nil)
        do {
            try await persistence.updateJournal(sourceEdit, for: source.id)
            Issue.record("The old source could still be edited after canonical deletion")
        } catch ActivityJournalWriteConflict.activityUnavailable {}
    }

    @Test func privateJournalOutboxSurvivesNewerEditsAndRestoresAcrossLocalCaches() async throws {
        let originalAccount = ActivityAccountBoundary.current.owner
        let account = "journal-test-\(UUID().uuidString)"
        ActivityAccountBoundary.activate(account)
        defer {
            ActivityAccountBoundary.activate(originalAccount.hasPrefix("account:") ? String(originalAccount.dropFirst("account:".count)) : nil)
        }
        let persistence = ActivityPersistence.shared
        let entry = ActivityJournalEntry(note: "River path", tags: ["Trail"])
        let unsynced = try await saveJournalFixture(persistence, journal: entry)
        #expect(try await persistence.prepareJournalUpload(for: unsynced.id) == nil)
        let synced = unsynced.withSync(.init(clientActivityId: unsynced.id.uuidString, serverActivityId: "synthetic-journal",
            lastAttemptAt: nil, syncedAt: Date(), lastError: nil, localUpdatedAt: Date()))
        try await persistence.replaceOrInsert(synced)
        let first = try #require(await persistence.prepareJournalUpload(for: synced.id))
        #expect(first.mutation.baseRevision == 0)
        #expect(first.mutation.entry == entry)
        let decodedLegacy = try JSONDecoder().decode(ActivityRepositoryRecord.self, from:
            JSONEncoder().encode(ActivityRepositoryRecord(owner: "account:\(account)", generation: 1, activity: synced, journal: entry)))
        #expect(decodedLegacy.journalSync == nil)
        #expect(decodedLegacy.hasPendingJournal)
        var guest = decodedLegacy
        guest.owner = "guest"
        #expect(!guest.hasPendingJournal)

        let newer = ActivityJournalEntry(note: "River path past the bridge", tags: ["Trail", "Bridge"])
        try await persistence.updateJournal(.init(baseline: entry, draft: newer), for: synced.id)
        let retry = try #require(await ActivityPersistence().prepareJournalUpload(for: synced.id))
        #expect(retry.mutation == first.mutation)
        let firstValue = ActivityJournalServerValue(revision: 1, mutationId: first.mutation.mutationId, note: entry.note, tags: entry.tags)
        #expect(try await persistence.finishJournalUpload(first, for: synced.id, result: .init(result: .saved, journal: firstValue)))
        #expect(try await persistence.snapshot().journalEntries[synced.id] == newer)
        let second = try #require(await persistence.prepareJournalUpload(for: synced.id))
        #expect(second.mutation.baseRevision == 1)
        #expect(second.mutation.mutationId != first.mutation.mutationId)
        #expect(second.mutation.entry == newer)
        #expect(try await persistence.finishJournalUpload(first, for: synced.id, result: .init(result: .saved, journal: firstValue)) == false)

        let secondValue = ActivityJournalServerValue(revision: 2, mutationId: second.mutation.mutationId, note: newer.note, tags: newer.tags)
        #expect(try await persistence.observeRemoteJournal(secondValue, activityID: synced.id, serverID: second.serverID))
        #expect(try await persistence.prepareJournalUpload(for: synced.id) == nil)
        try await persistence.delete(synced)
        #expect(try await persistence.applyRemoteBaseline(synced, expectedGeneration: nil, remoteJournal: secondValue))
        #expect(try await persistence.snapshot().journalEntries[synced.id] == newer)

        let existingGeneration = try #require(await persistence.generation(for: synced.id))
        #expect(try await persistence.applyRemoteBaseline(synced, expectedGeneration: existingGeneration))
        #expect(try await persistence.snapshot().journalEntries[synced.id] == newer)
        try await persistence.updateJournal(.init(baseline: newer, draft: .init()), for: synced.id)
        let clear = try #require(await persistence.prepareJournalUpload(for: synced.id))
        #expect(clear.mutation.baseRevision == 2)
        #expect(clear.mutation.entry.isEmpty)

        let accountContext = ActivityAccountBoundary.current
        ActivityAccountBoundary.activate("journal-other-\(UUID().uuidString)")
        #expect(try await persistence.pendingJournalIDs().isEmpty)
        #expect(try await persistence.snapshot().journalEntries[synced.id] == nil)
        let tombstone = ActivityJournalServerValue(revision: 3, mutationId: clear.mutation.mutationId, note: "", tags: [])
        do {
            _ = try await ActivityAccountBoundary.$operation.withValue(accountContext) {
                try await persistence.finishJournalUpload(clear, for: synced.id, result: .init(result: .saved, journal: tombstone))
            }
            Issue.record("A prior account response reached its journal after switching accounts")
        } catch is CancellationError {}

        ActivityAccountBoundary.activate(account)
        #expect(try await persistence.finishJournalUpload(clear, for: synced.id, result: .init(result: .saved, journal: tombstone)))
        #expect(try await persistence.observeRemoteJournal(secondValue, activityID: synced.id, serverID: clear.serverID) == false)
        #expect(try await persistence.snapshot().journalEntries[synced.id] == nil)
        #expect(try await persistence.pendingJournalIDs().isEmpty)
        try await persistence.delete(synced)
        #expect(try await persistence.applyRemoteBaseline(synced, expectedGeneration: nil, remoteJournal: tombstone))
        #expect(try await persistence.snapshot().journalEntries[synced.id] == nil)
        #expect(try await persistence.pendingJournalIDs().isEmpty)
        try await persistence.delete(synced)
    }

    private func saveJournalFixture(_ persistence: ActivityPersistence, journal: ActivityJournalEntry? = nil,
                                    indoor: ActivityIndoorMetadata? = nil) async throws -> SavedActivity {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let summary = ActivitySummary(startedAt: start, endedAt: start.addingTimeInterval(900), durationSecs: 900,
            distanceM: 3000, avgPace: 300, trackPoints: [])
        return try await persistence.save(
            summary: summary, photos: [], activityType: .running, title: "Journal persistence test",
            guideNudge: "", reflection: nil, goal: nil, energyKilocalories: nil, source: .outboundRecorded,
            gear: nil, manualEdits: nil, indoor: indoor, cadence: nil, heartRateZones: nil,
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
