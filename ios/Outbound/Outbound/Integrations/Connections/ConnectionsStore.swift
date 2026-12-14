import Combine
import Foundation
import WatchConnectivity

/// Presentation focus never selects a recorder or changes workout configuration.
@MainActor
final class ConnectionsStore: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = ConnectionsStore()
    enum WatchSetupState: String {
        case checking, unavailable, notPaired, appUnavailable, ready
    }
    @Published private(set) var watchSetupState: WatchSetupState = .checking
    @Published private(set) var isWatchPaired = false
    @Published private(set) var focusedProvider: String?
    private var accountID: String?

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
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundDebugConnections"),
           !ProcessInfo.processInfo.arguments.contains("system") {
            let arguments = ProcessInfo.processInfo.arguments
            let state = arguments.firstIndex(of: "-OutboundDebugWatchState").flatMap { index in
                arguments.indices.contains(index + 1) ? WatchSetupState(rawValue: arguments[index + 1]) : nil
            } ?? .ready
            watchSetupState = state
            isWatchPaired = state == .ready || state == .appUnavailable
            return
        }
#endif
        guard WCSession.isSupported() else {
            watchSetupState = .unavailable
            return
        }
        let session = WCSession.default
        if session.delegate == nil { session.delegate = self }
        guard session.activationState == .activated else {
            watchSetupState = .checking
            session.activate()
            return
        }
        isWatchPaired = session.isPaired
        watchSetupState = !isWatchPaired ? .notPaired : (session.isWatchAppInstalled ? .ready : .appUnavailable)
        // isReachable is intentionally not a connection indicator: a sleeping
        // Watch extension is normally unreachable while remaining paired/set up.
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            if let error {
                ActivityDiagnosticLog.error(.sync, "Connections operation=watch_activation error=\(ActivityDiagnosticLog.errorCategory(error))")
            }
            guard activationState == .activated else {
                self.watchSetupState = .unavailable
                return
            }
            self.refreshWatch()
        }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.refreshWatch() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.watchSetupState = .checking }
    }
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
