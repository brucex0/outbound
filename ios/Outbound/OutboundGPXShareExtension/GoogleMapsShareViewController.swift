import SwiftUI
import UIKit

final class GoogleMapsShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let hosted = UIHostingController(rootView: GoogleMapsSharePreview(
            readLink: { try await GoogleMapsShareReader.link(from: items) },
            close: { [weak self] saved in
                if saved {
                    self?.extensionContext?.completeRequest(returningItems: nil)
                } else {
                    self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
                }
            }
        ))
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
    }
}

private struct GoogleMapsSharePreview: View {
    private enum Content {
        case loading
        case enterStart
        case preview(RebuiltGoogleMapsRoute, distance: Double, provider: MapsShareProvider)
        case failure(String, canRetry: Bool)
        case saved
    }

    let readLink: () async throws -> URL
    let close: (Bool) -> Void
    private let rebuilder = GoogleMapsRouteRebuilder()
    @State private var state: Content = .loading
    @State private var routeID = UUID()
    @State private var accountScope: UUID?
    @State private var hasReadScope = false
    @State private var provider: MapsShareProvider?
    @State private var plan: GoogleMapsRoutePlan?
    @State private var start = ""
    @State private var submittedStart: GoogleMapsRouteStop?
    @State private var startError: String?
    @FocusState private var startFocused: Bool
    @State private var loadRevision = 0
    @State private var saving = false
    @State private var saveFeedback: String?
    @AccessibilityFocusState private var feedbackFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    content
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .outboundDismissKeyboardOnOutsideTap(isEnabled: startFocused) { startFocused = false }
            .navigationTitle(String(localized: "share_preview", defaultValue: "Route preview", table: "RouteImport"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if case .saved = state {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("gpx.share.done") { close(true) }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("gpx.share.cancel", role: .cancel) { close(false) }
                            .disabled(saving)
                    }
                }
            }
            .overlay(alignment: .top) {
                if let saveFeedback {
                    Label(saveFeedback, systemImage: "exclamationmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityFocused($feedbackFocused)
                        .onAppear { feedbackFocused = true }
                }
            }
        }
        .task(id: loadRevision) { await load() }
        .task(id: saveFeedback) {
            guard saveFeedback != nil else { return }
            do {
                try await Task.sleep(for: .seconds(5))
                saveFeedback = nil
            } catch { /* Feedback changed or the extension closed. */ }
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            ProgressView(plan == nil ? RouteImportText.loadingSharedLink : RouteImportText.rebuilding)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
        case .enterStart:
            TextField(
                String(localized: "share_start", defaultValue: "Start point", table: "RouteImport"),
                text: $start
            )
            .textFieldStyle(.roundedBorder)
            .focused($startFocused)
            .submitLabel(.go)
            .onSubmit(submitStart)
            .onChange(of: start) { _, _ in startError = nil }
            .accessibilityIdentifier("route.share.start")
            if let startError {
                Text(startError)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("route.share.start.error")
            }
            Button(RouteImportText.preview, action: submitStart)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(trimmedStart.isEmpty)
        case let .preview(route, distance, provider):
            RoutePreviewMap(segments: [route.points], waypoints: route.waypoints,
                            showsEndpoints: true, preservesFullPath: true)
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            Text(distanceLabel(distance))
                .font(.title2.weight(.semibold))
                .accessibilityIdentifier("route.import.distance")
            Text(RouteImportText.rebuilt(for: provider))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if route.mode == .driving {
                Text(RouteImportText.driving)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button {
                save(route, provider: provider)
            } label: {
                Group {
                    if saving {
                        ProgressView()
                            .accessibilityLabel(Text("share_saving", tableName: "RouteImport"))
                    } else {
                        Text("share_save", tableName: "RouteImport")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(saving)
            .accessibilityIdentifier("route.import.save")
        case let .failure(message, canRetry):
            ContentUnavailableView {
                Label(RouteImportText.unavailable, systemImage: "map")
            } description: {
                Text(message)
            } actions: {
                if canRetry {
                    Button {
                        loadRevision += 1
                    } label: {
                        Text("share_retry", tableName: "RouteImport")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                if plan?.requiresCurrentLocation == true {
                    Button {
                        submittedStart = nil
                        state = .enterStart
                    } label: {
                        Text("share_edit_start", tableName: "RouteImport")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
        case .saved:
            ContentUnavailableView {
                Label {
                    Text("share_saved_title", tableName: "RouteImport")
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
            } description: {
                Text("share_saved_detail", tableName: "RouteImport")
            }
        }
    }

    private var trimmedStart: String { start.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func submitStart() {
        guard let plan, !trimmedStart.isEmpty else { return }
        let limit = GoogleMapsDirectionsParser.maximumStopNameLength
        guard trimmedStart.count <= limit else {
            showStartError(String(localized: "share_start_too_long",
                                  defaultValue: "Use \(limit) characters or fewer.", table: "RouteImport"))
            return
        }
        do {
            submittedStart = try GoogleMapsDirectionsParser.stop(named: trimmedStart, near: plan.stops.first?.reference)
            startError = nil
            startFocused = false
            loadRevision += 1
        } catch {
            showStartError(String(localized: "share_invalid_start",
                                  defaultValue: "Enter a place or valid latitude and longitude.", table: "RouteImport"))
        }
    }

    private func showStartError(_ message: String) {
        startError = message
        AccessibilityNotification.Announcement(message).post()
    }

    private func load() async {
        state = .loading
        do {
            if !hasReadScope {
                let scope = try await Task.detached { try GPXShareInbox().activeScope() }.value
                try Task.checkCancellation()
                accountScope = scope
                hasReadScope = true
            }
            let currentPlan: GoogleMapsRoutePlan
            let currentProvider: MapsShareProvider
            if let plan, let provider {
                currentPlan = plan
                currentProvider = provider
            } else {
                let link = try await readLink()
                try Task.checkCancellation()
                guard let linkProvider = MapsShareProvider.provider(of: link) else { throw GPXShareError.unsupportedLink }
                provider = linkProvider
                currentProvider = linkProvider
                currentPlan = try await rebuilder.plan(for: link, provider: linkProvider)
                try Task.checkCancellation()
                plan = currentPlan
            }
            if currentPlan.requiresCurrentLocation, submittedStart == nil {
                state = .enterStart
                return
            }
            let route = try await rebuilder.rebuild(currentPlan, start: submittedStart)
            let distance = await Task.detached { route.distanceMeters }.value
            try Task.checkCancellation()
            state = .preview(route, distance: distance, provider: currentProvider)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            GPXShareDiagnostics.record("maps_share_preview", error)
            switch error {
            case GPXShareError.unsupportedLink:
                state = .failure(RouteImportText.unsupportedShare, canRetry: false)
            case let issue as GoogleMapsRouteError:
                let retry = [.redirectFailed, .offline, .rateLimited, .stopNotFound, .routeUnavailable].contains(issue)
                state = .failure(RouteImportText.shareError(for: issue, provider: provider ?? .googleMaps), canRetry: retry)
            default:
                state = .failure(String(localized: "share_preview_retry", defaultValue: "Try opening this route again.", table: "RouteImport"), canRetry: true)
            }
        }
    }

    private func save(_ route: RebuiltGoogleMapsRoute, provider: MapsShareProvider) {
        guard !saving else { return }
        saveFeedback = nil
        guard let accountScope else {
            saveFeedback = String(localized: "share_sign_in", defaultValue: "Sign in to Plainstride, then share this route again.", table: "RouteImport")
            return
        }
        saving = true
        let request = GoogleMapsRouteSave(id: routeID, scope: accountScope, route: route, provider: provider)
        // A tap commits this request even if the host closes the extension during the write.
        Task {
            defer { saving = false }
            do {
                try await Task.detached { try GPXShareInbox().stageSave(request) }.value
                state = .saved
            } catch {
                GPXShareDiagnostics.record("maps_share_save", error)
                switch error {
                case GPXShareError.saveQueueFull:
                    saveFeedback = String(localized: "share_save_queue_full", defaultValue: "Open Plainstride to add the routes you already saved, then try again.", table: "RouteImport")
                case GPXShareError.accountChanged:
                    saveFeedback = String(localized: "share_account_changed", defaultValue: "Your account changed. Share this route again to save it.", table: "RouteImport")
                default:
                    saveFeedback = String(localized: "share_save_failed", defaultValue: "Couldn’t save this route. Try again.", table: "RouteImport")
                }
            }
        }
    }

    private func distanceLabel(_ meters: Double) -> String {
        let unit: UnitLength = Locale.current.measurementSystem == .metric ? .kilometers : .miles
        return Measurement(value: meters, unit: UnitLength.meters)
            .converted(to: unit)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(1))))
    }
}
