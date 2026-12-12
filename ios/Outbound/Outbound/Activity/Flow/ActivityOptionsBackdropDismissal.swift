import SwiftUI
import UIKit

/// SwiftUI's fitted sheets do not dismiss on backdrop taps. Observe only this
/// presentation container; keep the native sheet, detents and pan recognizer.
struct ActivityOptionsBackdropDismissal: UIViewControllerRepresentable {
    let isEnabled: Bool
    let onDismiss: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.isEnabled = isEnabled
        controller.onDismiss = onDismiss
        controller.attachIfPresented()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.detach()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var isEnabled = true
        var onDismiss: () -> Void = {}
        private weak var presentation: UIPresentationController?
        private weak var container: UIView?
        private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(dismissFromBackdrop))

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attachIfPresented()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attachIfPresented()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            detach()
        }

        func attachIfPresented() {
            var ancestor: UIViewController? = self
            while let candidate = ancestor {
                if candidate.presentingViewController != nil,
                   let presentation = candidate.presentationController,
                   let container = presentation.containerView {
                    guard self.container !== container else { return }
                    detach()
                    self.presentation = presentation
                    self.container = container
                    tap.delegate = self
                    tap.cancelsTouchesInView = true
                    container.addGestureRecognizer(tap)
                    return
                }
                ancestor = candidate.parent
            }
        }

        func detach() {
            container?.removeGestureRecognizer(tap)
            container = nil
            presentation = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard canDismiss, let sheet = presentation?.presentedView else { return false }
            return !sheet.bounds.contains(touch.location(in: sheet))
        }

        private var canDismiss: Bool {
            guard isEnabled, let controller = presentation?.presentedViewController else { return false }
            return controller.presentedViewController == nil && !controller.isBeingDismissed
        }

        @objc private func dismissFromBackdrop() {
            guard tap.state == .ended, canDismiss else { return }
            onDismiss()
        }
    }
}
