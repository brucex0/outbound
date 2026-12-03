import SwiftUI

/// The toolbar stays a real button; the rail lives outside its constrained host.
struct TodayActivityRailToggle: View {
    let isExpanded: Bool
    let onToggle: () -> Void
    let onFrameChange: (CGRect) -> Void

    var body: some View {
        Button(action: onToggle) {
            Image(systemName: isExpanded ? "xmark" : "ellipsis")
                .font(isExpanded ? .body.weight(.medium) : .title3.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(isExpanded ? Color.secondary : Color.primary)
                .outboundTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.overflow")
        .accessibilityLabel(String(localized: "record.more_actions", defaultValue: "More activity options"))
        .accessibilityValue(isExpanded
            ? String(localized: "today.action_rail.expanded", defaultValue: "Expanded")
            : String(localized: "today.action_rail.collapsed", defaultValue: "Collapsed"))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrameChange($0) }
    }
}

struct TodayActivityActionRail: View {
    let photo: UIImage?
    let showsDiscoveryLabels: Bool
    let availableLabelWidth: CGFloat
    let onAction: (ActivityOverflowAction) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsTimedLabels = true
    @State private var pressedAction: ActivityOverflowAction?

    var body: some View {
        VStack(alignment: .trailing, spacing: OutboundSpacing.compact) {
            railButton(.photo, title: photo == nil
                ? String(localized: "record.photo.take", defaultValue: "Take photo")
                : String(localized: "record.photo.view", defaultValue: "View photo"),
                symbol: "camera.fill", identifier: "today.action_rail.photo")
            railButton(.groupRun,
                title: String(localized: "run_together.title", defaultValue: "Run together now"),
                symbol: "person.2.fill", identifier: "today.action_rail.group")
        }
        // Bound the proposal before measuring wrapping labels. An unconstrained
        // fixedSize pass can paint taller rows than the rail's reported bounds.
        .frame(width: labelWidth + 44 + OutboundSpacing.compact)
        .padding(OutboundSpacing.compact)
        .background(alignment: .trailing) {
            Group {
                if reduceTransparency { Capsule().fill(OutboundPalette.surface) }
                else { Capsule().fill(.regularMaterial) }
            }
            .frame(width: 60)
        }
        .task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            showsTimedLabels = false
        }
    }

    private var labelWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? max(166, availableLabelWidth) : 166
    }

    private func railButton(_ action: ActivityOverflowAction, title: String, symbol: String, identifier: String) -> some View {
        HStack(spacing: OutboundSpacing.compact) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, OutboundSpacing.compact)
                .padding(.vertical, OutboundSpacing.compact)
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
                    } else {
                        Image(systemName: symbol).font(.title3.weight(.semibold))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(ActionRailButtonStyle { pressed in
                pressedAction = pressed ? action : nil
            })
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
