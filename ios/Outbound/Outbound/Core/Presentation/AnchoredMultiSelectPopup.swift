import SwiftUI

struct MultiSelectPopupOption<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    let isSelected: Bool
    let accessibilityIdentifier: String
    let accessibilityValue: String
}

/// Interactive choices belong to a single SwiftUI presentation, never a native
/// action-menu snapshot. Only this stable anchor owns presentation state; row
/// selection and parent/store refreshes update content without re-presenting it.
struct AnchoredMultiSelectPopup<OptionID: Hashable, Label: View>: View {

    let accessibilityLabel: String
    let accessibilityValue: String
    let accessibilityIdentifier: String
    let options: [MultiSelectPopupOption<OptionID>]
    let onOpen: () -> Void
    let onToggle: (OptionID) -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.outboundTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isPresented = false
    @ScaledMetric(relativeTo: .body) private var symbolWidth = 24

    var body: some View {
        Button {
            onOpen()
            isPresented = true
        } label: { label() }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier(accessibilityIdentifier)
        .popover(isPresented: $isPresented,
                 arrowEdge: dynamicTypeSize.isAccessibilitySize ? .top : nil) {
            ViewThatFits(in: .vertical) {
                choices.fixedSize(horizontal: false, vertical: true)
                ScrollView { choices }
                    .scrollBounceBehavior(.basedOnSize)
            }
            // Accessibility text needs the width below the anchor rather than
            // the narrow side column preferred by the ordinary compact popup.
            .frame(idealWidth: dynamicTypeSize.isAccessibilitySize ? 360 : 260,
                   maxWidth: dynamicTypeSize.isAccessibilitySize ? 360 : 320)
            .presentationCompactAdaptation(.popover)
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(options) { option in
                Button { onToggle(option.id) } label: {
                    HStack(spacing: OutboundSpacing.standard) {
                        Image(systemName: option.isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(theme.accentColor)
                            .frame(width: symbolWidth)
                            .accessibilityHidden(true)
                        Text(option.title)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, OutboundSpacing.standard)
                    .padding(.vertical, OutboundSpacing.compact)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .outboundTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(option.accessibilityIdentifier)
                .accessibilityValue(option.accessibilityValue)
                .accessibilityAddTraits(option.isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, OutboundSpacing.compact)
    }
}
