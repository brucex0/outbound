#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Synthetic UI evidence; no production or Garmin requests.
struct DebugGarminExportHarness: View {
    @State private var message: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    Text("Synthetic planned run").font(.title2.bold())
                    Text("Saturday · Easy run").foregroundStyle(.secondary)
                    GarminExportButton(kind: "workout", sourceID: "synthetic-workout", onFeedback: { message = $0 }, api: FixtureAPI())
                    Text("Synthetic route").font(.title2.bold())
                    GarminExportButton(kind: "course", sourceID: "synthetic-route", onFeedback: { message = $0 }, api: FixtureAPI())
                }.padding(OutboundSpacing.screen)
            }
            .navigationTitle("Garmin export preview")
            .overlay(alignment: .bottom) {
                if let message { Text(message).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control)).padding() }
            }
        }
    }
    private struct FixtureAPI: GarminExportAPI {
        func sendCourseToGarmin(course: GarminInlineCourse, reverse: Bool) async throws -> GarminExportResponse {
            if ProcessInfo.processInfo.arguments.contains("-GarminExportFixtureUnknown") {
                throw APIError.http(statusCode: 409, message: "fixture", code: "garmin_export_unknown")
            }
            return GarminExportResponse(result: "sent")
        }
        func getGarminStatus() async throws -> GarminConnectionStatus {
            var result = GarminConnectionStatus(available: true, connected: true, activityImportEnabled: true, lastImportedAt: nil)
            result.exportEnabled = true
            return result
        }
        func sendToGarmin(kind: String, sourceID: String, reverse: Bool) async throws -> GarminExportResponse {
            if ProcessInfo.processInfo.arguments.contains("-GarminExportFixtureUnknown") {
                throw APIError.http(statusCode: 409, message: "fixture", code: "garmin_export_unknown")
            }
            return GarminExportResponse(result: "sent")
        }
    }
}
#endif
