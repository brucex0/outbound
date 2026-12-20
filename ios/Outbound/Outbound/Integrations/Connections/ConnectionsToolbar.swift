import SwiftUI
import UIKit

struct ConnectionsButton: View {
    @ObservedObject private var connections = ConnectionsStore.shared
    @ObservedObject private var garmin = GarminConnectionStore.shared
    @Environment(\.analyticsManager) private var analytics
    @EnvironmentObject private var authStore: AuthStore
    @State private var destination: ConnectionDestination?
    @State private var sheetDetent: PresentationDetent = .large

    private var providers: [String] {
#if DEBUG && targetEnvironment(simulator)
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-OutboundDebugConnectionsCount"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            switch ProcessInfo.processInfo.arguments[index + 1] {
            case "0": return []
            case "1": return ["watch"]
            default: return ["watch", "garmin"]
            }
        }
#endif
        return (connections.isWatchPaired ? ["watch"] : []) + (garmin.status(accountID: authStore.user?.id)?.connected == true ? ["garmin"] : [])
    }
    private var focused: String? {
        if let selected = connections.focusedProvider(accountID: authStore.user?.id), providers.contains(selected) { return selected }
        return providers.first
    }
    var body: some View {
        Button { open(focused ?? "add") } label: { glyph }
            .accessibilityLabel(connectionsText("title"))
            .accessibilityValue(focused.map(connectionTitle) ?? connectionsText("add"))
            .accessibilityIdentifier("connections.toolbar")
        .sheet(item: $destination) { target in
            NavigationStack {
                ConnectionDestinationView(destination: target, providerSnapshot: providers) { destination = nil }
            }
            .presentationBackground(Color(uiColor: .systemGroupedBackground))
            .presentationDetents([.medium, .large], selection: $sheetDetent)
        }
    }
    private var glyph: some View {
        Image(systemName: "applewatch")
            .font(.body.weight(.semibold))
            .outboundTapTarget()
    }
    private func open(_ provider: String) {
        connections.activate(accountID: authStore.user?.id)
        if providers.contains(provider) { connections.focus(provider) }
        sheetDetent = .large
        destination = .root
        track("root_opened")
    }
    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("connections_toolbar"), .result: .string(result)])) }
    }
}

enum ConnectionDestination: String, Identifiable {
    case root
    var id: String { rawValue }
}
struct ConnectionDestinationView: View {
    let destination: ConnectionDestination
    var providerSnapshot: [String]? = nil
    let onDone: () -> Void
    @ObservedObject private var connections = ConnectionsStore.shared
    @ObservedObject private var garmin = GarminConnectionStore.shared
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    @EnvironmentObject private var routeStore: CommunityRouteStore
    @EnvironmentObject private var preferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var routePresenter = StableSheetPresenter()
    @State private var routeDraft: CommunityRouteSelectionDraft?
    @State private var routeToConfirm: GarminCourseExport?
    @State private var routeSending: GarminCourseExport?
    @State private var garminFeedback: String?

    private var status: GarminConnectionStatus? { garmin.status(accountID: authStore.user?.id) }
    private var canConnect: Bool {
        status?.available == true && status?.connected != true && status?.needsDisconnectRetry != true && !garmin.isBusy && !garmin.awaitingAuthorization
    }
    private var canExport: Bool {
        status?.connected == true && status?.exportEnabled == true && status?.needsDisconnectRetry != true
    }

