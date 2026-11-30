import XCTest
@testable import EquinoxKit

final class CalendarListingTests: XCTestCase {
    func testSortCalendarsGroupsBySource() {
        let items = [
            calendar("b", title: "Beta", source: "Google", sourceID: "g"),
            calendar("a", title: "Alpha", source: "Google", sourceID: "g"),
            calendar("w", title: "Work", source: "iCloud", sourceID: "i"),
        ]

        let sorted = CalendarListing.sortCalendarsForDisplay(items)
        XCTAssertEqual(sorted.map(\.id), ["a", "b", "w"])
    }

    func testFilterEntriesPreservesSourceHeaders() {
        let entries: [CalendarListEntry] = [
            .source("Google"),
            .calendar(SelectableCalendar(id: "work", title: "Work Calendar", sourceTitle: "Google", isSelected: true, colorRed: 1, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)),
            .calendar(SelectableCalendar(id: "personal", title: "Personal", sourceTitle: "Google", isSelected: true, colorRed: 0, colorGreen: 1, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)),
        ]
        let filtered = CalendarListEntryFiltering.filter(entries, query: "work")
        XCTAssertEqual(filtered, [entries[0], entries[1]])
    }

    func testFilterEntriesEmptyQueryReturnsAll() {
        let entries = sampleGroupedEntries()
        XCTAssertEqual(CalendarListEntryFiltering.filter(entries, query: ""), entries)
        XCTAssertEqual(CalendarListEntryFiltering.filter(entries, query: "   "), entries)
    }

    func testFilterEntriesNoMatchReturnsEmptyList() {
        let entries = sampleGroupedEntries()
        XCTAssertEqual(CalendarListEntryFiltering.filter(entries, query: "nonexistent"), [])
    }

    func testFilterEntriesIsCaseInsensitive() {
        let entries: [CalendarListEntry] = [
            .source("Google"),
            .calendar(SelectableCalendar(id: "work", title: "Work Calendar", sourceTitle: "Google", isSelected: true, colorRed: 1, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)),
        ]
        let filtered = CalendarListEntryFiltering.filter(entries, query: "WORK")
        XCTAssertEqual(filtered, entries)
    }

    func testFilterEntriesAcrossMultipleSources() {
        let entries: [CalendarListEntry] = [
            .source("Google"),
            .calendar(SelectableCalendar(id: "g-work", title: "Work", sourceTitle: "Google", isSelected: true, colorRed: 1, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)),
            .source("iCloud"),
            .calendar(SelectableCalendar(id: "i-work", title: "Work", sourceTitle: "iCloud", isSelected: true, colorRed: 0, colorGreen: 0, colorBlue: 1, colorAlpha: 1, allowsContentModifications: true)),
        ]
        let filtered = CalendarListEntryFiltering.filter(entries, query: "work")
        XCTAssertEqual(filtered, entries)
    }

    func testSortCalendarsOrdersSourcesAlphabetically() {
        let items = [
            calendar("i", title: "Personal", source: "iCloud", sourceID: "i"),
            calendar("g", title: "Work", source: "Google", sourceID: "g"),
        ]
        let sorted = CalendarListing.sortCalendarsForDisplay(items)
        XCTAssertEqual(sorted.map(\.sourceTitle), ["Google", "iCloud"])
    }

    func testSortCalendarsIsStableForDuplicateSourceAndCalendarTitles() {
        let items = [
            calendar("z", title: "Work", source: "Google", sourceID: "account-b"),
            calendar("b", title: "Work", source: "Google", sourceID: "account-a"),
            calendar("a", title: "Work", source: "Google", sourceID: "account-a"),
        ]

        XCTAssertEqual(CalendarListing.sortCalendarsForDisplay(items).map(\.id), ["a", "b", "z"])
    }

    func testFilterEntriesMatchesSourceTitle() {
        let entries = sampleGroupedEntries()
        let filtered = CalendarListEntryFiltering.filter(entries, query: "icloud")

        XCTAssertEqual(filtered, Array(entries.suffix(2)))
    }

    func testFilterEntriesDoesNotDropCalendarWithoutSourceHeader() {
        let calendar = SelectableCalendar(
            id: "local",
            title: "Local",
            sourceTitle: "",
            isSelected: true,
            colorRed: 1,
            colorGreen: 0,
            colorBlue: 0,
            colorAlpha: 1,
            allowsContentModifications: true
        )

        XCTAssertEqual(CalendarListEntryFiltering.filter([.calendar(calendar)], query: "local"), [.calendar(calendar)])
    }

    private func calendar(_ id: String, title: String, source: String, sourceID: String) -> SelectableCalendar {
        SelectableCalendar(
            id: id, title: title, sourceTitle: source, isSelected: true,
            colorRed: 1, colorGreen: 0, colorBlue: 0, colorAlpha: 1,
            allowsContentModifications: true, sourceIdentifier: sourceID
        )
    }

    private func sampleGroupedEntries() -> [CalendarListEntry] {
        [
            .source("Google"),
            .calendar(SelectableCalendar(id: "work", title: "Work Calendar", sourceTitle: "Google", isSelected: true, colorRed: 1, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)),
            .source("iCloud"),
            .calendar(SelectableCalendar(id: "home", title: "Home", sourceTitle: "iCloud", isSelected: true, colorRed: 0, colorGreen: 0, colorBlue: 1, colorAlpha: 1, allowsContentModifications: true)),
        ]
    }
}
