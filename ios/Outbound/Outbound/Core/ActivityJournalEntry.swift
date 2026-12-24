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

nonisolated struct ActivityJournalFilter: Equatable {
    private let query: String
    private let tagID: String?

    init(query: String, tagID: String?) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tagID = tagID
    }

    var isSearching: Bool { !query.isEmpty }
    var isActive: Bool { isSearching || tagID != nil }

    func matches(title: String, displayedTitle: String, entry: ActivityJournalEntry?) -> Bool {
        let tags = entry?.tags ?? []
        if let tagID, !tags.contains(where: { ActivityJournalEntry.tagID($0) == tagID }) { return false }
        guard isSearching else { return true }
        return title.localizedStandardContains(query) || displayedTitle.localizedStandardContains(query)
            || entry?.note.localizedStandardContains(query) == true
            || tags.contains(where: { $0.localizedStandardContains(query) })
    }
}
