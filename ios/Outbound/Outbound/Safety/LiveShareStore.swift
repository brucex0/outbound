import Combine
import Foundation
import Ably

struct LiveShareSession: Identifiable, Hashable {
    let id: String
    let startedAt: Date
    let expiresAt: Date
    var lastLocationAt: Date?
    var endedAt: Date?
    var status: String
    let voiceCheerEnabled: Bool

    var isActive: Bool {
        endedAt == nil && status == "active" && expiresAt > Date()
    }
}

struct HeardVoiceCheer: Identifiable, Equatable {
    let id: String
    let shareID: String
    let senderDisplayName: String
    let senderID: String
}

@MainActor
final class LiveShareStore: ObservableObject {
    @Published private(set) var activeSession: LiveShareSession?
    @Published var isArmedForNextActivity = false
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var lastSuccessMessage: String?
    @Published private(set) var isStarting = false
    @Published private(set) var isUpdating = false
    @Published var selectedConnections: [SocialConnectionDTO] = []
    @Published private(set) var mostRecentlyHeardCheer: HeardVoiceCheer?
    @Published private(set) var cheerSignalCount = 0

    private let api: APIClient
    private var lastSentAt: Date?
    private var lastSentMeasurementAt: Date?
    private var updateTask: Task<Void, Never>?
    private var lastCheerFetchAt: Date?
    private var realtime: AblySessionTransport?
    private var lastCheckpointAt: Date?
    private var hasPendingCheer = false

    init(api: APIClient? = nil) {
        self.api = api ?? APIClient.shared
    }

    var isSharing: Bool {
        activeSession?.isActive == true
    }

    var invitationLabel: String {
        switch selectedConnections.count {
        case 0: return String(localized: "record.cheer.invite", defaultValue: "Invite someone to cheer me on")
        case 1: return String(format: String(localized: "record.cheer.invite.named", defaultValue: "Invite %@ to cheer me on"), selectedConnections[0].person.displayName)
        default: return String(format: String(localized: "record.cheer.invite.count", defaultValue: "Invite %lld people to cheer me on"), selectedConnections.count)
        }
    }

    func armForNextActivity(_ isArmed: Bool) {
        isArmedForNextActivity = isArmed
        if !isArmed {
            lastErrorMessage = nil
        }
    }

