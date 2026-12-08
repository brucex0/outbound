import SwiftUI
import UIKit

extension View {
    /// Pair with interactive scroll dismissal. Native field/control touches retain their behavior.
    /// `excludingFrame` uses the observed view's local coordinate space.
    func outboundDismissKeyboardOnOutsideTap(
        isEnabled: Bool = true,
        dismissOnDownwardDrag: Bool = false,
        excludingFrame: CGRect = .null,
        _ dismiss: @escaping () -> Void
    ) -> some View {
        overlay {
            OutsideInputKeyboardDismissal(
                isEnabled: isEnabled,
                dismissOnDownwardDrag: dismissOnDownwardDrag,
                excludingFrame: excludingFrame,
                onTap: dismiss
            ).allowsHitTesting(false)
        }
    }
}

private struct OutsideInputKeyboardDismissal: UIViewRepresentable {
    let isEnabled: Bool
    let dismissOnDownwardDrag: Bool
    let excludingFrame: CGRect
    let onTap: () -> Void

    func makeUIView(context: Context) -> ObserverView {
        ObserverView(isEnabled: isEnabled, dismissOnDownwardDrag: dismissOnDownwardDrag, excludingFrame: excludingFrame, onTap: onTap)
    }
    func updateUIView(_ view: ObserverView, context: Context) {
        view.isEnabled = isEnabled
        view.dismissOnDownwardDrag = dismissOnDownwardDrag
        view.excludingFrame = excludingFrame
        view.onTap = onTap
    }
    static func dismantleUIView(_ view: ObserverView, coordinator: ()) { view.detach() }

    final class ObserverView: UIView, UIGestureRecognizerDelegate {
        var isEnabled: Bool
        var dismissOnDownwardDrag: Bool
        var excludingFrame: CGRect
        var onTap: () -> Void
        private weak var observedWindow: UIWindow?
        private lazy var recognizer: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            return tap
        }()

        private lazy var dragRecognizer: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = self
            return pan
        }()

        init(isEnabled: Bool, dismissOnDownwardDrag: Bool, excludingFrame: CGRect, onTap: @escaping () -> Void) {
            self.isEnabled = isEnabled
            self.dismissOnDownwardDrag = dismissOnDownwardDrag
            self.excludingFrame = excludingFrame
            self.onTap = onTap
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            observedWindow = window
            window?.addGestureRecognizer(recognizer)
            window?.addGestureRecognizer(dragRecognizer)
        }

        func detach() {
            observedWindow?.removeGestureRecognizer(recognizer)
            observedWindow?.removeGestureRecognizer(dragRecognizer)
            observedWindow = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard isEnabled, bounds.contains(touch.location(in: self)) else { return false }
            // Floating sibling controls can geometrically overlap the observed list.
            guard !excludingFrame.contains(touch.location(in: self)) else { return false }
            if gestureRecognizer === dragRecognizer && !dismissOnDownwardDrag { return false }
            var touchedView = touch.view
            while let view = touchedView {
                // Includes SwiftUI's native single-line and multiline input implementations.
                if view is UITextField || view is UITextView { return false }
                touchedView = view.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
        @objc private func tapped() { onTap() }

        @objc private func dragged(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .changed else { return }
            let translation = pan.translation(in: self)
            guard translation.y > 20, translation.y > abs(translation.x) else { return }
            onTap()
        }
    }
}
