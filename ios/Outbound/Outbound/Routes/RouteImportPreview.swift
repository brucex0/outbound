import SwiftUI

struct RouteImportPreview: View {
    private enum Edit { case name, stop(UUID) }

    @EnvironmentObject private var routes: CommunityRouteStore
    @EnvironmentObject private var preferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @StateObject private var model: RouteImportPreviewModel
    @State private var editing: Edit?
    @State private var editedText = ""
    @State private var feedback: String?
    @State private var feedbackSuccess = false
    @State private var saved = false
    @State private var loadRevision = 0

    let isCurrentAccount: () -> Bool
    let onClose: () -> Void
    let onSaved: (PreparedRoute) -> Void
    let onUse: ((PreparedRoute) -> Bool)?
    let onEditLink: (() -> Void)?
    var onOutcome: (String) -> Void = { _ in }

    init(draft: RouteImportDraft, isCurrentAccount: @escaping () -> Bool, onClose: @escaping () -> Void,
         onSaved: @escaping (PreparedRoute) -> Void = { _ in }, onUse: ((PreparedRoute) -> Bool)? = nil,
         onEditLink: (() -> Void)? = nil, onOutcome: @escaping (String) -> Void = { _ in }) {
        _model = StateObject(wrappedValue: RouteImportPreviewModel(draft: draft))
        self.isCurrentAccount = isCurrentAccount
        self.onClose = onClose
        self.onSaved = onSaved
        self.onUse = onUse
        self.onEditLink = onEditLink
        self.onOutcome = onOutcome
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.section) {
                    if model.loading {
                        ProgressView(model.isGoogleMaps ? RouteImportText.loadingLink : RouteImportText.loadingFile)
                    } else if let loadError = model.loadError {
                        ContentUnavailableView {
                            Label(RouteImportText.unavailable, systemImage: "map")
                        } description: {
                            Text(loadError)
                        } actions: {
                            if model.canRetryLoad {
                                Button { loadRevision += 1 } label: {
                                    Text(RouteImportText.retry).outboundTapTarget()
                                }
                                .buttonStyle(OutboundButtonStyle(.secondary))
                            }
                            if let onEditLink {
                                Button(action: onEditLink) {
                                    Text(RouteImportText.editLink).outboundTapTarget()
                                }
                                .buttonStyle(OutboundButtonStyle(.secondary))
                            }
                        }
                    } else {
                        preview
                    }
                }
                .padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "route.find.preview", defaultValue: "Route preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(saved ? RouteImportText.close : String(localized: "Cancel")) {
                        if !saved { onOutcome("preview_cancelled") }
                        onClose()
                    }
                }
            }
            .overlay(alignment: .top) {
                if let feedback {
                    RouteToast(message: feedback, systemImage: feedbackSuccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .allowsHitTesting(false)
                }
            }
        }
        .task(id: loadRevision) {
            await model.load()
            if model.loadError != nil { onOutcome("preview_failed"); track("failure") }
        }
        .task(id: model.revision) { await model.rebuild(model.revision) }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(4)); feedback = nil }
            catch { /* Feedback was replaced or the preview closed. */ }
        }
        .alert(editTitle, isPresented: Binding(
            get: { editing != nil },
            set: { if !$0 { editing = nil } }
        )) {
            TextField(editTitle, text: $editedText)
            Button(String(localized: "Cancel"), role: .cancel) { editing = nil }
            Button(RouteImportText.done) {
                let text = editedText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    switch editing {
                    case .name: model.name = String(text.prefix(160))
                    case .stop(let id): model.editStop(id: id, input: String(text.prefix(500)))
                    case nil: break
                    }
                }
                editing = nil
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let route = model.route {
            RoutePreviewMap(route: route, showsEndpoints: true)
                .id(model.mapRevision)
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: OutboundRadius.control))
        }
        if !model.name.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(model.name).outboundTextStyle(.title)
                Spacer(minLength: OutboundSpacing.compact)
                if !saved {
                    Button {
                        editedText = model.name
                        editing = .name
                    } label: {
                        Image(systemName: "pencil")
                            .outboundTapTarget()
                    }
                    .accessibilityLabel(RouteFinderStrings.rename)
                }
            }
        }
        if let distance = model.distance {
            Text(preferences.unitSystem.distanceString(meters: distance, fractionDigits: 1))
                .outboundTextStyle(.metric)
                .accessibilityIdentifier("route.import.distance")
        }
        if model.isGoogleMaps {
            Text(RouteImportText.rebuilt).outboundTextStyle(.supporting).foregroundStyle(.secondary)
            if model.walkingInsteadOfDriving {
                Text(RouteImportText.driving).outboundTextStyle(.supporting).foregroundStyle(.secondary)
            }
        } else if model.route != nil {
            Text(RouteFinderStrings.onDevice).outboundTextStyle(.supporting).foregroundStyle(.secondary)
        }
        if model.rebuilding {
            ProgressView(RouteImportText.rebuilding)
        }
        if let error = model.routeError {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text(error).outboundTextStyle(.supporting)
                Button { model.requestRebuild() } label: {
                    Text(RouteImportText.retry).outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
            }
        }
        if !saved && model.alternatives.count > 1 {
            Picker(RouteImportText.track, selection: Binding(
                get: { model.route?.id ?? model.alternatives[0].id },
                set: { id in
                    if let choice = model.alternatives.first(where: { $0.id == id }) { model.select(choice) }
                }
            )) {
                ForEach(model.alternatives) { route in
                    Text(route.name).tag(route.id)
                }
            }
            .pickerStyle(.menu)
        }
        if !model.stops.isEmpty {
            googleStops
        } else if let waypoints = model.route?.waypoints, !waypoints.isEmpty {
            LazyVStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text(RouteImportText.stops).outboundTextStyle(.sectionHeading)
                ForEach(waypoints.indices, id: \.self) { index in
                    Text(waypoints[index].name ?? RouteImportText.stop(index + 1))
                }
            }
        }
        if model.route?.hasSegmentGaps == true {
            Text(RouteImportText.guidanceGap).outboundTextStyle(.supporting).foregroundStyle(.secondary)
        }
        VStack(spacing: OutboundSpacing.compact) {
            if !saved {
                Button(action: save) {
                    Text(RouteFinderStrings.save).outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.primary))
                .disabled(!model.canUseRoute || !isCurrentAccount())
                .accessibilityIdentifier("route.import.save")
            } else if let route = model.namedRoute(), route.isUsableForGuidance, let onUse {
                Button {
                    if isCurrentAccount(), !onUse(route), let error = routes.errorMessage {
                        showFeedback(error)
                        routes.errorMessage = nil
                    }
                } label: {
                    Text(String(localized: "route.import.action.use", defaultValue: "Use for Route Guidance"))
                        .outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.primary))
            }
            RouteGPXExportButton(route: model.namedRoute(), isCurrentAccount: isCurrentAccount) {
                showFeedback(RouteImportText.exportFailed)
            }
        }
    }

    private var googleStops: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(RouteImportText.stops).outboundTextStyle(.sectionHeading)
            ForEach(Array(model.stops.enumerated()), id: \.element.id) { item in
                let stop = item.element
                HStack(alignment: .top, spacing: OutboundSpacing.compact) {
                    Text("\(item.offset + 1).").monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Button {
                        editedText = stop.isCurrentLocation ? "" : stop.input
                        editing = .stop(stop.id)
                    } label: {
                        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                            Text(stop.input).foregroundStyle(.primary)
                            if let issue = stop.issue {
                                Text(issue).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .outboundTapTarget()
                    }
                    .buttonStyle(.plain)
                    .disabled(saved)
                    if !saved {
                        Menu {
                            Button(RouteImportText.moveUp) { model.moveStop(id: stop.id, by: -1) }
                                .disabled(item.offset == 0)
                            Button(RouteImportText.moveDown) { model.moveStop(id: stop.id, by: 1) }
                                .disabled(item.offset == model.stops.count - 1)
                            Button(RouteImportText.remove, role: .destructive) { model.removeStop(id: stop.id) }
                                .disabled(model.stops.count <= 2)
                        } label: {
                            Image(systemName: "ellipsis").outboundTapTarget()
                        }
                        .accessibilityLabel(RouteImportText.stopOptions)
                    }
                }
            }
        }
    }

    private var editTitle: String {
        if case .stop = editing { return RouteImportText.editStop }
        return RouteFinderStrings.name
    }

    private func save() {
        guard !saved, isCurrentAccount(), let route = model.namedRoute() else { return }
        guard routes.saveImported(route) else {
            showFeedback(routes.errorMessage ?? RouteFinderStrings.saveFailed)
            routes.errorMessage = nil
            ActivityDiagnosticLog.error(.persistence, "route_import_save_failed category=local_storage")
            onOutcome("save_failed")
            track("failure")
            return
        }
        saved = true
        showFeedback(RouteImportText.saved, success: true)
        onOutcome("saved")
        track("success")
        onSaved(route)
    }

    private func showFeedback(_ message: String, success: Bool = false) {
        feedbackSuccess = success
        feedback = message
    }

    private func track(_ result: String) {
        let source = model.draft.source.rawValue
        Task { await analytics?.track(.init(.routeImportCompleted, properties: [
            .sourceType: .string(source), .result: .string(result)
        ])) }
    }
}

