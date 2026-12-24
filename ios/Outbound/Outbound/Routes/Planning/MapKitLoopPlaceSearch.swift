import MapKit

@MainActor struct MapKitLoopPlaceSearch: LoopPlanningPlaceSearch {
    func search(_ query: String) async throws -> [LoopPlanningPlaceMatch] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let commaSeparatedQuery = query.split(whereSeparator: \.isWhitespace).joined(separator: ",")
        if GoogleMapsDirectionsParser.coordinate(in: query) != nil ||
            GoogleMapsDirectionsParser.coordinate(in: commaSeparatedQuery) != nil {
            return try await directMatches(query)
        }
        let completions: [MKLocalSearchCompletion]
        do {
            completions = try await MapKitPlaceCompleter().complete(query)
        } catch let error as MKError where error.code == .placemarkNotFound {
            completions = []
        }
        try Task.checkCancellation()

        let matches: [LoopPlanningPlaceMatch] = completions.compactMap { completion in
            let label = MatchLabel(name: completion.title, address: completion.subtitle)
            // Separate completions can refer to different places even when their labels match.
            guard !label.name.isEmpty else { return nil }
            return .init(name: label.name, address: label.address) {
                let items = try await execute(MKLocalSearch.Request(completion: completion))
                guard let coordinate = items.lazy.compactMap(Self.coordinate(of:)).first else {
                    throw MKError(.placemarkNotFound)
                }
                return .init(id: UUID(), name: label.name, coordinate: coordinate, address: label.address)
            }
        }
        if !matches.isEmpty { return matches }
        return try await directMatches(query)
    }

    private func directMatches(_ query: String) async throws -> [LoopPlanningPlaceMatch] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        do {
            let items = try await execute(request)
            let places = items.compactMap(Self.directMatch)
            return places.prefix(6).map(LoopPlanningPlaceMatch.init)
        } catch let error as MKError where error.code == .placemarkNotFound {
            try Task.checkCancellation()
            return []
        }
    }

    func parks(near: LoopPlanningCoordinate) async throws -> [LoopPlanningPlace] {
        let request = MKLocalSearch.Request()
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.park, .nationalPark])
        request.resultTypes = .pointOfInterest
        request.naturalLanguageQuery = "parks"
        request.region = .init(center: .init(latitude: near.latitude, longitude: near.longitude),
                               latitudinalMeters: 10_000, longitudinalMeters: 10_000)
        return try await execute(request).prefix(6).compactMap { item in
            let placemark = item.placemark
            guard let name = item.name ?? placemark.title, !name.isEmpty else { return nil }
            return .init(id: UUID(), name: name,
                         coordinate: .init(latitude: placemark.coordinate.latitude, longitude: placemark.coordinate.longitude),
                         address: placemark.title.flatMap { $0 == name ? nil : $0 })
        }
    }

    private struct MatchLabel {
        let name: String
        let address: String?

        init(name: String, address: String?) {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.name = name
            let address = address?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.address = address.flatMap { $0.isEmpty || $0 == name ? nil : $0 }
        }
    }

    private static func directMatch(_ item: MKMapItem) -> LoopPlanningPlace? {
        let placemark = item.placemark
        guard let rawName = item.name ?? placemark.title, let coordinate = coordinate(of: item) else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let street = [placemark.subThoroughfare, placemark.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let fields = [street, placemark.locality, placemark.administrativeArea, placemark.country]
        var seen = Set([name])
        let address = fields.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ", ")
        return .init(id: UUID(), name: name, coordinate: coordinate,
                     address: MatchLabel(name: name, address: address).address)
    }

    private static func coordinate(of item: MKMapItem) -> LoopPlanningCoordinate? {
        let coordinate: CLLocationCoordinate2D
        if #available(iOS 26, *) {
            coordinate = item.location.coordinate
        } else {
            coordinate = item.placemark.coordinate
        }
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        return .init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    private func execute(_ request: MKLocalSearch.Request) async throws -> [MKMapItem] {
        try Task.checkCancellation()
        let search = MKLocalSearch(request: request)
        let response = try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            search.cancel()
        }
        try Task.checkCancellation()
        return response.mapItems
    }
}

/// Each query owns a completer so an older delegate callback cannot settle a newer request.
@MainActor private final class MapKitPlaceCompleter: NSObject, MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    private var pending: CheckedContinuation<[MKLocalSearchCompletion], Error>?

    func complete(_ query: String) async throws -> [MKLocalSearchCompletion] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                pending = continuation
                completer.delegate = self
                completer.resultTypes = [.address, .pointOfInterest, .physicalFeature]
                completer.queryFragment = query
            }
        } onCancel: {
            Task { @MainActor in finish(.failure(CancellationError())) }
        }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        Task { @MainActor in finish(.success(completer.results)) }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in finish(.failure(error)) }
    }

    private func finish(_ result: Result<[MKLocalSearchCompletion], Error>) {
        guard let pending else { return }
        self.pending = nil
        completer.delegate = nil
        completer.cancel()
        pending.resume(with: result)
    }
}
