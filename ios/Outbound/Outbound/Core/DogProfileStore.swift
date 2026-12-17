import Combine
import Foundation

/// An account-owned profile value, or its immutable name on a saved activity.
nonisolated struct DogIdentity: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let name: String

    init?(id: UUID, name: String) {
        guard let validName = ActivityCompanionType.validDogName(name) else { return nil }
        self.id = id
        self.name = validName
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let id = try fields.decode(UUID.self, forKey: .id)
        let name = try fields.decode(String.self, forKey: .name)
        guard let identity = Self(id: id, name: name) else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: fields, debugDescription: "Invalid dog name")
        }
        self = identity
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id.uuidString.lowercased(), forKey: .id)
        try fields.encode(name, forKey: .name)
    }

    private enum CodingKeys: String, CodingKey { case id, name }
}

struct PendingDogProfileChange: Codable {
    enum Action: Codable {
        case save(DogIdentity)
        case archive(UUID)

        var dogID: UUID {
            switch self {
            case .save(let dog): dog.id
            case .archive(let id): id
            }
        }
    }

    enum PhotoMutation: Codable {
        case replace(UUID)
        case remove

        var stagedID: UUID? {
            guard case .replace(let id) = self else { return nil }
            return id
        }
    }

    var id = UUID()
    let action: Action
    var photo: PhotoMutation?
    /// False or absent for unsynced creation and rename. Once acknowledged,
    /// a pending photo must omit the name to preserve other devices’ edits.
    var nameAcknowledged: Bool?

    var blocksActivity: Bool { nameAcknowledged != true }
}

/// Optimistic profile editing and durable, ordered replay, scoped to the active account.
@MainActor
final class DogProfileStore: ObservableObject {
    static let shared = DogProfileStore()
    let objectWillChange = ObservableObjectPublisher()

    var primaryDog: DogIdentity? { DogOutingSettings.load().primaryDog }

    func photoReference(for dogID: UUID?, account: ActivityAccountContext) -> DogPhotoReference? {
        guard account == ActivityAccountBoundary.current, let dogID else { return nil }
        return DogOutingSettings.load(owner: account.owner).photos?[dogID]
    }

    func photoData(for dogID: UUID, reference: DogPhotoReference, account: ActivityAccountContext) async -> Data? {
        do {
            try ActivityAccountBoundary.validate(account)
            if let cached = try await DogPhotoFiles.shared.read(reference, dogID: dogID, owner: account.owner) {
                try ActivityAccountBoundary.validate(account)
                return cached
            }
            guard case .remote(let revision) = reference, AuthStore.currentUserId != nil else { return nil }
            let data = try await ActivityAccountBoundary.$operation.withValue(account) {
                try await api.fetchDogPhoto(id: dogID, revision: revision)
            }
            try ActivityAccountBoundary.validate(account)
            guard photoReference(for: dogID, account: account) == reference else { return nil }
            try await DogPhotoFiles.shared.write(data, as: reference, dogID: dogID, owner: account.owner)
            try ActivityAccountBoundary.validate(account)
            return data
        } catch is CancellationError {
            return nil
        } catch {
            ActivityDiagnosticLog.error(.sync, "operation=load_dog_photo error=\(ActivityDiagnosticLog.errorCategory(error))")
            return nil
        }
    }

    private let api = APIClient.shared
    private var flushOperation: (owner: ActivityAccountContext, id: UUID, task: Task<Void, Error>)?
    private var refreshOperation: (owner: ActivityAccountContext, id: UUID, task: Task<Void, Never>)?
    private var lastRefresh: (owner: ActivityAccountContext, date: Date)?

    enum NameChange {
        case keep
        case set(String?)
    }

