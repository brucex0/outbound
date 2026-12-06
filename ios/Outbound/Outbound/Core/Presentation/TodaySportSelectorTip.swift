import SwiftUI
import UIKit

/// Nonmodal discovery: observing taps never consumes Today actions or map input.
private struct TodaySportSelectorTip: ViewModifier {
    @EnvironmentObject private var coordinator: TooltipCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.todayActionRailLabelsVisible) private var railLabelsVisible
    let isEligible: Bool
    let text: String

    func body(content: Content) -> some View {
        VStack(spacing: 6) {
            if coordinator.isPresented(.todaySportSelector) {
                VStack(spacing: 0) {
                    OutboundTooltip(text: text, lineLimit: nil) { dismiss() }
                        .foregroundStyle(.primary)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 248)
                .accessibilityIdentifier("activity.sport.tip")
                .onAppear { coordinator.recordDisplayed(.todaySportSelector) }
                .background(TodayTipTapObserver(onTap: dismiss))
            }
            content
        }
        .tooltipCandidate(.todaySportSelector, isEligible: isEligible && scenePhase == .active && !railLabelsVisible)
    }

    private func dismiss() { coordinator.dismiss(.todaySportSelector) }
}

private struct TodayTipTapObserver: UIViewRepresentable {
    let onTap: () -> Void
    func makeUIView(context: Context) -> ObserverView { ObserverView(onTap: onTap) }
    func updateUIView(_ view: ObserverView, context: Context) { view.onTap = onTap }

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
            observedWindow?.removeGestureRecognizer(recognizer)
            observedWindow = window
            window?.addGestureRecognizer(recognizer)
        }
        @objc private func tapped() { onTap() }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }
}

extension View {
    func todaySportSelectorTip(isEligible: Bool, text: String) -> some View {
        modifier(TodaySportSelectorTip(isEligible: isEligible, text: text))
    }
}

private struct TodayActionRailLabelsVisibleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var todayActionRailLabelsVisible: Bool {
        get { self[TodayActionRailLabelsVisibleKey.self] }
        set { self[TodayActionRailLabelsVisibleKey.self] = newValue }
    }
}
