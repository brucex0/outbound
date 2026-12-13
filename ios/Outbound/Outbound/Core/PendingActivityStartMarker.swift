import Foundation
import CryptoKit
import OSLog

/// Account-scoped intent only. Never contains a workout, clock, route or automatic restart command.
nonisolated final class PendingActivityStartMarker: Sendable {
    private static let lock = NSLock()
    private let logger = Logger(subsystem: "plainstride.outbound", category: "ActivityPersistence")
    private let fileURL: URL
    private let token: Data
    init(accountID: String, consumeExisting: Bool = false, directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
        let account = SHA256.hash(data: Data(accountID.utf8)).map { String(format: "%02x", $0) }.joined()
        fileURL = directory.appendingPathComponent("PendingActivityStarts", isDirectory: true).appendingPathComponent(account)
        token = (consumeExisting ? try? Data(contentsOf: fileURL) : nil) ?? Data(UUID().uuidString.utf8)
    }
    var exists: Bool { FileManager.default.fileExists(atPath: fileURL.path) }
    @discardableResult func mark() -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            var mutableDirectory = directory
            try mutableDirectory.setResourceValues(values)
            try token.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            logger.error("Pending start write failed code=\((error as NSError).code, privacy: .public)")
            return false
        }
    }
    func clear() {
        Self.lock.lock(); defer { Self.lock.unlock() }
        do { if exists, try Data(contentsOf: fileURL) == token { try FileManager.default.removeItem(at: fileURL) } }
        catch { logger.error("Pending start clear failed code=\((error as NSError).code, privacy: .public)") }
    }
}
