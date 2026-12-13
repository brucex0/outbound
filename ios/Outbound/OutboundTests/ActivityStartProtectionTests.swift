import Foundation
import Testing
import UIKit
@testable import Outbound

@MainActor
struct ActivityStartProtectionTests {
    @Test func cancellationEndsExactlyOnceAndInvalidatesOldGeneration() {
        var ended: [UIBackgroundTaskIdentifier] = []
        let protection = ActivityStartProtection(begin: { _ in .init(rawValue: 42) }, end: { ended.append($0) })
        let first = protection.start()
        protection.finish()
        protection.finish()
        #expect(ended.count == 1)
        #expect(protection.generation == nil)
        #expect(protection.start() != first)
        protection.finish()
        #expect(ended.count == 2)
    }

    @Test func deniedAllowanceStillKeepsCommittedGeneration() {
        var ended = false
        let protection = ActivityStartProtection(begin: { _ in .invalid }, end: { _ in ended = true })
        let generation = protection.start()
        #expect(protection.generation == generation)
        protection.finish()
        #expect(!ended)
    }

    @Test func expiryEndsAllowanceButKeepsCountdownAndStaleExpiryCannotEndNextStart() async {
        var expiration: (@MainActor @Sendable () -> Void)?
        var ended = 0
        let protection = ActivityStartProtection(begin: { expiration = $0; return .init(rawValue: 42) }, end: { _ in ended += 1 })
        let first = protection.start()
        let oldExpiration = expiration
        expiration?()
        await Task.yield()
        #expect(ended == 1)
        #expect(protection.generation == first)
        protection.finish()
        #expect(ended == 1)
        let next = protection.start()
        oldExpiration?()
        await Task.yield()
        #expect(protection.generation == next)
        #expect(ended == 1)
        protection.finish()
        #expect(ended == 2)
    }

    @Test func markerSurvivesRestartAndSeparatesAccountsAndAttempts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = PendingActivityStartMarker(accountID: "a", directory: directory)
        #expect(first.mark())
        #expect(!PendingActivityStartMarker(accountID: "b", directory: directory).exists)
        let second = PendingActivityStartMarker(accountID: "a", directory: directory)
        #expect(second.mark())
        first.clear() // A delayed checkpoint from the first attempt cannot clear the next.
        #expect(second.exists)
        let restored = PendingActivityStartMarker(accountID: "a", consumeExisting: true, directory: directory)
        #expect(restored.exists)
        restored.clear()
        #expect(!second.exists)
    }
}
