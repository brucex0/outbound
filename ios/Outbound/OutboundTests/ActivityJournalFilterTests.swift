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

    @Test func matchesStartAreaYearAndExactTagTogether() {
        let area = ActivityStartArea(city: "  Montréal ", region: " Québec ", country: "Canada",
                                     countryCode: "ca", origin: .inferred)
        let entry = ActivityJournalEntry(note: "Morning run", tags: ["Travel"])
        func matches(_ query: String, tag: String? = "travel", year: Int = 2025) -> Bool {
            ActivityJournalFilter(query: query, tagID: tag, year: 2025).matches(
                title: "Run", displayedTitle: "Easy run", entry: entry, startArea: area, startedInYear: year
            )
        }
        #expect(area.city == "Montréal")
        #expect(matches(" montreal "))
        #expect(matches("quebec"))
        #expect(matches("Canada"))
        #expect(matches("cA"))
        #expect(!matches("aa"))
        #expect(!matches("Montreal", year: 2024))
        #expect(!matches("Montreal", tag: "trav"))
        #expect(matches("", tag: nil))
        #expect(matches("Morning"))
    }

    @Test func startAreaDraftDoesNotOverwriteLaterInferenceUntilEdited() throws {
        let inferred = ActivityStartArea(city: "Boulder", country: "United States", countryCode: "US", origin: .inferred)
        var draft = ActivityStartAreaDraft(nil)
        #expect(draft.edit(against: nil) == nil)
        draft.city = "  Fort    Collins "
        draft.country = "US"
        let manual = try #require(draft.edit(against: nil))
        #expect(try manual.checkedValue(current: inferred).city == "Fort Collins")
        #expect(manual.value.countryCode == "US")
        let concurrent = ActivityStartArea(city: "Denver", origin: .manual)
        #expect(throws: ActivityStartAreaConflict.self) { try manual.checkedValue(current: concurrent) }
        #expect(ActivityStartArea.preferred(inferred, manual.value) == manual.value)
        var clearingDraft = ActivityStartAreaDraft(manual.value)
        clearingDraft.clear()
        let clear = try #require(clearingDraft.edit(against: manual.value)?.value)
        #expect(clear.origin == .cleared)
        #expect(clear.displayName == nil)
        #expect(!clear.matches("Fort Collins"))
        #expect(ActivityStartArea.preferred(clear, inferred) == clear)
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