    func configureLiveRecipients(_ connections: [SocialConnectionDTO], intent: SessionIntent?) async -> Bool {
        guard !isStarting else { return false }
        if Set(connections.map(\.person.id)) == Set(selectedConnections.map(\.person.id)), isSharing { return true }
        if let session = activeSession {
            updateTask?.cancel()
            await updateTask?.value
            do {
                _ = try await api.endLiveShare(shareID: session.id)
                end(remoteAlreadyEnded: true)
            } catch is CancellationError {
                return false
            } catch {
                ActivityDiagnosticLog.error(.recovery, "Live share recipient change end failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                lastErrorMessage = String(localized: "session.options.sharing_failed", defaultValue: "Couldn’t update live sharing. Please try again.")
                return false
            }
        }
        setSelectedConnections(connections)
        guard !connections.isEmpty else { return true }
        await beginIfArmed(intent: intent)
        return isSharing
    }

    func beginIfArmed(intent: SessionIntent?) async {
        guard isArmedForNextActivity, activeSession == nil else { return }

        isStarting = true
        lastErrorMessage = nil
        lastSuccessMessage = nil
        defer { isStarting = false }

        do {
            let response = try await api.createLiveShare(
                LiveShareCreateRequest(
                    recipientUserIds: selectedConnections.map(\.person.id),
                    sport: intent?.sport.rawValue,
                    title: intent?.title,
                    expiresInSeconds: 4 * 60 * 60
                )
            )
            activeSession = LiveShareSession(
                id: response.id,
                startedAt: response.startedAt,
                expiresAt: response.expiresAt,
                lastLocationAt: nil,
                endedAt: nil,
                status: response.status,
                voiceCheerEnabled: response.voiceCheerEnabled
            )
            hasPendingCheer = true // Recover a cheer sent while this device was reconnecting.
            realtime = AblySessionTransport(kind: "live_share", sessionID: response.id, api: api) { [weak self] message in
                guard message.name == "cheer.available" else { return }
                Task { @MainActor [weak self] in
                    self?.hasPendingCheer = true
                    self?.cheerSignalCount += 1
                }
            }
            isArmedForNextActivity = false
            lastSuccessMessage = response.voiceCheerEnabled
                ? String(localized: "record.cheer.invited_toast", defaultValue: "Contacts invited to cheer you on")
                : String(localized: "rewards.live_share_basic_toast", table: "Rewards")
            lastSentAt = nil
            lastSentMeasurementAt = nil
            lastCheckpointAt = nil
        } catch is CancellationError {
            return
        } catch {
            ActivityDiagnosticLog.error(.recovery, "Live share start failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            lastErrorMessage = "Live sharing unavailable: \(error.localizedDescription)"
            isArmedForNextActivity = false
            activeSession = nil
        }
    }

    func ingest(_ snapshot: ActiveSessionSnapshot) {
        guard let session = activeSession, session.isActive, snapshot.isActive else { return }
        guard let request = Self.locationUpdateRequest(from: snapshot) else { return }
        guard shouldSend(snapshot: snapshot) else { return }

        lastSentAt = snapshot.recordedAt
        lastSentMeasurementAt = snapshot.location?.measuredAt
        realtime?.publishLocation([
            "recordedAt": LiveLocationTimestamp.string(from: request.recordedAt),
            "latitude": request.latitude,
            "longitude": request.longitude,
            "courseDegrees": snapshot.location?.courseDegrees as Any? ?? NSNull(),
            "altitudeM": request.altitudeM as Any? ?? NSNull(),
            "accuracyM": request.accuracyM as Any? ?? NSNull(),
            "elapsedSeconds": request.elapsedSeconds,
            "distanceM": request.distanceM,
            "currentPaceSecsPerKm": request.currentPaceSecsPerKm as Any? ?? NSNull(),
            "heartRate": request.heartRate as Any? ?? NSNull(),
        ])
        guard lastCheckpointAt.map({ snapshot.recordedAt.timeIntervalSince($0) >= 60 }) ?? true else { return }
        lastCheckpointAt = snapshot.recordedAt
        updateTask?.cancel()
        updateTask = Task { [api] in
            do {
                let response = try await api.updateLiveShareLocation(
                    shareID: session.id,
                    request: request
                )
                await MainActor.run {
                    apply(response)
                    lastErrorMessage = nil
                }
            } catch {
                await MainActor.run {
                    lastErrorMessage = "Live sharing signal is stale."
                }
            }
        }
    }

    func end(finalSnapshot: ActiveSessionSnapshot? = nil, now: Date = Date(), remoteAlreadyEnded: Bool = false) {
        let pendingUpdateTask = updateTask
        updateTask?.cancel()
        updateTask = nil

        guard let session = activeSession else {
            isArmedForNextActivity = false
            return
        }
        activeSession?.endedAt = now
        activeSession?.status = "ended"
        realtime?.close()
        realtime = nil
        activeSession = nil
        isArmedForNextActivity = false
        lastSentAt = nil
        lastSentMeasurementAt = nil
        lastCheerFetchAt = nil
        mostRecentlyHeardCheer = nil

        guard !remoteAlreadyEnded else { return }
        Task { [api] in
            // A cancelled URL request may still be finishing on the server. Wait for it
            // before writing the authoritative final metrics, then close the share.
            await pendingUpdateTask?.value
            if let finalSnapshot,
               let request = Self.locationUpdateRequest(from: finalSnapshot) {
                _ = try? await api.updateLiveShareLocation(
                    shareID: session.id,
                    request: request
                )
            }
            _ = try? await api.endLiveShare(shareID: session.id)
        }
    }

    func takePendingVoiceCheer(now: Date = Date()) async -> VoiceCheerDTO? {
        guard let session = activeSession, session.isActive else { return nil }
        if let lastCheerFetchAt, now.timeIntervalSince(lastCheerFetchAt) < 4 { return nil }
        lastCheerFetchAt = now
        do {
            let cheer = try await api.fetchVoiceCheers(shareID: session.id).cheers.first
            guard activeSession?.id == session.id, activeSession?.isActive == true else { return nil }
            return cheer
        } catch {
            return nil
        }
    }

    @discardableResult
    func markVoiceCheerPlayed(_ cheer: VoiceCheerDTO) async -> Bool {
        guard let session = activeSession, session.isActive else { return false }
        do {
            _ = try await api.markVoiceCheerPlayed(shareID: session.id, cheerID: cheer.id)
            guard activeSession?.id == session.id, activeSession?.isActive == true else { return false }
            mostRecentlyHeardCheer = HeardVoiceCheer(
                id: cheer.id,
                shareID: session.id,
                senderDisplayName: cheer.sender.displayName,
                senderID: cheer.sender.id
            )
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func acknowledgeMostRecentlyHeardCheer() async -> Bool {
        guard let cheer = mostRecentlyHeardCheer else { return false }
        do {
            _ = try await api.acknowledgeVoiceCheer(shareID: cheer.shareID, cheerID: cheer.id)
            if mostRecentlyHeardCheer?.id == cheer.id {
                mostRecentlyHeardCheer = nil
            }
            return true
        } catch {
            return false
        }
    }

    func dismissMostRecentlyHeardCheer() {
        mostRecentlyHeardCheer = nil
    }

    private func shouldSend(snapshot: ActiveSessionSnapshot) -> Bool {
        guard let location = snapshot.location,
              snapshot.recordedAt.timeIntervalSince(location.measuredAt) <= 15,
              location.measuredAt.timeIntervalSince(snapshot.recordedAt) <= 5,
              lastSentMeasurementAt.map({ location.measuredAt > $0 }) ?? true
        else { return false }
        guard let lastSentAt else { return true }
        return snapshot.recordedAt.timeIntervalSince(lastSentAt) >= 1
    }

    private func apply(_ response: LiveShareStatusResponse) {
        guard var session = activeSession, session.id == response.id else { return }
        session.status = response.status
        session.endedAt = response.endedAt
        session.lastLocationAt = response.lastLocationAt
        activeSession = session
    }

    private static func locationUpdateRequest(
        from snapshot: ActiveSessionSnapshot
    ) -> LiveShareLocationUpdateRequest? {
        guard let location = snapshot.location else { return nil }
        return LiveShareLocationUpdateRequest(
            recordedAt: location.measuredAt,
            latitude: location.latitude,
            longitude: location.longitude,
            altitudeM: location.altitudeMeters.isFinite ? location.altitudeMeters : nil,
            accuracyM: location.horizontalAccuracyMeters.isFinite ? location.horizontalAccuracyMeters : nil,
            elapsedSeconds: snapshot.elapsedSeconds,
            distanceM: snapshot.distanceMeters,
            currentPaceSecsPerKm: snapshot.currentPaceSecsPerKm,
            heartRate: snapshot.heartRate
        )
    }

    func setSelectedConnections(_ connections: [SocialConnectionDTO]) {
        selectedConnections = connections
        armForNextActivity(!connections.isEmpty)
    }

    func applyDefaultConnections(_ connections: [SocialConnectionDTO]) {
        guard activeSession == nil else { return }
        setSelectedConnections(connections)
    }
}
