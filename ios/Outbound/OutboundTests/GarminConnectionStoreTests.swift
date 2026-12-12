import Foundation
import Testing
@testable import Outbound

@MainActor
struct GarminConnectionStoreTests {
    private let disconnected = GarminConnectionStatus(available: true, connected: false, activityImportEnabled: true, lastImportedAt: nil)
    private let connected = GarminConnectionStatus(available: true, connected: true, activityImportEnabled: true, lastImportedAt: "2026-12-04T12:00:00Z")

    @Test func timestampsAcceptBackendFractionalSecondsAndWholeSeconds() {
        for timestamp in ["2026-12-04T12:00:00.123Z", "2026-12-04T12:00:00Z"] {
            #expect(GarminConnectionStatus(available: true, connected: true, activityImportEnabled: true, lastImportedAt: timestamp).lastImportDate != nil)
        }
    }

    @Test func onlyGarminHTTPSConsentURLIsAccepted() {
        #expect(GarminConnectionStore.authorizationURL("https://connect.garmin.com/oauth2Confirm?state=synthetic") != nil)
        for url in ["http://connect.garmin.com/oauth2Confirm", "https://connect.garmin.com.evil.example/oauth2Confirm", "https://user@connect.garmin.com/oauth2Confirm", "https://connect.garmin.com:443/oauth2Confirm", "https://connect.garmin.com/other", "https://connect.garmin.com/oauth2Confirm#fragment"] {
            #expect(GarminConnectionStore.authorizationURL(url) == nil)
        }
    }

    @Test func browserReturnUsesServerStatusAndOnlyChangedImportsRequestHistory() async {
        let api = Fixture(status: disconnected)
        let store = GarminConnectionStore(api: api)
        await store.activate(accountID: "synthetic-a")
        #expect(await store.authorize() != nil)
        #expect(store.awaitingAuthorization)
        #expect(!store.status!.connected)
        api.status = connected
        #expect(await store.refresh())
        #expect(!store.awaitingAuthorization)
        #expect(store.status == connected)
        #expect(!(await store.refresh()))
    }

    @Test func repeatedActivationPreservesStatusAndCoalescesFreshReads() async {
        let api = Fixture(status: connected)
        let store = GarminConnectionStore(api: api)
        await store.activate(accountID: "synthetic-a")
        await store.activate(accountID: "synthetic-a")
        #expect(api.statusReads == 1)
        #expect(store.status(accountID: "synthetic-a") == connected)
        #expect(store.status(accountID: "synthetic-b") == nil)
        #expect(!(await store.ensureFresh()))
        #expect(api.statusReads == 1)
        await store.activate(accountID: nil)
        #expect(store.status == nil)
    }

    @Test func canceledConsentRetainsDisconnectedStateAndAllowsRetry() async {
        let api = Fixture(status: disconnected)
        let store = GarminConnectionStore(api: api)
        await store.activate(accountID: "synthetic-a")
        _ = await store.authorize()
        #expect(!(await store.refresh()))
        #expect(!store.awaitingAuthorization)
        #expect(!store.status!.connected)
        #expect(await store.authorize() != nil)
        store.browserOpenFailed()
        #expect(!store.awaitingAuthorization)
        #expect(store.hasError)
    }

    @Test func staleAccountResponseCannotReplaceNewAccount() async {
        let api = Fixture(status: disconnected)
        let store = GarminConnectionStore(api: api)
        await store.activate(accountID: "synthetic-a")
        api.suspendNext = true
        let oldRequest = Task { await store.refresh() }
        while api.pending == nil { await Task.yield() }
        await store.activate(accountID: "synthetic-b")
        api.pending?.resume(returning: connected)
        api.pending = nil
        _ = await oldRequest.value
        #expect(store.status == disconnected)
        #expect(!store.isBusy)
        #expect(!store.hasError)
    }

    @Test func disconnectRequiresFreshGETAndFailurePreservesUsefulStatus() async {
        let api = Fixture(status: connected)
        let store = GarminConnectionStore(api: api)
        await store.activate(accountID: "synthetic-a")
        api.status = disconnected
        #expect(await store.disconnect())
        #expect(api.statusReads == 2)
        #expect(store.status == disconnected)
        api.fail = true
        #expect(!(await store.refresh()))
        #expect(store.status == disconnected)
        #expect(store.hasError)
        api.fail = false
        #expect(!(await store.refresh()))
        #expect(!store.hasError)
    }

    @Test func pendingDisconnectSurvivesReloadAndCanBeRetriedWithLinkingDisabled() async {
        let pending = GarminConnectionStatus(available: false, connected: false, activityImportEnabled: false, lastImportedAt: nil, disconnectPending: true)
        let api = Fixture(status: pending)
        let store = GarminConnectionStore(api: api)
        await store.activate(accountID: "synthetic-a")
        #expect(store.status?.needsDisconnectRetry == true)
        #expect(await store.authorize() == nil)
        api.disconnectFails = true
        #expect(!(await store.disconnect()))
        #expect(store.hasError)
        #expect(store.status?.needsDisconnectRetry == true)
        _ = await store.refresh()
        #expect(store.status?.needsDisconnectRetry == true)
        let reloaded = GarminConnectionStore(api: api)
        await reloaded.activate(accountID: "synthetic-a")
        #expect(reloaded.status?.needsDisconnectRetry == true)
        api.disconnectFails = false
        api.status = disconnected
        #expect(await reloaded.disconnect())
        #expect(reloaded.status?.needsDisconnectRetry == false)
        #expect(api.disconnectCalls == 2)
    }

    @Test func olderStatusWithoutPendingFieldRemainsDecodable() throws {
        let data = Data(#"{"available":true,"connected":false,"activityImportEnabled":false,"lastImportedAt":null}"#.utf8)
        #expect(try JSONDecoder().decode(GarminConnectionStatus.self, from: data).needsDisconnectRetry == false)
    }

    private final class Fixture: GarminConnectionAPI {
        var status: GarminConnectionStatus
        var statusReads = 0
        var fail = false
        var disconnectFails = false
        var disconnectCalls = 0
        var suspendNext = false
        var pending: CheckedContinuation<GarminConnectionStatus, Never>?
        init(status: GarminConnectionStatus) { self.status = status }
        func garminStatus() async throws -> GarminConnectionStatus {
            statusReads += 1
            if suspendNext {
                suspendNext = false
                return await withCheckedContinuation { pending = $0 }
            }
            if fail { throw URLError(.notConnectedToInternet) }
            return status
        }
        func startGarminAuthorization() async throws -> GarminAuthorizationResponse {
            .init(authorizationUrl: "https://connect.garmin.com/oauth2Confirm?state=synthetic")
        }
        func disconnectGarmin() async throws -> GarminConnectionStatus {
            disconnectCalls += 1
            if disconnectFails { throw URLError(.notConnectedToInternet) }
            return status
        }
    }
}
