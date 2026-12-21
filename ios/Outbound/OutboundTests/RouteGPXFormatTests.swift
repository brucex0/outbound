import CoreLocation
import Foundation
import Testing
import libxml2
@testable import Outbound

@MainActor struct RouteGPXFormatTests {
    @Test func gpx11CandidatesKeepExactSegmentsAndMetadata() throws {
        let routes = try RouteFileImporter.candidateRoutes(data: syntheticGPX, filename: "upload.gpx", id: "import")
        #expect(routes.map(\.name) == ["Long & winding", "Shortcut", "Detour"])
        #expect(routes.map(\.id) == ["import", "import#gpx-3", "import#gpx-1"])
        let route = try #require(routes.first)
        #expect(route.segmentStarts == [0, 2])
        #expect(route.directedSegments.map(\.count) == [2, 2])
        #expect(route.hasSegmentGaps && !route.isUsableForGuidance)
        #expect(route.points.map(\.altitude) == [10, 16, 100, 96])
        let timestamp = try #require(route.points[0].timestamp)
        #expect(abs(timestamp.timeIntervalSince1970 - 1_767_225_600.123456) < 0.000001)
        #expect(route.points[2].timestamp == nil)
        #expect(route.waypoints?.map(\.name) == ["Water <refill> & rest", nil])
        #expect(route.waypoints?.first?.coordinate.altitude == 19)
        #expect(route.waypoints?.first?.coordinate.timestamp == Date(timeIntervalSince1970: 1_767_225_660))
        let expectedDistance = distance(route.points[0], route.points[1]) + distance(route.points[2], route.points[3])
        #expect(abs(route.canonicalDistanceM - expectedDistance) < 0.001)
        #expect(route.directedElevationGainM == 6)
        #expect(try RouteFileImporter.parse(data: syntheticGPX, filename: "upload.gpx", id: "import") == route)
        #expect(try GPXRouteParser.parse(syntheticGPX, requiresGPXRoot: true).count == 8)

        let reversed = route.withDirection(.reverse).preservingWorkoutContext().withoutWorkoutAttachmentPolicy()
        #expect(reversed.points == route.points && reversed.waypoints == route.waypoints)
        #expect(reversed.directedPoints == Array(route.points.reversed()))
        #expect(reversed.directedSegments == [Array(route.points[2...3].reversed()), Array(route.points[0...1].reversed())])
        #expect(reversed.directedElevationGainM == 4)
        #expect(abs(reversed.canonicalDistanceM - route.canonicalDistanceM) < 0.001)
    }

    @Test func gpx10AndRouteOnlyUseDocumentAndRouteNames() throws {
        let track10 = """
            <gpx version="1.0" creator="Fixture" xmlns="http://www.topografix.com/GPX/1/0">
              <name>Legacy track file</name><trk><trkseg>
                <trkpt lat="47" lon="-122"><ele>15</ele><time>2026-01-01T00:00:00</time></trkpt>
                <trkpt lat="47.001" lon="-122"/>
              </trkseg></trk>
            </gpx>
            """
        let legacy = try RouteFileImporter.parse(data: Data(track10.utf8), filename: "old.gpx")
        #expect(legacy.name == "Legacy track file")
        #expect(legacy.segmentStarts == [0])
        #expect(legacy.points.first?.altitude == 15)
        #expect(legacy.points.first?.timestamp == Date(timeIntervalSince1970: 1_767_225_600))

        let route11 = """
            <gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><metadata><name>Route document</name></metadata>
              <rte><rtept lat="47" lon="-122"/><rtept lat="47.001" lon="-122"><ele>21</ele></rtept></rte>
            </gpx>
            """
        let route = try RouteFileImporter.parse(data: Data(route11.utf8), filename: "route.gpx")
        #expect(route.name == "Route document")
        #expect(route.directedSegments.map(\.count) == [2])
        #expect(route.points.last?.altitude == 21)
        #expect(route.waypoints == nil)
    }

