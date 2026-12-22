import Foundation
import OSLog

nonisolated enum GPXShareError: String, Error {
    case unsupported
    case unsupportedLink
    case invalid
    case tooLarge
    case inboxUnavailable
    case inboxFull
    case saveQueueFull
    case accountChanged
}

nonisolated enum GPXShareSource: String, Codable {
    case shareSheet = "share_sheet"
    case openIn = "open_in"
    case googleMapsShare = "google_maps_share"
    case appleMapsShare = "apple_maps_share"
    case googleMapsPaste = "google_maps_paste"
    case appleMapsPaste = "apple_maps_paste"
    case mapsLinkPaste = "maps_link_paste"
    case files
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
        let data = try Self.read(url, limit: Self.maximumFileBytes)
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

nonisolated struct GoogleMapsRouteShare: Codable {
    let id: UUID
    let url: URL
    let scope: UUID?
    let createdAt: Date

    init(_ url: URL, scope: UUID?) {
        id = UUID()
        self.url = url
        self.scope = scope
        createdAt = .now
    }
}

nonisolated enum RouteShareInboxItem {
    case gpx(GPXShareFile)
    case googleMaps(GoogleMapsRouteShare)

    var id: UUID {
        switch self { case .gpx(let file): file.id; case .googleMaps(let link): link.id }
    }

    var scope: UUID? {
        switch self { case .gpx(let file): file.scope; case .googleMaps(let link): link.scope }
    }

    var createdAt: Date {
        switch self { case .gpx(let file): file.createdAt; case .googleMaps(let link): link.createdAt }
    }

    var source: GPXShareSource {
        switch self { case .gpx(let file): file.source; case .googleMaps: .googleMapsShare }
    }
}

/// A preview inbox and a separate explicit-save queue. Only the containing app consumes them.
nonisolated struct GPXShareInbox {
    static let appGroup = "group.ai.plainstride.shared"
    static let maximumQueuedSaves = 4
    private static let maximumSaveQueueBytes = 16 * 1_024 * 1_024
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
    private var savesURL: URL { directory.appendingPathComponent("google-maps-saves.plist") }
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
        try coordinatePendingWrite { _ in
            let contents = Data((scope?.uuidString ?? "").utf8)
            try contents.write(to: scopeURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            do {
                let saves = try readSaves()
                let matching = saves.filter { $0.scope == scope }
                if matching.count != saves.count { try writeSaves(matching) }
            } catch {
                // The new scope still fences old requests. Keep GPX intake available.
                GPXShareDiagnostics.record("purge_outdated_maps_share_saves", error)
            }
        }
    }

    func stageSave(_ save: GoogleMapsRouteSave) throws {
        guard save.route.hasValidGeometry else { throw GPXShareError.invalid }
        try prepareDirectory()
        // Serialize with account marker changes and app acknowledgements.
        try coordinatePendingWrite { _ in
            guard try activeScope() == save.scope else { throw GPXShareError.accountChanged }
            var saves = try readSaves().filter { $0.scope == save.scope }
            if let existing = saves.first(where: { $0.id == save.id }) {
                guard existing == save else { throw GPXShareError.invalid }
                return
            }
            guard saves.count < Self.maximumQueuedSaves else { throw GPXShareError.saveQueueFull }
            saves.append(save)
            try writeSaves(saves)
        }
    }

    func pendingSaves(scope: UUID) throws -> [GoogleMapsRouteSave] {
        try coordinatePendingWrite { _ in
            guard try activeScope() == scope else { throw GPXShareError.accountChanged }
            return try readSaves().filter { $0.scope == scope }
        }
    }

    func acknowledgeSave(_ save: GoogleMapsRouteSave) throws {
        try coordinatePendingWrite { _ in
            let saves = try readSaves()
            let remaining = saves.filter { $0.id != save.id || $0.scope != save.scope }
            if remaining.count != saves.count { try writeSaves(remaining) }
        }
    }

    private func readSaves() throws -> [GoogleMapsRouteSave] {
        do {
            let data = try GPXShareFile.read(savesURL, limit: Self.maximumSaveQueueBytes)
            return try PropertyListDecoder().decode([GoogleMapsRouteSave].self, from: data)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return []
        }
    }

    private func writeSaves(_ saves: [GoogleMapsRouteSave]) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(saves)
        guard data.count <= Self.maximumSaveQueueBytes else { throw GPXShareError.saveQueueFull }
        try data.write(to: savesURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func stage(_ share: GPXShareFile) throws { try stage(.gpx(share)) }

    func stage(_ share: RouteShareInboxItem) throws {
        try prepareDirectory()
        try coordinatePendingWrite { url in
            let activeScope = try activeScope()
            guard share.scope == activeScope else { throw GPXShareError.accountChanged }
            do {
                if let pending = try readPending(at: url), Self.isCurrent(pending),
                   pending.scope == nil || pending.scope == activeScope {
                    if case .googleMaps(let existing) = pending,
                       case .googleMaps(let incoming) = share,
                       existing.scope == incoming.scope, existing.url == incoming.url {
                        return
                    }
                    throw GPXShareError.inboxFull
                }
            } catch GPXShareError.invalid {
                GPXShareDiagnostics.record("replace_invalid_pending", GPXShareError.invalid)
            }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            // Keep the on-disk GPX envelope readable across upgrades.
            let data: Data
            switch share {
            case .gpx(let file): data = try encoder.encode(file)
            case .googleMaps(let link): data = try encoder.encode(link)
            }
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func pending() throws -> RouteShareInboxItem? {
        try coordinatePendingWrite { url in
            let pending: RouteShareInboxItem?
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

    func remove(id: UUID) throws {
        try coordinatePendingWrite { url in
            guard try readPending(at: url)?.id == id else { return }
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

    private static func isCurrent(_ share: RouteShareInboxItem) -> Bool {
        share.createdAt.timeIntervalSinceNow > -retention
    }

    private func readPending(at url: URL) throws -> RouteShareInboxItem? {
        do {
            let data = try GPXShareFile.read(url, limit: GPXShareFile.maximumFileBytes + 4_096)
            let decoder = PropertyListDecoder()
            if let share = try? decoder.decode(GPXShareFile.self, from: data),
               (share.source == .shareSheet || share.source == .openIn),
               share.data.count <= GPXShareFile.maximumFileBytes,
               GPXShareFile.isGPX(filename: share.filename) {
                return .gpx(share)
            }
            if let link = try? decoder.decode(GoogleMapsRouteShare.self, from: data),
               GoogleMapsRouteLinkParser.kind(of: link.url) != nil {
                return .googleMaps(link)
            }
            throw GPXShareError.invalid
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
        } else if let issue = error as? GoogleMapsRouteError {
            logger.error("operation=\(operation, privacy: .public) issue=\(issue.rawValue, privacy: .public)")
        } else {
            let code = (error as NSError).code
            // NSError descriptions and userInfo can contain the shared file URL.
            logger.error("operation=\(operation, privacy: .public) code=\(code, privacy: .public)")
        }
    }
}