    /// Returns the first created dog after committing settings and the outbox together.
    func save(nameChange: NameChange, photoEdit: DogPhotoEdit, dogID: UUID?,
              reminder: DogOutingReminder?, account: ActivityAccountContext) async throws -> DogIdentity? {
        try ActivityAccountBoundary.validate(account)
        if case .set(let name?) = nameChange, ActivityCompanionType.validDogName(name) == nil {
            throw DogProfileChanged()
        }
        if case .set(nil) = nameChange, case .replace = photoEdit {
            throw DogProfileChanged()
        }
        let targetID = dogID ?? UUID()
        let photoMutation: PendingDogProfileChange.PhotoMutation?
        switch photoEdit {
        case .keep: photoMutation = nil
        case .remove: photoMutation = .remove
        case .replace(let jpeg):
            let stagedID = UUID()
            try await DogPhotoFiles.shared.write(jpeg, as: .staged(stagedID), dogID: targetID, owner: account.owner)
            photoMutation = .replace(stagedID)
        }
        do {
            try Task.checkCancellation()
            try ActivityAccountBoundary.validate(account)
            let original = DogOutingSettings.load(owner: account.owner)
            var settings = original
            var firstCreatedDog: DogIdentity?
            switch nameChange {
            case .keep where photoMutation == nil:
                break
            case .keep:
                guard let dog = settings.dogs.first(where: { $0.id == dogID }) else { throw DogProfileChanged() }
                queueSave(dog, photo: photoMutation, in: &settings)
            case .set(let name):
                let previous = settings.dogs.first { $0.id == dogID }
                guard dogID == nil ? settings.primaryDog == nil : previous != nil else { throw DogProfileChanged() }
                if let name, let dog = DogIdentity(id: targetID, name: name) {
                    if !settings.hasDogHistory { firstCreatedDog = dog }
                    settings.hasCreatedDog = true
                    queueSave(dog, photo: photoMutation, in: &settings)
                } else if let previous {
                    settings.hasCreatedDog = true
                    settings.dogs.removeAll { $0.id == previous.id }
                    for index in settings.pendingProfileChanges.indices
                    where settings.pendingProfileChanges[index].action.dogID == previous.id {
                        settings.pendingProfileChanges[index].photo = nil
                    }
                    settings.pendingProfileChanges.removeAll { $0.action.dogID == previous.id && !$0.blocksActivity }
                    settings.pendingProfileChanges.append(.init(action: .archive(previous.id)))
                    settings.setPhoto(nil, for: previous.id)
                }
                settings.profileRevision = UUID()
            }
            settings.reminder = reminder
            try persist(settings, replacing: original, owner: account.owner)
            return firstCreatedDog
        } catch {
            if let stagedID = photoMutation?.stagedID {
                await DogPhotoFiles.shared.remove(.staged(stagedID), dogID: targetID, owner: account.owner)
            }
            throw error
        }
    }

    private func queueSave(_ dog: DogIdentity, photo: PendingDogProfileChange.PhotoMutation?, in settings: inout DogOutingSettings) {
        let latest = settings.pendingProfileChanges.last { $0.action.dogID == dog.id }
        let oldDog = settings.dogs.first { $0.id == dog.id }
        let nameAcknowledged = oldDog?.name == dog.name && (latest == nil || latest?.nameAcknowledged == true)
        settings.pendingProfileChanges.removeAll { $0.action.dogID == dog.id }
        settings.pendingProfileChanges.append(.init(action: .save(dog), photo: photo ?? latest?.photo,
                                                    nameAcknowledged: nameAcknowledged))
        if oldDog != dog {
            settings.dogs.removeAll { $0.id == dog.id }
            settings.dogs.insert(dog, at: 0)
        }
        switch photo {
        case .replace(let stagedID): settings.setPhoto(.staged(stagedID), for: dog.id)
        case .remove: settings.setPhoto(nil, for: dog.id)
        case nil: break
        }
        settings.profileRevision = UUID()
    }

    private func persist(_ settings: DogOutingSettings, replacing previous: DogOutingSettings, owner: String) throws {
        var settings = settings
        if previous.primaryDog != nil, settings.primaryDog == nil {
            settings.hasShownReplacementSetup = nil
        }
        try settings.persist(owner: owner)
        if settings.primaryDog != previous.primaryDog || settings.photos != previous.photos { objectWillChange.send() }
        for (id, old) in previous.photos ?? [:] where settings.photos?[id] != old {
            Task { await DogPhotoFiles.shared.remove(old, dogID: id, owner: owner) }
        }
    }

    struct DogProfileChanged: Error {}

    /// A server must own the profile before an activity outbox can attach it.
    /// Keep the activity pending if profile creation has yet to reach the API.
    func flushActivityDependencies(_ dogs: [DogIdentity]) async throws {
        guard !dogs.isEmpty else { return }
        let context = ActivityAccountBoundary.context
        let ids = Set(dogs.map(\.id))
        try ActivityAccountBoundary.validate(context)
        while DogOutingSettings.load(owner: context.owner).pendingProfileChanges.contains(where: {
            ids.contains($0.action.dogID) && $0.blocksActivity
        }) {
            try await flush(context: context, matching: ids)
        }
    }

