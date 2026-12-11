import SwiftUI

@MainActor
protocol GarminExportAPI {
    func getGarminStatus() async throws -> GarminConnectionStatus
    func sendToGarmin(kind: String, sourceID: String, reverse: Bool) async throws -> GarminExportResponse
}
extension APIClient: GarminExportAPI {}

/// One explicit send; the server owns consent checks and durable retry identity.
struct GarminExportButton: View {
    let kind: String
    let sourceID: String
    var reverse = false
    let onFeedback: (String) -> Void
    var api: any GarminExportAPI = APIClient.shared
    @State private var status: GarminConnectionStatus?
    @State private var sending = false
    @State private var showsConsent = false
    @State private var showsConnection = false
    @State private var feedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if status?.exportEnabled == true {
                Button {
                    if status?.connected == true { showsConsent = true }
                    else { showsConnection = true }
                } label: {
                    HStack {
                        if sending { ProgressView() }
                        Text(String(localized: "garmin.export.send", defaultValue: "Send to Garmin"))
                    }
                    .outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
                .disabled(sending)
                .accessibilityIdentifier("garmin.export.send")
            }
        }
        .task(id: sourceID) { await loadStatus() }
        .sheet(isPresented: $showsConnection, onDismiss: { Task { await loadStatus() } }) {
            NavigationStack { GarminSettingsView() }
        }
        .confirmationDialog(String(localized: "garmin.export.confirm", defaultValue: "Send to Garmin Connect?"), isPresented: $showsConsent, titleVisibility: .visible) {
            Button(String(localized: "garmin.export.send", defaultValue: "Send to Garmin")) { Task { await send() } }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(kind == "course"
                 ? String(localized: "garmin.export.course.consent", defaultValue: "Send this route's name and coordinates to Garmin Connect. Sync a compatible Garmin device to use it.")
                 : String(localized: "garmin.export.workout.consent", defaultValue: "Send this workout and its planned date to Garmin Connect. Effort cues appear in the step instructions. Sync a compatible Garmin device to use it."))
        }
        .onChange(of: feedback) { _, message in
            if let message { onFeedback(message) }
        }
    }

    private func loadStatus() async {
        do { status = try await api.getGarminStatus() }
        catch is CancellationError { }
        catch {
            ActivityDiagnosticLog.error(.sync, "Garmin operation=export_status error=\(ActivityDiagnosticLog.errorCategory(error))")
        }
    }

    private func send() async {
        guard !sending else { return }
        sending = true
        feedback = nil
        defer { sending = false }
        do {
            let result = try await api.sendToGarmin(kind: kind, sourceID: sourceID, reverse: reverse)
            feedback = result.result == "already_sent"
                ? String(localized: "garmin.export.already_sent", defaultValue: "Already sent to Garmin Connect. Sync your compatible device to use it.")
                : String(localized: "garmin.export.success", defaultValue: "Sent to Garmin Connect. Sync your compatible device to use it.")
        } catch {
            ActivityDiagnosticLog.error(.sync, "Garmin operation=export error=\(ActivityDiagnosticLog.errorCategory(error))")
            if case let APIError.http(_, _, code) = error, code == "garmin_export_unsupported" {
                feedback = String(localized: "garmin.export.unsupported", defaultValue: "This item contains details Garmin export does not support yet. Nothing was sent.")
            } else if case let APIError.http(_, _, code) = error, code == "garmin_export_changed" {
                feedback = String(localized: "garmin.export.changed", defaultValue: "This item changed after its first send. Updating an existing Garmin export is not supported yet.")
            } else if case let APIError.http(_, _, code) = error, code == "garmin_export_unknown" {
                feedback = String(localized: "garmin.export.unknown", defaultValue: "Garmin's result is unconfirmed. Check Garmin Connect before trying again. A retry checks the existing send to avoid duplicates.")
            } else {
                feedback = String(localized: "garmin.export.failure", defaultValue: "Could not confirm the send. Check Garmin Connect and your connection, then try again. If access was removed, reconnect Garmin in Settings.")
            }
        }
    }
}

struct GarminExportResponse: Decodable { let result: String }