    @Test func joinedSegmentsRemainUsableForGuidance() throws {
        let xml = """
            <gpx><trk>
              <trkseg><trkpt lat="47" lon="-122"/><trkpt lat="47.01" lon="-122"/></trkseg>
              <trkseg><trkpt lat="47.01" lon="-122"/><trkpt lat="47.02" lon="-122"/></trkseg>
            </trk></gpx>
            """
        let joined = try RouteFileImporter.parse(data: Data(xml.utf8), filename: "joined.gpx")
        #expect(!joined.hasSegmentGaps && joined.isUsableForGuidance)
    }

    @Test func denseDisplayFallbackKeepsTheFullPath() {
        let points = (0...16_400).map { index in
            RouteCoordinate(latitude: index.isMultiple(of: 2) ? 47 : 47.01,
                            longitude: -122 + Double(index) * 0.000001)
        }
        #expect(!RouteWorkingGeometry.isRepresentableForNavigation(points))
        #expect(RouteWorkingGeometry.displayPoints(points, preservesFullPath: true) == points)
    }

    @Test func equalLengthNamesAndIDsStayStableAcrossImports() throws {
        let line = "<trkseg><trkpt lat=\"47\" lon=\"-122\"/><trkpt lat=\"47.001\" lon=\"-122\"/></trkseg>"
        let xml = "<gpx><trk><name>Loop</name>\(line)</trk><trk><name>Loop</name>\(line)</trk><trk><name>Loop (2)</name>\(line)</trk></gpx>"
        let data = Data(xml.utf8)
        let routes = try RouteFileImporter.candidateRoutes(data: data, filename: "ties.gpx", id: "ties")
        #expect(routes.map(\.id) == ["ties", "ties#gpx-2", "ties#gpx-3"])
        #expect(routes.map(\.name) == ["Loop", "Loop (3)", "Loop (2)"])
        #expect(try RouteFileImporter.candidateRoutes(data: data, filename: "ties.gpx", id: "ties") == routes)
    }

    @Test(arguments: [
        ("", GPXRouteParseError.emptyFile),
        ("    \n", .emptyFile),
        ("<gpx />", .noRoute),
        ("<gpx><wpt lat=\"1\" lon=\"1\"/></gpx>", .waypointsOnly),
        ("<gpx><rte>", .malformedXML),
        ("{\"type\":\"LineString\"}", .invalidFormat),
        ("<route><trkpt lat=\"1\" lon=\"1\"/></route>", .invalidFormat),
        ("<gpx xmlns=\"urn:unrelated\"/>", .invalidFormat),
        ("<gpx version=\"2.0\"/>", .invalidFormat),
        ("<gpx><rte><rtept lat=\"91\" lon=\"0\"/></rte></gpx>", .invalidCoordinates),
        ("<gpx><wpt lat=\"0\" lon=\"NaN\"/></gpx>", .invalidCoordinates),
        ("<?xml version=\"1.0\"?><!-- comment --><!DOCTYPE gpx><gpx/>", .unsupportedDeclaration),
        ("<gpx><trk><trkseg><trkpt lat=\"1\" lon=\"0\"/></trkseg><trkseg><trkpt lat=\"2\" lon=\"0\"/></trkseg></trk></gpx>", .noRoute),
        ("<gpx><extensions><trk><trkseg><trkpt lat=\"1\" lon=\"0\"/><trkpt lat=\"2\" lon=\"0\"/></trkseg></trk></extensions></gpx>", .noRoute)
    ]) func rejectsWithSpecificError(_ xml: String, expected: GPXRouteParseError) {
        expectImportError(Data(xml.utf8), expected)
    }

