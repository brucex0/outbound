import Testing
@testable import Outbound

struct ActivityJournalFilterTests {
    @Test func matchesPrivateTextAndExactTagTogether() {
        let entry = ActivityJournalEntry(
            note: "  Tōkyō in spring\nUnder the blossoms.  ",
            tags: ActivityJournalEntry.parseTags("Marathon, spring，马拉松、 Spring\nTravel")
        )
        #expect(entry.note == "Tōkyō in spring\nUnder the blossoms.")
        #expect(entry.tags == ["Marathon", "spring", "马拉松", "Travel"])

        let title = "Run"
        let displayedTitle = "Easy session"
        #expect(ActivityJournalFilter(query: " run ", tagID: nil).matches(
            title: title, displayedTitle: displayedTitle, entry: nil
        ))
        #expect(ActivityJournalFilter(query: "easy session", tagID: nil).matches(
            title: title, displayedTitle: displayedTitle, entry: entry
        ))
        #expect(ActivityJournalFilter(query: "tokyo", tagID: ActivityJournalEntry.tagID("MARATHON")).matches(
            title: title, displayedTitle: displayedTitle, entry: entry
        ))
        #expect(ActivityJournalFilter(query: "马拉松", tagID: nil).matches(
            title: title, displayedTitle: displayedTitle, entry: entry
        ))
        #expect(!ActivityJournalFilter(query: "tokyo", tagID: "mara").matches(
            title: title, displayedTitle: displayedTitle, entry: entry
        ))
        #expect(!ActivityJournalFilter(query: "tokyo", tagID: "marathon").matches(
            title: title, displayedTitle: displayedTitle, entry: nil
        ))
    }

    @Test func staleEditRequiresReviewBeforeReplacingMergedJournal() throws {
        let baseline = ActivityJournalEntry(note: "Mile twenty", tags: ["Marathon", "Road"])
        let draft = ActivityJournalEntry(note: "Rain at mile twenty", tags: ["Marathon", "Rain"])
        let merged = ActivityJournalEntry(note: "Mile twenty\n\nEarly ferry", tags: ["Marathon", "Road", "Travel"])
        let edit = ActivityJournalEdit(baseline: baseline, draft: draft)
        #expect(throws: ActivityJournalWriteConflict.self) { try edit.checkedValue(current: merged) }
        let reviewed = edit.reviewDraft(including: merged)
        #expect(reviewed == ActivityJournalEntry(note: "Rain at mile twenty\n\nEarly ferry", tags: ["Marathon", "Rain", "Travel"]))
        let retry = ActivityJournalEdit(baseline: merged, draft: reviewed)
        #expect(try retry.checkedValue(current: merged) == reviewed)
    }
}