    var body: some View {
        List {
            Section(connectionsText("watch_group")) {
                if connections.watchSetupState == .ready || connections.watchSetupState == .checking {
                    ConnectionProviderLabel(provider: "watch", subtitle: watchSubtitle(connections))
                        .listRowSeparator(.hidden)
                } else {
                    DisclosureGroup {
                        Text(watchSetupMessage(connections.watchSetupState))
                            .outboundTextStyle(.supporting).foregroundStyle(OutboundPalette.primaryText)
                            .accessibilityIdentifier("connections.watch.setup")
                    } label: {
                        ConnectionProviderLabel(provider: "watch", subtitle: watchSubtitle(connections))
                    }
                    .accessibilityIdentifier("connections.watch.disclosure")
                    .listRowSeparator(.hidden)
                }
            }
            Section(connectionsText("accounts")) {
                NavigationLink {
                    GarminSettingsView(startAuthorization: canConnect)
                        .onAppear { connections.focus("garmin"); track("garmin_opened") }
                        .modifier(ConnectionSheetDone(onDone: onDone))
                } label: {
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: OutboundSpacing.standard))
                        : AnyLayout(HStackLayout())
                    layout {
                        ConnectionProviderLabel(provider: "garmin", subtitle: garminSubtitle)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                        Text(canConnect ? connectionsText("connect") : connectionsText("manage"))
                            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("connections.garmin")
                .listRowSeparator(.hidden)
                if let status, status.connected, !status.needsDisconnectRetry {
                    GarminRunSyncStatus(status: status)
                        .listRowSeparator(.hidden)
                    if canExport {
                        DisclosureGroup(connectionsText("send")) {
                            NavigationLink(connectionsText("workouts")) {
                                ActiveTrainingPlanDetailsProjectionView(store: trainingPlanStore, accentColor: .accentColor, showsDismissButton: false)
                                    .onAppear { track("plan_opened") }
                                    .modifier(ConnectionSheetDone(onDone: onDone))
                            }
                            Button(action: openGarminRouteFinder) {
                                HStack {
                                    Text(connectionsText("routes"))
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .outboundTextStyle(.caption)
                                        .foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                                .outboundTapTarget()
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("connections.garmin.routes")
                            .disabled(routeSending != nil)
                        }
                        .listRowSeparator(.hidden)
                    }
                }
            }
            Section(String(localized: "connections.health_group", defaultValue: "Health")) {
                NavigationLink {
                    AppleHealthSettingsView().onAppear { track("health_opened") }
                        .modifier(ConnectionSheetDone(onDone: onDone))
                } label: {
                    Label(String(localized: "Apple Health"), systemImage: "heart")
                }
                .accessibilityIdentifier("connections.health")
                .listRowSeparator(.hidden)
            }
            Section(connectionsText("file")) {
                NavigationLink(connectionsText("activity_files")) {
                    ConnectionActivityFileImport().onAppear { track("activity_file_opened") }
                        .modifier(ConnectionSheetDone(onDone: onDone))
                }
                .accessibilityIdentifier("connections.activity_files")
                .listRowSeparator(.hidden)
                NavigationLink(connectionsText("route_files")) {
                    SavedRouteLibrary(entry: .connectionFiles).onAppear { track("route_file_opened") }
                        .modifier(ConnectionSheetDone(onDone: onDone))
                }
                .accessibilityIdentifier("connections.route_files")
                .listRowSeparator(.hidden)
            }
        }
        .modifier(ConnectionListSurface())
        .background { StableSheetPresentationHost(presenter: routePresenter).frame(width: 0, height: 0) }
        .overlay(alignment: .top) {
            if routeSending != nil {
                ProgressView(String(localized: "connections.flow.garmin_route_sending", defaultValue: "Sending route to Garmin…"))
                    .outboundTextStyle(.supporting)
                    .accessibilityIdentifier("connections.garmin.route_sending")
                    .padding(OutboundSpacing.standard)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, OutboundSpacing.compact)
                    .padding(.horizontal, OutboundSpacing.screen)
                    .allowsHitTesting(false)
            } else if let garminFeedback {
                RouteToast(message: garminFeedback, systemImage: "arrow.up.right.circle")
                    .padding(.horizontal, OutboundSpacing.screen)
                    .allowsHitTesting(false)
            }
        }
        .background {
            Color.clear
                .alert(routeToConfirm?.confirmationTitle ?? "", isPresented: Binding(
                    get: { routeToConfirm != nil }, set: { if !$0 { routeToConfirm = nil } }
                ), presenting: routeToConfirm) { export in
                    Button(connectionsText("send")) { sendGarminRoute(export) }
                    Button(String(localized: "Cancel"), role: .cancel) {}
                } message: { _ in
                    Text(GarminExportAction.courseConsentMessage)
                }
                .tint(OutboundPalette.primaryText)
        }
        .task(id: garminFeedback) {
            guard garminFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(10)); garminFeedback = nil }
            catch is CancellationError { }
            catch { ActivityDiagnosticLog.error(.lifecycle, "connections_garmin_toast error=\(ActivityDiagnosticLog.errorCategory(error))") }
        }
        .onChange(of: ActivityAccountBoundary.current) { _, _ in clearGarminRouteSelection() }
        .onChange(of: canExport) { _, enabled in
            if !enabled { clearGarminRouteSelection() }
        }
        .listRowSeparator(.hidden)
        .navigationTitle(connectionsText("title"))
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(OutboundPalette.primaryText)
        .toolbarBackground(Color(uiColor: .systemGroupedBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Done"), action: onDone).tint(OutboundPalette.primaryText)
            }
        }
        .task(id: authStore.user?.id) {
            connections.refreshWatch()
            await garmin.activate(accountID: authStore.user?.id)
            _ = await garmin.ensureFresh()
        }
    }

    private func openGarminRouteFinder() {
        guard canExport, routeDraft == nil, routeSending == nil else { return }
        let account = ActivityAccountBoundary.current
        let draft = CommunityRouteSelectionDraft(initialSelection: nil, presenter: routePresenter, usesLaunchPreferences: false)
        routeDraft = draft
        track("routes_opened")
        draft.openRouteSelection(activity: .running, distanceM: nil, preferences: preferences, store: routeStore,
                                 authStore: authStore, analytics: analytics, selectsForGarminExport: true, finderEntry: .garmin,
                                 onCancel: { [weak draft] in
            guard let draft, routeDraft === draft else { return }
            draft.cancel()
            routeDraft = nil
        }, onSelect: { [weak draft] route in
            guard let draft, routeDraft === draft, draft.belongsToCurrentPresentation else { return }
            draft.cancel()
            routeDraft = nil
            guard let route else { return }
            Task {
                let course = await Task.detached(priority: .userInitiated) {
                    route.source == .community ? nil : GarminInlineCourse(route: route, fallbackActivity: .running)
                }.value
                guard canExport, account == ActivityAccountBoundary.current else { return }
                guard route.source == .community || course != nil else {
                    garminFeedback = String(localized: "garmin.export.unsupported", defaultValue: "This item contains details Garmin export does not support yet. Nothing was sent.")
                    ActivityDiagnosticLog.error(.sync, "Garmin operation=course_prepare invalid_geometry_or_metadata")
                    return
                }
                garminFeedback = nil
                routeToConfirm = GarminCourseExport(route: route, course: course, account: account)
                track("route_selected")
            }
        })
    }

    private func clearGarminRouteSelection() {
        routeDraft?.cancel()
        routeDraft = nil
        routeToConfirm = nil
        routeSending = nil
        garminFeedback = nil
    }

    private func sendGarminRoute(_ export: GarminCourseExport) {
        guard canExport, routeSending == nil, export.account == ActivityAccountBoundary.current else { return }
        routeToConfirm = nil
        routeSending = export
        Task {
            let message = await GarminExportAction.send(kind: "course", sourceID: export.sourceID,
                                                        reverse: export.reverse, account: export.account, course: export.course, compactFailure: true)
            guard routeSending?.id == export.id else { return }
            routeSending = nil
            garminFeedback = message
            if let message { UIAccessibility.post(notification: .announcement, argument: message) }
        }
    }

    private var garminSubtitle: String {
        if garmin.awaitingAuthorization { return String(localized: "garmin.pending.title", defaultValue: "Finish connecting in your browser") }
        guard let status else {
            return garmin.hasError ? String(localized: "garmin.status_unknown", defaultValue: "Connection status unavailable")
                : String(localized: "garmin.loading", defaultValue: "Checking connection…")
        }
        if status.needsDisconnectRetry { return String(localized: "garmin.disconnect.pending.title", defaultValue: "Imports stopped · disconnect pending") }
        if !status.available { return String(localized: "garmin.unavailable.title", defaultValue: "Garmin is not available yet") }
        if status.connected { return connectionsText("linked") }
        return String(localized: "garmin.disconnected.title", defaultValue: "Not connected")
    }

    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("connections_toolbar"), .result: .string(result)])) }
    }
}

