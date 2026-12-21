import MapKit
import SwiftUI

/// Global place lookup for the Find list. It does not use the planner's start or GPS.
struct RouteFindDestinationPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var placeSearchFocused: Bool
    @State private var retryCount = 0
    @State private var response: (Search, SearchOutcome)?

    let destination: LoopPlanningPlace?
    let onSelect: (LoopPlanningPlace) -> Void
    let onShowOnMap: ((LoopPlanningPlace) -> Void)?

    private struct Search: Equatable {
        let query: String
        let retry: Int
    }

    private enum SearchOutcome {
        case places([LoopPlanningPlace])
        case failed
    }

    private var search: Search {
        .init(query: query.trimmingCharacters(in: .whitespacesAndNewlines), retry: retryCount)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: OutboundSpacing.compact) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                        TextField(String(localized: "route.find.near_prompt", defaultValue: "City, hotel, or address"), text: $query)
                            .textFieldStyle(.plain)
                            .focused($placeSearchFocused)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("route.find.near.search")
                    }
                }
                if search.query.isEmpty {
                    if let destination, let onShowOnMap {
                        Section {
                            Button { onShowOnMap(destination) } label: {
                                Label(String(localized: "route.find.near_show_map", defaultValue: "Show on map"), systemImage: "map")
                                    .frame(maxWidth: .infinity, alignment: .leading).outboundTapTarget()
                            }
                        }
                    }
                } else {
                    Section { searchResults }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .outboundDismissKeyboardOnOutsideTap { placeSearchFocused = false }
            .navigationTitle(String(localized: "route.find.near_title", defaultValue: "Search near"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
        }
        .task(id: search) { await loadPlaces(for: search) }
    }

    @ViewBuilder private var searchResults: some View {
        if let (completed, result) = response, completed == search {
            switch result {
            case .places(let places) where !places.isEmpty:
                ForEach(places) { place in
                    Button { onSelect(place) } label: {
                        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                            Text(place.name)
                            if let address = place.address {
                                Text(address).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).outboundTapTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("route.find.near.place")
                    .listRowSeparator(.hidden)
                }
            case .places:
                Text(String(localized: "route.find.near_no_places", defaultValue: "No matching places. Try a city or street address."))
                    .foregroundStyle(.secondary)
            case .failed:
                Text(String(localized: "route.find.places_failed", defaultValue: "Places couldn’t be loaded. Try searching again."))
                    .foregroundStyle(.secondary)
                Button(String(localized: "Retry")) { retryCount += 1 }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func loadPlaces(for search: Search) async {
        guard !search.query.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(250))
            let places = try await places(matching: search.query)
            try Task.checkCancellation()
            response = (search, .places(places))
        } catch let error as MKError where error.code == .placemarkNotFound {
            if !Task.isCancelled { response = (search, .places([])) }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            response = (search, .failed)
            ActivityDiagnosticLog.error(.sync, "route_find_places_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
    }

    private func places(matching text: String) async throws -> [LoopPlanningPlace] {
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestRouteFindNearPlaces") {
            let fixtures: [LoopPlanningPlace] = [
                .init(id: UUID(), name: "Long Beach", coordinate: .init(latitude: 46.3523, longitude: -124.0549),
                      address: "Washington"),
                .init(id: UUID(), name: "Bend", coordinate: .init(latitude: 44.0582, longitude: -121.3153),
                      address: "Oregon"),
            ]
            return fixtures.filter { $0.name.localizedStandardContains(text) }
        }
#endif
        return try await MapKitLoopPlaceSearch().search(text, near: nil)
    }
}
