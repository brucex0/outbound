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

struct ActivityJournalDisclosureLabel: View {
    let title: String

    var body: some View {
        Label(title, systemImage: "square.and.pencil")
            .outboundTextStyle(.sectionHeading)
            .outboundTapTarget()
    }
}

struct ActivityJournalPrivacyLabel: View {
    let isAccountJournal: Bool

    var body: some View {
        Label(
            isAccountJournal
                ? String(localized: "activity.journal.privacy.account", defaultValue: "Private to your account")
                : String(localized: "activity.journal.privacy", defaultValue: "Private to you on this iPhone"),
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
    let isAccountJournal: Bool
    @State private var isExpanded = false
    @State private var didTrackExpansion = false
    @Environment(\.analyticsManager) private var analyticsManager

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                ActivityJournalPrivacyLabel(isAccountJournal: isAccountJournal)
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
            .padding(.top, OutboundSpacing.compact)
        } label: {
            ActivityJournalDisclosureLabel(title: String(localized: "activity.journal.title", defaultValue: "Journal"))
        }
        .padding(.horizontal, OutboundSpacing.screen)
        .accessibilityIdentifier("SavedActivityJournalDisclosure")
        .onChange(of: isExpanded) { _, expanded in
            guard expanded, !didTrackExpansion else { return }
            didTrackExpansion = true
            Task {
                await analyticsManager?.track(.init(.featureExposed, properties: [
                    .feature: .string("activity_journal"), .result: .string("opened_detail")
                ]))
            }
        }
    }
}
