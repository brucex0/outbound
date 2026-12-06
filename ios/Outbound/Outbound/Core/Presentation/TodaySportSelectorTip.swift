import SwiftUI
import UIKit

/// Nonmodal discovery: observing taps never consumes Today actions or map input.
private struct TodaySportSelectorTip: ViewModifier {
    @EnvironmentObject private var coordinator: TooltipCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.todayActionRailLabelsVisible) private var railLabelsVisible
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.outboundTheme) private var theme
    @Environment(\.todaySportTipMapAvailableHeight) private var mapAvailableHeight
    @Environment(\.todaySportTipMapClearance) private var mapClearance
    @State private var tipHeight: CGFloat = 0
    @State private var needsMapPosition = false
    let isEligible: Bool
    let text: String

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geometry in
                    if coordinator.isPresented(.todaySportSelector) {
                        let compactWidth = min(200, max(132, geometry.size.width - 216))
                        let usesMapPosition = dynamicTypeSize > .large || needsMapPosition
                        let width = usesMapPosition ? min(248, geometry.size.width - 32) : compactWidth
                        callout
                            .frame(width: width)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                tipHeight = height
                                if height > ActivityLaunchLayout.mapUtilityTarget { needsMapPosition = true }
                                if height > 0 { coordinator.recordDisplayed(.todaySportSelector) }
                            }
                            .offset(x: (geometry.size.width - width) / 2,
                                    y: usesMapPosition
                                        ? mapOverlayOffset
                                        : -OutboundSpacing.standard - (ActivityLaunchLayout.mapUtilityTarget + tipHeight) / 2)
                            .opacity(tipHeight > 0 ? 1 : 0)
                    }
                }
            }
            .tooltipCandidate(.todaySportSelector, isEligible: isEligible && scenePhase == .active && !railLabelsVisible)
    }

    private var callout: some View {
        VStack(spacing: 0) {
            Button(action: dismiss) {
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, OutboundSpacing.compact)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.actionForegroundColor)
            .background(theme.actionColor, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
            .accessibilityHint(String(localized: "tooltip.dismiss.hint", defaultValue: "Dismisses this tip"))
            SportTipPointer()
                .fill(theme.actionColor)
                .frame(width: 14, height: 8)
                .accessibilityHidden(true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("activity.sport.tip")
        .onAppear {
            if tipHeight > 0 { coordinator.recordDisplayed(.todaySportSelector) }
        }
        .background(TodayTipTapObserver(onTap: dismiss))
    }

    private var mapOverlayOffset: CGFloat {
        let preferred = -OutboundSpacing.standard - mapClearance - OutboundSpacing.compact - tipHeight
        guard mapAvailableHeight > 0 else { return preferred }
        // Keep the fallback below the header-safe top of the actual map.
        let visibleMapTop = -OutboundSpacing.standard - max(0, mapAvailableHeight - OutboundSpacing.compact)
        return max(preferred, visibleMapTop)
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

private struct TodaySportTipMapClearanceKey: EnvironmentKey {
    static let defaultValue = ActivityLaunchLayout.mapUtilityTarget
}

extension EnvironmentValues {
    var todaySportTipMapClearance: CGFloat {
        get { self[TodaySportTipMapClearanceKey.self] }
        set { self[TodaySportTipMapClearanceKey.self] = newValue }
    }
}

private struct TodaySportTipMapAvailableHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var todaySportTipMapAvailableHeight: CGFloat {
        get { self[TodaySportTipMapAvailableHeightKey.self] }
        set { self[TodaySportTipMapAvailableHeightKey.self] = newValue }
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
