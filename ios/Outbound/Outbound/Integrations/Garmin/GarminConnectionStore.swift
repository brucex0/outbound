import Foundation
import Combine

struct GarminConnectionStatus: Decodable, Equatable {
    let available: Bool
    let connected: Bool
    let activityImportEnabled: Bool
    let lastImportedAt: String?
    let disconnectPending: Bool?
    var exportEnabled: Bool? = nil

    init(available: Bool, connected: Bool, activityImportEnabled: Bool, lastImportedAt: String?, disconnectPending: Bool = false) {
        self.available = available
        self.connected = connected
        self.activityImportEnabled = activityImportEnabled
        self.lastImportedAt = lastImportedAt
        self.disconnectPending = disconnectPending
    }

    var needsDisconnectRetry: Bool { disconnectPending == true }

    var lastImportDate: Date? {
        guard let lastImportedAt else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: lastImportedAt) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: lastImportedAt)
    }
}

struct GarminAuthorizationResponse: Decodable {
    let authorizationUrl: String
}

protocol GarminConnectionAPI {
    func garminStatus() async throws -> GarminConnectionStatus
    func startGarminAuthorization() async throws -> GarminAuthorizationResponse
    func disconnectGarmin() async throws -> GarminConnectionStatus
}

extension APIClient: GarminConnectionAPI {
    func garminStatus() async throws -> GarminConnectionStatus { try await getGarminStatus() }
}

/// Owns account-scoped connection state. Provider credentials never reach the phone.
@MainActor
final class GarminConnectionStore: ObservableObject {
    static let shared = GarminConnectionStore()
    @Published private(set) var status: GarminConnectionStatus?
    @Published private(set) var isBusy = false
    @Published private(set) var awaitingAuthorization = false
    @Published private(set) var hasError = false
    private let api: GarminConnectionAPI
    private var accountID: String?
    private var generation = 0
    private var lastRefreshedAt: Date?
    private var accountContext = ActivityAccountBoundary.current

    init(api: GarminConnectionAPI = APIClient.shared) {
        self.api = api
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundDebugConnections") {
            status = DebugConnectionsHarness.garminStatus
        }
#endif
    }

    func activate(accountID: String?) async {
        guard self.accountID != accountID || accountContext != ActivityAccountBoundary.current else { return }
        generation += 1
        self.accountID = accountID
        accountContext = ActivityAccountBoundary.current
        lastRefreshedAt = nil
        status = nil
        isBusy = false
        hasError = false
        awaitingAuthorization = false
        await refresh()
    }

    func status(accountID: String?) -> GarminConnectionStatus? {
        guard self.accountID == accountID, accountContext == ActivityAccountBoundary.current else { return nil }
        return status
    }

    func ensureFresh() async -> Bool {
        guard lastRefreshedAt.map({ Date().timeIntervalSince($0) >= 60 }) ?? true else { return false }
        return await refresh()
    }

    @discardableResult
    func refresh() async -> Bool {
        guard accountID != nil, !isBusy else { return false }
        let revision = generation
        isBusy = true
        defer { if revision == generation { isBusy = false } }
        do {
            let updated = try await api.garminStatus()
            try Task.checkCancellation()
            guard revision == generation, accountContext == ActivityAccountBoundary.current else { return false }
            let changed = updated.connected && (status?.connected != true || updated.lastImportedAt != status?.lastImportedAt)
            status = updated
            lastRefreshedAt = Date()
            hasError = false
            awaitingAuthorization = false
            return changed
        } catch is CancellationError { return false }
        catch {
            guard revision == generation, accountContext == ActivityAccountBoundary.current else { return false }
            hasError = true
            diagnose("status", error)
            return false
        }
    }

    func authorize() async -> URL? {
        guard accountID != nil, !isBusy, status?.available == true, status?.needsDisconnectRetry != true else { return nil }
        let revision = generation
        isBusy = true
        defer { if revision == generation { isBusy = false } }
        do {
            let response = try await api.startGarminAuthorization()
            try Task.checkCancellation()
            guard revision == generation, accountContext == ActivityAccountBoundary.current else { return nil }
            guard let url = Self.authorizationURL(response.authorizationUrl) else { throw URLError(.unsupportedURL) }
            awaitingAuthorization = true
            hasError = false
            return url
        } catch is CancellationError { return nil }
        catch {
            guard revision == generation, accountContext == ActivityAccountBoundary.current else { return nil }
            hasError = true
            diagnose("authorize", error)
            return nil
        }
    }

    func browserOpenFailed() {
        awaitingAuthorization = false
        hasError = true
        diagnose("open_browser", URLError(.unsupportedURL))
    }

    func disconnect() async -> Bool {
        guard accountID != nil, !isBusy else { return false }
        let revision = generation
        isBusy = true
        defer { if revision == generation { isBusy = false } }
        do {
            _ = try await api.disconnectGarmin()
            try Task.checkCancellation()
            guard revision == generation, accountContext == ActivityAccountBoundary.current else { return false }
            awaitingAuthorization = false
            // The mutation response is intentionally not substituted for authoritative GET.
            let updated = try await api.garminStatus()
            try Task.checkCancellation()
            guard revision == generation, accountContext == ActivityAccountBoundary.current else { return false }
            status = updated
            lastRefreshedAt = Date()
            hasError = false
            return true
        } catch is CancellationError { return false }
        catch {
            guard revision == generation, accountContext == ActivityAccountBoundary.current else { return false }
            hasError = true
            diagnose("disconnect", error)
            // A failed remote revoke may already have stopped imports locally.
            // Reconcile durable retry state while retaining failure feedback.
            do {
                let updated = try await api.garminStatus()
                try Task.checkCancellation()
                guard revision == generation, accountContext == ActivityAccountBoundary.current else { return false }
                status = updated
                awaitingAuthorization = false
            } catch is CancellationError { return false }
            catch {
                guard revision == generation, accountContext == ActivityAccountBoundary.current else { return false }
                diagnose("status_after_disconnect", error)
            }
            return false
        }
    }

    nonisolated static func authorizationURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "connect.garmin.com", url.path == "/oauth2Confirm",
              url.user == nil, url.password == nil, url.port == nil, url.fragment == nil else { return nil }
        return url
    }

    private func diagnose(_ operation: String, _ error: Error) {
        ActivityDiagnosticLog.error(.sync, "Garmin operation=\(operation) error=\(ActivityDiagnosticLog.errorCategory(error))")
    }
}
