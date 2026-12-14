import SwiftUI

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
        HStack(spacing: 2) {
            ConnectionProviderIcon(provider: focused ?? "watch")
                .overlay(alignment: .topTrailing) {
                    if providers.isEmpty {
                        Image(systemName: "plus.circle.fill").font(.caption2)
                            .background(.background, in: Circle()).offset(x: 7, y: -5)
                    }
                }
        }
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
    @Environment(\.analyticsManager) private var analytics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var status: GarminConnectionStatus? { garmin.status(accountID: authStore.user?.id) }
    private var canConnect: Bool {
        status?.available == true && status?.connected != true && status?.needsDisconnectRetry != true && !garmin.isBusy && !garmin.awaitingAuthorization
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
                            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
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
                if let status, status.connected {
                    GarminRunImportDisclosure(status: status) {
                        track("garmin_import_help_opened")
                    }
                    .id(authStore.user?.id)
                    if status.exportEnabled == true && !status.needsDisconnectRetry {
                        DisclosureGroup(connectionsText("send")) {
                            NavigationLink(connectionsText("workouts")) {
                                ActiveTrainingPlanDetailsProjectionView(store: trainingPlanStore, accentColor: .accentColor, showsDismissButton: false)
                                    .onAppear { track("plan_opened") }
                                    .modifier(ConnectionSheetDone(onDone: onDone))
                            }
                            NavigationLink(connectionsText("routes")) {
                                CommunityRouteLibraryView(mode: .mine).onAppear { track("routes_opened") }
                                    .modifier(ConnectionSheetDone(onDone: onDone))
                            }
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
                    CommunityRouteLibraryView(mode: .mine).onAppear { track("route_file_opened") }
                        .modifier(ConnectionSheetDone(onDone: onDone))
                }
                .accessibilityIdentifier("connections.route_files")
                .listRowSeparator(.hidden)
            }
        }
        .modifier(ConnectionListSurface())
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

private struct GarminRunImportDisclosure: View {
    let status: GarminConnectionStatus
    let onExpand: () -> Void
    @State private var isExpanded = false

    var body: some View {
        let lastImport = status.lastImportDate
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text(importHelp)
                    .outboundTextStyle(.supporting)
                    .accessibilityIdentifier("connections.garmin_runs.help")
                if let lastImport {
                    LabeledContent(String(localized: "garmin.last_import", defaultValue: "Last import")) {
                        Text(lastImport, format: .dateTime.month(.abbreviated).day().hour().minute())
                            .foregroundStyle(OutboundPalette.primaryText)
                    }
                    .outboundTextStyle(.caption)
                }
            }
            .foregroundStyle(OutboundPalette.primaryText)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(connectionsText("garmin_runs")).outboundTextStyle(.body)
                Text(importSubtitle(lastImport: lastImport))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("connections.garmin_runs")
        .listRowSeparator(.hidden)
        .onChange(of: isExpanded) { _, expanded in
            if expanded { onExpand() }
        }
    }

    private func importSubtitle(lastImport: Date?) -> String {
        if status.needsDisconnectRetry {
            return String(localized: "garmin.disconnect.pending.title", defaultValue: "Imports stopped · disconnect pending")
        }
        if !status.activityImportEnabled {
            return String(localized: "garmin.paused.title", defaultValue: "Connected · import paused")
        }
        return connectionsText(lastImport == nil ? "waiting" : "automatic")
    }

    private var importHelp: String {
        if status.needsDisconnectRetry {
            return String(localized: "connections.flow.garmin_import_disconnect_help", defaultValue: "Open Garmin Connect settings above to finish disconnecting.")
        }
        if !status.activityImportEnabled {
            return String(localized: "garmin.paused.body", defaultValue: "Your account is linked, but activity import is not currently enabled. Please try again later.")
        }
        return String(localized: "connections.flow.garmin_import_help", defaultValue: "Sync your device with Garmin Connect. New runs can take a few minutes to appear in My Activities. Connecting Garmin doesn’t import your past runs.")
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
    case .notPaired: return connectionsText("watch_pair")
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
    case "watch_pair": String(localized: "connections.watch.pair", defaultValue: "Open the Watch app on this iPhone to pair your Apple Watch. Then install Plainstride on the watch.")
    case "watch_install": String(localized: "connections.watch.install", defaultValue: "Open Plainstride on your watch. If it’s missing, open Watch on this iPhone → My Watch → Available Apps to install it.")
    case "watch_group": String(localized: "connections.flow.watch_group", defaultValue: "Devices")
    case "accounts": String(localized: "connections.flow.accounts", defaultValue: "Accounts")
    case "connect": String(localized: "connections.flow.connect", defaultValue: "Connect")
    case "manage": String(localized: "connections.flow.manage", defaultValue: "Manage")
    case "installed": String(localized: "connections.flow.installed", defaultValue: "App installed")
    case "linked": String(localized: "connections.flow.linked", defaultValue: "Linked")
    case "garmin_runs": String(localized: "connections.flow.garmin_runs", defaultValue: "Runs from Garmin")
    case "waiting": String(localized: "connections.flow.waiting", defaultValue: "Automatic · Waiting for your first run")
    case "automatic": String(localized: "connections.flow.automatic", defaultValue: "New runs import automatically")
    case "send": String(localized: "connections.flow.send", defaultValue: "Send to Garmin")
    case "workouts": String(localized: "connections.flow.workouts", defaultValue: "Planned workouts")
    case "routes": String(localized: "connections.flow.routes", defaultValue: "Saved routes")
    case "file": String(localized: "connections.flow.file", defaultValue: "Import a file")
    case "activity_files": String(localized: "connections.flow.activity_files", defaultValue: "Activities · Strava ZIP, GPX or TCX")
    case "route_files": String(localized: "connections.flow.route_files", defaultValue: "Routes · GPX or GeoJSON")
    default: ""
    }
}