struct RouteGPXExportButton: View {
    @State private var exportTask: Task<Void, Never>?
    let route: PreparedRoute?
    let isCurrentAccount: () -> Bool
    let onFailure: () -> Void

    var body: some View {
        Button(action: export) {
            Text(RouteImportText.export).outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .disabled(route == nil || exportTask != nil || !isCurrentAccount())
        .accessibilityIdentifier("route.import.export")
        .onDisappear { exportTask?.cancel() }
    }

    private func export() {
        guard exportTask == nil, isCurrentAccount(), let route else { return }
        exportTask = Task {
            defer { exportTask = nil }
            do {
                let file = try await Self.writeExport(route)
                defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                guard !Task.isCancelled, isCurrentAccount() else { return }
                await SystemSharePresenter.present(activityItems: [file])
            } catch {
                guard !Task.isCancelled else { return }
                ActivityDiagnosticLog.error(.persistence, "route_export_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                onFailure()
            }
        }
    }

    @concurrent private static func writeExport(_ route: PreparedRoute) async throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let safeName = route.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let filename = String(decoding: safeName.utf8.prefix(180), as: UTF8.self)
        let file = directory.appendingPathComponent(filename + ".gpx")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try RouteGPXExporter.data(for: route).write(to: file, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return file
    }
}

enum RouteImportText {
    static var google: String { String(localized: "google", defaultValue: "Import from Google Maps", table: "RouteImport") }
    static var link: String { String(localized: "link", defaultValue: "Google Maps link", table: "RouteImport") }
    static var editLink: String { String(localized: "edit_link", defaultValue: "Edit link", table: "RouteImport") }
    static var preview: String { String(localized: "preview", defaultValue: "Preview", table: "RouteImport") }
    static var badLink: String { String(localized: "bad_link", defaultValue: "Choose a Google Maps directions or place link.", table: "RouteImport") }
    static var loadingLink: String { String(localized: "loading_link", defaultValue: "Reading Google Maps link…", table: "RouteImport") }
    static var loadingFile: String { String(localized: "loading_file", defaultValue: "Reading route file…", table: "RouteImport") }
    static var unavailable: String { String(localized: "unavailable", defaultValue: "Route preview unavailable", table: "RouteImport") }
    static var rebuilt: String { String(localized: "rebuilt", defaultValue: "Rebuilt from your Google Maps stops. The path may differ from Google’s route.", table: "RouteImport") }
    static var driving: String { String(localized: "driving", defaultValue: "This driving route was rebuilt for walking.", table: "RouteImport") }
    static var rebuilding: String { String(localized: "rebuilding", defaultValue: "Rebuilding route…", table: "RouteImport") }
    static var retry: String { String(localized: "Retry") }
    static var close: String { String(localized: "Close") }
    static var done: String { String(localized: "Done") }
    static var track: String { String(localized: "track", defaultValue: "Track", table: "RouteImport") }
    static var stops: String { String(localized: "stops", defaultValue: "Stops", table: "RouteImport") }
    static var editStop: String { String(localized: "edit_stop", defaultValue: "Edit stop", table: "RouteImport") }
    static var stopOptions: String { String(localized: "stop_options", defaultValue: "Stop options", table: "RouteImport") }
    static var moveUp: String { String(localized: "move_up", defaultValue: "Move up", table: "RouteImport") }
    static var moveDown: String { String(localized: "move_down", defaultValue: "Move down", table: "RouteImport") }
    static var remove: String { String(localized: "Remove") }
    static var saved: String { String(localized: "saved", defaultValue: "Saved to My Routes", table: "RouteImport") }
    static var export: String { String(localized: "export", defaultValue: "Export GPX", table: "RouteImport") }
    static var guidanceGap: String { String(localized: "guidance_gap", defaultValue: "This route has gaps between segments, so route guidance is unavailable.", table: "RouteImport") }
    static var exportFailed: String { String(localized: "export_failed", defaultValue: "This route couldn’t be exported. Try again.", table: "RouteImport") }
    static func stop(_ number: Int) -> String {
        String(format: String(localized: "numbered_stop", defaultValue: "Stop %d", table: "RouteImport"), number)
    }
}
