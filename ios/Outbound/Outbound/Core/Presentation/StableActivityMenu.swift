import SwiftUI

/// Circular map actions; the toolbar anchor owns geometry, never presentation state.
struct TodayActivityActionRail: View {
    let photo: UIImage?
    let isExpanded: Bool
    let isEligible: Bool
    let showsDiscoveryLabels: Bool
    let availableLabelWidth: CGFloat
    let showsActivityActions: Bool
    let actionTopClearance: CGFloat
    let availableHeight: CGFloat
    let onStretch: () -> Void
    let onToggle: () -> Void
    let onAction: (ActivityOverflowAction) -> Void
    @Environment(\.outboundTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsTimedLabels = false
    @State private var pressedAction: RailAction?
    @State private var actionsHeight: CGFloat = 0

    private enum RailAction { case stretch, photo, groupRun }

    private var revealAnimation: Animation { reduceMotion ? .linear(duration: 0.12) : .easeInOut(duration: 0.23) }
    private var labelTaskID: String { "\(isEligible):\(isExpanded):\(showsDiscoveryLabels)" }

    var body: some View {
        VStack(alignment: .trailing, spacing: OutboundSpacing.compact) {
            Button {
                // Cancel the visible hint immediately; the keyed task cancels
                // pending delay work and schedules the new expansion's hint.
                showsTimedLabels = false
                pressedAction = nil
                if reduceMotion {
                    // The parent layout changes immediately. Only
                    // the actions' explicit opacity transition animates.
                    withTransaction(Transaction(animation: nil)) { onToggle() }
                } else {
                    withAnimation(revealAnimation) { onToggle() }
                }
            } label: {
                Image(systemName: reduceMotion && isExpanded ? "chevron.up" : "chevron.down")
                    .font(.body.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .rotationEffect(.degrees(reduceMotion ? 0 : (isExpanded ? 180 : 0)))
                    .shadow(color: OutboundPalette.background.opacity(0.9), radius: 2)
                    .frame(width: 44, height: 44)
                    .outboundMapIconSurface()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.accentColor)
            .accessibilityIdentifier("today.overflow")
            .accessibilityLabel(isExpanded
                ? String(localized: "today.action_rail.collapse", defaultValue: "Collapse activity tools")
                : String(localized: "today.action_rail.expand", defaultValue: "Expand activity tools"))
            .accessibilityValue(isExpanded
                ? String(localized: "today.action_rail.expanded", defaultValue: "Expanded")
                : String(localized: "today.action_rail.collapsed", defaultValue: "Collapsed"))
            if isExpanded {
                // Scroll only the icon lane. Labels render into the map to
                // its left but never catch a gesture in their transparent area.
                ScrollView(.vertical) {
                    VStack(alignment: .trailing, spacing: OutboundSpacing.compact) {
                        railButton(.stretch, title: stretchUI("entry"), identifier: "today.stretch")
                        if showsActivityActions {
                            railButton(.photo, title: photo == nil
                                ? String(localized: "record.photo.take", defaultValue: "Take photo")
                                : String(localized: "record.photo.view", defaultValue: "View photo"),
                                identifier: "today.action_rail.photo")
                            railButton(.groupRun,
                                title: String(localized: "today.action_rail.run_together", defaultValue: "Run together"),
                                identifier: "today.action_rail.group")
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsHeight = $0 }
                    .frame(width: 44, alignment: .trailing)
                }
                .scrollClipDisabled()
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(actionsHeight <= actionsViewportHeight)
                .frame(width: 44, height: actionsViewportHeight, alignment: .top)
                // The wider frame only gives noninteractive labels drawing
                // room. The scroll view still receives touches in 44 pt only.
                .frame(width: labelWidth + 44 + OutboundSpacing.compact, alignment: .trailing)
                .clipped()
                .padding(.top, actionTopClearance)
                .transition(reduceMotion
                    ? .opacity.animation(.linear(duration: 0.12))
                    : .opacity.combined(with: .offset(y: -8)))
            }
        }
        // The fade is decorative and cannot intercept map gestures. Keep a
        // semantic opaque center behind ink under Reduce Transparency as well.
        .frame(width: labelWidth + 44 + OutboundSpacing.compact, alignment: .trailing)
        .padding(.leading, OutboundSpacing.compact)
        // Clip overflow vertically at the dock while retaining the label lane.
        .clipped()
        .background(alignment: .trailing) {
            Rectangle()
                .fill(OutboundPalette.background)
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .primary.opacity(reduceTransparency ? 1 : 0.18), location: 0.35),
                        .init(color: .primary.opacity(reduceTransparency ? 1 : 0.28), location: 0.60),
                        .init(color: .clear, location: 1)
                    ], startPoint: .leading, endPoint: .trailing)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .primary, location: 0.14),
                            .init(color: .primary, location: 0.86),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                }
                .frame(width: reduceTransparency ? 140 : 100)
                .offset(x: reduceTransparency ? 40 : 20)
                .padding(.vertical, -24)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .opacity(isEligible ? 1 : 0)
        .allowsHitTesting(isEligible)
        .accessibilityHidden(!isEligible)
        .preference(key: TodayActionRailLabelsVisiblePreferenceKey.self,
                    value: isEligible && isExpanded && ((showsDiscoveryLabels && showsTimedLabels) || pressedAction != nil))
        .task(id: labelTaskID) {
            showsTimedLabels = false
            guard isEligible, isExpanded, showsDiscoveryLabels else { return }
            do { try await Task.sleep(for: .milliseconds(reduceMotion ? 120 : 230)) } catch { return }
            withAnimation(.linear(duration: 0.12)) { showsTimedLabels = true }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            withAnimation(.linear(duration: 0.12)) { showsTimedLabels = false }
        }
    }

    private var actionsViewportHeight: CGFloat {
        min(actionsHeight, max(0, availableHeight - 44 - OutboundSpacing.compact - actionTopClearance))
    }

    private var labelWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? max(166, availableLabelWidth) : 166
    }

    private func railButton(_ action: RailAction, title: String, identifier: String) -> some View {
        HStack(spacing: OutboundSpacing.compact) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(OutboundSpacing.compact)
                .background {
                    if reduceTransparency { RoundedRectangle(cornerRadius: OutboundRadius.control).fill(OutboundPalette.surface) }
                    else { RoundedRectangle(cornerRadius: OutboundRadius.control).fill(.regularMaterial) }
                }
                .frame(width: labelWidth, alignment: .trailing)
                .opacity((showsDiscoveryLabels && showsTimedLabels) || pressedAction == action ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Button {
                switch action {
                case .stretch: onStretch()
                case .photo: onAction(.photo)
                case .groupRun: onAction(.groupRun)
                }
            } label: {
                Group {
                    if action == .photo, let photo {
                        Image(uiImage: photo).resizable().scaledToFill()
                            .frame(width: 34, height: 34).clipShape(Circle())
                    } else if action == .groupRun {
                        // Two running silhouettes, offset in depth; distinct from Social.
                        ZStack {
                            Image(systemName: "figure.run").font(.system(size: 18, weight: .semibold))
                                .offset(x: -6, y: -2)
                            Image(systemName: "figure.run").font(.system(size: 21, weight: .semibold))
                                .offset(x: 5, y: 2)
                        }
                        .frame(width: 34, height: 30)
                    } else {
                        Image(systemName: action == .stretch ? "figure.flexibility" : "camera.fill").font(.title3.weight(.semibold))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                }
                .shadow(color: OutboundPalette.background.opacity(0.9), radius: 2)
                .frame(width: 44, height: 44)
                .outboundMapIconSurface()
                .contentShape(Rectangle())
            }
            .buttonStyle(ActionRailButtonStyle(color: theme.accentColor) { pressed in pressedAction = pressed ? action : nil })
            .accessibilityIdentifier(identifier)
            .accessibilityLabel(title)
            .accessibilityValue(action == .photo && photo != nil
                ? String(localized: "record.photo.added", defaultValue: "Photo added") : "")
        }
    }
}

