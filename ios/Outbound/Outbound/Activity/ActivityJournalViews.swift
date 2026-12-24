import SwiftUI

struct ActivityJournalNoteField<Field: Hashable>: View {
    @Binding var note: String
    let focus: FocusState<Field?>.Binding
    let field: Field

    var body: some View {
        TextField(
            String(localized: "activity.journal.note", defaultValue: "Personal note"),
            text: $note,
            axis: .vertical
        )
        .lineLimit(3...8)
        .outboundTextStyle(.body)
        .outboundInputFocus(focus, equals: field)
        .padding(OutboundSpacing.compact)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: OutboundRadius.control))
        .accessibilityIdentifier("ActivityJournalNote")
    }
}

struct ActivityJournalPrivacyLabel: View {
    var body: some View {
        Label(
            String(localized: "activity.journal.privacy", defaultValue: "Private to you on this iPhone"),
            systemImage: "lock"
        )
        .outboundTextStyle(.caption)
        .foregroundStyle(.secondary)
    }
}

struct ActivityJournalTags: View {
    let tags: [String]

    var body: some View {
        OutboundWrappingFlow(horizontalSpacing: OutboundSpacing.compact, verticalSpacing: OutboundSpacing.compact) {
            ForEach(tags, id: \.self) { tag in
                Text(verbatim: tag)
                    .outboundTextStyle(.caption)
                    .padding(.horizontal, OutboundSpacing.standard)
                    .padding(.vertical, OutboundSpacing.compact)
                    .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
            }
        }
        .accessibilityLabel(String(localized: "activity.journal.tags", defaultValue: "Tags"))
        .accessibilityElement(children: .contain)
    }
}

struct ActivityJournalDetailSection: View {
    let entry: ActivityJournalEntry

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(String(localized: "activity.journal.title", defaultValue: "Journal"))
                .outboundTextStyle(.sectionHeading)
                .accessibilityAddTraits(.isHeader)
            ActivityJournalPrivacyLabel()
            if !entry.note.isEmpty {
                Text(verbatim: entry.note)
                    .outboundTextStyle(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("ActivityJournalSavedNote")
            }
            if !entry.tags.isEmpty { ActivityJournalTags(tags: entry.tags) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(OutboundSpacing.screen)
    }
}
