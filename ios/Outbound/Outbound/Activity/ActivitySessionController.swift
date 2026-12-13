import Combine
import SwiftUI

/// The lifecycle boundary between launch UI and the existing recording,
/// guidance, sharing, and persistence services. It intentionally does not
/// replace those domain owners; it coordinates their phase and immutable
/// session intent for host views.
@MainActor
final class ActivitySessionController: ObservableObject {
    enum Phase: Equatable {
        case setup
        case preflighting
        case countdown
        case recording(RecordingState)
        case review
        case saving
        case postSave

        var isLive: Bool {
            switch self {
            case .recording(.active), .recording(.paused): true
            default: false
            }
        }

        var portalState: ActivitySessionPortalState {
            switch self {
            case .recording(.active): .active
            case .recording(.paused): .paused
            default: .idle
            }
        }
    }

    @Published private(set) var phase: Phase = .setup {
        didSet {
            guard phase != oldValue else { return }
            let event: FeedbackDiagnosticEvent
            switch phase {
            case .setup: event = .setup
            case .preflighting: event = .preflight
            case .countdown: event = .countdownStarted
            case .recording(.active): event = .recordingActive
            case .recording(.paused): event = .recordingPaused
            case .recording(.idle): event = .setup
            case .review: event = .review
            case .saving: event = .saving
            case .postSave: event = .postSave
            }
            FeedbackDiagnosticHistory.shared.record(event)
        }
    }
    @Published private(set) var preparedIntent: SessionIntent?
    @Published var mapSafeZone = ActivityMapSafeZone.zero

    var isIdle: Bool {
        switch phase {
        case .setup, .preflighting, .countdown: true
        default: false
        }
    }

    func prepare(intent: SessionIntent?) {
        // Setup notifications can arrive after recovery has entered review, or
        // while a save completes. Only explicit completion/discard may leave
        // those phases; a delayed intent change must not hide the pending work.
        switch phase {
        case .review, .saving, .postSave: return
        default: break
        }
        preparedIntent = intent
        if !phase.isLive { phase = .setup }
    }

    func beginPreflight() {
        guard phase == .setup else { return }
        phase = .preflighting
    }

    func beginCountdown() {
        guard phase == .preflighting || phase == .setup else { return }
        phase = .countdown
    }

    func beginRecording() {
        phase = .recording(.active)
    }

    func pause() {
        guard case .recording(.active) = phase else { return }
        phase = .recording(.paused)
    }

    func resume() {
        guard case .recording(.paused) = phase else { return }
        phase = .recording(.active)
    }

    func beginReview() {
        phase = .review
    }

    @discardableResult
    func beginSaving() -> Bool {
        guard phase == .review else { return false }
        phase = .saving
        return true
    }

    func completeSave(withPostSaveFlow: Bool) {
        phase = withPostSaveFlow ? .postSave : .setup
        if !withPostSaveFlow { preparedIntent = nil }
    }

    func saveFailed() {
        phase = .review
    }

    func reset() {
        phase = .setup
        preparedIntent = nil
        mapSafeZone = .zero
    }
}
