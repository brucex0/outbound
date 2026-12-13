#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Isolated opt-in fixture: real journal and report form, synthetic evidence, loopback API only.
struct DebugFeedbackHistoryHarness: View {
    @State private var ready = false
    @State private var showingReport = false

    var body: some View {
        Button(ready ? "Open fixture report" : "Preparing fixture") { showingReport = true }
            .disabled(!ready)
            .sheet(isPresented: $showingReport) { FeedbackForm(screenshot: nil, currentPage: "fixture") }
            .task {
                if ProcessInfo.processInfo.arguments.contains("-OutboundSeedEarlierFeedbackHistory") {
                    await Task.detached {
                        FeedbackDiagnosticHistory.shared.clearForAccountChange()
                        let earlier = Date().addingTimeInterval(-7 * 3600)
                        FeedbackDiagnosticHistory.shared.record(.recorderFinished, at: earlier.addingTimeInterval(-2 * 3600))
                        FeedbackDiagnosticHistory.shared.record(.appLaunched, at: earlier)
                        FeedbackDiagnosticHistory.shared.record(.countdownStarted, at: earlier.addingTimeInterval(1))
                        FeedbackDiagnosticHistory.shared.record(.sceneBackground, at: earlier.addingTimeInterval(2))
                        _ = FeedbackDiagnosticHistory.shared.snapshot(now: earlier.addingTimeInterval(60)) // Drain real writes before process termination.
                    }.value
                }
                ready = true
            }
    }
}
#endif
