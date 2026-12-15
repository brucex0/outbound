import SwiftUI
import UIKit

/// Nonmodal discovery: observing taps never consumes Today actions or map input.
private struct TodayDockTip: ViewModifier {
    @EnvironmentObject private var coordinator: TooltipCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.todayActionRailLabelsVisible) private var railLabelsVisible
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.outboundTheme) private var theme
    @State private var tipHeight: CGFloat = 0
    let tooltip: AppTooltip
    let isEligible: Bool
    let text: String
    let availableWidth: CGFloat
    let trailingAnchor: Bool
    let accessibilityID: String

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geometry in
                    if coordinator.isPresented(tooltip) {
                        let width = min(dynamicTypeSize > .large ? 320 : 248, max(0, availableWidth - 32))
                        callout
                            .frame(width: width)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                tipHeight = height
                                if height > 0 { coordinator.recordDisplayed(tooltip) }
                            }
                            // The modifier belongs to the actual selector, not the
                            // row or the floating goal. Keep the pointer tip 8pt
                            // above its top edge as the text wraps and grows.
                            .offset(x: trailingAnchor ? geometry.size.width - width : (geometry.size.width - width) / 2,
                                    y: -OutboundSpacing.compact - tipHeight)
                            .opacity(tipHeight > 0 ? 1 : 0)
                    }
                }
            }
            .tooltipCandidate(tooltip, isEligible: isEligible && scenePhase == .active && !railLabelsVisible)
    }

    private var callout: some View {
        VStack(alignment: trailingAnchor ? .trailing : .center, spacing: 0) {
            Group {
                if trailingAnchor {
                    instruction
                        .accessibilityIdentifier(accessibilityID)
                } else {
                    Button(action: dismiss) { instruction }
                        .buttonStyle(.plain)
                        .accessibilityHint(String(localized: "tooltip.dismiss.hint", defaultValue: "Dismisses this tip"))
                }
            }
            .foregroundStyle(theme.actionForegroundColor)
            .background(theme.actionColor, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
            SportTipPointer()
                .fill(theme.actionColor)
                .frame(width: 14, height: 8)
                .padding(.trailing, trailingAnchor ? 15 : 0)
                .accessibilityHidden(true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(accessibilityID)
        .onAppear {
            if tipHeight > 0 { coordinator.recordDisplayed(tooltip) }
        }
        .background(TodayTipTapObserver(onTap: dismiss))
    }

    private var instruction: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, OutboundSpacing.compact)
            .padding(.vertical, 6)
            .frame(maxWidth: trailingAnchor ? .infinity : nil)
    }

    private func dismiss() { coordinator.dismiss(tooltip) }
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
    func todayDockTip(_ tooltip: AppTooltip, isEligible: Bool, text: String, availableWidth: CGFloat,
                      trailingAnchor: Bool = false, accessibilityID: String) -> some View {
        modifier(TodayDockTip(tooltip: tooltip, isEligible: isEligible, text: text, availableWidth: availableWidth,
                              trailingAnchor: trailingAnchor, accessibilityID: accessibilityID))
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

private struct SportTipPointer: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