private struct ActionRailButtonStyle: ButtonStyle {
    let color: Color
    let onPressChanged: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(color)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .onChange(of: configuration.isPressed) { _, pressed in onPressChanged(pressed) }
    }
}

/// Toolbar content can live in a transformed hosting view. Convert both the
/// reserved slot and overlay to their common window rather than mixing SwiftUI
/// global coordinate spaces across navigation/toolbar hosting boundaries.
struct TodayWindowFrameReader: UIViewRepresentable {
    let onChange: (CGRect) -> Void

    func makeUIView(context: Context) -> FrameView {
        let view = FrameView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: FrameView, context: Context) {
        view.onChange = onChange
        view.reportFrame()
    }

    final class FrameView: UIView {
        var onChange: ((CGRect) -> Void)?
        private var reportedFrame = CGRect.null
        override func layoutSubviews() {
            super.layoutSubviews()
            reportFrame()
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportFrame()
        }
        func reportFrame() {
            guard let window, !bounds.isEmpty else { return }
            let frame = convert(bounds, to: window)
            guard frame != reportedFrame else { return }
            reportedFrame = frame
            // Layout callbacks must not mutate SwiftUI state during an update.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.reportedFrame == frame else { return }
                self.onChange?(frame)
            }
        }
    }
}

/// Weather trails immediately before the fixed bell target with a shared control gap.
/// The label chooses its single-line full or compact presentation within that lane.
/// The optional weight action uses the space before Connections or a leading second row.
struct TodayConditionsLayout: Layout {
    let railLeading: CGFloat
    private let gap: CGFloat = 8
    private let target: CGFloat = 44
    private let inset: CGFloat = 16

