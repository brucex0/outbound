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

    var id = UUID()
    let action: Action
}

/// Optimistic profile editing and durable, ordered replay, scoped to the active account.
@MainActor
final class DogProfileStore: ObservableObject {
    static let shared = DogProfileStore()
    let objectWillChange = ObservableObjectPublisher()

    var primaryDog: DogIdentity? { DogOutingSettings.load().primaryDog }
    private let api = APIClient.shared
    private var flushOperation: (owner: ActivityAccountContext, id: UUID, task: Task<Void, Error>)?
    private var refreshOperation: (owner: ActivityAccountContext, id: UUID, task: Task<Void, Never>)?
    private var lastRefresh: (owner: ActivityAccountContext, date: Date)?

    enum NameChange {
        case keep
        case set(id: UUID?, name: String?)
    }

    func save(nameChange: NameChange, reminder: DogOutingReminder?, account: ActivityAccountContext) throws {
        try ActivityAccountBoundary.validate(account)
        var settings = DogOutingSettings.load(owner: account.owner)
        let originalDog = settings.primaryDog
        if case .set(let id, let name) = nameChange {
            let previous = settings.dogs.first { $0.id == id }
            guard id == nil ? originalDog == nil : previous != nil else { throw DogProfileChanged() }
            if previous?.name != name {
                settings.profileRevision = UUID()
                if let name, let dog = DogIdentity(id: id ?? UUID(), name: name) {
                    settings.dogs.removeAll { $0.id == dog.id }
                    settings.dogs.insert(dog, at: 0)
                    settings.pendingProfileChanges.append(.init(action: .save(dog)))
                } else if let previous {
                    settings.dogs.removeAll { $0.id == previous.id }
                    settings.pendingProfileChanges.append(.init(action: .archive(previous.id)))
                }
            }
        }
        settings.reminder = reminder
        try settings.persist(owner: account.owner)
        if settings.primaryDog != originalDog { objectWillChange.send() }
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
            ids.contains($0.action.dogID)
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
            let serverDogs = try await ActivityAccountBoundary.$operation.withValue(context) {
                try await api.fetchDogs()
            }
            try ActivityAccountBoundary.validate(context)
            var current = DogOutingSettings.load(owner: context.owner)
            guard current.profileRevision == revision else { return }
            let oldPrimary = current.primaryDog
            let pendingIDs = Set(current.pendingProfileChanges.map { $0.action.dogID })
            let optimistic = current.dogs.filter { pendingIDs.contains($0.id) }
            let canonical = serverDogs.filter { !pendingIDs.contains($0.id) }
            let merged = optimistic + canonical
            if let oldPrimary, let retained = merged.first(where: { $0.id == oldPrimary.id }) {
                current.dogs = [retained] + merged.filter { $0.id != retained.id }
            } else {
                current.dogs = merged
            }
            if current.primaryDog != oldPrimary { current.reminder?.id = UUID() }
            try current.persist(owner: context.owner)
            if current.primaryDog != oldPrimary { objectWillChange.send() }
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
            try await operation.task.value
            try ActivityAccountBoundary.validate(context)
            if flushOperation?.id == operation.id { flushOperation = nil }
        }
        guard DogOutingSettings.load(owner: context.owner).pendingProfileChanges.contains(where: {
            ids?.contains($0.action.dogID) ?? true
        }) else { return }
        let id = UUID()
        let task = Task {
            try await ActivityAccountBoundary.$operation.withValue(context) {
                while true {
                    try ActivityAccountBoundary.validate()
                    var state = DogOutingSettings.load(owner: context.owner)
                    guard let change = state.pendingProfileChanges.first(where: { ids?.contains($0.action.dogID) ?? true }) else { return }
                    let originalDog = state.primaryDog
                    do {
                        switch change.action {
                        case .save(let dog): try await api.putDog(dog)
                        case .archive(let dogID): try await api.archiveDog(id: dogID)
                        }
                        try ActivityAccountBoundary.validate()
                        state = DogOutingSettings.load(owner: context.owner)
                        state.pendingProfileChanges.removeAll { $0.id == change.id }
                    } catch APIError.http(statusCode: 409, message: _, code: "dog_unavailable") {
                        // An unavailable ID cannot be restored automatically. A
                        // recording may still attach it if the owner archived it.
                        try ActivityAccountBoundary.validate()
                        ActivityDiagnosticLog.notice(.sync, "operation=save_dog_profile result=unavailable")
                        state = DogOutingSettings.load(owner: context.owner)
                        state.dogs.removeAll { $0.id == change.action.dogID }
                        state.pendingProfileChanges.removeAll { $0.action.dogID == change.action.dogID }
                        state.profileRevision = UUID()
                        state.reminder?.id = UUID()
                    }
                    try state.persist(owner: context.owner)
                    if state.primaryDog != originalDog { objectWillChange.send() }
                }
            }
        }
        flushOperation = (context, id, task)
        defer { if flushOperation?.id == id { flushOperation = nil } }
        try await task.value
    }
}
