import Foundation
import Observation

@MainActor struct WeighInUnitPreference {
    let owner: String
    var defaults: UserDefaults = .standard

    private var key: String { "weigh_in_unit_v1.\(owner)" }

    var unit: WeighInUnit? {
        get { defaults.string(forKey: key).flatMap(WeighInUnit.init(rawValue:)) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: key) }
    }
}

@Observable @MainActor final class WeighInStore {
    private static var activeStore: WeighInStore?
    private static let freshness: TimeInterval = 60
    let account: ActivityAccountContext
    private let unitPreference: WeighInUnitPreference
    private(set) var history: WeighInPage?
    private(set) var isReading = false
    private(set) var readFailure: ReadFailure?
    private var readID: UUID?
    private var readTask: Task<Void, Never>?
    private var lastRefresh: Date?
    private var didTryCache = false
    private var cacheLoadTask: Task<WeighInPage?, Never>?

    enum ReadFailure: Equatable { case history, older }
    var hasAccount: Bool { account.owner != "guest" && account == ActivityAccountBoundary.current }

    init(account: ActivityAccountContext) {
        self.account = account
        self.unitPreference = WeighInUnitPreference(owner: account.owner)
    }

    var selectedUnit: WeighInUnit? { hasAccount ? unitPreference.unit : nil }

    func rememberUnit(_ unit: WeighInUnit) {
        guard hasAccount else { return }
        unitPreference.unit = unit
    }

    static func shared(for account: ActivityAccountContext) -> WeighInStore {
        guard account == ActivityAccountBoundary.current else { return WeighInStore(account: account) }
        if let activeStore, activeStore.account == account { return activeStore }
        activeStore?.cancelRead()
        let store = WeighInStore(account: account)
        activeStore = store
        return store
    }

    /// Confirm absence only when a successful read covers the requested account day.
    /// Persisted rows are useful for display but carry no freshness proof across launches.
    func confirmNoEntry(on day: WeighInDay) async -> Bool {
        guard hasAccount, !Task.isCancelled else { return false }
        if let readTask { await readTask.value }
        guard hasAccount, !Task.isCancelled else { return false }
        if !hasFreshCoverage(of: day) { await refresh() }
        return !Task.isCancelled && confirmedEmptyDayExpiry(on: day) != nil
    }

    func confirmedEmptyDayExpiry(on day: WeighInDay) -> Date? {
        guard hasFreshCoverage(of: day), history?.entries.contains(where: { $0.measuredOn == day }) == false else {
            return nil
        }
        return lastRefresh?.addingTimeInterval(Self.freshness)
    }

    private func hasFreshCoverage(of day: WeighInDay) -> Bool {
        guard hasAccount, let history, readFailure != .history, let lastRefresh,
              (0..<Self.freshness).contains(Date().timeIntervalSince(lastRefresh)) else { return false }
        return history.nextBefore.map { day >= $0 } ?? true
    }

    func refresh(force: Bool = false) async {
        await read(older: false, force: force)
    }

    func loadOlder() async {
        guard history?.nextBefore != nil else { return }
        await read(older: true, force: true)
    }

    private func read(older: Bool, force: Bool) async {
        guard hasAccount, !isReading, !Task.isCancelled else { return }
        if !force, let lastRefresh, (0..<Self.freshness).contains(Date().timeIntervalSince(lastRefresh)) { return }
        let id = UUID()
        readID = id
        isReading = true
        let task = Task { await performRead(id, older: older) }
        readTask = task
        // The store owns the request so one departing reader cannot strand another screen.
        await task.value
        if readID == id { cancelRead() }
    }

    private func performRead(_ id: UUID, older: Bool) async {
        await ActivityAccountBoundary.$operation.withValue(account) {
            await hydrateHistoryCache()
            guard isCurrent(read: id) else { return }
            let old = history
            do {
                var cursor = older ? old?.nextBefore : nil
                var entries = older ? old?.entries ?? [] : []
                // Refresh previously browsed coverage so another device's edits and
                // deletes reconcile beyond the first page without hiding cached rows.
                repeat {
                    let page = try await APIClient.shared.fetchWeighIns(before: cursor)
                    guard isCurrent(read: id) else { return }
                    if let next = page.nextBefore,
                       page.entries.isEmpty || cursor.map({ next >= $0 }) == true {
                        throw URLError(.cannotParseResponse)
                    }
                    entries.append(contentsOf: page.entries)
                    cursor = page.nextBefore
                } while !older && shouldContinue(cursor, through: old)
                let page = WeighInPage(entries: merged(entries), nextBefore: cursor)
                history = page
                readFailure = nil
                if !older { lastRefresh = Date() }
                await WeighInCache.shared.save(page, account: account)
            } catch {
                guard isCurrent(read: id), !PrivateMeasurementDiagnostics.didCancel(error) else { return }
                PrivateMeasurementDiagnostics.failure(older ? "weigh_in_older" : "weigh_in_history", error)
                if !older { lastRefresh = nil }
                readFailure = older ? .older : .history
            }
        }
    }