    @Test func documentGuardHandlesUTF16AndIgnoresDeclarationTextInsideComments() throws {
        let xml = """
            <?xml version="1.0" encoding="UTF-16"?><!-- sample <!DOCTYPE gpx> -->
            <gpx><rte><name><![CDATA[A & B]]></name><rtept lat="1" lon="1"/><rtept lat="1.001" lon="1"/></rte></gpx>
            """
        let data = try #require(xml.data(using: .utf16))
        #expect(try RouteFileImporter.parse(data: data, filename: "utf16.gpx").name == "A & B")
        let declaration = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><!DOCTYPE gpx><gpx/>"
        expectImportError(try #require(declaration.data(using: .utf16)), .unsupportedDeclaration)
    }

    @Test func capsCountTracksRoutesAndWaypointsTogether() throws {
        let track = "<trk><trkseg><trkpt lat=\"1\" lon=\"1\"/><trkpt lat=\"1.001\" lon=\"1\"/></trkseg></trk>"
        let route = "<rte><rtept lat=\"1\" lon=\"1\"/><rtept lat=\"1.001\" lon=\"1\"/></rte>"
        let waypoint = "<wpt lat=\"1\" lon=\"1\"/>"
        let maximum = RouteFileImporter.maximumPointCount
        let atLimit = "<gpx>" + String(repeating: waypoint, count: maximum - 4) + route + track
        let accepted = try RouteFileImporter.candidateRoutes(data: Data((atLimit + "</gpx>").utf8), filename: "cap.gpx")
        #expect(accepted.count == 2 && accepted[0].waypoints?.count == maximum - 4)
        let oversized = Data((atLimit + track + "</gpx>").utf8)
        expectImportError(oversized, .tooManyPoints)
        #expect(throws: GPXShareError.tooLarge) { try GPXRouteParser.parse(oversized, requiresGPXRoot: true) }
        expectImportError(Data(count: RouteFileImporter.maximumFileBytes + 1), .fileTooLarge)
    }

    @Test func googleMapsShareSaveSurvivesReopenAndReplayAfterRenameAndDeletion() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileManager = IsolatedRouteFileManager(directory: directory)
        let store = CommunityRouteStore(fileManager: fileManager)
        let start = RouteCoordinate(latitude: 47.61, longitude: -122.20)
        let end = RouteCoordinate(latitude: 47.62, longitude: -122.21)
        let route = RebuiltGoogleMapsRoute(
            name: "Example destination", points: [start, end],
            waypoints: [.init(name: "Example start", coordinate: start), .init(name: "Example destination", coordinate: end)],
            mode: .cycling
        )
        let save = GoogleMapsRouteSave(id: UUID(), scope: UUID(), route: route)
        #expect(store.applyGoogleMapsShareSave(save) == .applied)
        let imported = try #require(store.imported.first)
        #expect(imported.id == save.id.uuidString)
        #expect(imported.points == route.points && imported.waypoints == route.waypoints)
        #expect(imported.activityType == .cycling)
        #expect(store.renameImported(imported, name: "Riverside"))

        let reloaded = CommunityRouteStore(fileManager: fileManager)
        #expect(reloaded.applyGoogleMapsShareSave(save) == .alreadyApplied)
        #expect(reloaded.imported.map(\.name) == ["Riverside"])
        #expect(reloaded.mapsShareArrival(scope: save.scope)?.name == "Riverside")
        #expect(reloaded.deleteImported(imported))

        let afterDeletion = CommunityRouteStore(fileManager: fileManager)
        #expect(afterDeletion.applyGoogleMapsShareSave(save) == .alreadyApplied)
        #expect(afterDeletion.imported.isEmpty)
        #expect(afterDeletion.mapsShareArrival(scope: save.scope) == nil)
    }

    @Test func mapsShareArrivalRetriesUntilTheLatestScopedSheetAppears() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileManager = IsolatedRouteFileManager(directory: directory)
        let store = CommunityRouteStore(fileManager: fileManager)
        let scope = UUID()
        let first = makeMapsShareSave(scope: scope, provider: .googleMaps, name: "River path")
        let latest = makeMapsShareSave(scope: scope, provider: .appleMaps, name: "Park loop")

        #expect(store.applyGoogleMapsShareSave(first) == .applied)
        #expect(store.applyGoogleMapsShareSave(latest) == .applied)
        #expect(store.applyGoogleMapsShareSave(first) == .alreadyApplied)
        #expect(store.mapsShareArrival(scope: UUID()) == nil)
        #expect(store.mapsShareArrival(scope: scope)?.id == latest.id.uuidString)

