import Foundation

/// Private metadata that lives on the local repository record, outside SavedActivity and its upload/export models.
nonisolated struct ActivityJournalEntry: Codable, Equatable, Sendable {
    let note: String
    let tags: [String]

    init(note: String = "", tags: [String] = []) {
        self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tags = Self.uniqueTags(tags)
    }

    var isEmpty: Bool { note.isEmpty && tags.isEmpty }
    var storedValue: Self? { isEmpty ? nil : self }

    static func parseTags(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",，、").union(.newlines))
    }

    static func tagID(_ tag: String) -> String {
        tag.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func uniqueTags(_ tags: [String]) -> [String] {
        var seenIDs = Set<String>()
        return tags.compactMap { tag in
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenIDs.insert(tagID(trimmed)).inserted else { return nil }
            return trimmed
        }
    }

    static func merging(_ existing: Self?, with incoming: Self?) -> Self? {
        guard let existing, let incoming else { return existing ?? incoming }
        let notes = [existing.note, incoming.note].filter { !$0.isEmpty }
        let note = existing.note == incoming.note ? existing.note : notes.joined(separator: "\n\n")
        return Self(note: note, tags: existing.tags + incoming.tags).storedValue
    }
}

nonisolated enum ActivityJournalWriteConflict: Error {
    case changed(ActivityJournalEntry)
    case activityMerged
    case activityUnavailable
}

nonisolated struct ActivityJournalEdit: Sendable {
    let baseline: ActivityJournalEntry
    let draft: ActivityJournalEntry

    var hasChanges: Bool { baseline != draft }

    func checkedValue(current: ActivityJournalEntry?) throws -> ActivityJournalEntry? {
        guard hasChanges else { return current }
        let latest = current ?? ActivityJournalEntry()
        guard latest == baseline || latest == draft else {
            throw ActivityJournalWriteConflict.changed(latest)
        }
        return draft.storedValue
    }

    /// Prepare a reviewable draft without writing over the latest saved entry.
    func reviewDraft(including latest: ActivityJournalEntry) -> ActivityJournalEntry {
        let tagID = ActivityJournalEntry.tagID
        let baselineTags = Dictionary(uniqueKeysWithValues: baseline.tags.map { (tagID($0), $0) })
        let draftTags = Set(draft.tags.map(tagID))
        let latestTags = Set(latest.tags.map(tagID))
        let retainedDraftTags = draft.tags.filter { latestTags.contains(tagID($0)) || baselineTags[tagID($0)] != $0 }
        let addedTags = latest.tags.filter { draftTags.contains(tagID($0)) || baselineTags[tagID($0)] == nil }
        return ActivityJournalEntry(note: reviewedNote(latest.note), tags: retainedDraftTags + addedTags)
    }

    private func reviewedNote(_ latest: String) -> String {
        if draft.note == baseline.note { return latest }
        if latest == baseline.note || latest == draft.note { return draft.note }
        let separator = "\n\n"
        // Canonical reconciliation joins two notes using a blank line.
        if !baseline.note.isEmpty {
            let prefix = baseline.note + separator
            let suffix = separator + baseline.note
            if latest.hasPrefix(prefix) {
                return [draft.note, String(latest.dropFirst(prefix.count))].filter { !$0.isEmpty }.joined(separator: separator)
            }
            if latest.hasSuffix(suffix) {
                return [String(latest.dropLast(suffix.count)), draft.note].filter { !$0.isEmpty }.joined(separator: separator)
            }
        }
        return [latest, draft.note].filter { !$0.isEmpty }.joined(separator: separator)
    }
}

nonisolated struct ActivityJournalFilter: Equatable {
    private let query: String
    private let tagID: String?

    private let year: Int?

    init(query: String, tagID: String?, year: Int? = nil) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tagID = tagID
        self.year = year
    }

    var isSearching: Bool { !query.isEmpty }
    var isActive: Bool { isSearching || tagID != nil || year != nil }

    func matches(title: String, displayedTitle: String, entry: ActivityJournalEntry?,
                 startArea: ActivityStartArea? = nil, startedInYear: Int? = nil) -> Bool {
        if let year, startedInYear != year { return false }
        let tags = entry?.tags ?? []
        if let tagID, !tags.contains(where: { ActivityJournalEntry.tagID($0) == tagID }) { return false }
        guard isSearching else { return true }
        return title.localizedStandardContains(query) || displayedTitle.localizedStandardContains(query)
            || entry?.note.localizedStandardContains(query) == true
            || tags.contains(where: { $0.localizedStandardContains(query) })
            || startArea?.matches(query) == true
    }
}
