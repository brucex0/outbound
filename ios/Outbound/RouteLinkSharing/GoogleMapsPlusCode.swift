import Foundation

/// Open Location Code uses pairs of base-20 digits, followed by 5-by-4 grid digits.
nonisolated struct GoogleMapsPlusCode: Equatable {
    private static let alphabet = Array("23456789CFGHJMPQRVWX")
    private static let separatorPosition = 8
    private let code: String

    init?(_ input: String) {
        let code = input.uppercased()
        let parts = code.split(separator: "+", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let prefix = parts[0], suffix = parts[1]
        guard prefix.count <= Self.separatorPosition, prefix.count.isMultiple(of: 2),
              suffix.count <= 7, suffix.count != 1,
              suffix.allSatisfy(Self.alphabet.contains) else { return nil }

        if let padding = prefix.firstIndex(of: "0") {
            let digits = prefix[..<padding]
            guard prefix.count == Self.separatorPosition, suffix.isEmpty,
                  digits.count >= 2, digits.count.isMultiple(of: 2),
                  digits.allSatisfy(Self.alphabet.contains),
                  prefix[padding...].allSatisfy({ $0 == "0" }) else { return nil }
        } else {
            guard prefix.allSatisfy(Self.alphabet.contains),
                  suffix.count >= 2 else { return nil }
        }

        if prefix.count == Self.separatorPosition {
            let first = Array(prefix.prefix(2))
            guard let latitude = Self.alphabet.firstIndex(of: first[0]), latitude < 9,
                  let longitude = Self.alphabet.firstIndex(of: first[1]), longitude < 18 else { return nil }
        }
        self.code = code
    }

    var isShort: Bool { code.firstIndex(of: "+").map { code.distance(from: code.startIndex, to: $0) < Self.separatorPosition } == true }

    func coordinate(near reference: RouteCoordinate? = nil) -> RouteCoordinate? {
        guard isShort else { return Self.center(of: code) }
        guard let reference, (-90...90).contains(reference.latitude),
              (-180...180).contains(reference.longitude) else { return nil }
        let shortLength = code.prefix(while: { $0 != "+" }).count
        let missing = Self.separatorPosition - shortLength
        let referencePrefix = Self.prefix(for: reference, length: missing)
        let center = Self.center(of: referencePrefix + code)
        let resolution = pow(20.0, Double(2 - missing / 2))
        var latitude = center.latitude
        var longitude = center.longitude
        if latitude - reference.latitude > resolution / 2, latitude - resolution >= -90 {
            latitude -= resolution
        } else if reference.latitude - latitude > resolution / 2, latitude + resolution <= 90 {
            latitude += resolution
        }
        let longitudeDelta = Self.normalizedLongitude(longitude - reference.longitude)
        if longitudeDelta > resolution / 2 {
            longitude -= resolution
        } else if longitudeDelta < -resolution / 2 {
            longitude += resolution
        }
        return RouteCoordinate(latitude: latitude, longitude: Self.normalizedLongitude(longitude))
    }

    private static func center(of code: String) -> RouteCoordinate {
        let digits = code.compactMap { alphabet.firstIndex(of: $0) }
        let pairCount = min(digits.count, 10)
        var latitude = -90.0, longitude = -180.0
        var latResolution = 20.0, lonResolution = 20.0
        for index in stride(from: 0, to: pairCount, by: 2) {
            latitude += Double(digits[index]) * latResolution
            longitude += Double(digits[index + 1]) * lonResolution
            if index + 2 < pairCount {
                latResolution /= 20
                lonResolution /= 20
            }
        }
        for digit in digits.dropFirst(pairCount) {
            latResolution /= 5
            lonResolution /= 4
            latitude += Double(digit / 4) * latResolution
            longitude += Double(digit % 4) * lonResolution
        }
        return RouteCoordinate(latitude: min(latitude + latResolution / 2, 90), longitude: longitude + lonResolution / 2)
    }

    private static func prefix(for reference: RouteCoordinate, length: Int) -> String {
        var latitude = min(max(reference.latitude + 90, 0), 180.0.nextDown)
        var longitude = normalizedLongitude(reference.longitude) + 180
        var resolution = 20.0
        var prefix = ""
        for _ in 0..<(length / 2) {
            let latDigit = min(Int(latitude / resolution), 19)
            let lonDigit = min(Int(longitude / resolution), 19)
            prefix.append(alphabet[latDigit])
            prefix.append(alphabet[lonDigit])
            latitude -= Double(latDigit) * resolution
            longitude -= Double(lonDigit) * resolution
            resolution /= 20
        }
        return prefix
    }

    private static func normalizedLongitude(_ longitude: Double) -> Double {
        let wrapped = (longitude + 180).truncatingRemainder(dividingBy: 360)
        return (wrapped < 0 ? wrapped + 360 : wrapped) - 180
    }
}
