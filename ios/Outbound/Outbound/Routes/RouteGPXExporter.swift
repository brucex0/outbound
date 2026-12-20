import Foundation

nonisolated enum RouteGPXExporter {
    static func data(for route: PreparedRoute) -> Data {
        var xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="Plainstride" xmlns="http://www.topografix.com/GPX/1/1">

            """
        let name = escapedXML(route.name)
        xml += "  <metadata><name>\(name)</name></metadata>\n"
        for waypoint in route.waypoints ?? [] {
            xml += "  " + pointXML(waypoint.coordinate, element: "wpt", name: waypoint.name) + "\n"
        }
        xml += "  <trk>\n    <name>\(name)</name>\n"
        for segment in route.directedSegments {
            xml += "    <trkseg>\n"
            for point in segment {
                xml += "      " + pointXML(point, element: "trkpt") + "\n"
            }
            xml += "    </trkseg>\n"
        }
        xml += "  </trk>\n</gpx>\n"
        return Data(xml.utf8)
    }

    private static func pointXML(_ point: RouteCoordinate, element: String, name: String? = nil) -> String {
        // GPX 1.1 represents the antimeridian as -180; the two coordinates are geographically identical.
        let longitude = point.longitude == 180 ? -180 : point.longitude
        var xml = "<\(element) lat=\"\(decimal(point.latitude))\" lon=\"\(decimal(longitude))\">"
        if let altitude = point.altitude, altitude.isFinite { xml += "<ele>\(decimal(altitude))</ele>" }
        if let time = point.timestamp, time.timeIntervalSinceReferenceDate.isFinite { xml += "<time>\(timestamp(time))</time>" }
        if let name { xml += "<name>\(escapedXML(name))</name>" }
        return xml + "</\(element)>"
    }

    // GPX uses xsd:decimal, which has no exponent notation. Expand any scientific notation
    // from Swift's round-trip Double representation without rounding the coordinates.
    private static func decimal(_ value: Double) -> String {
        let string = String(value)
        let parts = string.split(separator: "e")
        guard parts.count == 2, let exponent = Int(parts[1]) else { return string }
        let negative = parts[0].hasPrefix("-")
        let coefficient = negative ? parts[0].dropFirst() : parts[0]
        let integerDigits = coefficient.prefix { $0 != "." }.count
        let digits = coefficient.filter { $0 != "." }
        let decimalIndex = integerDigits + exponent
        let sign = negative ? "-" : ""
        if decimalIndex <= 0 {
            return sign + "0." + String(repeating: "0", count: -decimalIndex) + digits
        }
        if decimalIndex >= digits.count {
            return sign + digits + String(repeating: "0", count: decimalIndex - digits.count)
        }
        return sign + digits.prefix(decimalIndex) + "." + digits.dropFirst(decimalIndex)
    }

    private static func timestamp(_ date: Date) -> String {
        let seconds = date.timeIntervalSinceReferenceDate
        let wholeSeconds = seconds.rounded(.down)
        let nanoseconds = Int(((seconds - wholeSeconds) * 1_000_000_000).rounded())
        if nanoseconds == 1_000_000_000 {
            return Date(timeIntervalSinceReferenceDate: wholeSeconds + 1).formatted(.iso8601)
        }
        let wholeTimestamp = Date(timeIntervalSinceReferenceDate: wholeSeconds).formatted(.iso8601)
        guard nanoseconds > 0 else { return wholeTimestamp }
        let padded = String(format: "%09d", nanoseconds)
        let fraction = padded.reversed().drop(while: { $0 == "0" }).reversed()
        return wholeTimestamp.dropLast() + "." + String(fraction) + "Z"
    }

    private static func escapedXML(_ text: String) -> String {
        let allowed = text.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x09, 0x0a, 0x0d, 0x20...0xd7ff, 0xe000...0xfffd, 0x10000...0x10ffff: true
            default: false
            }
        }
        return String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\r", with: "&#13;")
    }
}
