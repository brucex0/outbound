import Combine
import Foundation

/// Owns the app side of the handoff until the route is explicitly saved or dismissed.
@MainActor
final class GPXShareImportCoordinator: ObservableObject {
    struct Activation: Equatable {
        let authResolved: Bool
        let account: String?
        let canImport: Bool
        let canApplySaves: Bool
        let routeRemovalRevision: Int
        let inboxRevision: Int
    }

    struct Feedback: Identifiable {
        let id = UUID()
        let message: String
        let isSuccess: Bool
    }

    @Published private(set) var inboxRevision = 0
    @Published private(set) var preview: RouteImportDraft?
    @Published private var mapsArrivalScope: UUID?
    @Published var feedback: Feedback?
    let previewPresenter = StableSheetPresenter()
    var presentedPreviewID: UUID?

    private let io = GPXShareIO()
    private var documentTask: Task<Void, Never>?
    private var activeAccount: String?
    private var finishedID: UUID?
    private var reportedSaveFailureID: UUID?

    func accountChanged(to account: String?) {
        guard activeAccount != account else { return }
        if activeAccount != nil {
            documentTask?.cancel()
            preview = nil
            mapsArrivalScope = nil
            feedback = nil
            reportedSaveFailureID = nil
            previewPresenter.dismiss()
        }
        activeAccount = account
    }

    func inboxDidReceiveShare() {
        inboxRevision += 1
    }

    func openDocument(_ url: URL, analytics: AnalyticsManager?) {
        guard GPXShareFile.isGPX(filename: url.lastPathComponent) else { return }
        documentTask?.cancel()
        documentTask = Task {
            do {
                try await io.stageDocument(url)
                guard !Task.isCancelled else { return }
                inboxDidReceiveShare()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                GPXShareDiagnostics.record("open_document", error)
                let message = Self.message(for: error)
                let inboxWasFull = error as? GPXShareError == .inboxFull
                if inboxWasFull || preview != nil {
                    feedback = Feedback(message: message, isSuccess: false)
                    if inboxWasFull { inboxDidReceiveShare() }
                    Task { await analytics?.track(.init(.routeImportCompleted, properties: [
                        .sourceType: .string(GPXShareSource.openIn.rawValue), .result: .string("failure")
                    ])) }
                } else {
                    preview = RouteImportDraft(input: .failure(message), source: .openIn)
                }
            }
        }
    }

