import SwiftUI

/// Global place lookup for the Find list. It does not use the planner's start or GPS.
struct RouteFindDestinationPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var placeSearchFocused: Bool
    @State private var retryCount = 0
    @State private var response: (Search, SearchOutcome)?
    @State private var selectionTask: Task<Void, Never>?
    @State private var selection = SelectionState.idle

    let destination: LoopPlanningPlace?
    let onSelect: (LoopPlanningPlace) -> Void
    let onShowOnMap: ((LoopPlanningPlace) -> Void)?

    private struct Search: Equatable {
        let query: String
        let retry: Int
    }

    private enum SearchOutcome {
        case places([LoopPlanningPlaceMatch])
        case failed
    }

    private enum SelectionState: Equatable {
        case idle, resolving(UUID), failed(UUID)

        var isResolving: Bool {
            if case .resolving = self { return true }
            return false
        }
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
                    Button(String(localized: "Cancel")) {
                        cancelSelection()
                        dismiss()
                    }
                }
            }
        }
        .task(id: search) { await loadPlaces(for: search) }
        .onChange(of: search) { _, _ in
            response = nil
            cancelSelection()
        }
        .onDisappear { cancelSelection() }
    }

    @ViewBuilder private var searchResults: some View {
        if let (completed, result) = response, completed == search {
            switch result {
            case .places(let places) where !places.isEmpty:
                ForEach(places) { place in
                    Button { selectPlace(place, from: completed) } label: {
                        RoutePlaceSearchResultLabel(
                            name: place.name,
                            address: place.address,
                            isResolving: selection == .resolving(place.id),
                            selectionFailed: selection == .failed(place.id)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(selection.isResolving)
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
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            response = (search, .failed)
            ActivityDiagnosticLog.error(.sync, "route_find_places_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
    }

    private func selectPlace(_ match: LoopPlanningPlaceMatch, from completed: Search) {
        guard !selection.isResolving, search == completed else { return }
        selection = .resolving(match.id)
        selectionTask = Task {
            do {
                let place = try await match.resolve()
                guard !Task.isCancelled, search == completed else { return }
                selection = .idle
                selectionTask = nil
                onSelect(place)
            } catch {
                guard !Task.isCancelled, search == completed, !(error is CancellationError) else { return }
                selection = .failed(match.id)
                selectionTask = nil
                ActivityDiagnosticLog.error(.sync, "route_find_place_resolution_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }

    private func cancelSelection() {
        selectionTask?.cancel()
        selectionTask = nil
        selection = .idle
    }

    private func places(matching text: String) async throws -> [LoopPlanningPlaceMatch] {
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestRouteFindNearPlaces") {
            let fixtures: [LoopPlanningPlace] = [
                .init(id: UUID(), name: "Long Beach", coordinate: .init(latitude: 33.7701, longitude: -118.1937),
                      address: "California, United States"),
                .init(id: UUID(), name: "Long Beach", coordinate: .init(latitude: 46.3523, longitude: -124.0549),
                      address: "Washington, United States"),
                .init(id: UUID(), name: "Bend", coordinate: .init(latitude: 44.0582, longitude: -121.3153),
                      address: "Oregon, United States"),
            ]
            return fixtures.filter { $0.name.localizedStandardContains(text) }.map(LoopPlanningPlaceMatch.init)
        }
#endif
        return try await MapKitLoopPlaceSearch().search(text)
    }
}

struct RoutePlaceSearchResultLabel: View {
    let name: String
    let address: String?
    let isResolving: Bool
    let selectionFailed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(name)
            if let address {
                Text(address).outboundTextStyle(.supporting).foregroundStyle(.secondary)
            }
            if isResolving {
                ProgressView(String(localized: "route.place.resolving", defaultValue: "Loading place…"))
                    .outboundTextStyle(.supporting)
            } else if selectionFailed {
                Text(String(localized: "route.place.selection_failed", defaultValue: "This place couldn’t be loaded. Try selecting it again."))
                    .outboundTextStyle(.supporting).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .outboundTapTarget()
    }
}
