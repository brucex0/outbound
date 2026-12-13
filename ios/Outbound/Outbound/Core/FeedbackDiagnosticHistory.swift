import Foundation
import OSLog

/// Deliberately has no free-form fields: new persisted evidence requires an explicit privacy review.
nonisolated enum FeedbackDiagnosticEvent: String, Codable, Sendable {
    case appLaunched, sceneActive, sceneInactive, sceneBackground
    case preflight, countdownStarted, countdownCompleted, countdownCancelled
    case startAccepted, startHostDisappeared, startCancelled, startInterrupted, startRecoveryPrecedence
    case startBackgroundGranted, startBackgroundDenied, startBackgroundExpired
    case setup, recordingActive, recordingPaused, review, saving, postSave
    case recorderStarted, recorderPaused, recorderResumed, recorderFinished
    case recoveryRestored, recoveryReadFailed, recoveryCleared, recoveryClearFailed
    case checkpointSaved, checkpointFailed

    var category: String {
        switch self {
        case .recoveryRestored, .recoveryReadFailed, .recoveryCleared, .recoveryClearFailed: "ActivityRecovery"
        case .checkpointSaved, .checkpointFailed: "ActivityPersistence"
        default: "ActivityLifecycle"
        }
    }
}

/// Queue confinement keeps disk I/O off the UI executor. Each edge replaces a small, atomic file;
/// interrupted writes preserve the previous file. Caches may be purged by iOS; this is best effort.
nonisolated final class FeedbackDiagnosticHistory: @unchecked Sendable {
    static let retention: TimeInterval = 48 * 60 * 60
    static let maximumRecords = 256
    static let maximumBytes = 65_536
    static let shared = FeedbackDiagnosticHistory(
        directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FeedbackDiagnostics", isDirectory: true),
        defaults: .standard
    )

    struct Record: Codable, Sendable {
        let date: Date
        let event: FeedbackDiagnosticEvent
    }
    struct Snapshot: Sendable {
        let records: [Record]
        let status: String
    }
    private struct Archive: Codable {
        var records: [Record]
        var capacityTrimmed = false
        var invalidArchiveReplaced = false
    }
    private let queue: DispatchQueue
    private let boundaryLock = NSLock()
    private var boundaryGeneration: UInt64 = 0
    private let directory: URL
    private let defaults: UserDefaults
    private let purgeKey = "feedback.diagnostics.purgePending.v1"
    private let logger = Logger(subsystem: "plainstride.outbound", category: "ActivityPersistence")
    private var fileURL: URL { directory.appendingPathComponent("history-v1.json") }

    init(directory: URL, defaults: UserDefaults,
         queue: DispatchQueue = DispatchQueue(label: "plainstride.feedback-diagnostics", qos: .utility)) {
        self.directory = directory
        self.defaults = defaults
        self.queue = queue
        if defaults.bool(forKey: purgeKey) {
            queue.async { [self] in
                do { try purge(generation: 0) } catch { logFailure("launch_purge", error) }
            }
        }
    }

    func record(_ event: FeedbackDiagnosticEvent, at date: Date = Date()) {
        let generation = boundaryLock.withLock { boundaryGeneration }
        queue.async { [self] in
            // Old queued work must never reset a pending purge or repopulate another account's history.
            guard boundaryLock.withLock({ boundaryGeneration == generation }),
                  !defaults.bool(forKey: purgeKey) else { return }
            do {
                var archive = try loadForWriting()
                archive.records = valid(archive.records, now: date)
                archive.records.append(Record(date: date, event: event))
                archive.records.sort { $0.date < $1.date }
                if archive.records.count > Self.maximumRecords {
                    archive.capacityTrimmed = true
                    archive.records.removeFirst(archive.records.count - Self.maximumRecords)
                }
                try write(archive)
            } catch { logFailure("write", error) }
        }
    }

    /// Suppress reads immediately and across launches until the old history has actually been removed.
    func clearForAccountChange() {
        let generation = boundaryLock.withLock {
            boundaryGeneration &+= 1
            defaults.set(true, forKey: purgeKey)
            return boundaryGeneration
        }
        queue.async { [self] in
            do { try purge(generation: generation) } catch { logFailure("purge", error) }
        }
    }

    func snapshot(now: Date = Date()) -> Snapshot {
        queue.sync {
            guard !defaults.bool(forKey: purgeKey) else { return Snapshot(records: [], status: "account_reset_pending") }
            do {
                let archive = try load()
                let records = valid(archive.records, now: now)
                // Expire on reads as well as writes. A failed cleanup must not attach expired data.
                if records.count != archive.records.count {
                    try write(Archive(records: records, capacityTrimmed: archive.capacityTrimmed, invalidArchiveReplaced: archive.invalidArchiveReplaced))
                }
                return Snapshot(records: records, status: archive.invalidArchiveReplaced ? "invalid_archive_replaced" : (archive.capacityTrimmed ? "capacity_trimmed" : "available"))
            } catch {
                logFailure("read", error)
                return Snapshot(records: [], status: "unavailable")
            }
        }
    }

    private func valid(_ records: [Record], now: Date) -> [Record] {
        records.filter { $0.date >= now.addingTimeInterval(-Self.retention) && $0.date <= now }
            .sorted { $0.date < $1.date }
    }

    private func load() throws -> Archive {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return Archive(records: []) }
        guard ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= Self.maximumBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: fileURL))
        guard archive.records.count <= Self.maximumRecords else { throw CocoaError(.fileReadCorruptFile) }
        return archive
    }

    private func loadForWriting() throws -> Archive {
        do { return try load() }
        catch is DecodingError {
            logger.error("Feedback history operation=decode result=invalid_archive_replaced")
            return Archive(records: [], invalidArchiveReplaced: true)
        } catch let error as CocoaError where error.code == .fileReadCorruptFile {
            logFailure("replace_invalid_archive", error)
            return Archive(records: [], invalidArchiveReplaced: true)
        }
        // Permission/protected-data failures propagate, preserving the existing file for a later retry.
    }

    private func write(_ archive: Archive) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var resourceURL = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try resourceURL.setResourceValues(values)
        let data = try JSONEncoder().encode(archive)
        guard data.count <= Self.maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func purge(generation: UInt64) throws {
        do { try FileManager.default.removeItem(at: fileURL) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { /* Already absent. */ }
        boundaryLock.withLock {
            if boundaryGeneration == generation { defaults.set(false, forKey: purgeKey) }
        }
    }

    private func logFailure(_ operation: String, _ error: Error) {
        // Never include paths, localized descriptions, or arbitrary error userInfo.
        logger.error("Feedback history operation=\(operation, privacy: .public) code=\((error as NSError).code, privacy: .public)")
    }
}
