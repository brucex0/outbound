import Combine
import CoreLocation
import Foundation

struct GroupCoachSnapshot: Decodable {
    let activityEventId: String
    let title: String
    let sport: String?
    let status: String
    let serverTime: Date
    let accessExpiresAt: Date
    let sessionId: String?
    let participants: [GroupCoachParticipant]
}

struct GroupCoachParticipant: Decodable, Identifiable {
    let id: String
    let userId: String
    let displayName: String
    let sharingParticipationId: String?
    let locationState: String
    let voiceState: String
    let lastLocationAt: Date?
    let lastLocation: LiveGroupLocationResponse?
    let lastActivitySnapshot: LiveGroupActivitySnapshotResponse?

    var mapParticipant: LiveGroupParticipant {
        .init(id: id, userId: userId, displayName: displayName,
              status: locationState == "sharing" ? "active" : locationState == "finished" ? "finished" : "left",
              joinedAt: .distantPast, leftAt: nil, lastLocationAt: lastLocationAt,
              coordinate: locationState == "sharing" ? lastLocation.map { .init(latitude: $0.latitude, longitude: $0.longitude) } : nil,
              distanceM: lastActivitySnapshot?.distanceM, paceSecondsPerKM: lastActivitySnapshot?.paceSecondsPerKM,
              isCurrentUser: userId == AuthStore.currentUserId, accuracyMeters: lastLocation?.accuracyM)
    }
}

/// Event-scoped observation, shared by the workout mode and standalone coach view.
/// It never joins a map, requests location, or changes a runner's sharing consent.
@MainActor
final class GroupCoachStore: ObservableObject {
    static let shared = GroupCoachStore()
    @Published private(set) var snapshot: GroupCoachSnapshot?
    @Published private(set) var failure = false
    @Published private(set) var terminal = false
    @Published var requestedEventID: String?
    private var eventID: String?
    private var accountID: String?
    private var refreshing = false
    private var readWaiters: [CheckedContinuation<Void, Never>] = []
    private var receivedAt: TimeInterval?
    private var accessDeadline: TimeInterval?
    private var generation = UUID()
    private var voiceStores: [String: LiveVoiceMessageStore] = [:]

    func voice(for eventID: String) -> LiveVoiceMessageStore {
#if DEBUG && targetEnvironment(simulator)
        // Auth hydration can rerender the fixture root; it must never clear
        // synthetic map state or create a production-scoped voice store.
        if eventID == "coach-fixture", ProcessInfo.processInfo.arguments.contains("-OutboundDebugCoach") {
            if let store = voiceStores[eventID] { return store }
            let store = LiveVoiceMessageStore(); voiceStores[eventID] = store; return store
        }
#endif
        activateAccount()
        if let store = voiceStores[eventID] { return store }
        let store = LiveVoiceMessageStore()
        store.retainsEventState = true
        voiceStores[eventID] = store
        return store
    }

#if DEBUG
    func seedCoachFixture() {
        accountID = AuthStore.currentUserId; eventID = "coach-fixture"
        receivedAt = ProcessInfo.processInfo.systemUptime
        accessDeadline = ProcessInfo.processInfo.systemUptime + 3600
        let point = LiveGroupLocationResponse(latitude: 47.61, longitude: -122.33, altitudeM: nil, accuracyM: 8)
        snapshot = .init(activityEventId: "coach-fixture", title: "Saturday group run", sport: "run", status: "active", serverTime: Date(), accessExpiresAt: Date().addingTimeInterval(3600), sessionId: "fixture", participants: [
            .init(id: "rina", userId: "rina", displayName: "Rina", sharingParticipationId: "fixture-1", locationState: "sharing", voiceState: "available", lastLocationAt: Date().addingTimeInterval(-5), lastLocation: point, lastActivitySnapshot: nil),
            .init(id: "alex", userId: "alex", displayName: "Alex", sharingParticipationId: nil, locationState: "off", voiceState: "available", lastLocationAt: nil, lastLocation: nil, lastActivitySnapshot: nil),
            .init(id: "sam", userId: "sam", displayName: "Sam", sharingParticipationId: "fixture-2", locationState: "sharing", voiceState: "available", lastLocationAt: Date().addingTimeInterval(-65), lastLocation: .init(latitude: 47.615, longitude: -122.325, altitudeM: nil, accuracyM: 45), lastActivitySnapshot: nil)
        ])
        terminal = false; failure = ProcessInfo.processInfo.arguments.contains("-CoachFixtureOffline")
    }
#endif

    private func activateAccount() {
        guard accountID != AuthStore.currentUserId else { return }
        voiceStores.values.forEach { $0.stop() }; voiceStores = [:]
        snapshot = nil; receivedAt = nil; accessDeadline = nil; terminal = false; failure = false; eventID = nil; requestedEventID = nil
        accountID = AuthStore.currentUserId; generation = UUID()
    }

    /// Local expiry must keep running even while an authorized network read stalls.
    func expire(eventID: String) {
        activateAccount()
        guard self.eventID == eventID else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let accessDeadline, accessDeadline <= now {
            snapshot = nil; terminal = true; generation = UUID()
            voiceStores[eventID]?.suspendEvent()
        } else if let receivedAt, now - receivedAt > 30 { snapshot = nil }
    }

    /// Save must not lose its continuation affordance just because the map poll
    /// owns the current read. Await that read, then authorize again after save.
    func authorizeContinuation(eventID: String) async -> Bool {
        while refreshing {
            await withCheckedContinuation { readWaiters.append($0) }
            guard !Task.isCancelled else { return false }
        }
        guard !Task.isCancelled else { return false }
        return await refresh(eventID: eventID)
    }

    @discardableResult
    func refresh(eventID: String) async -> Bool {
        activateAccount()
        if self.eventID != eventID {
            self.eventID = eventID; snapshot = nil; receivedAt = nil; accessDeadline = nil; terminal = false; failure = false; generation = UUID()
        }
        guard !refreshing, !terminal, accountID != nil else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if let accessDeadline, accessDeadline <= now { snapshot = nil; terminal = true; return false }
        if let receivedAt, now - receivedAt > 30 { snapshot = nil }
        refreshing = true
        let token = generation
        let requestStartedAt = ProcessInfo.processInfo.systemUptime
        defer {
            refreshing = false
            let waiters = readWaiters; readWaiters = []
            waiters.forEach { $0.resume() }
        }
        do {
            let value = try await APIClient.shared.groupCoachSnapshot(eventID: eventID)
            guard token == generation, accountID == AuthStore.currentUserId, !Task.isCancelled else { return false }
            let remaining = value.accessExpiresAt.timeIntervalSince(value.serverTime)
            let deadline = requestStartedAt + remaining
            guard deadline > ProcessInfo.processInfo.systemUptime else { snapshot = nil; terminal = true; return false }
            receivedAt = ProcessInfo.processInfo.systemUptime
            accessDeadline = deadline
            snapshot = value; failure = false; return true
        } catch is CancellationError { return false }
        catch {
            guard token == generation else { return false }
            failure = true
            ActivityDiagnosticLog.error(.sync, "Coach snapshot operation=refresh error=\(ActivityDiagnosticLog.errorCategory(error))")
            if case let APIError.http(status, _, _) = error, [401, 403, 404, 410].contains(status) {
                snapshot = nil; terminal = true; voiceStores[eventID]?.suspendEvent()
            } else if receivedAt.map({ ProcessInfo.processInfo.systemUptime - $0 > 30 }) ?? true { snapshot = nil }
            return false
        }
    }
}
