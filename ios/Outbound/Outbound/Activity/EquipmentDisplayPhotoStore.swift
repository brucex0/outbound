import Foundation
import Observation

/// Optional private attachment delivery, independent of the activity and its photo outbox.
@Observable @MainActor final class EquipmentDisplayPhotoStore {
    static let shared = EquipmentDisplayPhotoStore()

    enum Status { case none, pending, sending, failed, linked }
    private var account = ActivityAccountBoundary.current
    private var statuses: [UUID: Status] = [:]
    private var automatic: Set<UUID> = []
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var memoryDrafts: [UUID: MeasurementPhoto] = [:]

    func activate(_ next: ActivityAccountContext) {
        guard account != next else { return }
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        statuses.removeAll()
        automatic.removeAll()
        memoryDrafts.removeAll()
        account = next
    }

    func status(for activity: SavedActivity) -> Status {
        guard account == ActivityAccountBoundary.current else { return .none }
        return statuses[key(for: activity)] ?? .none
    }

    func remember(_ photo: MeasurementPhoto, for activity: SavedActivity, tryOnAcknowledgement: Bool) async {
        let scope = ActivityAccountBoundary.context
        guard scope.owner != "guest", scope == ActivityAccountBoundary.current, Self.hasCorrection(activity) else { return }
        activate(scope)
        let key = key(for: activity)
        memoryDrafts[key] = photo
        statuses[key] = .pending
        if tryOnAcknowledgement { automatic.insert(key) }
        do {
            try await EquipmentDisplayPhotoFiles.shared.save(photo, key: key, account: scope)
            if isCurrent(scope) { memoryDrafts[key] = nil }
        } catch {
            PrivateMeasurementDiagnostics.failure("equipment_photo_draft_save", error)
            // Keep the in-memory draft available for this session if protected storage is unavailable.
        }
    }

    func restore(for activity: SavedActivity) async {
        let scope = ActivityAccountBoundary.current
        guard scope.owner != "guest" else { return }
        activate(scope)
        let key = key(for: activity)
        guard statuses[key] == nil else { return }
        let exists = await EquipmentDisplayPhotoFiles.shared.exists(key: key, account: scope)
        if isCurrent(scope), !Task.isCancelled, statuses[key] == nil, exists { statuses[key] = .pending }
    }

    /// Called only from the activity's successful durable acceptance path.
    func acknowledged(_ activity: SavedActivity, analytics: AnalyticsManager?) {
        let scope = ActivityAccountBoundary.context
        let key = key(for: activity)
        guard isCurrent(scope), automatic.remove(key) != nil else { return }
        retry(activity, analytics: analytics)
    }

    func deferAutomatic(for activity: SavedActivity) {
        guard isCurrent(ActivityAccountBoundary.context) else { return }
        automatic.remove(key(for: activity))
    }

    func retry(_ activity: SavedActivity, analytics: AnalyticsManager?) {
        let scope = ActivityAccountBoundary.current
        let key = key(for: activity)
        guard isCurrent(scope), tasks[key] == nil, Self.hasCorrection(activity),
              activity.sync?.isSynced == true, let remoteID = activity.sync?.serverActivityId, status(for: activity) == .pending || status(for: activity) == .failed else { return }
        statuses[key] = .sending
        tasks[key] = Task {
            defer { if isCurrent(scope) { tasks[key] = nil } }
            await ActivityAccountBoundary.$operation.withValue(scope) {
                do {
                    let photo: MeasurementPhoto
                    if let draft = memoryDrafts[key] { photo = draft }
                    else { photo = try await EquipmentDisplayPhotoFiles.shared.load(key: key, account: scope) }
                    try Task.checkCancellation()
                    try ActivityAccountBoundary.validate(scope)
                    let upload = try await APIClient.shared.uploadMeasurementPhoto(photo, purpose: .equipmentDisplay)
                    try await APIClient.shared.setEquipmentDisplayPhoto(activityID: remoteID, uploadID: upload)
                    try ActivityAccountBoundary.validate(scope)
                    try Task.checkCancellation()
                    await clearDraft(key: key, scope: scope)
                    guard isCurrent(scope) else { return }
                    statuses[key] = .linked
                    await Self.track("linked", analytics: analytics)
                } catch {
                    guard isCurrent(scope), !PrivateMeasurementDiagnostics.didCancel(error) else { return }
                    PrivateMeasurementDiagnostics.failure("equipment_photo_link", error)
                    statuses[key] = .failed
                    await Self.track("link_failed", analytics: analytics)
                }
            }
        }
    }

