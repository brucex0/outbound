#if DEBUG
import SwiftUI
import UIKit

/// Explicit, in-memory UI evidence only. No accounts, uploads, persistence or models.
@MainActor enum DebugIndoorTotalsFixture {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-OutboundDebugIndoorTotals") }
    static var isManualWorkout: Bool {
        enabled && ProcessInfo.processInfo.arguments.contains("-OutboundDebugManualWorkoutScan")
    }
    static var scenario: String {
        ProcessInfo.processInfo.arguments.drop(while: { $0 != "-OutboundIndoorTotalsScenario" }).dropFirst().first ?? "manual"
    }
    static var summary: ActivitySummary {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        return ActivitySummary(startedAt: start, endedAt: start.addingTimeInterval(1800), durationSecs: 1800,
            distanceM: 5000, avgPace: 360, elevationGainM: 0, trackPoints: [])
    }
    static var image: UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600))
        return renderer.image { context in
            UIColor.secondarySystemBackground.setFill(); context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
            let unit = scenario == "unknown" ? "" : "km"
            let text = "WORKOUT TOTALS\n\nDISTANCE  6.25 \(unit)\n\nTIME  32:10\n\nCALORIES  321"
            (text as NSString).draw(in: CGRect(x: 28, y: 70, width: 344, height: 460), withAttributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 24, weight: .medium), .foregroundColor: UIColor.label
            ])
        }
    }
    static func outcome(type: IndoorEquipmentType) async throws -> EquipmentScanOutcome {
        try await Task.sleep(for: .seconds(scenario == "reading" ? 12 : 2))
        if scenario == "failure" { throw EquipmentScanFailure.providersFailed }
        return .init(response: .extracted(distance: 6.25, unit: scenario == "unknown" ? nil : "km",
            elapsed: "32:10", calories: 321, type: type), source: .onDevice, quality: .offline)
    }
}
#endif