    func importIfReady(
        _ activation: Activation,
        routes: CommunityRouteStore,
        analytics: AnalyticsManager,
        isCurrentAccount: () -> Bool,
        canApplySaves: () -> Bool
    ) async {
        guard activation.authResolved else { return }
        mapsArrivalScope = nil
        let scope: UUID?
        do {
            scope = try await io.synchronizeScope(account: activation.account)
        } catch is CancellationError {
            return
        } catch {
            GPXShareDiagnostics.record("synchronize_scope", error)
            return
        }

        guard activation.canImport, let scope, !Task.isCancelled, isCurrentAccount() else { return }
        // Wait for the batch and the existing GPX/link intake before offering an arrival.
        defer {
            if !Task.isCancelled, isCurrentAccount(), canApplySaves() { mapsArrivalScope = scope }
        }
        if activation.canApplySaves, canApplySaves() {
            routes.retryMapsShareArrivalCompletion()
            await applyPendingSaves(scope: scope, routes: routes, analytics: analytics) {
                isCurrentAccount() && canApplySaves()
            }
        }
        guard !Task.isCancelled, isCurrentAccount() else { return }
        let share: RouteShareInboxItem
        do {
            guard let pending = try await io.pending() else { return }
            share = pending
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            GPXShareDiagnostics.record("read_pending", error)
            let message = Self.message(for: error)
            if preview != nil {
                feedback = Feedback(message: message, isSuccess: false)
            } else {
                preview = RouteImportDraft(input: .failure(message), source: .shareSheet)
            }
            return
        }

        guard !Task.isCancelled, activation.account == activeAccount else { return }
        guard share.id != preview?.id else { return }
        guard share.id != finishedID, share.scope == nil || share.scope == scope else {
            await discard(id: share.id)
            return
        }

        let input: RouteImportDraft.Input
        do {
            switch share {
            case .gpx(let file): input = .files(try await io.prepareRoutes(file))
            case .googleMaps(let link): input = .mapsLink(link.url, .googleMaps)
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, activation.account == activeAccount else { return }
            GPXShareDiagnostics.record("parse_shared_route", error)
            preview = RouteImportDraft(id: share.id, input: .failure(Self.message(for: error)), source: share.source)
            return
        }
        guard !Task.isCancelled, activation.account == activeAccount else { return }
        preview = RouteImportDraft(id: share.id, input: input, source: share.source)
    }

    private func applyPendingSaves(
        scope: UUID,
        routes: CommunityRouteStore,
        analytics: AnalyticsManager,
        canApply: () -> Bool
    ) async {
        do {
            for save in try await io.pendingSaves(scope: scope) {
                guard !Task.isCancelled, canApply() else { return }
                switch routes.applyGoogleMapsShareSave(save) {
                case .applied:
                    trackShareSave("success", source: save.importSource, analytics: analytics)
                case .alreadyApplied:
                    break
                case .failed:
                    let message = routes.errorMessage ?? Self.saveFailureMessage
                    routes.errorMessage = nil
                    feedback = Feedback(message: message, isSuccess: false)
                    if reportedSaveFailureID != save.id {
                        reportedSaveFailureID = save.id
                        trackShareSave("failure", source: save.importSource, analytics: analytics)
                    }
                    return
                }
                if reportedSaveFailureID == save.id { reportedSaveFailureID = nil }
                do {
                    try await io.acknowledgeSave(save)
                } catch is CancellationError {
                    return
                } catch {
                    // The route is durable. Retry inbox cleanup later without showing an import failure.
                    GPXShareDiagnostics.record("acknowledge_maps_share_save", error)
                    return
                }
            }
        } catch {
            guard !Task.isCancelled, canApply() else { return }
            GPXShareDiagnostics.record("read_maps_share_saves", error)
            feedback = Feedback(message: Self.saveFailureMessage, isSuccess: false)
        }
    }

    private static var saveFailureMessage: String {
        String(localized: "share_apply_retry",
               defaultValue: "A shared route is waiting to be added. Open Plainstride again to retry.", table: "RouteImport")
    }

    private func trackShareSave(_ result: String, source: GPXShareSource, analytics: AnalyticsManager) {
        Task { await analytics.track(.init(.routeImportCompleted, properties: [
            .sourceType: .string(source.rawValue), .result: .string(result)
        ])) }
    }

    func mapsShareArrivalScope(for account: String?) -> UUID? {
        guard account != nil, activeAccount == account else { return nil }
        return mapsArrivalScope
    }

    func finishPreview(id: UUID) {
        guard preview?.id == id else { return }
        finishedID = id
        Task { await discard(id: id) }
    }

    func dismissPreview(id: UUID) {
        if presentedPreviewID == id { presentedPreviewID = nil }
        guard preview?.id == id else { return }
        finishPreview(id: id)
        preview = nil
    }

    func showPendingFeedback() {
        if feedback == nil {
            feedback = Feedback(message: String(localized: "route.share.waiting_for_preview",
                defaultValue: "The shared route is ready to preview when this screen closes."), isSuccess: true)
        }
    }

    private static func message(for error: Error) -> String {
        if let importError = error as? RouteImportError { return importError.localizedDescription }
        switch error as? GPXShareError {
        case .invalid, .unsupported: return RouteImportError.invalid.localizedDescription
        case .tooLarge: return RouteImportError.tooLarge.localizedDescription
        case .inboxFull:
            return String(localized: "gpx.share.pending", defaultValue: "Open the previous route, then share this file again.")
        default:
            return String(localized: "gpx.share.failed", defaultValue: "Couldn’t import this GPX route. Share the file again.")
        }
    }

    private func discard(id: UUID) async {
        do { try await io.remove(id: id) }
        catch { GPXShareDiagnostics.record("remove_pending", error) }
    }
}

private actor GPXShareIO {
    private let accountScopeKey = "gpx_share_account_scope_v1"

    func synchronizeScope(account: String?) throws -> UUID? {
        try Task.checkCancellation()
        let defaults = UserDefaults.standard
        let inbox = try GPXShareInbox()
        let previous = defaults.dictionary(forKey: accountScopeKey)
        let scope: UUID?
        if let account {
            if previous?["account"] as? String == account,
               let raw = previous?["scope"] as? String, let saved = UUID(uuidString: raw) {
                scope = saved
            } else {
                let fresh = UUID()
                defaults.set(["account": account, "scope": fresh.uuidString], forKey: accountScopeKey)
                scope = fresh
            }
        } else {
            defaults.removeObject(forKey: accountScopeKey)
            scope = nil
        }
        if try inbox.activeScope() != scope {
            try inbox.setActiveScope(scope)
        }
        return scope
    }

    func stageDocument(_ url: URL) throws {
        try Task.checkCancellation()
        let inbox = try GPXShareInbox()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let share = try GPXShareFile(
            reading: url, filename: url.lastPathComponent, source: .openIn, scope: inbox.activeScope()
        )
        try Task.checkCancellation()
        try inbox.stage(share)
    }

    func pending() throws -> RouteShareInboxItem? {
        try Task.checkCancellation()
        return try GPXShareInbox().pending()
    }

    func pendingSaves(scope: UUID) throws -> [GoogleMapsRouteSave] {
        try Task.checkCancellation()
        return try GPXShareInbox().pendingSaves(scope: scope)
    }

    func acknowledgeSave(_ save: GoogleMapsRouteSave) throws {
        try GPXShareInbox().acknowledgeSave(save)
    }

    func prepareRoutes(_ share: GPXShareFile) throws -> [PreparedRoute] {
        try Task.checkCancellation()
        // The transfer ID makes recovery after a save and before inbox cleanup idempotent.
        return try RouteFileImporter.candidateRoutes(data: share.data, filename: share.filename, id: share.id.uuidString)
    }

    func remove(id: UUID) throws { try GPXShareInbox().remove(id: id) }
}
