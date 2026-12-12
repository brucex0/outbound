import Combine
import Foundation
import WatchConnectivity

/// Presentation focus never selects a recorder or changes workout configuration.
@MainActor
final class ConnectionsStore: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = ConnectionsStore()
    @Published private(set) var isWatchPaired = false
    @Published private(set) var isWatchInstalled = false
    @Published private(set) var focusedProvider: String?
    @Published private(set) var isWatchWorkoutDisconnected = false
    private var workoutConnectionObservation: AnyCancellable?
    private var accountID: String?

    override init() {
        super.init()
        workoutConnectionObservation = PhoneWorkoutSessionCoordinator.shared.$connection
            .map { $0 == .disconnected }
            .removeDuplicates()
            .sink { [weak self] in self?.isWatchWorkoutDisconnected = $0 }
    }

    func activate(accountID: String?) {
        if self.accountID != accountID {
            self.accountID = accountID
            focusedProvider = accountID.flatMap { UserDefaults.standard.string(forKey: "connections.focus.\($0)") }
        }
        refreshWatch()
    }

    func focusedProvider(accountID: String?) -> String? {
        self.accountID == accountID ? focusedProvider : nil
    }

    func focus(_ provider: String) {
        focusedProvider = provider
        if let accountID { UserDefaults.standard.set(provider, forKey: "connections.focus.\(accountID)") }
    }

    func refreshWatch() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate == nil { session.delegate = self }
        guard session.activationState == .activated else {
            session.activate()
            return
        }
        isWatchPaired = session.isPaired
        isWatchInstalled = session.isWatchAppInstalled
        // isReachable is intentionally not a connection indicator: a sleeping
        // Watch extension is normally unreachable while remaining paired/set up.
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            if let error {
                ActivityDiagnosticLog.error(.sync, "Connections operation=watch_activation error=\(ActivityDiagnosticLog.errorCategory(error))")
            }
            guard activationState == .activated else { return }
            self.refreshWatch()
        }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.refreshWatch() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) { }
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
