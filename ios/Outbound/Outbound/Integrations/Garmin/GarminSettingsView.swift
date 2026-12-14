import SwiftUI

struct GarminSettingsView: View {
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var activityStore: ActivityStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.analyticsManager) private var analyticsManager
    @StateObject private var connection: GarminConnectionStore
    let startAuthorization: Bool
    @State private var didStartAuthorization = false
    @State private var confirmsDisconnect = false
    @State private var toast: String?
    @State private var showsPrivacy = false

    @MainActor
    init(store: GarminConnectionStore? = nil, startAuthorization: Bool = false) {
        self.startAuthorization = startAuthorization
        _connection = StateObject(wrappedValue: store ?? GarminConnectionStore.shared)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.section) {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    if connection.isBusy { ProgressView() }
                    Text(statusTitle).outboundTextStyle(.body).foregroundStyle(Color.primary)
                    if showsStatusDetail {
                        Text(statusDetail).outboundTextStyle(.supporting).foregroundStyle(Color.secondary)
                    }
                    if let date = connection.status?.lastImportDate {
                        LabeledContent(String(localized: "garmin.last_import", defaultValue: "Last import")) {
                            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                        }
                        .outboundTextStyle(.caption)
                        .foregroundStyle(Color.secondary)
                    }
                    if connection.hasError {
                        Text(String(localized: "garmin.error", defaultValue: "Garmin could not be updated. Check your connection and try again."))
                            .outboundTextStyle(.supporting).foregroundStyle(Color.primary)
                        Button {
                            Task { await refresh() }
                        } label: {
                            Text(String(localized: "garmin.retry", defaultValue: "Try again"))
                            .padding(.horizontal, OutboundSpacing.standard)
                            .outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary, compact: true))
                    }
                    if connection.status?.available == true && connection.status?.connected != true && connection.status?.needsDisconnectRetry != true {
                        Button {
                            Task { await connect() }
                        } label: {
                            Text(String(localized: "garmin.connect", defaultValue: "Connect Garmin"))
                            .padding(.horizontal, OutboundSpacing.standard)
                            .outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.primary, compact: true))
                        .accessibilityIdentifier("garmin.connect")
                    }
                    if connection.status?.needsDisconnectRetry == true {
                        Button {
                            Task { await disconnect() }
                        } label: {
                            Text(String(localized: "garmin.disconnect.retry", defaultValue: "Retry disconnect"))
                            .padding(.horizontal, OutboundSpacing.standard)
                            .outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary, compact: true))
                        .accessibilityIdentifier("garmin.disconnect.retry")
                    }
                    Button { showsPrivacy = true } label: {
                        Text(String(localized: "garmin.data_privacy", defaultValue: "Data and privacy"))
                            .outboundTextStyle(.supporting).foregroundStyle(.tint).outboundTapTarget()
                    }
                    .buttonStyle(.plain)
                    if connection.status?.connected == true {
                        Button(role: .destructive) {
                            confirmsDisconnect = true
                        } label: {
                            Text(String(localized: "garmin.disconnect", defaultValue: "Disconnect"))
                            .foregroundStyle(Color.red)
                            .outboundTapTarget()
                        }
                        .buttonStyle(.plain)
                        .buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                        .accessibilityIdentifier("garmin.disconnect")
                    }
                }
                .disabled(connection.isBusy)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: OutboundSpacing.compact) {
                    Image("GarminConnect").resizable().scaledToFit().frame(width: 24, height: 24).accessibilityHidden(true)
                    Text(String(localized: "garmin.title", defaultValue: "Garmin Connect")).font(.headline).foregroundStyle(Color.primary)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: authStore.user?.id) {
            await connection.activate(accountID: authStore.user?.id)
            await track("opened")
            if startAuthorization && !didStartAuthorization && !connection.awaitingAuthorization && connection.status?.available == true && connection.status?.connected != true && connection.status?.needsDisconnectRetry != true {
                didStartAuthorization = true
                await connect()
            }
            if connection.status?.connected == true { await activityStore.refreshImportedActivities() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .refreshable { await refresh() }
        .sheet(isPresented: $showsPrivacy) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                        Text(String(localized: "garmin.automatic.body", defaultValue: "After you connect and approve access on Garmin, new runs import automatically after your device syncs with Garmin Connect. Import may take a few minutes. Earlier activities are not imported."))
                        Text(String(localized: "garmin.privacy.body", defaultValue: "Imported run summaries can include time, distance, pace, heart rate, calories, and elevation. See the Garmin privacy notice and our general Privacy Policy for how Plainstride handles your data. Disconnecting stops future imports and keeps activities already imported."))
                        Link(String(localized: "garmin.privacy.link", defaultValue: "Garmin privacy notice"), destination: URL(string: "https://run.plainstride.com/privacy/garmin")!).outboundTapTarget()
                    }.padding()
                }
                .navigationTitle(String(localized: "garmin.data_privacy", defaultValue: "Data and privacy"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { showsPrivacy = false } } }
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(String(localized: "garmin.disconnect.confirm", defaultValue: "Disconnect Garmin Connect?"), isPresented: $confirmsDisconnect, titleVisibility: .visible) {
            Button(String(localized: "garmin.disconnect", defaultValue: "Disconnect"), role: .destructive) {
                Task {
                    await disconnect()
                }
            }
            Button(String(localized: "Cancel"), role: .cancel) { }
        } message: {
            Text(String(localized: "garmin.disconnect.detail", defaultValue: "Future imports stop. Activities already imported stay in Plainstride."))
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).outboundTextStyle(.supporting).padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                    .padding().allowsHitTesting(false)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(for: .seconds(3)); toast = nil }
            catch { /* A newer toast or view dismissal cancels its expiration. */ }
        }
    }

    private var showsStatusDetail: Bool {
        if connection.awaitingAuthorization { return true }
        guard let status = connection.status else { return false }
        if status.needsDisconnectRetry { return true }
        return !connection.hasError && (!status.connected || !status.activityImportEnabled)
    }

    private var statusTitle: String {
        if connection.awaitingAuthorization { return String(localized: "garmin.pending.title", defaultValue: "Finish connecting in your browser") }
        guard let status = connection.status else {
            return connection.hasError
                ? String(localized: "garmin.status_unknown", defaultValue: "Connection status unavailable")
                : String(localized: "garmin.loading", defaultValue: "Checking connection…")
        }
        if status.needsDisconnectRetry { return String(localized: "garmin.disconnect.pending.title", defaultValue: "Imports stopped · disconnect pending") }
        if !status.available { return String(localized: "garmin.unavailable.title", defaultValue: "Garmin is not available yet") }
        if status.connected {
            return status.activityImportEnabled
                ? String(localized: "garmin.connected.title", defaultValue: "Connected · automatic import on")
                : String(localized: "garmin.paused.title", defaultValue: "Connected · import paused")
        }
        return String(localized: "garmin.disconnected.title", defaultValue: "Not connected")
    }

    private var statusDetail: String {
        if connection.awaitingAuthorization { return String(localized: "garmin.pending.body", defaultValue: "Approve access on Garmin, then return here. Pull to refresh if the connection has not updated. If you canceled, you can connect again.") }
        if connection.status?.needsDisconnectRetry == true { return String(localized: "garmin.disconnect.pending.body", defaultValue: "Future imports have stopped. Retry to finish removing Plainstride’s access on Garmin. Activities already imported stay in Plainstride.") }
        if connection.status?.available == false { return String(localized: "garmin.unavailable.body", defaultValue: "Garmin linking is not currently enabled. Please try again later.") }
        if connection.status?.connected == true {
            return connection.status?.activityImportEnabled == true
                ? String(localized: "garmin.connected.body", defaultValue: "New synced runs will appear in your activity history with the Garmin Connect source label.")
                : String(localized: "garmin.paused.body", defaultValue: "Your account is linked, but activity import is not currently enabled. Please try again later.")
        }
        return String(localized: "garmin.consent", defaultValue: "Connect your Garmin account to import new runs. You choose whether to grant access on Garmin’s consent page.")
    }

    private func disconnect() async {
        let success = await connection.disconnect()
        await track(success ? "disconnected" : "failed")
        if success { toast = String(localized: "garmin.disconnected.toast", defaultValue: "Garmin disconnected") }
    }

    private func refresh() async {
        if await connection.refresh() { await activityStore.refreshImportedActivities() }
    }

    private func connect() async {
        let account = authStore.user?.id
        guard let url = await connection.authorize() else { await track("failed"); return }
        await track("started")
        guard account == authStore.user?.id else { return }
        openURL(url) { accepted in
            guard account == authStore.user?.id else { return }
            if !accepted { connection.browserOpenFailed() }
        }
    }

    private func track(_ result: String) async {
        await analyticsManager?.track(.init(.featureExposed, properties: [
            .feature: .string("garmin_connection"), .result: .string(result),
        ]))
    }
}
