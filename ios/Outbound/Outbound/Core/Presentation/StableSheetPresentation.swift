import Combine
import SwiftUI
import UIKit

/// A close/selection action belongs to one opening, never a later sheet.
@MainActor
struct StableSheetDismissal {
    fileprivate let perform: ((() -> Void)?) -> Void
    func callAsFunction(completion: (() -> Void)? = nil) { perform(completion) }
}

/// One hosting root per opening, owned above transient buttons/layout candidates.
/// Attach refreshes appearance only; it never replaces a presented root view.
@MainActor
final class StableSheetPresenter: NSObject, UIAdaptivePresentationControllerDelegate {
    private weak var anchor: UIViewController?
    private var appearance: StableSheetAppearance?
    private var latestAppearanceValues: StableSheetAppearance.Values?
    private var controller: UIViewController?
    private var opening: UUID?
    var isPresented: Bool { controller != nil }
    var hasVisibleAnchor: Bool { anchor?.viewIfLoaded?.window?.rootViewController != nil }
    var hasForegroundAnchor: Bool {
        guard let window = anchor?.viewIfLoaded?.window else { return false }
        return window.isKeyWindow && window.windowScene?.activationState == .foregroundActive
    }
    var hasUncoveredAnchor: Bool {
        guard hasForegroundAnchor, let root = anchor?.viewIfLoaded?.window?.rootViewController else { return false }
        return root.presentedViewController == nil
    }
    private var afterDismiss: (() -> Void)?
    private var selectionCompletion: (() -> Void)?
    private var dismissRequested = false
    // Keep lifecycle/account observers alive even if the source scene is removed.
    // Every dismissal path releases this retention in finish(opening:).
    private var activeLifetime: StableSheetPresenter?

    fileprivate func attach(to anchor: UIViewController, values: StableSheetAppearance.Values) {
        self.anchor = anchor
        latestAppearanceValues = values
        if let appearance {
            guard appearance.values != values else { return }
            Task { @MainActor [weak self] in
                guard let self, let values = self.latestAppearanceValues else { return }
                // Defer observable publication out of the representable update,
                // but use its latest snapshot if another update arrived meanwhile.
                self.controller?.overrideUserInterfaceStyle = values.userInterfaceStyle
                if appearance.values != values { appearance.values = values }
            }
        } else { appearance = StableSheetAppearance(values: values) }
    }

    @discardableResult
    func present<Content: View>(
        diagnosticName: String, fullScreen: Bool = false, detents: [UISheetPresentationController.Detent] = [.large()],
        requiresUncoveredRoot: Bool = false, onVisible: (() -> Void)? = nil, onPresented: @escaping () -> Void = {},
        whenReady: (() -> Void)? = nil, onDeferred: () -> Void = {}, onDismiss: @escaping () -> Void = {},
        content: (StableSheetDismissal) -> Content
    ) -> Bool {
        guard controller == nil, !requiresUncoveredRoot || hasUncoveredAnchor else { return false }
        guard let root = anchor?.viewIfLoaded?.window?.rootViewController, let appearance, let values = latestAppearanceValues else {
            ActivityDiagnosticLog.error(.lifecycle, "\(diagnosticName)_present_failed reason=missing_visible_anchor")
            return false
        }
        var presenting = root
        while let presented = presenting.presentedViewController { presenting = presented }
        if let whenReady, presenting.isBeingDismissed || presenting.isBeingPresented {
            let scheduled = presenting.transitionCoordinator?.animate(alongsideTransition: nil) { _ in
                Task { @MainActor in whenReady() }
            }
            if scheduled == true { onDeferred() }
            return false
        }
        guard !presenting.isBeingDismissed else {
            ActivityDiagnosticLog.error(.lifecycle, "\(diagnosticName)_present_failed reason=presenter_dismissing")
            return false
        }
        let id = UUID()
        let dismissal = StableSheetDismissal { [weak self] completion in
            guard let self, self.opening == id else { return }
            self.dismiss(completion: completion)
        }
        let view = content(dismissal)
        if appearance.values != values { appearance.values = values }
        let hosting = StableSheetHostingController(rootView: StableSheetContent(appearance: appearance, content: view))
        // UIKit starts the transition before SwiftUI applies preferredColorScheme.
        // Seed native traits first so the map and presentation chrome never flash
        // the device appearance when the app has selected a different mode.
        hosting.overrideUserInterfaceStyle = values.userInterfaceStyle
        hosting.onRemoved = { [weak self] in self?.finish(opening: id) }
        var reportVisible = onVisible
        hosting.onAppeared = { [weak self] in
            guard let self, self.opening == id else { return }
            // Appearance still counts if the user closes before UIKit's completion callback.
            let callback = reportVisible
            reportVisible = nil
            callback?()
            self.resumeDismissalAfterTransition(opening: id)
        }
        hosting.modalPresentationStyle = fullScreen ? .fullScreen : .pageSheet
        hosting.sheetPresentationController?.detents = detents
        hosting.presentationController?.delegate = self
        opening = id
        controller = hosting
        afterDismiss = onDismiss
        activeLifetime = self
        presenting.present(hosting, animated: true) { [weak self] in
            guard let self, self.opening == id else { return }
            // A close requested during the outer transition takes precedence
            // over opening a nested editor when that transition completes.
            if self.dismissRequested { self.dismiss() }
            else { onPresented() }
        }
        if requiresUncoveredRoot, hosting.presentingViewController == nil, !hosting.isBeingPresented {
            // UIKit refused the request. Release the in-flight opening for a later ready event.
            ActivityDiagnosticLog.error(.lifecycle, "\(diagnosticName)_present_failed reason=unattached_controller")
            afterDismiss = nil
            finish(opening: id)
            return false
        }
        return true
    }

