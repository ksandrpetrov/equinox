import EventKit
import XCTest
@testable import EquinoxKit

final class CalendarSelectionServiceTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "CalendarSelectionServiceTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testEmptyServiceHasNoSelectedCalendars() {
        let service = CalendarSelectionService(defaults: defaults)
        XCTAssertFalse(service.hasSelectedCalendars())
        XCTAssertTrue(service.selectedCalendarIDs().isEmpty)
    }

    func testUpdateSelectedCalendarOnEmptyStorageIsNoOp() {
        var service = CalendarSelectionService(defaults: defaults)
        service.updateSelectedCalendar(identifier: "missing", selected: true)
        XCTAssertFalse(service.hasSelectedCalendars())
    }

    func testCalendarSelectionStorageRoundTripPreservesExplicitEmptySelection() {
        XCTAssertNil(CalendarSelectionStorage.loadSelectedIDs(from: defaults))
        for ids in [[], ["cal-a", "cal-b"]] {
            CalendarSelectionStorage.saveSelectedIDs(ids, to: defaults)
            XCTAssertEqual(CalendarSelectionStorage.loadSelectedIDs(from: defaults), ids)

            CalendarSelectionStorage.clearSelection(from: defaults)
            XCTAssertNil(CalendarSelectionStorage.loadSelectedIDs(from: defaults))
        }
    }

    func testDiscoveryReadsCalendarsSelectedByAnEarlierRelease() {
        let calendars = [calendar("work", source: "local"), calendar("personal", source: "local")]
        for saved: [String] in [[], ["work"]] {
            defaults.set(saved, forKey: "SelectedCalendars")
            var service = CalendarSelectionService(defaults: defaults)
            service.refresh(calendars: calendars)
            XCTAssertEqual(service.selectedCalendarIDs(), Set(saved))
        }
    }

    func testMalformedSelectionDoesNotBecomeExplicitSelectNone() {
        defaults.set("invalid", forKey: kSelectedCalendars)
        XCTAssertNil(CalendarSelectionStorage.loadSelectedIDs(from: defaults))
        defaults.set([1, 2], forKey: kSelectedCalendars)
        XCTAssertNil(CalendarSelectionStorage.loadSelectedIDs(from: defaults))
    }

    func testDiscoverySelectionAndTemporaryDisappearanceRoundTrip() {
        var service = CalendarSelectionService(defaults: defaults)
        service.refresh(calendars: [])
        XCTAssertNil(CalendarSelectionStorage.loadSelectedIDs(from: defaults))
        let calendars = [calendar("a", source: ""), calendar("b", source: "Work")]
        service.refresh(calendars: calendars)
        XCTAssertEqual(service.selectedCalendarIDs(), ["a", "b"])
        XCTAssertEqual(service.calendarEntries.first, .source(""))
        service.updateSelectedCalendar(identifier: "a", selected: false)
        service.refresh(calendars: [])
        XCTAssertEqual(CalendarSelectionStorage.loadSelectedIDs(from: defaults), ["b"])
        service.refresh(calendars: calendars)
        XCTAssertEqual(service.selectedCalendarIDs(), ["b"])
        let restored = CalendarSelectionService(defaults: defaults)
        var reloaded = restored
        reloaded.refresh(calendars: calendars)
        XCTAssertEqual(reloaded.selectedCalendarIDs(), ["b"])
    }

    func testExplicitSelectNoneSurvivesDiscoveryAndUnknownToggleDoesNotWrite() {
        CalendarSelectionStorage.saveSelectedIDs([], to: defaults)
        var service = CalendarSelectionService(defaults: defaults)
        service.refresh(calendars: [calendar("a", source: "Work")])
        service.updateSelectedCalendar(identifier: "missing", selected: true)
        XCTAssertFalse(service.hasSelectedCalendars())
        XCTAssertEqual(CalendarSelectionStorage.loadSelectedIDs(from: defaults), [])
        service.updateSelectedCalendar(identifier: "a", selected: true)
        XCTAssertTrue(service.hasSelectedCalendars())
        XCTAssertEqual(service.selectedCalendarIDs(), ["a"])
    }

    func testEquallyNamedSourcesKeepSeparateGroupsDuringDiscoveryFilteringAndSelection() {
        let calendars = [("a", "account-1"), ("b", "account-1"), ("c", "account-2")].map { id, sourceID in
            var item = calendar(id, source: "Work")
            item.sourceIdentifier = sourceID
            return item
        }
        var service = CalendarSelectionService(defaults: defaults)
        service.refresh(calendars: calendars)
        let expected: [String?] = [nil, "a", "b", nil, "c"]
        XCTAssertEqual(service.calendarEntries.map { $0.calendar?.id }, expected)
        XCTAssertEqual(CalendarListEntryFiltering.filter(service.calendarEntries, query: "Work").map { $0.calendar?.id },
                       expected)
        service.updateSelectedCalendar(identifier: "c", selected: false)
        XCTAssertEqual(service.calendarEntries.map { $0.calendar?.id }, expected)
        XCTAssertEqual(service.selectedCalendarIDs(), ["a", "b"])
    }

    private func calendar(_ id: String, source: String) -> SelectableCalendar {
        SelectableCalendar(id: id, title: id, sourceTitle: source, isSelected: false,
                           colorRed: 0, colorGreen: 0, colorBlue: 1, colorAlpha: 1,
                           allowsContentModifications: true)
    }

    func testTogglingDiscoveredCalendarPreservesSelectionOfUnavailableSource() {
        CalendarSelectionStorage.saveSelectedIDs(["work", "away"], to: defaults)
        var service = CalendarSelectionService(defaults: defaults)
        service.refresh(calendars: [calendar("work", source: "Work")])
        service.updateSelectedCalendar(identifier: "work", selected: false)
        XCTAssertEqual(CalendarSelectionStorage.loadSelectedIDs(from: defaults), ["away"])

        service.refresh(calendars: [calendar("work", source: "Work"), calendar("away", source: "Other")])
        XCTAssertEqual(service.selectedCalendarIDs(), ["away"])
    }

    func testToggleAfterResetUsesTheDefaultSelectionUntilDiscoveryRunsAgain() {
        let calendars = [calendar("a", source: "Work"), calendar("b", source: "Work")]
        var service = CalendarSelectionService(defaults: defaults)
        service.refresh(calendars: calendars)
        CalendarSelectionStorage.clearSelection(from: defaults)
        service.updateSelectedCalendar(identifier: "a", selected: false)
        XCTAssertEqual(service.selectedCalendarIDs(), ["b"])
        service.refresh(calendars: calendars)
        XCTAssertEqual(service.selectedCalendarIDs(), ["b"])
    }

    func testToggleFromStaleListUsesLatestStoredChoicesIncludingUnavailableCalendars() {
        let calendars = [calendar("a", source: "Work"), calendar("b", source: "Work")]
        var service = CalendarSelectionService(defaults: defaults)
        service.refresh(calendars: calendars)
        CalendarSelectionStorage.saveSelectedIDs(["away"], to: defaults)
        service.updateSelectedCalendar(identifier: "a", selected: true)
        XCTAssertEqual(service.selectedCalendarIDs(), ["a"])
        XCTAssertEqual(CalendarSelectionStorage.loadSelectedIDs(from: defaults), ["away", "a"])
        service.refresh(calendars: calendars + [calendar("away", source: "Other")])
        XCTAssertEqual(service.selectedCalendarIDs(), ["a", "away"])
    }

    func testMissingSelectedSourceBlocksPartialReadButAnUnselectedSourceDoesNot() {
        let store = EKEventStore()
        let available = EKCalendar(for: .event, eventStore: store)
        var service = CalendarSelectionService(defaults: defaults)
        service.refresh(calendars: [calendar("available", source: "Here"), calendar("away", source: "Other")])
        let resolve: (String) -> EKCalendar? = { $0 == "available" ? available : nil }
        XCTAssertNil(service.validCalendars(resolve: resolve))
        service.updateSelectedCalendar(identifier: "away", selected: false)
        XCTAssertEqual(service.validCalendars(resolve: resolve), [available])
    }

    func testRefreshDoesNotOverwriteMoreRecentStoredSelection() {
        var service = CalendarSelectionService(defaults: defaults)
        let calendars = [calendar("work", source: "Work"), calendar("other", source: "Other")]
        service.refresh(calendars: calendars)
        CalendarSelectionStorage.saveSelectedIDs(["other"], to: defaults)
        service.refresh(calendars: calendars)
        XCTAssertEqual(service.selectedCalendarIDs(), ["other"])
        XCTAssertEqual(CalendarSelectionStorage.loadSelectedIDs(from: defaults), ["other"])
    }
}
