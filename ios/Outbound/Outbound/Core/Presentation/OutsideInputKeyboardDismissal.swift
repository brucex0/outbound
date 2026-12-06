import SwiftUI
import UIKit

extension View {
    /// Pair with interactive scroll dismissal. Native field/control touches retain their behavior.
    func outboundDismissKeyboardOnOutsideTap(_ dismiss: @escaping () -> Void) -> some View {
        overlay { OutsideInputKeyboardDismissal(onTap: dismiss).allowsHitTesting(false) }
    }
}

private struct OutsideInputKeyboardDismissal: UIViewRepresentable {
    let onTap: () -> Void

    func makeUIView(context: Context) -> ObserverView { ObserverView(onTap: onTap) }
    func updateUIView(_ view: ObserverView, context: Context) { view.onTap = onTap }
    static func dismantleUIView(_ view: ObserverView, coordinator: ()) { view.detach() }

    final class ObserverView: UIView, UIGestureRecognizerDelegate {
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

        init(onTap: @escaping () -> Void) {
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
        }

        func detach() {
            observedWindow?.removeGestureRecognizer(recognizer)
            observedWindow = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard bounds.contains(touch.location(in: self)) else { return false }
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
    }
}