    func dismiss(completion: (() -> Void)? = nil) {
        guard let controller, let id = opening else { return }
        if let completion, selectionCompletion == nil { selectionCompletion = completion }
        dismissRequested = true
        if controller.isBeingDismissed || controller.isBeingPresented {
            // Interactive dismissal can cancel. Keep the request until the root is
            // gone, and resume after cancellation/appearance rather than dropping it.
            controller.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] transition in
                if transition.isCancelled { self?.resumeDismissalAfterTransition(opening: id) }
            }
            return
        }
        // Dismiss the owned root, including any nested editor/guidance sheets.
        let owner = controller.presentingViewController ?? controller
        owner.dismiss(animated: true) { [weak self] in self?.finish(opening: id) }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === controller, let opening else { return }
        finish(opening: opening)
    }

    private func resumeDismissalAfterTransition(opening id: UUID) {
        guard opening == id, dismissRequested else { return }
        Task { @MainActor [weak self] in
            // Leave UIKit's transition callback before consulting transition flags.
            await Task.yield()
            guard let self, self.opening == id, self.dismissRequested else { return }
            self.dismiss()
        }
    }

    private func finish(opening id: UUID) {
        guard opening == id else { return }
        let onDismiss = afterDismiss
        let completion = selectionCompletion
        opening = nil
        controller = nil
        afterDismiss = nil
        selectionCompletion = nil
        dismissRequested = false
        activeLifetime = nil
        onDismiss?()
        completion?()
    }
}

@MainActor
private final class StableSheetHostingController<Content: View>: UIHostingController<Content> {
    var onRemoved: (() -> Void)?
    var onAppeared: (() -> Void)?
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppeared?()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Covering with a nested sheet/full-screen controller is not dismissal.
        if presentingViewController == nil { onRemoved?() }
    }
}

@MainActor
fileprivate final class StableSheetAppearance: ObservableObject {
    struct Values: Equatable {
        let theme: OutboundTheme
        let colorScheme: ColorScheme
        let dynamicTypeSize: DynamicTypeSize
        let locale: Locale
        let layoutDirection: LayoutDirection
        // colorScheme is resolved by the app root, including live System changes.
        var userInterfaceStyle: UIUserInterfaceStyle { colorScheme == .dark ? .dark : .light }
        init(_ environment: EnvironmentValues) {
            theme = environment.outboundTheme
            colorScheme = environment.colorScheme
            dynamicTypeSize = environment.dynamicTypeSize
            locale = environment.locale
            layoutDirection = environment.layoutDirection
        }
    }
    @Published var values: Values
    init(values: Values) { self.values = values }
}

private struct StableSheetContent<Content: View>: View {
    @ObservedObject var appearance: StableSheetAppearance
    let content: Content
    var body: some View {
        content
            .environment(\.outboundTheme, appearance.values.theme)
            .environment(\.dynamicTypeSize, appearance.values.dynamicTypeSize)
            .environment(\.locale, appearance.values.locale)
            .environment(\.layoutDirection, appearance.values.layoutDirection)
            .preferredColorScheme(appearance.values.colorScheme)
            .tint(appearance.values.theme.accentColor)
    }
}

/// Place once at the durable scene/flow owner, never in a ViewThatFits candidate.
struct StableSheetPresentationHost: UIViewControllerRepresentable {
    let presenter: StableSheetPresenter
    var onReady: () -> Void = {}
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = StableSheetAnchorController()
        controller.onReady = onReady
        controller.view.isUserInteractionEnabled = false
        controller.view.accessibilityElementsHidden = true
        presenter.attach(to: controller, values: .init(context.environment))
        return controller
    }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        (uiViewController as? StableSheetAnchorController)?.onReady = onReady
        presenter.attach(to: uiViewController, values: .init(context.environment))
        if uiViewController.viewIfLoaded?.window != nil {
            // A zero-sized background anchor can already be attached before the
            // content starts observing. Reconcile on that actual update.
            Task { @MainActor in onReady() }
        }
    }
}

/// The anchor has a window only after containment appears on cold launch.
private final class StableSheetAnchorController: UIViewController {
    var onReady: (() -> Void)?
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onReady?()
    }
}
