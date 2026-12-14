import CoreLocation
import SwiftUI

struct PublicRoutesView: View {
    @Environment(\.routeSelectionContext) private var selectionContext
    @ObservedObject var session: PublicRoutesSession
    let location: CLLocation?
    let activity: ActivityType
    let onUse: (PreparedRoute) -> Void
    @EnvironmentObject private var preferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @State private var preview: PublicRoute?
    @State private var retry = 0

    var body: some View {
        List {
            Section {
                Text(String(localized: "route.public.help", defaultValue: "Explore named trails nearby. Your workout goal stays the same."))
                    .outboundTextStyle(.supporting).foregroundStyle(.secondary)
            }
            if !session.enabled {
                Text(String(localized: "route.public.unavailable", defaultValue: "Public routes are unavailable here right now."))
            } else if location == nil {
                Text(String(localized: "route.public.location", defaultValue: "Location is unavailable. Go back to Nearby and try finding your location again."))
            } else {
                switch session.state {
                case .idle, .loading:
                    ProgressView(String(localized: "route.public.loading", defaultValue: "Finding public routes…"))
                case .content(let routes):
                    ForEach(routes) { item in
                        let route = item.route
                        Button { preview = item; track("previewed") } label: {
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                Text(route.name).outboundTextStyle(.sectionHeading).foregroundStyle(.primary)
                                Text(preferences.unitSystem.distanceString(meters: item.distanceM, fractionDigits: 1))
                                    .outboundTextStyle(.supporting).foregroundStyle(.primary)
                                if let source = route.attribution { Text(source).outboundTextStyle(.caption).foregroundStyle(.secondary) }
                            }.frame(maxWidth: .infinity, alignment: .leading).outboundTapTarget()
                        }.buttonStyle(.plain)
                    }
                case .empty:
                    Text(String(localized: "route.public.empty", defaultValue: "No public routes found nearby."))
                case .unavailable:
                    Text(String(localized: "route.public.unavailable", defaultValue: "Public routes are unavailable here right now."))
                case .failed:
                    Text(String(localized: "route.public.failed", defaultValue: "Public routes could not be loaded."))
                    Button(String(localized: "Try again")) { retry += 1 }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                }
            }
        }
        .navigationTitle(String(localized: "route.public.title", defaultValue: "Public routes"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: retry) {
            guard let location else { return }
            await session.load(start: .init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude), activity: activity)
            guard !Task.isCancelled, session.enabled else { return }
            switch session.state {
            case .content: track("loaded")
            case .empty: track("empty")
            case .unavailable: track("unavailable")
            case .failed: track("failed")
            default: break
            }
        }
        .onAppear { track("opened") }
        .navigationDestination(item: $preview) { item in
            let route = item.route
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.section) {
                    RoutePreviewMap(points: route.points, showsEndpoints: true)
                        .frame(height: 280).clipShape(RoundedRectangle(cornerRadius: OutboundRadius.card))
                    Text(route.name).outboundTextStyle(.title)
                    Text(preferences.unitSystem.distanceString(meters: item.distanceM, fractionDigits: 1))
                        .outboundTextStyle(.supporting)
                    if let source = route.attribution { Text(source).outboundTextStyle(.caption).foregroundStyle(.secondary) }
                    if !selectionContext.selectsForGarminExport {
                        Text(String(localized: "route.public.preview_help", defaultValue: "Follow the trail from its mapped start. Your workout goal stays the same."))
                            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    }
                    RouteSelectionAction(isCourse: false, action: {
                        guard session.enabled else { return }
                        track("selected")
                        onUse(route)
                    }) {
                        Text(selectionContext.garminActionTitle(isCourse: false)
                             ?? String(localized: "route.public.use", defaultValue: "Use this route")).outboundTapTarget()
                    }.buttonStyle(OutboundButtonStyle(.primary)).disabled(!session.enabled)
                }.padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "route.import.preview.title", defaultValue: "Preview Route"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
    private func track(_ result: String) {
        guard session.enabled else { return }
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("public_routes"), .result: .string(result)])) }
    }
}
