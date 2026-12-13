import Foundation
import Testing
@testable import Outbound

struct FeedbackDiagnosticHistoryTests {
    private func fixture() -> (URL, UserDefaults) {
        let id = UUID().uuidString
        return (FileManager.default.temporaryDirectory.appendingPathComponent(id), UserDefaults(suiteName: id)!)
    }

    @Test func earlierEventsSurviveWriterRecreationAndAttachAutomatically() throws {
        let (directory, defaults) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        let morning = now.addingTimeInterval(-7 * 60 * 60)
        let writer = FeedbackDiagnosticHistory(directory: directory, defaults: defaults)
        writer.record(.recorderFinished, at: now.addingTimeInterval(-9 * 3600))
        writer.record(.appLaunched, at: morning)
        writer.record(.countdownStarted, at: morning.addingTimeInterval(10))
        writer.record(.sceneBackground, at: morning.addingTimeInterval(11))
        #expect(writer.snapshot(now: morning.addingTimeInterval(60)).records.count == 4) // Drain an older archive before upgrade/relaunch.
        let relaunched = FeedbackDiagnosticHistory(directory: directory, defaults: defaults)
        let attachment = FeedbackLogCollector.snapshot(now: now,
            history: { relaunched.snapshot(now: now) },
            recent: { .init(lines: [], status: "unavailable") })
        let text = try #require(attachment.contents)
        #expect(text.contains("event=countdownStarted"))
        #expect(text.contains("event=sceneBackground"))
        #expect(text.contains("account_cutoff_UTC=none; status=unavailable"))
        #expect(text.contains("Durable available UTC:"))
        #expect(text.contains("omitted_at_attachment=0"))
        #expect(text.contains("retention<=8h"))
        #expect(!text.contains("event=recorderFinished"))
        #expect(relaunched.snapshot(now: now).records.count == 3)
        let request = FeedbackSubmissionRequest(kind: "bug", message: "Synthetic report", currentPage: "settings",
            diagnostics: nil, recentLogs: attachment.contents, screenshotBase64: nil, screenshotContentType: nil)
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(json["recentLogs"] as? String == text)
        #expect(json["diagnostics"] == nil) // Optional device details never gate the automatic logs.
    }

    @Test func retentionCapacityCorruptionAndAccountPurge() throws {
        let (directory, defaults) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        let writer = FeedbackDiagnosticHistory(directory: directory, defaults: defaults)
        writer.record(.countdownStarted, at: now.addingTimeInterval(-9 * 3600))
        writer.record(.recorderStarted, at: now.addingTimeInterval(-7 * 3600))
        #expect(writer.snapshot(now: now).records.map(\.event) == [.recorderStarted])
        for index in 0..<300 { writer.record(.sceneActive, at: now.addingTimeInterval(-Double(300 - index))) }
        let snapshot = writer.snapshot(now: now)
        #expect(snapshot.records.count == 256)
        #expect(snapshot.status == "capacity_trimmed")
        let url = directory.appendingPathComponent("history-v1.json")
        #expect(try Data(contentsOf: url).count <= FeedbackDiagnosticHistory.maximumBytes)
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        // Simulator does not expose Data Protection attributes; device lock behavior remains unverified.
        if let protection = attributes[.protectionKey] as? FileProtectionType {
            #expect(protection == .completeUntilFirstUserAuthentication)
        }
        writer.clearForAccountChange()
        #expect(writer.snapshot(now: now).records.isEmpty)
        let reopened = FeedbackDiagnosticHistory(directory: directory, defaults: defaults)
        #expect(reopened.snapshot(now: now).records.isEmpty)
        try Data("invalid user text 37.3317,-122.0301".utf8).write(to: url)
        #expect(reopened.snapshot(now: now).status == "unavailable")
        reopened.record(.appLaunched, at: now)
        let recovered = reopened.snapshot(now: now)
        #expect(recovered.status == "invalid_archive_replaced")
        #expect(recovered.records.map(\.event) == [.appLaunched])
        #expect(!String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("user text"))
        #expect(reopened.snapshot(now: now.addingTimeInterval(9 * 3600)).records.isEmpty)
    }

    @Test func eightHourBoundaryExpiresOnReadAndNextWrite() {
        let (directory, defaults) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        let writer = FeedbackDiagnosticHistory(directory: directory, defaults: defaults)
        writer.record(.countdownStarted, at: now.addingTimeInterval(-8 * 3600))
        writer.record(.sceneBackground, at: now.addingTimeInterval(-7 * 3600))
        #expect(writer.snapshot(now: now).records.count == 2)
        #expect(writer.snapshot(now: now.addingTimeInterval(1)).records.map(\.event) == [.sceneBackground])
        writer.record(.appLaunched, at: now.addingTimeInterval(2 * 3600))
        #expect(writer.snapshot(now: now.addingTimeInterval(2 * 3600)).records.map(\.event) == [.appLaunched])
    }