    // Mutations from the direct editor also merge the last known history page.
    // Both paths share the local cache read without waiting for a network refresh.
    private func hydrateHistoryCache() async {
        guard !didTryCache, hasAccount, !Task.isCancelled else { return }
        let task: Task<WeighInPage?, Never>
        if let cacheLoadTask {
            task = cacheLoadTask
        } else {
            let owner = account.owner
            task = Task { await WeighInCache.shared.load(owner: owner) }
            cacheLoadTask = task
        }
        let cached = await task.value
        guard !didTryCache, hasAccount, !Task.isCancelled else { return }
        cacheLoadTask = nil
        didTryCache = true
        if history == nil { history = cached }
    }

    private func shouldContinue(_ cursor: WeighInDay?, through existing: WeighInPage?) -> Bool {
        guard let cursor, let existing, let oldest = existing.entries.last?.measuredOn else { return false }
        return cursor > oldest
    }

    func entry(id: UUID) async throws -> WeighIn {
        try await inAccount { try await APIClient.shared.fetchWeighIn(id) }
    }

    func entry(on day: WeighInDay) async throws -> WeighIn? {
        try await inAccount {
            try await APIClient.shared.fetchWeighIns(from: day, to: day.adding(days: 1), limit: 1).entries.first
        }
    }

    func save(id: UUID, current: WeighIn?, day: WeighInDay, grams: Int, photo: WeighInPhotoChange) async throws -> WeighIn {
        await hydrateHistoryCache()
        try Task.checkCancellation()
        let updated = try await inAccount {
            try await APIClient.shared.saveWeighIn(id: id, current: current, day: day, grams: grams, photo: photo)
        }
        invalidateRead()
        let old = history
        let entries = (old?.entries ?? []).filter { $0.id != updated.id && $0.measuredOn != updated.measuredOn }
        let page = WeighInPage(entries: merged([updated] + entries), nextBefore: old?.nextBefore)
        history = page
        await WeighInCache.shared.save(page, account: account)
        return updated
    }

    func delete(_ entry: WeighIn) async throws {
        await hydrateHistoryCache()
        try Task.checkCancellation()
        try await inAccount { try await APIClient.shared.deleteWeighIn(entry) }
        invalidateRead()
        guard let history else { return }
        let page = WeighInPage(entries: history.entries.filter { $0.id != entry.id }, nextBefore: history.nextBefore)
        self.history = page
        await WeighInCache.shared.save(page, account: account)
    }

    func inAccount<T>(_ operation: () async throws -> T) async throws -> T {
        try await ActivityAccountBoundary.$operation.withValue(account) {
            guard hasAccount else { throw CancellationError() }
            let value = try await operation()
            try ActivityAccountBoundary.validate(account)
            try Task.checkCancellation()
            return value
        }
    }

    private func isCurrent(read id: UUID) -> Bool {
        readID == id && hasAccount && !Task.isCancelled
    }

    func cancelRead() {
        readTask?.cancel()
        readTask = nil
        readID = nil
        isReading = false
    }

    private func invalidateRead() {
        cancelRead()
        lastRefresh = nil
        readFailure = nil
    }

    private func merged(_ entries: [WeighIn]) -> [WeighIn] {
        var seen: Set<UUID> = []
        return entries.filter { seen.insert($0.id).inserted }.sorted { $0.measuredOn > $1.measuredOn }
    }
}

private actor WeighInCache {
    static let shared = WeighInCache()

    func load(owner: String) -> WeighInPage? {
        do {
            let file = try url(owner: owner)
            return try JSONDecoder().decode(WeighInPage.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            PrivateMeasurementDiagnostics.failure("weigh_in_cache_read", error)
            return nil
        }
    }

    func save(_ page: WeighInPage, account: ActivityAccountContext) {
        do {
            try ActivityAccountBoundary.validate(account)
            try PrivateMeasurementFiles.write(page, to: url(owner: account.owner))
        } catch {
            PrivateMeasurementDiagnostics.failure("weigh_in_cache_write", error)
        }
    }

    private func url(owner: String) throws -> URL {
        try PrivateMeasurementFiles.directory(owner: owner).appendingPathComponent("weigh-ins.json")
    }
}
