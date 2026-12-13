import UIKit

/// Short execution allowance, independent of SwiftUI host visibility. Expiry releases
/// the allowance; it never cancels a healthy countdown or changes the recording clock.
@MainActor
final class ActivityStartProtection {
    private let begin: @MainActor (@escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    private let end: @MainActor (UIBackgroundTaskIdentifier) -> Void
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private(set) var generation: UUID?

    init(begin: @escaping @MainActor (@escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier = {
        UIApplication.shared.beginBackgroundTask(withName: "Workout start", expirationHandler: $0)
    }, end: @escaping @MainActor (UIBackgroundTaskIdentifier) -> Void = { UIApplication.shared.endBackgroundTask($0) }) {
        self.begin = begin; self.end = end
    }

    func start() -> UUID {
        finish()
        let generation = UUID()
        self.generation = generation
        identifier = begin { [weak self] in
            guard self?.generation == generation else { return }
            FeedbackDiagnosticHistory.shared.record(.startBackgroundExpired)
            self?.releaseAllowance()
        }
        FeedbackDiagnosticHistory.shared.record(identifier == .invalid ? .startBackgroundDenied : .startBackgroundGranted)
        return generation
    }

    func finish() {
        generation = nil
        releaseAllowance()
    }

    private func releaseAllowance() {
        guard identifier != .invalid else { return }
        let active = identifier
        identifier = .invalid
        end(active)
    }
}
