import CoreLocation
import Foundation

nonisolated struct RouteCoordinate: Codable, Hashable {
    let latitude: Double
    let longitude: Double
    let altitude: Double?

    init(latitude: Double, longitude: Double, altitude: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    var locationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

nonisolated final class GPXRouteParser: NSObject, XMLParserDelegate {
    private var requiresGPXRoot = false
    private var sawRoot = false
    private var points: [RouteCoordinate] = []
    private var pending: (Double, Double)?
    private var text = ""
    private var elevation: Double?
    private var exceededPointLimit = false
    private var invalidCoordinate = false

    static func parse(_ data: Data, requiresGPXRoot: Bool = false) throws -> [RouteCoordinate] {
        let delegate = GPXRouteParser()
        delegate.requiresGPXRoot = requiresGPXRoot
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        let parsed = parser.parse()
        if delegate.exceededPointLimit { throw GPXShareError.tooLarge }
        guard parsed, !delegate.invalidCoordinate, !requiresGPXRoot || delegate.sawRoot else { throw GPXShareError.invalid }
        return delegate.points
    }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) {
        text = ""
        if !sawRoot {
            sawRoot = true
            if requiresGPXRoot, elementName != "gpx" {
                invalidCoordinate = true
                parser.abortParsing()
                return
            }
        }
        guard ["trkpt", "rtept"].contains(elementName) else { return }
        pending = nil
        elevation = nil
        guard let lat = attributeDict["lat"].flatMap(Double.init),
              let lon = attributeDict["lon"].flatMap(Double.init),
              lat.isFinite,
              lon.isFinite,
              abs(lat) <= 90,
              abs(lon) <= 180
        else {
            invalidCoordinate = true
            parser.abortParsing()
            return
        }
        pending = (lat, lon)
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "ele" {
            let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
            elevation = value?.isFinite == true ? value : nil
        }
        if ["trkpt", "rtept"].contains(elementName), let pending {
            guard points.count < GPXShareFile.maximumPointCount else {
                exceededPointLimit = true
                parser.abortParsing()
                return
            }
            points.append(RouteCoordinate(latitude: pending.0, longitude: pending.1, altitude: elevation))
            self.pending = nil
        }
    }
}