        // A request that never reports appearance leaves its saved arrival available.
        let reloaded = CommunityRouteStore(fileManager: fileManager)
        #expect(reloaded.imported.map(\.id) == [latest.id.uuidString, first.id.uuidString])
        #expect(reloaded.mapsShareArrival(scope: scope)?.id == latest.id.uuidString)
        reloaded.completeMapsShareArrival(scope: UUID(), routeID: latest.id.uuidString)
        reloaded.completeMapsShareArrival(scope: scope, routeID: first.id.uuidString)
        #expect(reloaded.mapsShareArrival(scope: scope)?.id == latest.id.uuidString)

        reloaded.completeMapsShareArrival(scope: scope, routeID: latest.id.uuidString)
        reloaded.completeMapsShareArrival(scope: scope, routeID: latest.id.uuidString)
        #expect(reloaded.mapsShareArrival(scope: scope) == nil)

        let reopened = CommunityRouteStore(fileManager: fileManager)
        #expect(reopened.applyGoogleMapsShareSave(latest) == .alreadyApplied)
        #expect(reopened.mapsShareArrival(scope: scope) == nil)
        #expect(reopened.imported.count == 2)
    }

    @Test func failedMapsShareWriteDoesNotOfferAnArrival() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileManager = IsolatedRouteFileManager(directory: directory)
        let store = CommunityRouteStore(fileManager: fileManager)
        let save = makeMapsShareSave(scope: UUID(), provider: .appleMaps, name: "A park route")
        let storageDirectory = directory.appending(path: "Plainstride")
        try FileManager.default.removeItem(at: storageDirectory)
        // A file where the route library's parent directory should be forces the local write to fail.
        try Data().write(to: storageDirectory)

        #expect(store.applyGoogleMapsShareSave(save) == .failed)
        #expect(store.imported.isEmpty)
        #expect(store.mapsShareArrival(scope: save.scope) == nil)

        try FileManager.default.removeItem(at: storageDirectory)
        try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        #expect(store.applyGoogleMapsShareSave(save) == .applied)
        #expect(store.mapsShareArrival(scope: save.scope)?.id == save.id.uuidString)
    }

    @Test func mapsShareReceiptWriteFailureSuppressesRepeatAndRetriesWhenStorageRecovers() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let fileManager = IsolatedRouteFileManager(directory: directory)
        defer { try? fileManager.removeItem(at: directory) }
        let store = CommunityRouteStore(fileManager: fileManager)
        let save = makeMapsShareSave(scope: UUID(), provider: .appleMaps, name: "A park route")
        #expect(store.applyGoogleMapsShareSave(save) == .applied)

        let storageDirectory = directory.appending(path: "Plainstride")
        let backupDirectory = directory.appending(path: "backup")
        try fileManager.moveItem(at: storageDirectory, to: backupDirectory)
        try Data().write(to: storageDirectory)
        store.completeMapsShareArrival(scope: save.scope, routeID: save.id.uuidString)
        #expect(store.mapsShareArrival(scope: save.scope) == nil)
        #expect(store.applyGoogleMapsShareSave(save) == .alreadyApplied)
        #expect(store.mapsShareArrival(scope: save.scope) == nil)

        try fileManager.removeItem(at: storageDirectory)
        try fileManager.moveItem(at: backupDirectory, to: storageDirectory)
        let reloaded = CommunityRouteStore(fileManager: fileManager)
        #expect(reloaded.mapsShareArrival(scope: save.scope)?.id == save.id.uuidString)
        store.retryMapsShareArrivalCompletion()

        let reopened = CommunityRouteStore(fileManager: fileManager)
        #expect(reopened.mapsShareArrival(scope: save.scope) == nil)
        #expect(reopened.imported.map(\.id) == [save.id.uuidString])
    }

    private func makeMapsShareSave(scope: UUID, provider: MapsShareProvider, name: String) -> GoogleMapsRouteSave {
        let start = RouteCoordinate(latitude: 47.61, longitude: -122.20)
        let end = RouteCoordinate(latitude: 47.62, longitude: -122.21)
        let route = RebuiltGoogleMapsRoute(
            name: name, points: [start, end],
            waypoints: [.init(name: nil, coordinate: start), .init(name: nil, coordinate: end)], mode: .walking
        )
        return GoogleMapsRouteSave(id: UUID(), scope: scope, route: route, provider: provider)
    }

    @Test func persistsRenamesAndRoundTripsAnExactRoute() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileManager = IsolatedRouteFileManager(directory: directory)
        let store = CommunityRouteStore(fileManager: fileManager)
        let imported = try RouteFileImporter.parse(data: syntheticGPX, filename: "shared.gpx", id: "transfer")
        #expect(store.saveImported(imported.withDirection(.reverse)))
        #expect(store.renameImported(imported, name: "  Hill & creek <loop>  "))
        let reloaded = CommunityRouteStore(fileManager: fileManager)
        let saved = try #require(reloaded.imported.first)
        #expect(saved.id == "transfer" && saved.direction == .reverse && saved.name == "Hill & creek <loop>")
        #expect(saved.points == imported.points && saved.segmentStarts == imported.segmentStarts && saved.waypoints == imported.waypoints)

        let exported = RouteGPXExporter.data(for: saved)
        let roundTrip = try RouteFileImporter.parse(data: exported, filename: "export.gpx")
        #expect(roundTrip.name == saved.name)
        #expect(roundTrip.directedSegments == saved.directedSegments)
        #expect(roundTrip.waypoints == saved.waypoints)
        #expect(abs(roundTrip.canonicalDistanceM - saved.canonicalDistanceM) < 0.001)
        #expect(roundTrip.directedElevationGainM == saved.directedElevationGainM)
    }

    @Test func exportedTrackValidatesAgainstOfficialGPX11Schema() throws {
        let schemaURL = try #require(Bundle(for: IsolatedRouteFileManager.self).url(
            forResource: "GPX11", withExtension: "xsd"
        ))
        let parser = try #require(schemaURL.path.withCString { xmlSchemaNewParserCtxt($0) })
        defer { xmlSchemaFreeParserCtxt(parser) }
        let schema = try #require(xmlSchemaParse(parser))
        defer { xmlSchemaFree(schema) }
        let validator = try #require(xmlSchemaNewValidCtxt(schema))
        defer { xmlSchemaFreeValidCtxt(validator) }

        let imported = try RouteFileImporter.parse(data: syntheticGPX, filename: "share.gpx")
        let data = RouteGPXExporter.data(for: imported.withDirection(.reverse))
        try data.withUnsafeBytes { bytes in
            let start = try #require(bytes.baseAddress?.assumingMemoryBound(to: CChar.self))
            let document = try #require(xmlReadMemory(start, Int32(bytes.count), nil, nil, Int32(XML_PARSE_NONET.rawValue)))
            defer { xmlFreeDoc(document) }
            #expect(xmlSchemaValidateDoc(validator, document) == 0)
        }
    }

    @Test func shortGpxCanBeSavedWithoutChangingGuidanceEligibility() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = IsolatedRouteFileManager(directory: directory)
        let route = try RouteFileImporter.parse(data: Data("""
            <gpx><rte><rtept lat="0" lon="0"/><rtept lat="0.00001" lon="0"/></rte></gpx>
            """.utf8), filename: "short.gpx")
        #expect(!route.isUsableForGuidance)
        #expect(CommunityRouteStore(fileManager: manager).saveImported(route))
        #expect(CommunityRouteStore(fileManager: manager).imported == [route])
    }

    @Test func geoJSONAndOldPersistedRoutesRemainSingleLines() throws {
        let geoJSON = """
            {"type":"MultiLineString","coordinates":[[[-122,47,2],[-122,47.001,5]],[[-122,47.002,8],[-122,47.003,1]]]}
            """
        let routes = try RouteFileImporter.candidateRoutes(data: Data(geoJSON.utf8), filename: "File.geojson", id: "geo")
        #expect(routes.count == 1)
        let found = try #require(routes.first)
        #expect(found.name == "File" && found.id == "geo" && found.segmentStarts == nil)
        #expect(found.directedSegments.map(\.count) == [4])
        #expect(found.directedElevationGainM == 6)

        let decoded = try JSONDecoder().decode(PreparedRoute.self, from: Data("""
            {"id":"old","name":"Saved","source":"imported","points":[
                {"latitude":47,"longitude":-122,"altitude":10}, {"latitude":47.01,"longitude":-122}
            ]}
            """.utf8))
        #expect(decoded.segmentStarts == nil && decoded.waypoints == nil && decoded.direction == .forward)
        #expect(decoded.points.allSatisfy { $0.timestamp == nil })
        #expect(decoded.directedSegments == [decoded.points])
        #expect(decoded.directedElevationGainM == nil)
    }

    @Test func exportUsesSchemaDecimalsAndOmitsUnrecordedMetadata() throws {
        let points = [
            RouteCoordinate(latitude: 1e-8, longitude: 180, altitude: 1e-9),
            RouteCoordinate(latitude: -1.456e-5, longitude: -180)
        ]
        let route = PreparedRoute(id: "date-line", name: "Dates\u{0001} & places", points: points, source: .generated)
        let exported = RouteGPXExporter.data(for: route)
        let xml = String(decoding: exported, as: UTF8.self)
        #expect(xml.contains("lat=\"0.00000001\" lon=\"-180.0\""))
        #expect(!xml.contains("<time>"))
        #expect(xml.components(separatedBy: "<ele>").count == 2)
        let reimported = try RouteFileImporter.parse(data: exported, filename: "segment.gpx")
        #expect(reimported.name == "Dates & places")
        #expect(reimported.points.map(\.latitude) == points.map(\.latitude))
        #expect(reimported.points.map(\.altitude) == points.map(\.altitude))
    }

    private func expectImportError(_ data: Data, _ expected: GPXRouteParseError) {
        do {
            _ = try RouteFileImporter.candidateRoutes(data: data, filename: "invalid.gpx")
            Issue.record("Expected GPX import error \(expected)")
        } catch RouteImportError.gpx(let error) {
            #expect(error == expected)
            #expect(error.localizedDescription == RouteImportError.gpx(expected).localizedDescription)
        } catch {
            Issue.record("Unexpected import error: \(error)")
        }
    }

    private func distance(_ first: RouteCoordinate, _ second: RouteCoordinate) -> Double {
        CLLocation(latitude: first.latitude, longitude: first.longitude)
            .distance(from: CLLocation(latitude: second.latitude, longitude: second.longitude))
    }
}

