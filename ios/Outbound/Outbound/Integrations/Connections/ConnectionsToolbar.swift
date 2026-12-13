import SwiftUI

struct ConnectionsButton: View {
    @ObservedObject private var connections = ConnectionsStore.shared
    @ObservedObject private var garmin = GarminConnectionStore.shared
    @Environment(\.analyticsManager) private var analytics
    @EnvironmentObject private var authStore: AuthStore
    @State private var destination: ConnectionDestination?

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
            .presentationDetents([.medium, .large])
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
        destination = .root
        track("root_opened")
    }
    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("connections_toolbar"), .result: .string(result)])) }
    }
}

enum ConnectionDestination: String, Identifiable {
    case root, add, watch, garmin
    var id: String { rawValue }
}
struct ConnectionDestinationView: View {
    let destination: ConnectionDestination
    var providerSnapshot: [String]? = nil
    let onDone: () -> Void
    @ObservedObject private var connections = ConnectionsStore.shared
    @ObservedObject private var garmin = GarminConnectionStore.shared
    @EnvironmentObject private var authStore: AuthStore
    var body: some View {
        content
            .foregroundStyle(OutboundPalette.primaryText)
            .toolbarBackground(Color(uiColor: .systemGroupedBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done"), action: onDone)
                        .tint(OutboundPalette.primaryText)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch destination {
        case .root:
            List {
                if providerSnapshot?.contains("watch") ?? connections.isWatchPaired {
                    NavigationLink { ConnectionDestinationView(destination: .watch, onDone: onDone) } label: {
                        ConnectionProviderLabel(
                            provider: "watch",
                            subtitle: connections.isWatchWorkoutDisconnected ? connectionsText("unavailable") : connectionSubtitle("watch")
                        )
                    }
                    .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                }
                if providerSnapshot?.contains("garmin") ?? (garmin.status(accountID: authStore.user?.id)?.connected == true) {
                    NavigationLink { ConnectionDestinationView(destination: .garmin, onDone: onDone) } label: {
                        ConnectionProviderLabel(provider: "garmin")
                    }
                    .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                }
                NavigationLink { ConnectionDestinationView(destination: .add, onDone: onDone) } label: {
                    Label(connectionsText("add"), systemImage: "plus")
                        .foregroundStyle(OutboundPalette.primaryText)
                }
                .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
            }
            .modifier(ConnectionListSurface())
            .listRowSeparator(.hidden)
            .navigationTitle(connectionsText("title"))
            .navigationBarTitleDisplayMode(.inline)
        case .garmin: GarminSettingsView().onAppear { connections.focus("garmin") }
        case .watch: WatchConnectionDetails().onAppear { connections.focus("watch") }
        case .add:
            List {
                NavigationLink { ConnectionDestinationView(destination: .watch, onDone: onDone) } label: {
                    ConnectionProviderLabel(provider: "watch")
                }
                .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                NavigationLink { ConnectionDestinationView(destination: .garmin, onDone: onDone) } label: {
                    ConnectionProviderLabel(provider: "garmin")
                }
                .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
            }
            .modifier(ConnectionListSurface())
            .navigationTitle(connectionsText("add"))
            .navigationBarTitleDisplayMode(.inline)
        }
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

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(connectionTitle(provider))
                    .outboundTextStyle(.body)
                    .foregroundStyle(OutboundPalette.primaryText)
                Text(subtitle ?? connectionSubtitle(provider))
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(OutboundPalette.secondaryText)
            }
        } icon: {
            ConnectionProviderIcon(provider: provider)
                .foregroundStyle(OutboundPalette.primaryText)
        }
    }
}

private struct WatchConnectionDetails: View {
    @ObservedObject private var connections = ConnectionsStore.shared
    @AppStorage("watch.startWatchApp") private var useForWorkouts = true
    @Environment(\.analyticsManager) private var analytics
    var body: some View {
        List {
            Section {
                Label(connectionTitle("watch"), systemImage: "applewatch")
                Text(connections.isWatchPaired && connections.isWatchInstalled ? (connections.isWatchWorkoutDisconnected ? connectionsText("unavailable") : connectionsText("watch_ready")) : connectionsText("watch_setup"))
                    .foregroundStyle(.secondary)
                Text(connectionsText("watch_role")).font(.subheadline).foregroundStyle(.secondary)
            }
            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
            Section {
                Toggle(connectionsText("use_for_workouts"), isOn: $useForWorkouts)
                    .disabled(!connections.isWatchPaired || !connections.isWatchInstalled)
                    .accessibilityIdentifier("connections.watch.use_for_workouts")
                Text(connectionsText("future_workouts")).font(.subheadline).foregroundStyle(.secondary)
            }
            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
        }
        .modifier(ConnectionListSurface())
        .navigationTitle(connectionTitle("watch"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: useForWorkouts) { _, enabled in
            Task { await analytics?.track(.init(.activityConfigurationChanged, properties: [.changeType: .string("watch_app"), .selectionType: .string(enabled ? "enabled" : "disabled")])) }
        }
        .onAppear { connections.refreshWatch() }
    }
}
private func connectionTitle(_ provider: String) -> String {
    provider == "watch" ? String(localized: "record.setup.apple_watch", defaultValue: "Apple Watch") : String(localized: "garmin.title", defaultValue: "Garmin Connect")
}
private enum GarminConnectionIcon {
    static let size: CGFloat = 20
    // Keep the official app tile in original colors in the native menu as well as SwiftUI.
    static let menuImage: UIImage? = UIImage(named: "GarminConnect").map { source in
        UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            source.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
        }.withRenderingMode(.alwaysOriginal)
    }
}

private struct ConnectionProviderIcon: View {
    let provider: String
    var body: some View {
        if provider == "garmin" {
            Image("GarminConnect")
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .frame(width: GarminConnectionIcon.size, height: GarminConnectionIcon.size)
        } else {
            Image(systemName: "applewatch")
        }
    }
}
private func connectionSubtitle(_ provider: String) -> String { connectionsText(provider == "watch" ? "watch_role" : "garmin_role") }
private func connectionsText(_ key: String) -> String {
    switch key {
    case "title": String(localized: "connections.title", defaultValue: "Connections")
    case "add": String(localized: "connections.add", defaultValue: "Add connection")
    case "watch_role": String(localized: "connections.watch.role", defaultValue: "Workout companion")
    case "garmin_role": String(localized: "connections.garmin.role", defaultValue: "Linked account · Activity sync")
    case "unavailable": String(localized: "connections.unavailable", defaultValue: "Unavailable")
    case "watch_ready": String(localized: "connections.watch.ready", defaultValue: "Set up")
    case "watch_setup": String(localized: "connections.watch.setup", defaultValue: "Pair your Apple Watch with this iPhone and install Plainstride on the watch.")
    case "use_for_workouts": String(localized: "connections.use_for_workouts", defaultValue: "Use for workouts")
    case "future_workouts": String(localized: "connections.future_workouts", defaultValue: "Applies to future workouts started on iPhone. Your current workout stays unchanged.")
    default: ""
    }
}