    private struct Metrics {
        let weather: CGSize
        let bellX: CGFloat
        let connectionsTrailing: CGFloat
        let firstRowHeight: CGFloat
        var weightFrame: CGRect? = nil

        var height: CGFloat { max(firstRowHeight, weightFrame?.maxY ?? 0) }
    }

    private func metrics(width: CGFloat, subviews: Subviews) -> Metrics {
        let bellX = max(0, railLeading - gap - target)
        let capacity = max(0, bellX - gap - inset - target - gap)
        let weather = subviews[1].sizeThatFits(ProposedViewSize(width: capacity, height: nil))
        let connectionsTrailing = bellX - gap - weather.width - gap
        let firstRowHeight = max(target, weather.height)
        var metrics = Metrics(weather: weather, bellX: bellX, connectionsTrailing: connectionsTrailing,
                              firstRowHeight: firstRowHeight)
        if subviews.count > 3 {
            let weight = subviews[3]
            let idealSize = weight.sizeThatFits(.unspecified)
            let inlineCapacity = connectionsTrailing - target - gap - inset
            if idealSize.width <= inlineCapacity, idealSize.height <= firstRowHeight {
                metrics.weightFrame = CGRect(origin: CGPoint(x: inset, y: (firstRowHeight - idealSize.height) / 2),
                                             size: idealSize)
            } else {
                let rowWidth = max(0, width - 2 * inset)
                let size = weight.sizeThatFits(ProposedViewSize(width: rowWidth, height: nil))
                metrics.weightFrame = CGRect(origin: CGPoint(x: inset, y: firstRowHeight + gap), size: size)
            }
        }
        return metrics
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        return CGSize(width: width, height: metrics(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = metrics(width: bounds.width, subviews: subviews)
        let firstRowCenterY = bounds.minY + m.firstRowHeight / 2
        subviews[0].place(at: CGPoint(x: bounds.minX + m.connectionsTrailing, y: firstRowCenterY),
                          anchor: .trailing, proposal: ProposedViewSize(width: target, height: target))
        subviews[1].place(at: CGPoint(x: bounds.minX + m.bellX - gap, y: firstRowCenterY),
                          anchor: .trailing, proposal: ProposedViewSize(m.weather))
        subviews[2].place(at: CGPoint(x: bounds.minX + m.bellX, y: firstRowCenterY),
                          anchor: .leading, proposal: ProposedViewSize(width: target, height: target))
        if let frame = m.weightFrame {
            subviews[3].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                              anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Presentation-only coordination: discovery callouts wait until rail labels clear.
struct TodayActionRailLabelsVisiblePreferenceKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
