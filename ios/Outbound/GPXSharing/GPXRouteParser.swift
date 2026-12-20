import CoreLocation
import Foundation
import OSLog

nonisolated struct RouteCoordinate: Codable, Hashable {
    let latitude: Double
    let longitude: Double
    let altitude: Double?
    let timestamp: Date?

    init(latitude: Double, longitude: Double, altitude: Double? = nil, timestamp: Date? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.timestamp = timestamp
    }

    var locationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

nonisolated struct GPXRouteWaypoint: Codable, Hashable {
    let name: String?
    let coordinate: RouteCoordinate
}

nonisolated enum GPXRouteParseError: String, LocalizedError {
    case invalidFormat
    case malformedXML
    case unsupportedDeclaration
    case emptyFile
    case noRoute
    case waypointsOnly
    case fileTooLarge
    case tooManyPoints
    case invalidCoordinates

    var errorDescription: String? {
        switch self {
        case .invalidFormat:
            String(localized: "route.gpx.error.format", defaultValue: "This file isn’t a GPX 1.0 or 1.1 file.")
        case .malformedXML:
            String(localized: "route.gpx.error.xml", defaultValue: "This GPX file is damaged or incomplete.")
        case .unsupportedDeclaration:
            String(localized: "route.gpx.error.declaration", defaultValue: "GPX files with a document type declaration aren’t supported.")
        case .emptyFile:
            String(localized: "route.gpx.error.empty", defaultValue: "This GPX file is empty.")
        case .noRoute:
            String(localized: "route.gpx.error.no_route", defaultValue: "This GPX file has no usable track or route.")
        case .waypointsOnly:
            String(localized: "route.gpx.error.waypoints_only", defaultValue: "This GPX file contains waypoints but no track or route.")
        case .fileTooLarge:
            String(localized: "route.gpx.error.file_size", defaultValue: "This GPX file is too large. Choose a file no larger than 12 MB.")
        case .tooManyPoints:
            String(localized: "route.gpx.error.points", defaultValue: "This GPX file has too many points. Choose a file with no more than 50,000 points.")
        case .invalidCoordinates:
            String(localized: "route.gpx.error.coordinates", defaultValue: "This GPX file contains invalid coordinates.")
        }
    }
}

nonisolated final class GPXRouteParser: NSObject, XMLParserDelegate {
    struct Document {
        var title: String?
        var routes: [RouteGroup] = []
        var waypoints: [GPXRouteWaypoint] = []
    }

    struct RouteGroup {
        var name: String?
        var segments: [[RouteCoordinate]] = []
    }

    private enum Element {
        case gpx, metadata, track, trackSegment, route, trackPoint, routePoint, waypoint
        case name, elevation, time, ignored

        var capturesText: Bool { self == .name || self == .elevation || self == .time }
    }

    private struct PendingPoint {
        let latitude: Double
        let longitude: Double
        var altitude: Double?
        var timestamp: Date?
        var name: String?

        var coordinate: RouteCoordinate {
            RouteCoordinate(latitude: latitude, longitude: longitude, altitude: altitude, timestamp: timestamp)
        }
    }

    private static let log = Logger(subsystem: "plainstride.outbound", category: "GPXRouteParser")
    private static let gpxNamespaces: Set<String> = ["", "http://www.topografix.com/GPX/1/0", "http://www.topografix.com/GPX/1/1"]
    private static let xmlWhitespace = CharacterSet(charactersIn: " \t\r\n")
    private var document = Document()
    private var elementStack: [Element] = []
    private var rootNamespace: String?
    private var routeGroup: RouteGroup?
    private var segment: [RouteCoordinate] = []
    private var point: PendingPoint?
    private var pointCount = 0
    private var text = ""
    private var failure: GPXRouteParseError?

    // The share inbox's validation entry point still returns flat coordinates and its existing error types.
    static func parse(_ data: Data, requiresGPXRoot _: Bool = false) throws -> [RouteCoordinate] {
        do {
            return try parseDocument(data).routes.flatMap { $0.segments.flatMap { $0 } }
        } catch GPXRouteParseError.fileTooLarge {
            throw GPXShareError.tooLarge
        } catch GPXRouteParseError.tooManyPoints {
            throw GPXShareError.tooLarge
        } catch {
            throw GPXShareError.invalid
        }
    }

    static func parseDocument(_ data: Data) throws(GPXRouteParseError) -> Document {
        guard data.count <= GPXShareFile.maximumFileBytes else { throw report(.fileTooLarge) }
        if let error = checkProlog(data) { throw report(error) }

        let delegate = GPXRouteParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        let parsed = parser.parse()
        if let failure = delegate.failure {
            throw report(failure)
        }
        guard parsed, delegate.rootNamespace != nil, delegate.elementStack.isEmpty else {
            let code = parser.parserError.map { ($0 as NSError).code } ?? 0
            log.error("GPX parse XML failure code=\(code) line=\(parser.lineNumber)")
            throw .malformedXML
        }
        return delegate.document
    }

    // XMLParser can read internal DTD declarations even when external resolution is disabled.
    // Reject document type declarations in the prolog before starting the XML parser.
    private static func checkProlog(_ data: Data) -> GPXRouteParseError? {
        let prefix = Array(data.prefix(4))
        let encoding: String.Encoding
        switch prefix {
        case [0x00, 0x00, 0xfe, 0xff], [0xff, 0xfe, 0x00, 0x00],
             [0x00, 0x00, 0x00, 0x3c], [0x3c, 0x00, 0x00, 0x00]:
            encoding = prefix[0] == 0x00 ? .utf32BigEndian : .utf32LittleEndian
        default:
            if prefix.starts(with: [0xfe, 0xff]) || prefix.starts(with: [0x00, 0x3c]) {
                encoding = .utf16BigEndian
            } else if prefix.starts(with: [0xff, 0xfe]) || prefix.starts(with: [0x3c, 0x00]) {
                encoding = .utf16LittleEndian
            } else {
                encoding = .utf8
            }
        }

        let prolog: String
        if encoding == .utf8 {
            // XML markup is ASCII, including in other ASCII-compatible encodings.
            prolog = String(decoding: data, as: UTF8.self)
        } else {
            guard let decoded = String(data: data, encoding: encoding) else { return .malformedXML }
            prolog = decoded
        }
        let scanner = Scanner(string: prolog)
        scanner.charactersToBeSkipped = nil
        scanner.caseSensitive = true
        _ = scanner.scanString("\u{feff}")
        _ = scanner.scanCharacters(from: xmlWhitespace)
        guard !scanner.isAtEnd else { return .emptyFile }

        while true {
            let terminator: String
            if scanner.scanString("<!--") != nil {
                terminator = "-->"
            } else if scanner.scanString("<?") != nil {
                terminator = "?>"
            } else {
                break
            }
            _ = scanner.scanUpToString(terminator)
            guard scanner.scanString(terminator) != nil else { return .malformedXML }
            _ = scanner.scanCharacters(from: xmlWhitespace)
        }
        if scanner.scanString("<!DOCTYPE") != nil { return .unsupportedDeclaration }
        return scanner.isAtEnd || scanner.scanString("<") != nil ? nil : .invalidFormat
    }

    static func report(_ error: GPXRouteParseError) -> GPXRouteParseError {
        log.error("GPX parse rejected category=\(error.rawValue, privacy: .public)")
        return error
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        let namespace = namespaceURI ?? ""
        guard elementStack.count < 128 else { return abort(parser, with: .malformedXML) }
        let element: Element
        if rootNamespace == nil {
            guard name == "gpx", Self.gpxNamespaces.contains(namespace),
                  Self.acceptsVersion(attributes["version"], in: namespace)
            else { return abort(parser, with: .invalidFormat) }
            rootNamespace = namespace
            element = .gpx
        } else if namespace == rootNamespace {
            element = Self.element(name: name, parent: elementStack.last)
        } else {
            element = .ignored
        }
        elementStack.append(element)

        switch element {
        case .track, .route:
            routeGroup = RouteGroup()
        case .trackPoint, .routePoint, .waypoint:
            pointCount += 1
            guard pointCount <= GPXShareFile.maximumPointCount else { return abort(parser, with: .tooManyPoints) }
            guard let latitude = Self.finiteDouble(attributes["lat"]), abs(latitude) <= 90,
                  let longitude = Self.finiteDouble(attributes["lon"]), abs(longitude) <= 180
            else { return abort(parser, with: .invalidCoordinates) }
            point = PendingPoint(latitude: latitude, longitude: longitude)
        case .name, .elevation, .time:
            text = ""
        default:
            break
        }
    }

    private static func acceptsVersion(_ version: String?, in namespace: String) -> Bool {
        guard let version else { return true }
        switch namespace {
        case "http://www.topografix.com/GPX/1/0": return version == "1.0"
        case "http://www.topografix.com/GPX/1/1": return version == "1.1"
        default: return version == "1.0" || version == "1.1"
        }
    }

    private static func element(name: String, parent: Element?) -> Element {
        switch (parent, name) {
        case (.gpx, "metadata"): .metadata
        case (.gpx, "trk"): .track
        case (.gpx, "rte"): .route
        case (.gpx, "wpt"): .waypoint
        case (.track, "trkseg"): .trackSegment
        case (.trackSegment, "trkpt"): .trackPoint
        case (.route, "rtept"): .routePoint
        case (.gpx, "name"), (.metadata, "name"), (.track, "name"), (.route, "name"), (.waypoint, "name"): .name
        case (.trackPoint, "ele"), (.routePoint, "ele"), (.waypoint, "ele"): .elevation
        case (.trackPoint, "time"), (.routePoint, "time"), (.waypoint, "time"): .time
        default: .ignored
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if elementStack.last?.capturesText == true { text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if elementStack.last?.capturesText == true { text += String(decoding: data, as: UTF8.self) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch elementStack.popLast() {
        case .name:
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            switch elementStack.last {
            case .gpx, .metadata: document.title = value
            case .track, .route: routeGroup?.name = value
            case .waypoint: point?.name = value
            default: break
            }
        case .elevation:
            point?.altitude = Self.finiteDouble(text)
        case .time:
            point?.timestamp = Self.timestamp(text.trimmingCharacters(in: Self.xmlWhitespace))
        case .trackPoint, .routePoint:
            if let point { segment.append(point.coordinate) }
            point = nil
        case .waypoint:
            if let point { document.waypoints.append(.init(name: point.name, coordinate: point.coordinate)) }
            point = nil
        case .trackSegment:
            finishSegment()
        case .route, .track:
            finishSegment()
            if let routeGroup, !routeGroup.segments.isEmpty { document.routes.append(routeGroup) }
            routeGroup = nil
        default:
            break
        }
    }

    private func finishSegment() {
        guard !segment.isEmpty else { return }
        routeGroup?.segments.append(segment)
        segment = []
    }

    private func abort(_ parser: XMLParser, with error: GPXRouteParseError) {
        failure = error
        parser.abortParsing()
    }

    private static func finiteDouble(_ text: String?) -> Double? {
        guard let text, let value = Double(text.trimmingCharacters(in: xmlWhitespace)), value.isFinite else { return nil }
        return value
    }

    private static func timestamp(_ text: String) -> Date? {
        guard text.wholeMatch(of: #/[0-9]{4,}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|[+-][0-9]{2}:[0-9]{2})?/#) != nil else { return nil }
        // GPX dateTime permits an omitted zone. Interpret those timestamps in UTC.
        return (try? Date.ISO8601FormatStyle().parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text + "Z"))
    }
}
