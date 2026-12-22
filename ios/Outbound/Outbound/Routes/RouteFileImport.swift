import SwiftUI
import UniformTypeIdentifiers

/// Owns the import sheet, native Files picker, and preview.
struct RouteFileImport: ViewModifier {
    private struct File: Equatable {
        let url: URL
        let presentationID: UUID
    }
    private struct Presentation: Identifiable {
        let id = UUID()
        let account: ActivityAccountContext
        var draft: RouteImportDraft?
    }

    @Environment(\.analyticsManager) private var analytics
    @State private var showsFiles = false
    @State private var file: File?
    @State private var presentation: Presentation?
    @State private var pasteText = ""
    @State private var promptCopied = false
    @FocusState private var pasteFocused: Bool
    @State private var fileError: String?
    @State private var savedAccount: ActivityAccountContext?
    @State private var isFilePresentation = false
    let entry: RouteFinderEntry
    let requestID: Int
    var isActive = true
    let onSaved: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: requestID) { _, _ in openImport() }
            .onChange(of: isActive) { _, active in
                guard !active else { return }
                showsFiles = false
                file = nil
                presentation = nil
                pasteText = ""
                fileError = nil
                promptCopied = false
            }
            .outboundInputBoundary(isActive: !showsFiles && presentation == nil)
            .task(id: file) {
                guard let file else { return }
                await read(file)
            }
            .sheet(item: $presentation, onDismiss: finishPresentation) { _ in
                if let item = presentation {
                    if let draft = item.draft {
                        RouteImportPreview(draft: draft, isCurrentAccount: {
                            isActive && item.account == ActivityAccountBoundary.current
                        }, onClose: {
                            presentation = nil
                        }, onSaved: { _ in
                            savedAccount = item.account
                            if draft.source == .files { presentation = nil }
                        }, onEditLink: [GPXShareSource.googleMapsPaste, .appleMapsPaste, .mapsLinkPaste].contains(draft.source) ? {
                            presentation?.draft = nil
                        } : nil, onOutcome: { outcome in
                            if draft.source == .files, outcome != "preview_cancelled" { track(outcome) }
                        })
                        .id(draft.id)
                    } else { importRoute(item) }
                }
            }
            .task(id: fileError) {
                guard fileError != nil else { return }
                do { try await Task.sleep(for: .seconds(4)); fileError = nil }
                catch { /* Feedback was replaced or its presentation ended. */ }
            }
            .task(id: promptCopied) {
                guard promptCopied else { return }
                do { try await Task.sleep(for: .seconds(2)); promptCopied = false }
                catch { /* The modal closed or another copy replaced this confirmation. */ }
            }
    }

    private func openFiles(_ item: Presentation) {
        guard canEdit(item) else { return }
        pasteFocused = false
        fileError = nil
        track("picker_opened")
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestRouteImportFixture") {
            file = File(url: URL(fileURLWithPath: "/Synthetic Lakeside.gpx"), presentationID: item.id)
            return
        }
        #endif
        showsFiles = true
    }

    private func openImport() {
        guard canPresent else { return }
        fileError = nil
        pasteText = ""
        presentation = Presentation(account: ActivityAccountBoundary.current)
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("external_route_planning"), .result: .string("opened")
        ])) }
    }

    private func selectedFile(_ result: Result<[URL], Error>, from item: Presentation) {
        guard canEdit(item) else { return }
        do {
            guard let url = try result.get().first else { return }
            file = File(url: url, presentationID: item.id)
        } catch {
            reportReadFailure(error, operation: "picker")
        }
    }

    private func canEdit(_ item: Presentation) -> Bool {
        isActive && item.account == ActivityAccountBoundary.current
            && presentation?.id == item.id && presentation?.draft == nil && file == nil && !showsFiles
    }

    private var canPresent: Bool {
        entry.importAnalyticsFeature != nil && isActive && !showsFiles
            && file == nil && presentation == nil && savedAccount == nil
    }

    private func importRoute(_ item: Presentation) -> some View {
        NavigationStack {
            Form {
                Section {
                    Text(RouteImportText.importInstructions)
                        .outboundTextStyle(.supporting)
                    TextField(RouteImportText.link, text: $pasteText)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($pasteFocused)
                        .onSubmit { submitMapsLink(item, text: pasteText) }
                        .accessibilityIdentifier("route.import.maps.link")
                    PasteButton(payloadType: String.self) { values in
                        if let text = values.first { submitMapsLink(item, text: text) }
                    }
                }
                Section {
                    Button { openFiles(item) } label: {
                        Label(RouteImportText.chooseFile, systemImage: "folder")
                            .outboundTapTarget()
                    }
                    .tint(OutboundPalette.primaryText)
                    .accessibilityIdentifier("route.import.file")
                    Button(action: copyAIPrompt) {
                        Label(promptCopied ? RouteImportText.promptCopied : RouteImportText.copyPrompt,
                              systemImage: promptCopied ? "checkmark" : "doc.on.doc")
                            .outboundTapTarget()
                    }
                    .tint(OutboundPalette.primaryText)
                    .accessibilityIdentifier("route.import.ai_prompt")
                } footer: {
                    Text(RouteImportText.aiPromptHelp)
                        .foregroundStyle(OutboundPalette.primaryText)
                }
            }
            .disabled(file != nil || showsFiles)
            .scrollDismissesKeyboard(.interactively)
            .outboundDismissKeyboardOnOutsideTap { pasteFocused = false }
            .navigationTitle(RouteImportText.importRoute)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { presentation = nil }
                        .tint(OutboundPalette.primaryText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(RouteImportText.preview) { submitMapsLink(item, text: pasteText) }
                        .tint(OutboundPalette.primaryText)
                        .disabled(file != nil || pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.xml, .json, .data],
                      allowsMultipleSelection: false, onCompletion: { selectedFile($0, from: item) },
                      onCancellation: { track("picker_cancelled") })
        .overlay(alignment: .top) {
            if let fileError { RouteToast(message: fileError).allowsHitTesting(false) }
            else if file != nil {
                ProgressView(String(localized: "route.library.loading", defaultValue: "Loading routes"))
                    .padding(OutboundSpacing.standard)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                    .allowsHitTesting(false)
            }
        }
    }

    private func submitMapsLink(_ item: Presentation, text: String) {
        guard canEdit(item),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let input: RouteImportDraft.Input
        let source: GPXShareSource
        do {
            let url = try MapsShareProvider.extractURL(from: text)
            guard let provider = MapsShareProvider.provider(of: url) else { throw GoogleMapsRouteError.unsupportedLink }
            input = .mapsLink(url, provider)
            source = provider == .appleMaps ? .appleMapsPaste : .googleMapsPaste
        } catch {
            ActivityDiagnosticLog.error(.sync, "maps_route_paste_failed category=invalid_link")
            input = .failure(RouteImportText.badLink)
            source = .mapsLinkPaste
        }
        pasteFocused = false
        pasteText = String(text.prefix(32_768))
        presentation?.draft = RouteImportDraft(input: input, source: source)
    }

    private func finishPresentation() {
        showsFiles = false
        file = nil
        fileError = nil
        pasteText = ""
        promptCopied = false
        defer { savedAccount = nil; isFilePresentation = false }
        guard isFilePresentation else { return }
        if let account = savedAccount {
            if isActive, account == ActivityAccountBoundary.current { onSaved() }
        } else {
            track("preview_cancelled")
        }
    }

    private func copyAIPrompt() {
        UIPasteboard.general.string = RouteImportText.aiPrompt
        promptCopied = true
        AccessibilityNotification.Announcement(RouteImportText.promptCopied).post()
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("external_route_planning"), .result: .string("prompt_copied")
        ])) }
    }

    private func read(_ selected: File) async {
        defer { if file == selected { file = nil } }
        guard let item = presentation, item.id == selected.presentationID,
              item.account == ActivityAccountBoundary.current else { return }
        let input: RouteImportDraft.Input
        do {
            input = .files(try await Self.readRoutes(selected.url))
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            ActivityDiagnosticLog.error(.sync, "route_file_import_read_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            input = .failure((error as? RouteImportError)?.localizedDescription ?? RouteFinderStrings.readFailed)
        }
        guard !Task.isCancelled, file == selected, isActive, presentation?.id == item.id,
              item.account == ActivityAccountBoundary.current else { return }
        isFilePresentation = true
        presentation?.draft = RouteImportDraft(input: input, source: .files)
        if case .failure = input { track("file_failed") } else { track("previewed") }
    }

    @concurrent private static func readRoutes(_ url: URL) async throws -> [PreparedRoute] {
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
            return try RouteFileImporter.candidateRoutes(data: Data(gpx.utf8), filename: url.lastPathComponent)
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
        return try RouteFileImporter.candidateRoutes(data: data, filename: url.lastPathComponent)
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