private struct GarminCourseExport: Identifiable {
    let id = UUID()
    let sourceID: String
    let course: GarminInlineCourse?
    let name: String
    let reverse: Bool
    let account: ActivityAccountContext

    init(route: PreparedRoute, course: GarminInlineCourse?, account: ActivityAccountContext) {
        sourceID = route.id
        self.course = course
        name = route.name
        reverse = route.direction == .reverse
        self.account = account
    }

    var confirmationTitle: String {
        String(localized: "connections.flow.garmin_route_confirm", defaultValue: "Send \(name) to Garmin Connect?")
    }
}

private struct GarminRunSyncStatus: View {
    @Environment(\.locale) private var locale
    let status: GarminConnectionStatus

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(status.activityImportEnabled
                 ? String(localized: "connections.flow.automatic", defaultValue: "Runs from Garmin sync automatically.")
                 : String(localized: "connections.flow.garmin_import_paused", defaultValue: "Garmin run sync is paused."))
                .outboundTextStyle(.body)
                .accessibilityIdentifier("connections.garmin_runs")
            if let lastImport = status.lastImportDate {
                let time = lastImport.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(locale))
                Text(String(localized: "connections.flow.garmin_last_synced", defaultValue: "Last synced: \(time)"))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("connections.garmin_last_synced")
            } else if status.activityImportEnabled {
                Text(String(localized: "connections.flow.waiting", defaultValue: "Waiting for your first Garmin run."))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ConnectionSheetDone: ViewModifier {
    let onDone: () -> Void
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Done"), action: onDone).tint(OutboundPalette.primaryText)
            }
        }
    }
}

/// Isolate the reusable import workflow from MainTabView's modal presenter.
private struct ConnectionActivityFileImport: View {
    @StateObject private var store = StravaImportStore()
    var body: some View {
        StravaImportView(embedded: true)
            .environmentObject(store)
            .onDisappear { store.reset() }
    }
}

