import Foundation
import OSLog

nonisolated enum GPXShareError: String, Error {
    case unsupported
    case invalid
    case tooLarge
    case inboxUnavailable
    case inboxFull
    case accountChanged
}

nonisolated enum GPXShareSource: String, Codable {
    case shareSheet = "share_sheet"
    case openIn = "open_in"
    case shortcut
}

nonisolated struct GPXShareFile: Codable {
    static let typeIdentifier = "com.topografix.gpx"
    static let maximumFileBytes = 12 * 1_024 * 1_024
    static let maximumPointCount = 50_000

    let id: UUID
    let filename: String
    let data: Data
    let source: GPXShareSource
    let scope: UUID?
    let createdAt: Date

    init(reading url: URL, filename: String, source: GPXShareSource, scope: UUID?) throws {
        guard url.isFileURL, Self.isGPX(filename: filename) else { throw GPXShareError.unsupported }
        try self.init(data: Self.read(url, limit: Self.maximumFileBytes), filename: filename, source: source, scope: scope)
    }

    init(data: Data, filename: String, source: GPXShareSource, scope: UUID?) throws {
        guard Self.isGPX(filename: filename) else { throw GPXShareError.unsupported }
        guard data.count <= Self.maximumFileBytes else { throw GPXShareError.tooLarge }
        guard try GPXRouteParser.parse(data, requiresGPXRoot: true).count >= 2 else {
            throw GPXShareError.invalid
        }
        self.id = UUID()
        self.filename = filename
        self.data = data
        self.source = source
        self.scope = scope
        self.createdAt = .now
    }

    static func isGPX(filename: String) -> Bool {
        let path = filename as NSString
        return filename.utf8.count <= 1_024
            && path.lastPathComponent == filename
            && path.pathExtension.lowercased() == "gpx"
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw GPXShareError.unsupported }
        if let size = values.fileSize, size > limit { throw GPXShareError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() } // Read-only handle, also closed on deinit.
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw GPXShareError.tooLarge }
        return data
    }
}

/// One pending share, written atomically in the App Group. Only the containing app consumes it.
nonisolated struct GPXShareInbox {
    static let appGroup = "group.ai.plainstride.shared"
    private static let retention: TimeInterval = 24 * 60 * 60
    private let directory: URL

    init() throws {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup) else {
            throw GPXShareError.inboxUnavailable
        }
        self.init(directory: container.appendingPathComponent("GPXShare", isDirectory: true))
    }

    init(directory: URL) {
        self.directory = directory
    }

    private var pendingURL: URL { directory.appendingPathComponent("pending.plist") }
    private var scopeURL: URL { directory.appendingPathComponent("account-scope") }

    func activeScope() throws -> UUID? {
        do {
            let data = try GPXShareFile.read(scopeURL, limit: 36)
            if data.isEmpty { return nil }
            guard let scope = UUID(uuidString: String(decoding: data, as: UTF8.self)) else {
                throw GPXShareError.inboxUnavailable
            }
            return scope
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return nil
        }
    }

    func setActiveScope(_ scope: UUID?) throws {
        try prepareDirectory()
        let contents = Data((scope?.uuidString ?? "").utf8)
        try contents.write(to: scopeURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func stage(_ share: GPXShareFile) throws {
        try prepareDirectory()
        try coordinatePendingWrite { url in
            let activeScope = try activeScope()
            guard share.scope == activeScope else { throw GPXShareError.accountChanged }
            let occupied: Bool
            do {
                occupied = try readPending(at: url).map { pending in
                    Self.isCurrent(pending) && (pending.scope == nil || pending.scope == activeScope)
                } ?? false
            } catch GPXShareError.invalid {
                GPXShareDiagnostics.record("replace_invalid_pending", GPXShareError.invalid)
                occupied = false
            }
            guard !occupied else { throw GPXShareError.inboxFull }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(share).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func pending() throws -> GPXShareFile? {
        try coordinatePendingWrite { url in
            let pending: GPXShareFile?
            do { pending = try readPending(at: url) }
            catch GPXShareError.invalid {
                try FileManager.default.removeItem(at: url)
                throw GPXShareError.invalid
            }
            guard let pending else { return nil }
            guard Self.isCurrent(pending) else {
                try FileManager.default.removeItem(at: url)
                return nil
            }
            return pending
        }
    }

    func remove(_ share: GPXShareFile) throws {
        try coordinatePendingWrite { url in
            guard try readPending(at: url)?.id == share.id else { return }
            try FileManager.default.removeItem(at: url)
        }
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var privateDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try privateDirectory.setResourceValues(values)
    }

    private static func isCurrent(_ share: GPXShareFile) -> Bool {
        share.createdAt.timeIntervalSinceNow > -retention
    }

    private func readPending(at url: URL) throws -> GPXShareFile? {
        do {
            let data = try GPXShareFile.read(url, limit: GPXShareFile.maximumFileBytes + 4_096)
            guard let share = try? PropertyListDecoder().decode(GPXShareFile.self, from: data),
                  share.data.count <= GPXShareFile.maximumFileBytes,
                  GPXShareFile.isGPX(filename: share.filename)
            else { throw GPXShareError.invalid }
            return share
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return nil
        } catch GPXShareError.tooLarge {
            throw GPXShareError.invalid
        }
    }

    private func coordinatePendingWrite<T>(_ operation: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(writingItemAt: pendingURL, options: .forMerging, error: &coordinationError) { url in
            result = Result { try operation(url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw GPXShareError.inboxUnavailable }
        return try result.get()
    }
}

nonisolated enum GPXShareDiagnostics {
    static func record(_ operation: String, _ error: Error) {
        let logger = Logger(subsystem: "plainstride.outbound", category: "GPXShare")
        if let issue = error as? GPXShareError {
            logger.error("operation=\(operation, privacy: .public) issue=\(issue.rawValue, privacy: .public)")
        } else {
            let code = (error as NSError).code
            // NSError descriptions and userInfo can contain the shared file URL.
            logger.error("operation=\(operation, privacy: .public) code=\(code, privacy: .public)")
        }
    }
}
