import Foundation
import Network
import XCTest

/// Stateful, loopback-only HTTP fixture. App stores and mutation handlers use
/// the normal network path; only authentication and unrelated setup are seeded.
final class LoopPlannerFixture: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopPlannerFixture")
    private let lock = NSLock()
    private var requests: [(String, [String: Any])] = []
    private var rejectGeneration = false
    private var emptyGeneration = false
    private var rejectGarminExport = false
    func failGarminExport() { lock.lock(); defer { lock.unlock() }; rejectGarminExport = true }
    private let routeFindFixture: Bool
    private let routeFindNearFixture: Bool
    private var savedRaceIDs = Set<String>()
    func seedHistoricalRaceBookmark() {
        lock.lock(); defer { lock.unlock() }; savedRaceIDs.insert("tokyo-marathon")
    }
    private let publicRoutesEnabled: Bool
    private let mapFirstEnabled: Bool?
    private let garminExportFixture: Bool
    private var publicRoutesOutcome = "available"
    private var publicRoutesDelay = 0.15
    private var generationDelay = 2.0
    func delayGeneration(_ seconds: Double) {
        lock.lock(); defer { lock.unlock() }; generationDelay = seconds
    }
    func delayPublicRoutes(_ seconds: Double) {
        lock.lock(); defer { lock.unlock() }; publicRoutesDelay = seconds
    }
    init(publicRoutesEnabled: Bool = false, mapFirstEnabled: Bool? = nil, garminExportFixture: Bool = false,
         routeFindFixture: Bool = false, routeFindNearFixture: Bool = false) throws {
        self.routeFindFixture = routeFindFixture
        self.routeFindNearFixture = routeFindNearFixture
        self.mapFirstEnabled = mapFirstEnabled
        self.garminExportFixture = garminExportFixture
        self.publicRoutesEnabled = publicRoutesEnabled
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(IPv4Address("127.0.0.1")!), port: .any)
        listener = try NWListener(using: parameters)
    }
    func start() throws -> String {
        let ready = XCTestExpectation(description: "Loop fixture ready")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
            if case .failed = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue)
            self.receive(connection, buffered: Data())
        }
        listener.start(queue: queue)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed, let port = listener.port else { throw NSError(domain: "LoopFixture", code: 1) }
        return "http://127.0.0.1:\(port.rawValue)"
    }

    func stop() { listener.cancel() }

    func failGeneration() {
        lock.lock(); defer { lock.unlock() }
        rejectGeneration = true
    }

    func returnEmptyGeneration() {
        lock.lock(); defer { lock.unlock() }
        emptyGeneration = true
    }

    func setPublicRoutesOutcome(_ outcome: String) {
        lock.lock(); defer { lock.unlock() }
        publicRoutesOutcome = outcome
    }

    func bodies(_ path: String) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { $0.0 == path }.map(\.1)
    }

    private func receive(_ connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] bytes, _, complete, error in
            guard let self else { connection.cancel(); return }
            var data = buffered
            if let bytes { data.append(bytes) }
            guard let boundary = data.range(of: Data("\r\n\r\n".utf8)),
                  let headers = String(data: data[..<boundary.lowerBound], encoding: .utf8) else {
                if complete || error != nil { connection.cancel() } else { self.receive(connection, buffered: data) }
                return
            }
            let contentLength = headers.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("content-length:") }).flatMap { Int($0.split(separator: ":", maxSplits: 1).last!.trimmingCharacters(in: .whitespaces)) } ?? 0
            guard data.count >= boundary.upperBound + contentLength else {
                if complete || error != nil { connection.cancel() } else { self.receive(connection, buffered: data) }
                return
            }
            let firstLine = headers.components(separatedBy: "\r\n")[0].split(separator: " ")
            guard firstLine.count >= 2 else { connection.cancel(); return }
            let target = String(firstLine[1])
            let path = target.components(separatedBy: "?")[0]
            let method = String(firstLine[0])
            let bodyData = data[boundary.upperBound..<(boundary.upperBound + contentLength)]
            let body = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] ?? [:]
            self.lock.lock()
            self.requests.append(("\(method) \(target)", body))
            let (status, payload) = self.respond(method: method, path: path, target: target, body: body)
            let delay: TimeInterval
            switch path {
            case "/routes/public-routes": delay = self.publicRoutesDelay
            case "/routes/generate": delay = self.generationDelay
            case "/integrations/garmin/export": delay = 4
            default: delay = 0.15
            }
            self.lock.unlock()
            let json = try! JSONSerialization.data(withJSONObject: payload)
            var response = Data("HTTP/1.1 \(status) \(status < 400 ? "OK" : "Rejected")\r\nContent-Type: application/json\r\nContent-Length: \(json.count)\r\nConnection: close\r\n\r\n".utf8)
            response.append(json)
            let bytes = response
            self.queue.asyncAfter(deadline: .now() + delay) {
                connection.send(content: bytes, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private func destinationRoutes(matching request: [String: Any]) -> [[String: Any]] {
        let routes: [(id: String, name: String, latitude: Double, longitude: Double, saved: Bool, length: Double)] = [
            ("boardwalk", "Beach boardwalk loop", 46.353, -124.0549, true, 1_800),
            ("dunes", "Dunes trail", 46.38, -124.0549, false, 19_000),
            ("river", "River loop", 44.06, -121.3153, false, 8_000),
            ("home", "Home loop", 47.6101, -122.2015, false, 5_000),
        ]
        let near = request["near"] as? [String: Double]
        return routes.compactMap { route in
            if request["raceOnly"] as? Bool == true || (request["savedOnly"] as? Bool == true && !route.saved) { return nil }
            if let text = request["q"] as? String, !route.name.localizedCaseInsensitiveContains(text) { return nil }
            var row: [String: Any] = ["id": route.id, "source": "community", "name": route.name,
                "activityType": "running", "distanceM": route.length, "isSaved": route.saved,
                "start": ["latitude": route.latitude, "longitude": route.longitude]]
            if let latitude = near?["latitude"] {
                // Fixtures share longitude within each destination. The cities are far enough apart
                // that the latitude difference alone separates their result sets.
                let distance = abs(route.latitude - latitude) * 111_000
                guard distance <= (near?["radiusKm"] ?? 0) * 1_000 else { return nil }
                row["distanceFromSearchM"] = distance
            }
            return row
        }
    }

    private func respond(method: String, path: String, target: String, body: [String: Any]) -> (Int, [String: Any]) {
        if garminExportFixture, method == "POST", path == "/integrations/garmin/export" {
            if rejectGarminExport { return (503, ["error": "synthetic_failure"]) }
            return (200, ["result": "sent"])
        }
        if garminExportFixture, method == "GET", ["/routes/mine", "/routes/synthetic-garmin-course"].contains(path) {
            let route: [String: Any] = [
                "id": "synthetic-garmin-course", "name": "Synthetic riverside course",
                "activityType": "running", "visibility": "public", "routeShape": "point_to_point",
                "distanceM": 1350, "bookmarkCount": 1, "completionCount": 0,
                "isBookmarked": true, "isOwnedByCurrentUser": false,
                "owner": ["id": "fixture-owner", "username": "fixture", "displayName": "Fixture"],
                "geometry": ["type": "LineString", "coordinates": [[-122.2015, 47.6101], [-122.2081, 47.62]]],
            ]
            return path == "/routes/mine" ? (200, ["routes": [route]]) : (200, route)
        }
        if garminExportFixture, path == "/routes/find" { return (404, ["error": "fixture_legacy_find"]) }
        if routeFindNearFixture, path == "/routes/find" {
            return (200, ["routes": destinationRoutes(matching: body)])
        }
        if routeFindFixture {
            func race(_ id: String, publicAccess: Bool) -> [String: Any] {
                ["id": id, "source": "race_course", "name": publicAccess ? "Tokyo Marathon 2026" : "Tokyo Half 2026",
                 "activityType": "running", "distanceM": publicAccess ? 42195 : 21097.5, "isSaved": savedRaceIDs.contains(id),
                 "race": ["year": 2026, "distanceCategory": publicAccess ? "marathon" : "half_marathon", "city": "Tokyo",
                          "revisionId": "revision-2026", "sourceUrl": "https://example.org/course", "attribution": "Synthetic organizer",
                          "access": publicAccess ? "verified_public" : "race_day_only", "hasGeometry": true],
                 "points": [["latitude": 35.6895, "longitude": 139.6917], ["latitude": 35.6955, "longitude": 139.6957],
                            ["latitude": 35.7005, "longitude": 139.7007]], "routeShape": "point_to_point"]
            }
            if path == "/routes/find" {
                var summaries = [race("tokyo-marathon", publicAccess: true), race("tokyo-half", publicAccess: false)]
                if body["savedOnly"] as? Bool == true { summaries = summaries.filter { $0["isSaved"] as? Bool == true } }
                return (200, ["routes": summaries])
            }
            if path.hasPrefix("/routes/race-courses/") {
                let id = path.components(separatedBy: "/")[3]
                if path.hasSuffix("/bookmark") {
                    if method == "PUT" { savedRaceIDs.insert(id) } else { savedRaceIDs.remove(id) }
                    return (200, ["ok": true])
                }
                return (200, race(id, publicAccess: id == "tokyo-marathon"))
            }
        }
        if path == "/routes/capabilities" {
            var flags: [String: Any] = ["hybridEnabled": false, "enrichmentEnabled": false, "publicRoutesEnabled": publicRoutesEnabled]
            if let mapFirstEnabled { flags["mapFirstRouteFinderEnabled"] = mapFirstEnabled }
            return (200, flags)
        }
        if path == "/routes/public-routes" {
            if publicRoutesOutcome == "failed" { return (503, ["error": "synthetic_failure"]) }
            if publicRoutesOutcome != "available" { return (200, ["trails": [], "coverage": publicRoutesOutcome]) }
            func trail(_ id: String, name: String, length: Double, longitudeOffset: Double = 0,
                       middleLatitudeOffset: Double = 0, section: Bool = false, altitudes: [Double] = []) -> [String: Any] {
                let longitude = -122.2015 + longitudeOffset
                var points = [["latitude": 47.6101, "longitude": longitude],
                              ["latitude": 47.6101 + length / 222390 + middleLatitudeOffset, "longitude": longitude],
                              ["latitude": 47.6101 + length / 111195, "longitude": longitude]]
                for (index, altitude) in zip(points.indices, altitudes) {
                    points[index]["altitude"] = altitude
                }
                return [
                    "id": id, "name": name, "distanceM": length, "points": points,
                    "accessOffsetM": 25, "start": ["latitude": 47.6101, "longitude": longitude],
                    "attribution": "Synthetic public map source", "shape": "linear", "section": section,
                    "provenance": ["provider": "osm", "canonical": true, "attribution": "Synthetic public map source"]
                ]
            }
            if mapFirstEnabled == true {
                let alternatives = (1...9).map { index in
                    trail("public-alternative-\(index)", name: "Synthetic alternative \(index)",
                          length: 5000, longitudeOffset: index == 9 ? 0.1 : Double(index) * 0.005,
                          // Keep the first alternate's 44 pt marker clear of
                          // adjacent hit targets without changing route length/start.
                          middleLatitudeOffset: index == 1 ? 0.015 : 0)
                }
                let riverside = trail("public-trail-fixture", name: "Synthetic riverside trail", length: 5000, altitudes: [14, 68, 32])
                return (200, ["coverage": "available", "trails": [riverside] + alternatives + [
                    trail("public-short", name: "Out of band short trail", length: 500),
                    trail("public-section", name: "Split trail section", length: 5000, section: true)]])
            }
            return (200, ["coverage": "available", "trails": [trail("public-trail-fixture", name: "Synthetic riverside trail", length: 1113, section: true)]])
        }
        if path == "/routes/generate", rejectGeneration {
            return (503, ["error": "Synthetic provider unavailable"])
        }
        if path == "/routes/generate", emptyGeneration {
            return (200, ["candidates": []])
        }
        if path == "/routes/generate", let start = body["start"] as? [String: Double],
           let latitude = start["latitude"], let longitude = start["longitude"], let distance = body["targetDistanceM"] as? Double {
            let radius = distance / (2 * Double.pi)
            let candidates: [[String: Any]] = [0.0, Double.pi, Double.pi / 2].enumerated().map { index, bearing in
                let points: [[String: Double]] = (0...180).map { step in
                    let angle = Double(step) * 2 * Double.pi / 180
                    let north = radius * (cos(angle) - 1), east = radius * sin(angle)
                    var point = ["latitude": latitude + (north * cos(bearing) - east * sin(bearing)) / 111320,
                                 "longitude": longitude + (east * cos(bearing) + north * sin(bearing)) / (111320 * cos(latitude * Double.pi / 180))]
                    if mapFirstEnabled == true && index == 0 { point["altitude"] = 20 + 5 * (1 - cos(angle)) }
                    return point
                }
                var candidate: [String: Any] = ["id": "synthetic-loop-\(index)", "points": points, "distanceM": distance,
                                                "deviationFraction": 0, "requestedStart": start, "snappedStart": start,
                                                "elevationGainM": 10 + index, "attribution": "Synthetic HTTP regression fixture"]
                if mapFirstEnabled == true && index < 2 {
                    let provider = index == 0 ? "trailrouter" : "ors"
                    let name = index == 0 ? "Trail Router" : "© openrouteservice by HeiGIT"
                    let attribution = "\(name) | © OpenStreetMap contributors"
                    candidate["attribution"] = attribution
                    candidate["provenance"] = ["provider": provider, "attribution": attribution, "canonical": false]
                }
                return candidate
            }
            return (200, ["candidates": candidates])
        }
        if path.hasPrefix("/routes/") { return (200, ["routes": []]) }
        return (200, [:])
    }
}
