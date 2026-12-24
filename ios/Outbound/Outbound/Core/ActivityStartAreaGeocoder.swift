import CoreLocation
import Foundation

/// Shared by the visible history and detail screens. The only input is a saved start fix.
@MainActor
final class ActivityStartAreaGeocoder {
    enum Result {
        case area(ActivityStartArea)
        case noArea
        case skipped
        case deferred
    }

    private let clock = ContinuousClock()
    private var isResolving = false
    private var nextLookup: ContinuousClock.Instant?
    private var resumeAfterFailure: ContinuousClock.Instant?

    func resolve(_ coordinate: ActivityStartCoordinate, account: ActivityAccountContext,
                 shouldLookup: () -> Bool) async throws -> Result {
        while isResolving { try await Task.sleep(for: .milliseconds(150)) }
        guard resumeAfterFailure.map({ clock.now >= $0 }) ?? true else { return .deferred }
        isResolving = true
        defer { isResolving = false }
        if let nextLookup { try await clock.sleep(until: nextLookup) }
        try ActivityAccountBoundary.validate(account)
        try Task.checkCancellation()
        guard shouldLookup() else { return .skipped }
        nextLookup = clock.now.advanced(by: .seconds(3))
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        do {
            let placemarks = try await withTaskCancellationHandler {
                try await geocoder.reverseGeocodeLocation(location)
            } onCancel: {
                Task { @MainActor in geocoder.cancelGeocode() }
            }
            try Task.checkCancellation()
            try ActivityAccountBoundary.validate(account)
            guard let place = placemarks.first else { return .noArea }
            let area = ActivityStartArea(city: place.locality, region: place.administrativeArea,
                                        country: place.country, countryCode: place.isoCountryCode, origin: .inferred)
            return area.displayName == nil ? .noArea : .area(area)
        } catch {
            try Task.checkCancellation()
            try ActivityAccountBoundary.validate(account)
            let code = (error as? CLError)?.code
            if code == .geocodeCanceled { throw CancellationError() }
            if code == .geocodeFoundNoResult { return .noArea }
            resumeAfterFailure = clock.now.advanced(by: .seconds(60))
            let category = code.map { "core_location_\($0.rawValue)" } ?? ActivityDiagnosticLog.errorCategory(error)
            ActivityDiagnosticLog.error(.lifecycle, "Activity start area lookup failed error=\(category)")
            return .deferred
        }
    }
}
