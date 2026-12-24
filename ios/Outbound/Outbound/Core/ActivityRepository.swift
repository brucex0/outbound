import Foundation

/// A request's account identity survives actor suspension, retries and a same-account relogin.
nonisolated struct ActivityAccountContext: Equatable, Sendable {
  let owner: String
  let epoch: UInt64
}

nonisolated enum ActivityAccountBoundary {
  /// Process-only cutoff for legacy logs, which do not carry an account epoch.
  struct LogWindow: Sendable {
    private var hasEstablishedAccount = false
    private(set) var cutoff: Date?

    mutating func accountDidChange(wasSignedIn: Bool, now: Date) {
      // Preserve startup diagnostics on the first restored account only. Every later
      // sign-out, switch and sign-in cuts off callbacks from the preceding identity/gap.
      if hasEstablishedAccount || wasSignedIn { cutoff = now }
      hasEstablishedAccount = true
    }
  }

  private final class State: @unchecked Sendable {
    let lock = NSLock()
    var value = ActivityAccountContext(owner: "guest", epoch: 0)
    var logWindow = LogWindow()
  }
  private static let state = State()
  @TaskLocal static var operation: ActivityAccountContext?

  static var current: ActivityAccountContext {
    state.lock.lock()
    defer { state.lock.unlock() }
    return state.value
  }
  static var feedbackReportContext: (account: ActivityAccountContext, recentLogCutoff: Date?) {
    state.lock.lock()
    defer { state.lock.unlock() }
    return (state.value, state.logWindow.cutoff)
  }
  static var context: ActivityAccountContext { operation ?? current }
  static func activate(_ userID: String?) {
    state.lock.lock()
    defer { state.lock.unlock() }
    let owner = userID.map { "account:\($0)" } ?? "guest"
    guard state.value.owner != owner else { return }
    state.logWindow.accountDidChange(wasSignedIn: state.value.owner != "guest", now: Date())
    state.value = .init(owner: owner, epoch: state.value.epoch &+ 1)
  }
  static func validate(_ context: ActivityAccountContext? = nil) throws {
    guard (context ?? self.context) == current else { throw CancellationError() }
  }
  static func withAccount<T>(_ body: () async throws -> T) async rethrows -> T {
    try await $operation.withValue(context, operation: body)
  }
}

nonisolated struct ActivityCompletionAssociation: Codable, Equatable, Sendable {
  let activityId: String
  let plannedWorkoutId: String
  let planVersionId: String
  let status: String
  let prescribedDurationSeconds: Int
}

nonisolated struct ActivityReconciliationReceipt: Codable, Equatable, Sendable {
  let planningRevision: Int
  let statisticsRevision: Int
  let completion: ActivityCompletionAssociation?
  var requiresStatisticsRead: Bool? = nil
}

nonisolated struct ActivityRepositoryRecord: Codable {
  var owner: String
  var generation: UInt64
  var activity: SavedActivity
  var rejection: String? = nil
  var journal: ActivityJournalEntry? = nil
  var journalSync: ActivityJournalSyncState? = nil
  var startArea: ActivityStartArea? = nil

  var hasPendingJournal: Bool {
    owner.hasPrefix("account:") && (journalSync?.pending ?? (journal?.isEmpty == false))
  }

  mutating func setLocalJournal(_ entry: ActivityJournalEntry?) {
    guard journal != entry else { return }
    journal = entry
    guard owner.hasPrefix("account:") else { return }
    if journalSync == nil { journalSync = .init(pending: true) }
    journalSync?.pending = true
  }

  mutating func observeJournal(_ value: ActivityJournalServerValue?) throws -> Bool {
    // Null and omission both mean that this response has no revision evidence.
    guard owner.hasPrefix("account:"), let value,
          value.revision > (journalSync?.server?.revision ?? 0) else { return false }
    if hasPendingJournal {
      guard let attempt = journalSync?.attempt, attempt.mutationId == value.mutationId else { return false }
      journal = try journalSync?.finish(.init(result: .saved, journal: value), sent: attempt, local: journal)
    } else {
      journal = value.entry.storedValue
      journalSync = .init(server: value, pending: false)
    }
    return true
  }
}

/// The activity, exact receipt, ownership and outbox are published with one atomic file rename.
/// Confirmed associations live beyond local history deletion because backend deletion retains them.
nonisolated struct ActivityReadModelSnapshot: Codable {
    let revision: Int?
    let data: Data
}

nonisolated struct ActivityRepositoryManifest: Codable {
  var schemaVersion = 1
  var records: [ActivityRepositoryRecord] = []
  var reconciliation: [String: ActivityReconciliationReceipt] = [:]
  var confirmedCompletions: [String: [ActivityCompletionAssociation]] = [:]
  var readInvalidationGenerations: [String: UInt64]? = nil
  var planningSnapshots: [String: ActivityReadModelSnapshot]? = nil
  var statisticsSnapshots: [String: ActivityReadModelSnapshot]? = nil
}

nonisolated struct ActivityRepositoryProjection: Equatable {
  var pendingWorkoutIDs: Set<String> = []
  var conflictedWorkoutIDs: Set<String> = []
  var blockedActivityIDs: Set<UUID> = []
  var confirmedCompletions: [ActivityCompletionAssociation] = []
  var reconciliation: ActivityReconciliationReceipt?
}

nonisolated struct ActivityRepositorySnapshot {
  var activities: [SavedActivity] = []
  var projection = ActivityRepositoryProjection()
  var journalEntries: [UUID: ActivityJournalEntry] = [:]
  var startAreas: [UUID: ActivityStartArea] = [:]
  var accountContext: ActivityAccountContext? = nil
  var journalAdoptedIDs: [UUID: UUID] = [:]
  var journalReadSequence: UInt64 = 0
}

nonisolated struct ActivityUploadSnapshot {
    let activity: SavedActivity
    let generation: UInt64
}
