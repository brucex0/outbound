import SwiftUI

private struct ConnectionsToolbarEnabledKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var connectionsToolbarEnabled: Bool {
        get { self[ConnectionsToolbarEnabledKey.self] }
        set { self[ConnectionsToolbarEnabledKey.self] = newValue }
    }
}
extension View {
    func connectionsToolbar(isEnabled: Bool = true) -> some View { modifier(ConnectionsToolbarModifier(isEnabled: isEnabled)) }
}
private struct ConnectionsToolbarModifier: ViewModifier {
    let isEnabled: Bool
    @Environment(\.connectionsToolbarEnabled) private var enabled
    func body(content: Content) -> some View {
        content.toolbar {
            if enabled && isEnabled {
                ToolbarItem(placement: .topBarTrailing) { ConnectionsButton() }
            }
        }
    }
}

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
    private var items: [StableLaunchMenuItem] {
        providers.map { provider in
            .init(id: provider, title: connectionTitle(provider), symbol: provider == "watch" ? "applewatch" : "", image: provider == "garmin" ? GarminConnectionIcon.menuImage : nil,
                  selected: provider == focused, subtitle: provider == "watch" && connections.isWatchWorkoutDisconnected ? connectionsText("unavailable") : connectionSubtitle(provider), showsSubtitle: true)
        } + [.init(id: "add", title: connectionsText("add"), symbol: "plus")]
    }
    var body: some View {
        Group {
            if providers.count > 1 {
                StableActionMenu(accessibilityLabel: connectionsText("title"), accessibilityValue: connectionTitle(focused ?? ""),
                    accessibilityIdentifier: "connections.toolbar", onOpen: { track("menu_opened") }, preservesItemOrder: true,
                    items: items, onAction: open) { glyph }
            } else {
                Button { open(focused ?? "add") } label: { glyph }
                    .accessibilityLabel(providers.isEmpty ? connectionsText("add") : connectionTitle(focused ?? ""))
                    .accessibilityValue(focused.map(connectionTitle) ?? connectionsText("add"))
                    .accessibilityIdentifier("connections.toolbar")
            }
        }
        .sheet(item: $destination) { target in
            NavigationStack {
                ConnectionDestinationView(destination: target)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(localized: "Done")) { destination = nil }
                        }
                    }
            }
            .environment(\.connectionsToolbarEnabled, false)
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
            if providers.count > 1 { Image(systemName: "chevron.down").font(.caption2.weight(.semibold)) }
        }
        .font(.body.weight(.semibold))
        .outboundTapTarget()
    }
    private func open(_ provider: String) {
        connections.activate(accountID: authStore.user?.id)
        if providers.contains(provider) { connections.focus(provider) }
        destination = ConnectionDestination(rawValue: provider) ?? .add
        track(provider == "add" ? "add_opened" : "\(provider)_opened")
    }
    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("connections_toolbar"), .result: .string(result)])) }
    }
}

enum ConnectionDestination: String, Identifiable {
    case add, watch, garmin
    var id: String { rawValue }
}
struct ConnectionDestinationView: View {
    let destination: ConnectionDestination
    var body: some View {
        switch destination {
        case .garmin: GarminSettingsView()
        case .watch: WatchConnectionDetails()
        case .add:
            List {
                NavigationLink { WatchConnectionDetails() } label: {
                    Label { VStack(alignment: .leading) { Text(connectionTitle("watch")); Text(connectionSubtitle("watch")).font(.subheadline).foregroundStyle(.secondary) } } icon: { ConnectionProviderIcon(provider: "watch") }
                }
                NavigationLink { GarminSettingsView() } label: {
                    Label { VStack(alignment: .leading) { Text(connectionTitle("garmin")); Text(connectionSubtitle("garmin")).font(.subheadline).foregroundStyle(.secondary) } } icon: { ConnectionProviderIcon(provider: "garmin") }
                }
            }
            .navigationTitle(connectionsText("add"))
            .navigationBarTitleDisplayMode(.inline)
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
            Section {
                Toggle(connectionsText("use_for_workouts"), isOn: $useForWorkouts)
                    .disabled(!connections.isWatchPaired || !connections.isWatchInstalled)
                    .accessibilityIdentifier("connections.watch.use_for_workouts")
                Text(connectionsText("future_workouts")).font(.subheadline).foregroundStyle(.secondary)
            }
            NavigationLink { ConnectionDestinationView(destination: .add) } label: { Label(connectionsText("add"), systemImage: "plus") }
        }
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
