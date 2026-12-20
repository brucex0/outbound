import CoreLocation
import SwiftUI
import UniformTypeIdentifiers

/// Owns the native Files → preview → Save sequence for one presentation.
struct RouteFileImport: ViewModifier {
    private struct File: Equatable {
        let url: URL
        let account: ActivityAccountContext
    }
    private struct Preview: Identifiable {
        let route: PreparedRoute
        let distanceM: Double
        let account: ActivityAccountContext
        var id: String { route.id }
    }

    @EnvironmentObject private var routes: CommunityRouteStore
    @EnvironmentObject private var preferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @State private var showsFiles = false
    @State private var pickerAccount: ActivityAccountContext?
    @State private var file: File?
    @State private var preview: Preview?
    @State private var fileError: String?
    @State private var saveError: String?
    @State private var savedAccount: ActivityAccountContext?
    let entry: RouteFinderEntry
    let requestID: Int
    var isActive = true
    let onSaved: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: requestID) { _, _ in openFiles() }
            .onChange(of: isActive) { _, active in
                guard !active else { return }
                pickerAccount = nil; showsFiles = false; file = nil; preview = nil; fileError = nil
            }
            .outboundInputBoundary(isActive: !showsFiles && preview == nil)
            .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.xml, .json, .data],
                          allowsMultipleSelection: false, onCompletion: selectedFile, onCancellation: {
                pickerAccount = nil
                track("picker_cancelled")
            })
            .task(id: file) {
                guard let file else { return }
                await read(file)
            }
            .sheet(item: $preview, onDismiss: {
                saveError = nil
                if let account = savedAccount {
                    savedAccount = nil
                    if isActive, account == ActivityAccountBoundary.current { onSaved() }
                } else { track("preview_cancelled") }
            }) { item in
                importPreview(item)
            }
            .overlay(alignment: .top) {
                if let fileError { RouteToast(message: fileError).allowsHitTesting(false) }
                else if file != nil {
                    ProgressView(String(localized: "route.library.loading", defaultValue: "Loading routes"))
                        .padding(OutboundSpacing.standard)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                        .allowsHitTesting(false)
                }
            }
            .task(id: fileError) {
                guard fileError != nil else { return }
                do { try await Task.sleep(for: .seconds(4)); fileError = nil }
                catch { /* Feedback was replaced or its presentation ended. */ }
            }
    }

    private func openFiles() {
        guard entry.importAnalyticsFeature != nil, isActive, !showsFiles, file == nil, preview == nil, savedAccount == nil else { return }
        let account = ActivityAccountBoundary.current
        fileError = nil
        track("picker_opened")
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestRouteImportFixture") {
            file = File(url: URL(fileURLWithPath: "/Synthetic Lakeside.gpx"), account: account)
            return
        }
        #endif
        pickerAccount = account
        showsFiles = true
    }

    private func selectedFile(_ result: Result<[URL], Error>) {
        guard let account = pickerAccount, account == ActivityAccountBoundary.current else {
            pickerAccount = nil
            return
        }
        pickerAccount = nil
        do {
            guard let url = try result.get().first else { return }
            file = File(url: url, account: account)
        } catch {
            reportReadFailure(error, operation: "picker")
        }
    }

    private func read(_ selected: File) async {
        defer { if file == selected { file = nil } }
        guard selected.account == ActivityAccountBoundary.current else { return }
        do {
            let (route, distanceM) = try await Self.readRoute(selected.url)
            guard !Task.isCancelled, file == selected, selected.account == ActivityAccountBoundary.current else { return }
            preview = Preview(route: route, distanceM: distanceM, account: selected.account)
            track("previewed")
        } catch {
            guard !Task.isCancelled, file == selected, selected.account == ActivityAccountBoundary.current else { return }
            reportReadFailure(error, operation: "read")
        }
    }

    @concurrent private static func readRoute(_ url: URL) async throws -> (PreparedRoute, Double) {
        let route: PreparedRoute
        #if DEBUG && targetEnvironment(simulator)
        if url.path == "/Synthetic Lakeside.gpx",
           ProcessInfo.processInfo.arguments.contains("-OutboundUITestRouteImportFixture") {
            let gpx = """
                <gpx version="1.1"><trk><trkseg>
                <trkpt lat="47.6101" lon="-122.2015"/>
                <trkpt lat="47.6150" lon="-122.2030"/>
                <trkpt lat="47.6200" lon="-122.2040"/>
                </trkseg></trk></gpx>
                """
            route = try RouteFileImporter.parse(data: Data(gpx.utf8), filename: url.lastPathComponent)
            return (route, distance(of: route))
        }
        #endif
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > RouteFileImporter.maximumFileBytes {
            throw RouteImportError.tooLarge
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() } // The read-only handle is released when this scope exits.
        let data = try handle.read(upToCount: RouteFileImporter.maximumFileBytes + 1) ?? Data()
        try Task.checkCancellation()
        route = try RouteFileImporter.parse(data: data, filename: url.lastPathComponent)
        return (route, distance(of: route))
    }

    nonisolated private static func distance(of route: PreparedRoute) -> Double {
        zip(route.points, route.points.dropFirst()).reduce(0) { total, pair in
            total + CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
                .distance(from: CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude))
        }
    }

    private func importPreview(_ item: Preview) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.section) {
                    RoutePreviewMap(points: item.route.directedPoints, showsEndpoints: true)
                        .frame(minHeight: 240)
                        .clipShape(RoundedRectangle(cornerRadius: OutboundRadius.control))
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        Text(item.route.name).outboundTextStyle(.title)
                        Text(preferences.unitSystem.distanceString(meters: item.distanceM, fractionDigits: 1))
                            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                        Text(RouteFinderStrings.onDevice)
                            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    }
                    Button(RouteFinderStrings.save) { save(item) }
                        .buttonStyle(OutboundButtonStyle(.primary))
                        .accessibilityIdentifier("route.import.save")
                }
                .padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "route.find.preview", defaultValue: "Route preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { preview = nil }
                }
            }
            .overlay(alignment: .top) {
                if let saveError { RouteToast(message: saveError).allowsHitTesting(false) }
            }
            .task(id: saveError) {
                guard saveError != nil else { return }
                do { try await Task.sleep(for: .seconds(4)); saveError = nil }
                catch { /* Feedback was replaced or the preview closed. */ }
            }
        }
    }

    private func save(_ item: Preview) {
        guard isActive, preview?.id == item.id, savedAccount == nil else { return }
        guard item.account == ActivityAccountBoundary.current else { preview = nil; return }
        guard routes.saveImported(item.route) else {
            saveError = routes.errorMessage ?? RouteFinderStrings.saveFailed
            routes.errorMessage = nil
            ActivityDiagnosticLog.error(.persistence, "route_file_import_save_failed category=local_storage")
            track("save_failed")
            return
        }
        savedAccount = item.account
        preview = nil
        track("saved")
    }

    private func reportReadFailure(_ error: Error, operation: String) {
        guard !(error is CancellationError), (error as? CocoaError)?.code != .userCancelled else { return }
        ActivityDiagnosticLog.error(.sync, "route_file_import_\(operation)_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        fileError = (error as? RouteImportError)?.localizedDescription ?? RouteFinderStrings.readFailed
        track("file_failed")
    }

    private func track(_ result: String) {
        guard let feature = entry.importAnalyticsFeature else { return }
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string(feature), .result: .string(result)
        ])) }
    }
}

enum RouteFinderStrings {
    static var importLabel: String { String(localized: "import", defaultValue: "Import", table: "RouteFinder") }
    static var onDevice: String { String(localized: "on_device", defaultValue: "On this device", table: "RouteFinder") }
    static var save: String { String(localized: "save", defaultValue: "Save route", table: "RouteFinder") }
    static var rename: String { String(localized: "rename", defaultValue: "Rename route", table: "RouteFinder") }
    static var name: String { String(localized: "name", defaultValue: "Route name", table: "RouteFinder") }
    static var manage: String { String(localized: "manage", defaultValue: "Manage", table: "RouteFinder") }
    static var removeFromSaved: String {
        String(localized: "remove_from_saved_confirm", defaultValue: "Remove route from Saved?", table: "RouteFinder")
    }
    static var saveFailed: String {
        String(localized: "save_failed", defaultValue: "Route couldn’t be saved. Try again.", table: "RouteFinder")
    }
    static var readFailed: String {
        String(localized: "read_failed", defaultValue: "This route file couldn’t be opened. Choose a valid GPX or GeoJSON file and try again.", table: "RouteFinder")
    }
}