    func remove(for activity: SavedActivity, analytics: AnalyticsManager?) async throws {
        let scope = ActivityAccountBoundary.context
        let key = key(for: activity)
        guard isCurrent(scope), tasks[key] == nil else { throw CancellationError() }
        automatic.remove(key)
        if let remoteID = activity.sync?.serverActivityId {
            try await APIClient.shared.setEquipmentDisplayPhoto(activityID: remoteID, uploadID: nil)
        }
        try ActivityAccountBoundary.validate(scope)
        try await EquipmentDisplayPhotoFiles.shared.remove(key: key, account: scope)
        guard isCurrent(scope) else { throw CancellationError() }
        memoryDrafts[key] = nil
        statuses[key] = nil
        await Self.track("removed", analytics: analytics)
    }

    func activityDeleted(_ activity: SavedActivity) async {
        let scope = ActivityAccountBoundary.context
        guard isCurrent(scope), scope.owner != "guest", activity.source.kind == .outbound else { return }
        let key = key(for: activity)
        automatic.remove(key)
        tasks[key]?.cancel()
        tasks[key] = nil
        statuses[key] = nil
        await clearDraft(key: key, scope: scope)
    }

    static func hasCorrection(_ activity: SavedActivity) -> Bool {
        activity.indoor?.isIndoor == true
            && activity.indoor?.correctedTotals?.editedFields.isEmpty == false
    }

    static func track(_ result: String, analytics: AnalyticsManager?) async {
        await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("equipment_display_photo"), .result: .string(result)
        ]))
    }

    private func clearDraft(key: UUID, scope: ActivityAccountContext) async {
        memoryDrafts[key] = nil
        do { try await EquipmentDisplayPhotoFiles.shared.remove(key: key, account: scope) }
        catch { PrivateMeasurementDiagnostics.failure("equipment_photo_draft_remove", error) }
    }

    private func isCurrent(_ scope: ActivityAccountContext) -> Bool {
        scope == account && scope == ActivityAccountBoundary.current
    }

    private func key(for activity: SavedActivity) -> UUID {
        activity.recordingSession?.sessionUUID ?? activity.id
    }
}

private actor EquipmentDisplayPhotoFiles {
    static let shared = EquipmentDisplayPhotoFiles()

    func save(_ photo: MeasurementPhoto, key: UUID, account: ActivityAccountContext) throws {
        try ActivityAccountBoundary.validate(account)
        try PrivateMeasurementFiles.write(photo, to: url(key: key, account: account))
    }

    func exists(key: UUID, account: ActivityAccountContext) -> Bool {
        do {
            try ActivityAccountBoundary.validate(account)
            return FileManager.default.fileExists(atPath: try url(key: key, account: account).path)
        } catch {
            PrivateMeasurementDiagnostics.failure("equipment_photo_draft_exists", error)
            return false
        }
    }

    func load(key: UUID, account: ActivityAccountContext) throws -> MeasurementPhoto {
        try ActivityAccountBoundary.validate(account)
        return try JSONDecoder().decode(MeasurementPhoto.self, from: Data(contentsOf: url(key: key, account: account)))
    }

    func remove(key: UUID, account: ActivityAccountContext) throws {
        try ActivityAccountBoundary.validate(account)
        do { try FileManager.default.removeItem(at: url(key: key, account: account)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            // No local draft remains.
        }
    }

    private func url(key: UUID, account: ActivityAccountContext) throws -> URL {
        try PrivateMeasurementFiles.directory(owner: account.owner)
            .appendingPathComponent("equipment-\(key.uuidString.lowercased()).json")
    }
}