    @Test func accountClearSuppressesQueuedOldEventsAndRelaunchRetriesPendingPurge() throws {
        let (directory, defaults) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = DispatchQueue(label: "feedback-history-test-held-writer")
        let writer = FeedbackDiagnosticHistory(directory: directory, defaults: defaults, queue: queue)
        queue.suspend()
        writer.record(.countdownStarted)
        writer.clearForAccountChange()
        writer.record(.recorderStarted)
        writer.clearForAccountChange()
        writer.record(.appLaunched)
        queue.resume()
        #expect(writer.snapshot().records.map(\.event) == [.appLaunched])
        // A termination after marking, before deleting, leaves a persistent fail-closed marker.
        defaults.set(true, forKey: "feedback.diagnostics.purgePending.v1")
        let launchQueue = DispatchQueue(label: "feedback-history-test-relaunch")
        launchQueue.suspend()
        let relaunched = FeedbackDiagnosticHistory(directory: directory, defaults: defaults, queue: launchQueue)
        relaunched.record(.sceneActive)
        launchQueue.resume()
        #expect(relaunched.snapshot().records.map(\.event) == [.sceneActive])
    }

    @Test func accountLogWindowPreservesFirstRestoreAndCutsOffEveryLaterTransition() {
        var window = ActivityAccountBoundary.LogWindow()
        let initial = Date(timeIntervalSince1970: 1_800_000_000)
        window.accountDidChange(wasSignedIn: false, now: initial)
        #expect(window.cutoff == nil)
        window.accountDidChange(wasSignedIn: true, now: initial.addingTimeInterval(10))
        #expect(window.cutoff == initial.addingTimeInterval(10)) // Sign out.
        window.accountDidChange(wasSignedIn: false, now: initial.addingTimeInterval(20))
        #expect(window.cutoff == initial.addingTimeInterval(20)) // Sign in again; exclude switch-gap callbacks.
        window.accountDidChange(wasSignedIn: true, now: initial.addingTimeInterval(30))
        #expect(window.cutoff == initial.addingTimeInterval(30)) // Direct account switch.
    }

    @Test func automaticReportFiltersPreviousAccountAndSwitchGapLogs() throws {
        let now = Date()
        let cutoff = now.addingTimeInterval(-120)
        let attachment = FeedbackLogCollector.snapshot(now: now, recentLogCutoff: cutoff,
            history: { .init(records: [], status: "available") },
            recent: { .init(lines: [
                .init(date: now.addingTimeInterval(-1800), text: "outside_15m"),
                .init(date: cutoff.addingTimeInterval(-120), text: "previous_account"),
                .init(date: cutoff.addingTimeInterval(-1), text: "switch_gap_callback"),
                .init(date: cutoff, text: "new_account_boundary"),
                .init(date: now.addingTimeInterval(-1), text: "new_account_event"),
                .init(date: now.addingTimeInterval(1), text: "future_event")
            ], status: "available") })
        let text = try #require(attachment.contents)
        #expect(!text.contains("outside_15m"))
        #expect(!text.contains("previous_account"))
        #expect(!text.contains("switch_gap_callback"))
        #expect(!text.contains("future_event"))
        #expect(text.contains("new_account_boundary"))
        #expect(text.contains("new_account_event"))
        #expect(text.contains("account_cutoff_UTC="))
        let initialProcess = FeedbackLogCollector.snapshot(now: now,
            history: { .init(records: [], status: "available") },
            recent: { .init(lines: [.init(date: cutoff.addingTimeInterval(-120), text: "startup_event")], status: "available") })
        #expect(initialProcess.contents?.contains("startup_event") == true)
        let recentOnly = FeedbackLogCollector.snapshot(now: now, recentLogCutoff: now.addingTimeInterval(-3600),
            history: { .init(records: [], status: "available") },
            recent: { .init(lines: [.init(date: now.addingTimeInterval(-1800), text: "outside_15m")], status: "available") })
        #expect(recentOnly.contents == nil) // A cutoff never expands the normal lookback.
    }

    @Test func legacyLogScrubRemovesSensitivePatternsAndPhysicalNewlines() {
        let scrubbed = FeedbackLogCollector.safeMessage("failure\r\nBearer abc.secret.token\nrunner@example.com lat=37.3317 lon=-122.0301 37.3317,-122.0301")
        #expect(!scrubbed.contains("\n") && !scrubbed.contains("\r"))
        #expect(!scrubbed.contains("abc.secret.token"))
        #expect(!scrubbed.contains("runner@example.com"))
        #expect(!scrubbed.contains("37.3317") && !scrubbed.contains("122.0301"))
    }

    @Test func attachmentCapsWholeLinesAndPrioritizesEarlierDurableHistory() throws {
        let now = Date()
        let earlier = now.addingTimeInterval(-7 * 3600)
        let noisy = (0..<200).map { index in
            FeedbackLogCollector.Line(date: now, text: "current_\(index) " + String(repeating: "🙂", count: 1000))
        }
        let attachment = FeedbackLogCollector.snapshot(now: now,
            history: { .init(records: [.init(date: earlier, event: .countdownStarted)], status: "available") },
            recent: { .init(lines: noisy, status: "tail_trimmed") })
        let text = try #require(attachment.contents)
        #expect(text.utf16.count <= 30_000)
        #expect(text.split(separator: "\n").count <= 200)
        #expect(text.contains("event=countdownStarted"))
        #expect(!text.contains("omitted_at_attachment=0;"))
        #expect(text.split(separator: "\n").last?.hasSuffix(String(repeating: "🙂", count: 1000)) == true)
    }
}
