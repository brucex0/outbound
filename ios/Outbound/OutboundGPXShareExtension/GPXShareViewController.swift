import Combine
import OSLog
import SwiftUI
import UniformTypeIdentifiers
import UIKit

final class GPXShareViewController: UIViewController {
    private static let logger = Logger(subsystem: "plainstride.outbound", category: "GPXShare")

    private let status = GPXShareStatus()
    private var progress: Progress?
    private var work: Task<Void, Never>?
    private var hasClosed = false

    override func viewDidLoad() {
        super.viewDidLoad()
        let hosted = UIHostingController(rootView: GPXShareView(status: status, close: { [weak self] in self?.close() }))
        addChild(hosted)
        hosted.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosted.view)
        NSLayoutConstraint.activate([
            hosted.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosted.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hosted.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosted.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        hosted.didMove(toParent: self)
        loadShare()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if status.state == .loading {
            hasClosed = true
            progress?.cancel()
            work?.cancel()
        }
    }

    private func loadShare() {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        guard (1...4).contains(providers.count) else {
            showFailure(GPXShareError.unsupported, operation: "select_attachment")
            return
        }

        work = Task { [weak self] in
            do {
                let scope = try await Task.detached { try GPXShareInbox().activeScope() }.value
                guard !Task.isCancelled, let self, !hasClosed else { return }
                guard providers.count == 1, let provider = providers.first,
                      let identifier = provider.registeredTypeIdentifiers.first(where: Self.isGPXType) else {
                    let link = try await self.googleMapsLink(from: providers)
                    try Task.checkCancellation()
                    self.finishLoading(.success(.googleMaps(GoogleMapsRouteShare(link, scope: scope))))
                    return
                }
                let suggestedName = provider.suggestedName
                progress = provider.loadInPlaceFileRepresentation(forTypeIdentifier: identifier) { [weak self] url, _, error in
                    // The provider's URL is only valid inside this callback.
                    let result = Result<RouteShareInboxItem, Error> {
                        if let error { throw error }
                        guard let url else { throw GPXShareError.unsupported }
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        let filename = Self.filename(suggestedName: suggestedName, url: url)
                        return .gpx(try GPXShareFile(reading: url, filename: filename, source: .shareSheet, scope: scope))
                    }
                    Task { @MainActor [weak self] in self?.finishLoading(result) }
                }
            } catch {
                if !(error is CancellationError) { self?.showFailure(error, operation: "load_share") }
            }
        }
    }

    private func googleMapsLink(from providers: [NSItemProvider]) async throws -> URL {
        for type in [UTType.url, .plainText] {
            for provider in providers where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                try Task.checkCancellation()
                let text: String? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { value, _ in
                        if let data = value as? Data, data.count <= 32_768 {
                            continuation.resume(returning: String(data: data, encoding: .utf8))
                        } else {
                            continuation.resume(returning: (value as? URL)?.absoluteString ?? (value as? String))
                        }
                    }
                }
                if let text, let link = try? GoogleMapsRouteLinkParser.extractURL(from: text) { return link }
            }
        }
        throw GPXShareError.unsupportedLink
    }

    private func finishLoading(_ result: Result<RouteShareInboxItem, Error>) {
        guard !hasClosed else { return }
        switch result {
        case .success(let share):
            status.isGoogleMaps = share.source == .googleMapsShare
            status.state = .sending
            work = Task { [weak self] in
                do {
                    try await Task.detached { try GPXShareInbox().stage(share) }.value
                    self?.openApp()
                } catch {
                    self?.showFailure(error, operation: "stage")
                }
            }
        case .failure(let error):
            showFailure(error, operation: "load_attachment")
        }
    }

    private func openApp() {
        guard !hasClosed else { return }
        guard let extensionContext else {
            Self.logger.error("operation=open_app issue=missing_extension_context")
            status.state = .queued
            return
        }
        status.state = .opening
        extensionContext.open(GPXShareHandoff.openInboxURL) { accepted in
            Task { @MainActor in
                Self.logger.notice("operation=open_app accepted=\(accepted, privacy: .public)")
                guard !self.hasClosed else { return }
                if accepted {
                    self.close()
                } else {
                    self.status.state = .queued
                }
            }
        }
    }

    private func showFailure(_ error: Error, operation: String) {
        guard !hasClosed else { return }
        GPXShareDiagnostics.record(operation, error)
        status.state = .failed(error as? GPXShareError ?? .inboxUnavailable)
    }

    private func close() {
        guard !hasClosed else { return }
        hasClosed = true
        progress?.cancel()
        work?.cancel()
        if status.state == .loading {
            extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
        } else {
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private nonisolated static func isGPXType(_ identifier: String) -> Bool {
        if identifier == GPXShareFile.typeIdentifier { return true }
        guard let type = UTType(identifier) else { return false }
        return type.preferredFilenameExtension?.lowercased() == "gpx"
            || type.conforms(to: UTType(importedAs: GPXShareFile.typeIdentifier))
    }

    private nonisolated static func filename(suggestedName: String?, url: URL) -> String {
        if let suggestedName, !suggestedName.isEmpty {
            let basename = (suggestedName as NSString).lastPathComponent
            let candidate = GPXShareFile.isGPX(filename: basename) ? basename : basename + ".gpx"
            if GPXShareFile.isGPX(filename: candidate) { return candidate }
        }
        if GPXShareFile.isGPX(filename: url.lastPathComponent) { return url.lastPathComponent }
        return String(localized: "gpx.share.fallback_filename", defaultValue: "Shared Route") + ".gpx"
    }
}

private final class GPXShareStatus: ObservableObject {
    enum State: Equatable {
        case loading
        case sending
        case opening
        case queued
        case failed(GPXShareError)
    }

    @Published var state: State = .loading
    var isGoogleMaps = false
}

private struct GPXShareView: View {
    @ObservedObject var status: GPXShareStatus
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    switch status.state {
                    case .loading, .sending, .opening:
                        ProgressView {
                            if status.state == .opening {
                                Text("gpx.share.opening", tableName: "Localizable")
                            } else {
                                Text("gpx.share.loading", tableName: "Localizable")
                            }
                        }
                        .padding()
                    case .queued:
                        ContentUnavailableView {
                            Label {
                                if status.isGoogleMaps {
                                    Text("gpx.share.google_ready_title", tableName: "Localizable")
                                } else {
                                    Text("gpx.share.ready_title", tableName: "Localizable")
                                }
                            } icon: {
                                Image(systemName: "checkmark.circle")
                            }
                        } description: {
                            Text("gpx.share.ready_detail", tableName: "Localizable")
                        }
                    case .failed(let error):
                        ContentUnavailableView {
                            Label {
                                Text("gpx.share.failure_title", tableName: "Localizable")
                            } icon: {
                                Image(systemName: "exclamationmark.circle")
                            }
                        } description: {
                            Text(errorMessage(error))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Plainstride")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if status.state == .loading {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("gpx.share.cancel", role: .cancel, action: close)
                    }
                } else if status.state != .sending {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("gpx.share.done", action: close)
                    }
                }
            }
        }
    }

    private func errorMessage(_ error: GPXShareError) -> LocalizedStringKey {
        switch error {
        case .unsupportedLink: "gpx.share.failure_google_link"
        case .unsupported, .invalid: "gpx.share.failure_invalid"
        case .tooLarge: "gpx.share.failure_too_large"
        case .inboxFull: "gpx.share.failure_pending"
        case .inboxUnavailable, .accountChanged: "gpx.share.failure_retry"
        }
    }
}
