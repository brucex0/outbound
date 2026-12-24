import CoreLocation
import Foundation

/// Private metadata stored beside the activity, outside its upload and share representations.
nonisolated struct ActivityStartArea: Codable, Equatable, Sendable {
    enum Origin: String, Codable, Sendable { case inferred, manual, cleared }

    let city: String?
    let region: String?
    let country: String?
    let countryCode: String?
    let origin: Origin
    let modifiedAt: Date

    init(city: String? = nil, region: String? = nil, country: String? = nil,
         countryCode: String? = nil, origin: Origin, modifiedAt: Date = .now) {
        self.city = Self.cleaned(city)
        self.region = Self.cleaned(region)
        self.country = Self.cleaned(country)
        self.countryCode = Self.cleaned(countryCode)?.uppercased()
        self.origin = origin
        self.modifiedAt = modifiedAt
    }

    var displayName: String? {
        guard origin != .cleared else { return nil }
        let parts = [city, region, country ?? countryCode].compactMap { $0 }
        var seen: Set<String> = []
        let unique = parts.filter { seen.insert(ActivityJournalEntry.tagID($0)).inserted }
        return unique.isEmpty ? nil : unique.joined(separator: ", ")
    }

    func matches(_ query: String) -> Bool {
        guard origin != .cleared else { return false }
        return [city, region, country, countryCode.flatMap { Locale.current.localizedString(forRegionCode: $0) }]
            .compactMap { $0 }.contains { $0.localizedStandardContains(query) }
            || countryCode?.caseInsensitiveCompare(query) == .orderedSame
    }

    static func preferred(_ target: Self?, _ source: Self?) -> Self? {
        guard let target else { return source }
        guard let source else { return target }
        if target.origin == .inferred { return source.origin == .inferred ? target : source }
        if source.origin == .inferred { return target }
        return source.modifiedAt > target.modifiedAt ? source : target
    }

    static func cleaned(_ input: String?) -> String? {
        let value = input?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
        return value.isEmpty ? nil : value
    }
}

nonisolated struct ActivityStartAreaEdit: Sendable {
    let baseline: ActivityStartArea?
    let value: ActivityStartArea

    func checkedValue(current: ActivityStartArea?) throws -> ActivityStartArea {
        if let current, current != baseline, current.origin != .inferred, current != value {
            throw ActivityStartAreaConflict.changed(current)
        }
        return value
    }
}

nonisolated enum ActivityStartAreaConflict: Error {
    case changed(ActivityStartArea)
}

nonisolated struct ActivityStartCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    init?(_ coordinate: CLLocationCoordinate2D) {
        guard CLLocationCoordinate2DIsValid(coordinate),
              coordinate.latitude != 0 || coordinate.longitude != 0 else { return nil }
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    func matchesStoredPosition(_ other: Self) -> Bool {
        // The route sidecar rounds each coordinate to a millionth of a degree.
        abs(latitude - other.latitude) <= 0.000001 && abs(longitude - other.longitude) <= 0.000001
    }
}

extension SavedActivity {
    nonisolated var startAreaCoordinate: ActivityStartCoordinate? {
        if indoor?.isIndoor == true {
            guard let location = indoor?.workoutLocation,
                  (0...150).contains(location.horizontalAccuracy) else { return nil }
            return ActivityStartCoordinate(location.coordinate)
        }
        return routePoints.lazy.compactMap { ActivityStartCoordinate($0.coordinate) }.first
    }
}

/// Keeps the editor's text stable through inference and conflict review.
nonisolated struct ActivityStartAreaDraft: Equatable {
    var city: String
    var region: String
    var country: String
    private(set) var baseline: ActivityStartArea?
    private let initialCountryText: String?
    private let initialCountryCode: String?

    init(_ baseline: ActivityStartArea?) {
        self.baseline = baseline
        city = baseline?.city ?? ""
        region = baseline?.region ?? ""
        initialCountryText = baseline?.country ?? baseline?.countryCode
        initialCountryCode = baseline?.countryCode
        country = initialCountryText ?? ""
    }

    private var baselineCountryText: String? { baseline?.country ?? baseline?.countryCode }

    mutating func rebase(onto latest: ActivityStartArea) {
        baseline = latest
    }

    var hasChanges: Bool {
        ActivityStartArea.cleaned(city) != baseline?.city || ActivityStartArea.cleaned(region) != baseline?.region
            || ActivityStartArea.cleaned(country) != baselineCountryText
    }

    var hasText: Bool { [city, region, country].contains { ActivityStartArea.cleaned($0) != nil } }

    mutating func clear() {
        city = ""
        region = ""
        country = ""
    }

    func edit() -> ActivityStartAreaEdit? {
        guard hasChanges else { return nil }
        let city = ActivityStartArea.cleaned(city)
        let region = ActivityStartArea.cleaned(region)
        let country = ActivityStartArea.cleaned(country)
        guard city != nil || region != nil || country != nil else {
            return .init(baseline: baseline, value: .init(origin: .cleared))
        }
        let code: String?
        if country == baselineCountryText {
            code = baseline?.countryCode
        } else if country == initialCountryText {
            // A retained saved label can be in a different language from the current locale.
            code = initialCountryCode
        } else {
            code = country.flatMap(Self.countryCode)
        }
        let name = country?.uppercased() == code ? code.flatMap { Locale.current.localizedString(forRegionCode: $0) } ?? country : country
        return .init(baseline: baseline, value: .init(city: city, region: region, country: name, countryCode: code, origin: .manual))
    }

    private static func countryCode(for name: String) -> String? {
        let locales = [Locale.current, Locale(identifier: "en")]
        return Locale.Region.isoRegions.first { region in
            region.identifier.caseInsensitiveCompare(name) == .orderedSame || locales.contains { locale in
                locale.localizedString(forRegionCode: region.identifier).map {
                    $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) == .orderedSame
                } == true
            }
        }?.identifier
    }
}