    func refresh(force: Bool = false) async {
        let context = ActivityAccountBoundary.current
        guard AuthStore.currentUserId != nil else { return }
        while let operation = refreshOperation, operation.owner == context {
            await operation.task.value
            guard force, !Task.isCancelled, context == ActivityAccountBoundary.current else { return }
            if refreshOperation?.id == operation.id { refreshOperation = nil }
        }
        let local = DogOutingSettings.load(owner: context.owner)
        if !force, local.pendingProfileChanges.isEmpty, lastRefresh?.owner == context,
           let date = lastRefresh?.date, Date().timeIntervalSince(date) < 300 { return }
        let id = UUID()
        let task = Task { await refreshProfiles(context: context) }
        refreshOperation = (context, id, task)
        await task.value
        if refreshOperation?.id == id { refreshOperation = nil }
    }

    private func refreshProfiles(context: ActivityAccountContext) async {
        do {
            try await flush(context: context, matching: nil)
            let revision = DogOutingSettings.load(owner: context.owner).profileRevision
            let server = try await ActivityAccountBoundary.$operation.withValue(context) {
                try await api.fetchDogs()
            }
            try ActivityAccountBoundary.validate(context)
            var current = DogOutingSettings.load(owner: context.owner)
            guard current.profileRevision == revision else { return }
            let previous = current
            let oldPrimary = current.primaryDog
            let pendingIDs = Set(current.pendingProfileChanges.map { $0.action.dogID })
            let pendingIdentityIDs = Set(current.pendingProfileChanges.filter(\.blocksActivity).map { $0.action.dogID })
            let serverIDs = Set(server.dogs.map { $0.identity.id })
            let optimistic = current.dogs.filter {
                pendingIdentityIDs.contains($0.id) || (pendingIDs.contains($0.id) && !serverIDs.contains($0.id))
            }
            let canonical = server.dogs.map(\.identity).filter { !pendingIdentityIDs.contains($0.id) }
            for dog in server.dogs where !pendingIDs.contains(dog.identity.id) {
                current.setPhoto(dog.photoRevision.map(DogPhotoReference.remote), for: dog.identity.id)
            }
            let keptIDs = Set((optimistic + canonical).map(\.id))
            for id in (current.photos ?? [:]).keys where !keptIDs.contains(id) {
                current.setPhoto(nil, for: id)
            }
            if server.hasCreatedDog == true || !server.dogs.isEmpty || current.hasDogHistory {
                current.hasCreatedDog = true
            }
            let merged = optimistic + canonical
            if let oldPrimary, let retained = merged.first(where: { $0.id == oldPrimary.id }) {
                current.dogs = [retained] + merged.filter { $0.id != retained.id }
            } else {
                current.dogs = merged
            }
            if current.primaryDog != oldPrimary { current.reminder?.id = UUID() }
            try persist(current, replacing: previous, owner: context.owner)
            lastRefresh = (context, Date())
        } catch is CancellationError {
            return
        } catch {
            ActivityDiagnosticLog.error(.sync, "operation=refresh_dog_profiles error=\(ActivityDiagnosticLog.errorCategory(error))")
        }
    }

