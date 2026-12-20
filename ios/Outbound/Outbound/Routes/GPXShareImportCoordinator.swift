import AppIntents
import Combine
import Foundation

/// Owns the app side of the handoff, including private route persistence and feedback.
@MainActor
final class GPXShareImportCoordinator: ObservableObject {
    static let shared = GPXShareImportCoordinator()

    struct Activation: Equatable {
        let authResolved: Bool
        let account: String?
        let canImport: Bool
        let inboxRevision: Int
    }

    struct Feedback: Identifiable {
        let id = UUID()
        let message: String
        let isSuccess: Bool
    }

    @Published private(set) var inboxRevision = 0
    @Published var preview: PreparedRoute?
    @Published var feedback: Feedback?
    let previewPresenter = StableSheetPresenter()
    var visiblePreviewID: String?

    private let io = GPXShareIO()
    private var analytics: AnalyticsManager?
    private var documentTask: Task<Void, Never>?
    private var activeAccount: String?

    func configureAnalytics(_ analytics: AnalyticsManager) {
        self.analytics = analytics
    }

    func accountChanged(to account: String?) {
        guard activeAccount != account else { return }
        if activeAccount != nil {
            documentTask?.cancel()
            preview = nil
            feedback = nil
            previewPresenter.dismiss()
        }
        activeAccount = account
    }

    func openDocument(_ url: URL) {
        guard GPXShareFile.isGPX(filename: url.lastPathComponent) else { return }
        documentTask?.cancel()
        documentTask = Task {
            do {
                try await io.stageDocument(url)
                guard !Task.isCancelled else { return }
                inboxRevision += 1
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                GPXShareDiagnostics.record("open_document", error)
                showFailure(error)
                await track(source: .openIn, result: "failure")
            }
        }
    }

    func openShortcut(_ file: IntentFile) async throws {
        do {
            try await io.stageShortcut(file)
            // The scene might already be active. Publish only after the durable write.
            inboxRevision += 1
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            GPXShareDiagnostics.record("stage_shortcut", error)
            await track(source: .shortcut, result: "failure")
            throw error
        }
    }

    func importIfReady(_ activation: Activation, store: CommunityRouteStore) async {
        guard activation.authResolved else { return }
        let scope: UUID?
        do {
            scope = try await io.synchronizeScope(account: activation.account)
        } catch is CancellationError {
            return
        } catch {
            GPXShareDiagnostics.record("synchronize_scope", error)
            return
        }

        guard activation.canImport, let scope, !Task.isCancelled else { return }
        let share: GPXShareFile
        do {
            guard let pending = try await io.pending() else { return }
            share = pending
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            GPXShareDiagnostics.record("read_pending", error)
            showFailure(error)
            return
        }

        guard !Task.isCancelled, activation.account == activeAccount else { return }
        guard share.scope == nil || share.scope == scope else {
            await discard(share)
            return
        }

        let route: PreparedRoute
        do {
            route = try await io.prepareRoute(share)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            GPXShareDiagnostics.record("parse_shared_route", error)
            showFailure(error)
            await discard(share)
            await track(source: share.source, result: "failure")
            return
        }

        guard !Task.isCancelled, activation.account == activeAccount else { return }
        if let saved = store.imported.first(where: { $0.id == route.id }) {
            preview = saved
            await discard(share)
            return
        }

        let saved = store.saveImported(route)
        if saved {
            preview = route
        } else {
            GPXShareDiagnostics.record("save_shared_route", GPXShareError.inboxUnavailable)
            feedback = Feedback(message: store.errorMessage ?? RouteImportError.invalid.localizedDescription, isSuccess: false)
            store.errorMessage = nil
        }
        await discard(share)
        await track(source: share.source, result: saved ? "success" : "failure")
    }

    func showSavedFeedback() {
        feedback = Feedback(
            message: String(localized: "gpx.share.saved", defaultValue: "GPX route saved in My Routes."),
            isSuccess: true
        )
    }

    func dismissPreview() {
        let hasUnseenRoute = preview.map { $0.id != visiblePreviewID } ?? false
        visiblePreviewID = nil
        preview = nil
        if hasUnseenRoute { showSavedFeedback() }
    }

    private func showFailure(_ error: Error) {
        let message: String
        switch error as? GPXShareError {
        case .invalid, .unsupported: message = RouteImportError.invalid.localizedDescription
        case .tooLarge: message = RouteImportError.tooLarge.localizedDescription
        case .inboxFull:
            message = String(localized: "gpx.share.pending", defaultValue: "Open the previous route, then share this file again.")
        default:
            message = (error as? RouteImportError)?.localizedDescription
                ?? String(localized: "gpx.share.failed", defaultValue: "Couldn’t import this GPX route. Share the file again.")
        }
        feedback = Feedback(message: message, isSuccess: false)
    }

    private func discard(_ share: GPXShareFile) async {
        do { try await io.remove(share) }
        catch { GPXShareDiagnostics.record("remove_pending", error) }
    }

    private func track(source: GPXShareSource, result: String) async {
        guard !Task.isCancelled else { return }
        await analytics?.track(.init(.routeImportCompleted, properties: [
            .sourceType: .string(source.rawValue),
            .result: .string(result)
        ]))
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

    func stageShortcut(_ file: IntentFile) throws {
        try Task.checkCancellation()
        let inbox = try GPXShareInbox()
        let share = try GPXShareFile(shortcutFile: file, scope: inbox.activeScope())
        try Task.checkCancellation()
        try inbox.stage(share)
    }

    func pending() throws -> GPXShareFile? {
        try Task.checkCancellation()
        return try GPXShareInbox().pending()
    }

    func prepareRoute(_ share: GPXShareFile) throws -> PreparedRoute {
        try Task.checkCancellation()
        // The transfer ID makes recovery after a save and before inbox cleanup idempotent.
        return try RouteFileImporter.parse(data: share.data, filename: share.filename, id: share.id.uuidString)
    }

    func remove(_ share: GPXShareFile) throws { try GPXShareInbox().remove(share) }
}

extension GPXShareFile {
    nonisolated init(shortcutFile file: IntentFile, scope: UUID?) throws {
        if let url = file.fileURL {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            try self.init(reading: url, filename: file.filename, source: .shortcut, scope: scope)
        } else {
            // This representation already lives in memory. The same byte and parser limits apply.
            try self.init(data: file.data, filename: file.filename, source: .shortcut, scope: scope)
        }
    }
}
