import Foundation

nonisolated struct ActivityJournalServerValue: Codable, Equatable, Sendable {
    let revision: Int
    let mutationId: UUID
    let note: String
    let tags: [String]

    var entry: ActivityJournalEntry { ActivityJournalEntry(note: note, tags: tags) }
}

nonisolated struct ActivityJournalMutation: Codable, Equatable, Sendable {
    let baseRevision: Int
    let mutationId: UUID
    let note: String
    let tags: [String]

    init(baseRevision: Int, entry: ActivityJournalEntry) {
        self.baseRevision = baseRevision
        mutationId = UUID()
        note = entry.note
        tags = entry.tags
    }

    var entry: ActivityJournalEntry { ActivityJournalEntry(note: note, tags: tags) }
}

nonisolated struct ActivityJournalMutationResult: Decodable, Sendable {
    enum Result: String, Decodable, Sendable { case saved, conflict }
    let result: Result
    let journal: ActivityJournalServerValue?
}

nonisolated enum ActivityJournalUploadError: Error {
    case exceedsServerLimits
}

nonisolated struct ActivityJournalUpload: Sendable {
    let serverID: String
    let mutation: ActivityJournalMutation
}

/// Stored beside the journal entry in the same atomic manifest. Nil state with a
/// nonempty entry denotes a journal from the local-only app.
nonisolated struct ActivityJournalSyncState: Codable, Equatable, Sendable {
    var server: ActivityJournalServerValue?
    var pending: Bool
    var attempt: ActivityJournalMutation?

    mutating func finish(
        _ result: ActivityJournalMutationResult,
        sent: ActivityJournalMutation,
        local: ActivityJournalEntry?
    ) throws -> ActivityJournalEntry? {
        let current = local ?? ActivityJournalEntry()
        let serverEntry = result.journal?.entry ?? ActivityJournalEntry()
        let next: ActivityJournalEntry
        switch result.result {
        case .saved:
            guard let accepted = result.journal,
                  accepted.mutationId == sent.mutationId,
                  accepted.revision > sent.baseRevision else { throw CocoaError(.fileReadCorruptFile) }
            next = current == sent.entry ? serverEntry : current
        case .conflict:
            guard result.journal.map({ $0.revision > sent.baseRevision }) ?? (sent.baseRevision > 0) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let baseline = server?.entry ?? ActivityJournalEntry()
            // The accepted attempt may already be part of a later server edit
            // if its response was lost. Apply only the subsequent local changes.
            if serverEntry == sent.entry {
                next = current
            } else if serverEntry.note != baseline.note,
                      let note = serverEntry.replacingNote(sent.note, with: current.note) {
                let edit = ActivityJournalEdit(baseline: sent.entry, draft: current)
                next = ActivityJournalEntry(note: note, tags: edit.reviewDraft(including: serverEntry).tags)
            } else {
                next = ActivityJournalEdit(baseline: baseline, draft: current).reviewDraft(including: serverEntry)
            }
        }
        server = result.journal
        pending = next != serverEntry
        attempt = nil
        return next.storedValue
    }
}

extension ActivityJournalEntry {
    nonisolated fileprivate func replacingNote(_ saved: String, with replacement: String) -> String? {
        let separator = "\n\n"
        let delimited = separator + note + separator
        guard !saved.isEmpty, let match = delimited.range(of: separator + saved + separator) else { return nil }
        return [String(delimited[..<match.lowerBound]), replacement, String(delimited[match.upperBound...])]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: separator)
    }

    nonisolated var fitsServerLimits: Bool {
        note.utf16.count <= 50_000 && tags.count <= 200 && tags.allSatisfy { $0.utf16.count <= 500 }
    }
}