// These sheets can sit above vivid map/hero content; keep list surfaces opaque.
private struct ConnectionListSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct ConnectionProviderLabel: View {
    let provider: String
    var subtitle: String? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            text
        } else {
            Label {
                text
            } icon: {
                ConnectionProviderIcon(provider: provider)
                    .foregroundStyle(OutboundPalette.primaryText)
            }
        }
    }

    private var text: some View {
        VStack(alignment: .leading) {
            Text(connectionTitle(provider))
                .outboundTextStyle(.body)
                .foregroundStyle(OutboundPalette.primaryText)
            Text(subtitle ?? connectionSubtitle(provider))
                .outboundTextStyle(.supporting)
                .foregroundStyle(OutboundPalette.secondaryText)
        }
    }
}

private func connectionTitle(_ provider: String) -> String {
    provider == "watch" ? String(localized: "record.setup.apple_watch", defaultValue: "Apple Watch") : String(localized: "garmin.title", defaultValue: "Garmin Connect")
}

private struct ConnectionProviderIcon: View {
    let provider: String
    var body: some View {
        if provider == "garmin" {
            Image("GarminConnect")
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: "applewatch")
        }
    }
}
private func connectionSubtitle(_ provider: String) -> String { connectionsText(provider == "watch" ? "watch_role" : "garmin_role") }
@MainActor
private func watchSubtitle(_ connections: ConnectionsStore) -> String {
    switch connections.watchSetupState {
    case .ready: return connectionsText("installed")
    case .appUnavailable: return connectionsText("watch_install_short")
    case .notPaired: return connectionsText("watch_pair_short")
    case .checking: return connectionsText("watch_checking_short")
    case .unavailable: return connectionsText("unavailable")
    }
}
private func watchSetupMessage(_ state: ConnectionsStore.WatchSetupState) -> String {
    switch state {
    case .checking: return connectionsText("watch_checking_short")
    case .unavailable: return connectionsText("watch_unavailable")
    case .notPaired: return connectionsText("watch_pair") + "\n\n" + connectionsText("watch_install")
    case .appUnavailable: return connectionsText("watch_install")
    case .ready: return ""
    }
}
private func connectionsText(_ key: String) -> String {
    switch key {
    case "title": String(localized: "connections.title", defaultValue: "Devices & Accounts")
    case "add": String(localized: "connections.add", defaultValue: "Add connection")
    case "watch_role": String(localized: "connections.watch.role", defaultValue: "Workout companion")
    case "garmin_role": String(localized: "connections.garmin.role", defaultValue: "Linked account · Activity sync")
    case "unavailable": String(localized: "connections.unavailable", defaultValue: "Unavailable")
    case "watch_install_short": String(localized: "connections.watch.install_short", defaultValue: "Check watch app")
    case "watch_pair_short": String(localized: "connections.watch.pair_short", defaultValue: "Pair with this iPhone")
    case "watch_checking_short": String(localized: "connections.watch.checking_short", defaultValue: "Checking watch setup…")
    case "watch_unavailable": String(localized: "connections.watch.unavailable_help", defaultValue: "Your watch setup couldn’t be checked. Keep your watch near this iPhone, then reopen this page.")
    case "watch_pair": String(localized: "connections.watch.pair", defaultValue: "Open the Watch app on this iPhone and follow the prompts to pair your Apple Watch.")
    case "watch_install": String(localized: "connections.watch.install", defaultValue: "If Plainstride is missing from your watch, open Watch → My Watch on this iPhone. Tap Apps if shown, then scroll to Available Apps and tap Install next to Plainstride. Open Plainstride on your watch.")
    case "watch_group": String(localized: "connections.flow.watch_group", defaultValue: "Devices")
    case "accounts": String(localized: "connections.flow.accounts", defaultValue: "Accounts")
    case "connect": String(localized: "connections.flow.connect", defaultValue: "Connect")
    case "manage": String(localized: "connections.flow.manage", defaultValue: "Manage")
    case "installed": String(localized: "connections.flow.installed", defaultValue: "App installed")
    case "linked": String(localized: "connections.flow.linked", defaultValue: "Linked")
    case "send": String(localized: "connections.flow.send", defaultValue: "Send to Garmin")
    case "workouts": String(localized: "connections.flow.workouts", defaultValue: "Planned workouts")
    case "routes": String(localized: "connections.flow.routes", defaultValue: "Routes")
    case "file": String(localized: "connections.flow.file", defaultValue: "Import a file")
    case "activity_files": String(localized: "connections.flow.activity_files", defaultValue: "Activities · Strava ZIP, GPX or TCX")
    case "route_files": String(localized: "connections.flow.route_files", defaultValue: "Routes · GPX or GeoJSON")
    default: ""
    }
}