    private func flush(context: ActivityAccountContext, matching ids: Set<UUID>?) async throws {
        try ActivityAccountBoundary.validate(context)
        while let operation = flushOperation, operation.owner == context {
            do {
                try await operation.task.value
            } catch is CancellationError {
                try ActivityAccountBoundary.validate(context)
            } catch {
                guard ids != nil else { throw error }
                // A profile refresh may fail while sending a photo. Retry only
                // the name/archive operations needed by this activity.
                ActivityDiagnosticLog.error(.sync, "operation=await_dog_profile_sync error=\(ActivityDiagnosticLog.errorCategory(error))")
            }
            try ActivityAccountBoundary.validate(context)
            if flushOperation?.id == operation.id { flushOperation = nil }
        }
        func matches(_ change: PendingDogProfileChange) -> Bool {
            ids.map { $0.contains(change.action.dogID) && change.blocksActivity } ?? true
        }
        guard DogOutingSettings.load(owner: context.owner).pendingProfileChanges.contains(where: matches) else { return }
        let id = UUID()
        let task = Task {
            try await ActivityAccountBoundary.$operation.withValue(context) {
                var deferredPhotos = Set<UUID>()
                while true {
                    try ActivityAccountBoundary.validate()
                    let current = DogOutingSettings.load(owner: context.owner)
                    guard let change = current.pendingProfileChanges.first(where: {
                        matches($0) && !deferredPhotos.contains($0.id)
                    }) else { return }
                    do {
                        let dogID = change.action.dogID
                        let confirmation: DogProfileDTO?
                        let photoEdit: DogPhotoEdit
                        switch change.action {
                        case .save(let dog):
                            photoEdit = ids == nil ? try await loadPhotoEdit(for: change, owner: context.owner) : .keep
                            confirmation = try await api.putDog(dog, nameChanged: change.blocksActivity, photo: photoEdit)
                        case .archive(let dogID):
                            try await api.archiveDog(id: dogID)
                            confirmation = nil
                            photoEdit = .keep
                        }
                        try ActivityAccountBoundary.validate()
                        let revision = confirmation?.photoRevision
                        if case .replace(let jpeg) = photoEdit, let revision {
                            do {
                                // The locally prepared image is an immediate preview of the confirmed revision.
                                try await DogPhotoFiles.shared.write(jpeg, as: .remote(revision), dogID: dogID, owner: context.owner)
                            } catch {
                                ActivityDiagnosticLog.error(.persistence, "operation=cache_saved_dog_photo error=\(ActivityDiagnosticLog.errorCategory(error))")
                            }
                            try ActivityAccountBoundary.validate()
                        }
                        let previous = DogOutingSettings.load(owner: context.owner)
                        var updated = previous
                        guard let index = updated.pendingProfileChanges.firstIndex(where: { $0.id == change.id }) else {
                            if case .replace = photoEdit, let revision, previous.photos?[dogID] != .remote(revision) {
                                await DogPhotoFiles.shared.remove(.remote(revision), dogID: dogID, owner: context.owner)
                            }
                            continue // A newer local edit superseded this write while it was in flight.
                        }
                        let photoDeferred = switch photoEdit {
                        case .keep: change.photo != nil
                        case .replace: revision == nil
                        case .remove: revision != nil
                        }
                        if photoDeferred {
                            updated.pendingProfileChanges[index].nameAcknowledged = true
                            deferredPhotos.insert(change.id)
                            try persist(updated, replacing: previous, owner: context.owner)
                            continue
                        }
                        updated.pendingProfileChanges.remove(at: index)
                        if let confirmation, !updated.pendingProfileChanges.contains(where: { $0.action.dogID == dogID }) {
                            updated.setPhoto(revision.map(DogPhotoReference.remote), for: dogID)
                            if !change.blocksActivity, let dogIndex = updated.dogs.firstIndex(where: { $0.id == dogID }),
                               updated.dogs[dogIndex] != confirmation.identity {
                                updated.dogs[dogIndex] = confirmation.identity
                                updated.reminder?.id = UUID()
                            }
                        }
                        try persist(updated, replacing: previous, owner: context.owner)
                    } catch APIError.http(statusCode: 400, message: _, code: _) where !change.blocksActivity && change.photo != nil {
                        // Name-only API versions can reject the photo-only body.
                        // Retain the local edit while allowing other profiles to reconcile.
                        ActivityDiagnosticLog.notice(.sync, "operation=save_dog_photo result=deferred http_status=400")
                        deferredPhotos.insert(change.id)
                    } catch APIError.http(statusCode: 409, message: _, code: "dog_unavailable") {
                        // An unavailable ID cannot be restored automatically. A
                        // recording may still attach it if the owner archived it.
                        try ActivityAccountBoundary.validate()
                        ActivityDiagnosticLog.notice(.sync, "operation=save_dog_profile result=unavailable")
                        let previous = DogOutingSettings.load(owner: context.owner)
                        var updated = previous
                        updated.dogs.removeAll { $0.id == change.action.dogID }
                        updated.setPhoto(nil, for: change.action.dogID)
                        updated.pendingProfileChanges.removeAll { $0.action.dogID == change.action.dogID }
                        if previous.hasDogHistory { updated.hasCreatedDog = true }
                        updated.profileRevision = UUID()
                        updated.reminder?.id = UUID()
                        try persist(updated, replacing: previous, owner: context.owner)
                    } catch {
                        try ActivityAccountBoundary.validate()
                        // A newer local replacement may have removed this edit's staging file.
                        guard DogOutingSettings.load(owner: context.owner).pendingProfileChanges.contains(where: { $0.id == change.id }) else {
                            continue
                        }
                        throw error
                    }
                }
            }
        }
        flushOperation = (context, id, task)
        defer { if flushOperation?.id == id { flushOperation = nil } }
        try await task.value
    }

    private func loadPhotoEdit(for change: PendingDogProfileChange, owner: String) async throws -> DogPhotoEdit {
        switch change.photo {
        case .none: return .keep
        case .remove: return .remove
        case .replace(let stagedID):
            guard let data = try await DogPhotoFiles.shared.read(.staged(stagedID), dogID: change.action.dogID, owner: owner) else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            return .replace(data)
        }
    }
}