private final class IsolatedRouteFileManager: FileManager, @unchecked Sendable {
    let directory: URL

    init(directory: URL) { self.directory = directory }

    override func urls(for directory: SearchPathDirectory, in domainMask: SearchPathDomainMask) -> [URL] {
        [self.directory]
    }
}

private let syntheticGPX = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <g:gpx version="1.1" creator="Plainstride test" xmlns:g="http://www.topografix.com/GPX/1/1" xmlns:other="urn:test">
      <g:metadata><g:name>Woodland routes</g:name></g:metadata>
      <g:wpt lat="47" lon="-122"><g:ele>19</g:ele><g:time>2026-01-01T00:01:00Z</g:time><g:name>Water &lt;refill&gt; &amp; rest</g:name></g:wpt>
      <g:wpt lat="48" lon="-122"/>
      <g:rte><g:name>Detour</g:name><g:rtept lat="47" lon="-122"/><g:rtept lat="47.0005" lon="-122"/></g:rte>
      <g:trk><g:name>Long &amp; winding</g:name>
        <g:trkseg>
          <g:trkpt lat="47" lon="-122"><g:ele>10</g:ele><g:time>2025-12-31T19:00:00.123456-05:00</g:time></g:trkpt>
          <g:trkpt lat="47.002" lon="-122"><g:ele>16</g:ele><g:time>2026-01-01T00:01:00Z</g:time></g:trkpt>
        </g:trkseg>
        <g:trkseg/>
        <g:trkseg>
          <g:trkpt lat="48" lon="-122"><g:ele>100</g:ele></g:trkpt>
          <g:trkpt lat="48.003" lon="-122"><g:ele>96</g:ele></g:trkpt>
        </g:trkseg>
      </g:trk>
      <g:trk><g:name>Shortcut</g:name><g:trkseg>
        <g:trkpt lat="47" lon="-122"><g:extensions><other:ele>900</other:ele></g:extensions></g:trkpt>
        <g:trkpt lat="47.001" lon="-122"/>
      </g:trkseg></g:trk>
    </g:gpx>
    """.utf8)
