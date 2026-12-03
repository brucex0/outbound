import SwiftUI

/// A single material rail; its toolbar anchor owns geometry, never presentation state.
struct TodayActivityActionRail: View {
    let photo: UIImage?
    let isExpanded: Bool
    let isEligible: Bool
    let showsDiscoveryLabels: Bool
    let availableLabelWidth: CGFloat
    let onToggle: () -> Void
    let onAction: (ActivityOverflowAction) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsTimedLabels = false
    @State private var pressedAction: ActivityOverflowAction?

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
                    // The parent layout/material changes immediately. Only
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
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityIdentifier("today.overflow")
            .accessibilityLabel(isExpanded
                ? String(localized: "today.action_rail.collapse", defaultValue: "Collapse activity tools")
                : String(localized: "today.action_rail.expand", defaultValue: "Expand activity tools"))
            .accessibilityValue(isExpanded
                ? String(localized: "today.action_rail.expanded", defaultValue: "Expanded")
                : String(localized: "today.action_rail.collapsed", defaultValue: "Collapsed"))
            if isExpanded {
                VStack(alignment: .trailing, spacing: OutboundSpacing.compact) {
                    railButton(.photo, title: photo == nil
                        ? String(localized: "record.photo.take", defaultValue: "Take photo")
                        : String(localized: "record.photo.view", defaultValue: "View photo"),
                        identifier: "today.action_rail.photo")
                    railButton(.groupRun,
                        title: String(localized: "today.action_rail.run_together", defaultValue: "Run together"),
                        identifier: "today.action_rail.group")
                }
                .transition(reduceMotion
                    ? .opacity.animation(.linear(duration: 0.12))
                    : .opacity.combined(with: .offset(y: -8)))
            }
        }
        // Bound wrapping labels before measuring the material's full height.
        .frame(width: labelWidth + 44 + OutboundSpacing.compact, alignment: .trailing)
        .padding(.leading, OutboundSpacing.compact)
        .background(alignment: .trailing) {
            Group {
                if reduceTransparency { Capsule().fill(OutboundPalette.surface) }
                else { Capsule().fill(.regularMaterial) }
            }
            .frame(width: 44)
        }
        .opacity(isEligible ? 1 : 0)
        .allowsHitTesting(isEligible)
        .accessibilityHidden(!isEligible)
        .task(id: labelTaskID) {
            showsTimedLabels = false
            guard isEligible, isExpanded, showsDiscoveryLabels else { return }
            do { try await Task.sleep(for: .milliseconds(reduceMotion ? 120 : 230)) } catch { return }
            withAnimation(.linear(duration: 0.12)) { showsTimedLabels = true }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            withAnimation(.linear(duration: 0.12)) { showsTimedLabels = false }
        }
    }

    private var labelWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? max(166, availableLabelWidth) : 166
    }

    private func railButton(_ action: ActivityOverflowAction, title: String, identifier: String) -> some View {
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
            Button { onAction(action) } label: {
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
                        Image(systemName: "camera.fill").font(.title3.weight(.semibold))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(ActionRailButtonStyle { pressed in pressedAction = pressed ? action : nil })
            .accessibilityIdentifier(identifier)
            .accessibilityLabel(title)
            .accessibilityValue(action == .photo && photo != nil
                ? String(localized: "record.photo.added", defaultValue: "Photo added") : "")
        }
    }
}

private struct ActionRailButtonStyle: ButtonStyle {
    let onPressChanged: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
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
