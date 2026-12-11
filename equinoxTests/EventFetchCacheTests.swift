import XCTest
@testable import EquinoxKit

// Most cache fixtures model one query. The multi-query regression supplies separate results.
extension EventFetchCache {
    @discardableResult
    mutating func commitFetch(_ rows: [Date: [DayEvent]], plan: FetchPlan, calendar: Calendar) -> Bool {
        commitFetch(chunks: [QueryResult(days: plan.dayJulians, events: rows)], plan: plan, calendar: calendar)
    }
}

final class EventFetchCacheTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    func testMixedFetchInvalidationEvictionAndFilteringMatchReferenceState() throws {
        for first in [CalendarDate.minimumSupported, CalendarDate(year: 2026, monthIndex: 0, day: 1),
                      CalendarDate.maximumSupported.addingDays(-59)] {
            for seed: UInt64 in [0xE901, 0xD57, 0xBAD5EED, 0xC0FFEE] {
                try checkMixedOperations(first: first, initialSeed: seed)
            }
        }
    }

    private func checkMixedOperations(first: CalendarDate, initialSeed: UInt64) throws {
        let days = (0..<60).map { first.addingDays($0) }
        var cache = EventFetchCache()
        var loaded = Set<CalendarDate>()
        var expected: [CalendarDate: [DayEvent]] = [:]
        var visible: [CalendarDate: [DayEvent]] = [:]
        var seed = initialSeed
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 32) % bound
        }

        for iteration in 0..<300 {
            let lower = next(50)
            let upper = lower + next(10)
            let range = Array(days[lower...upper])
            switch next(5) {
            case 0:
                // An external change invalidates coverage, retaining the visible snapshot.
                let obsolete = try XCTUnwrap(cache.prepareFetchRange(first: days[lower], last: days[upper], refetch: true))
                cache.invalidate()
                loaded.removeAll()
                expected.removeAll()
                XCTAssertFalse(cache.commitFetch([:], plan: obsolete, calendar: calendar))
            case 1:
                cache.clearEvents()
                loaded.removeAll()
                expected.removeAll()
                visible.removeAll()
            case 2:
                let retained = Set(range + Array(days[0...1]))
                let canPublish = retained.isSubset(of: loaded)
                XCTAssertEqual(cache.publishFetchedEvents(inside: [(days[lower], days[upper]), (days[0], days[1])]), canPublish)
                if canPublish {
                    loaded = retained
                    expected = expected.filter { retained.contains($0.key) }
                    visible = expected
                }
            default:
                let force = next(2) == 0
                let plan = cache.prepareFetchRange(first: days[lower], last: days[upper], refetch: force)
                XCTAssertEqual(plan == nil, !force && range.allSatisfy { loaded.contains($0) })
                if let plan {
                    var incoming: [Date: [DayEvent]] = [:]
                    let expectedDays = range.filter { force || !loaded.contains($0) }
                    XCTAssertEqual(plan.dayJulians, IndexSet(expectedDays.map(\.julian)))
                    for day in expectedDays {
                        // Empty days also replace previously cached events.
                        let events = next(3) == 0 ? [] : [makeEvent(calendarID: next(2) == 0 ? "work" : "personal", on: day)]
                        if events.isEmpty { expected.removeValue(forKey: day) }
                        else { incoming[day.date(in: calendar)] = events; expected[day] = events }
                        loaded.insert(day)
                    }
                    XCTAssertTrue(cache.commitFetch(incoming, plan: plan, calendar: calendar))
                }
                if next(2) == 0 {
                    XCTAssertTrue(cache.publishFetchedEvents(inside: [(days[lower], days[upper])]))
                    loaded = Set(range)
                    expected = expected.filter { loaded.contains($0.key) }
                    visible = expected
                }
            }
            let selected: Set<String> = next(2) == 0 ? ["work"] : ["work", "personal"]
            cache.hideUnselectedCalendars(selectedIDs: selected)
            visible = visible.compactMapValues { events -> [DayEvent]? in
                let filtered = events.filter { selected.contains($0.calendarIdentifier) }
                return filtered.isEmpty ? nil : filtered
            }
            let actual = cache.selectedCalendarEvents
            guard actual == visible else {
                XCTFail("Visible cache mismatch: seed \(initialSeed), first \(first), iteration \(iteration); actual \(actual), expected \(visible)")
                return
            }
            let coverage = days.map { cache.prepareFetchRange(first: $0, last: $0, refetch: false) == nil }
            let expectedCoverage = days.map { loaded.contains($0) }
            guard coverage == expectedCoverage else {
                XCTFail("Coverage mismatch: seed \(initialSeed), first \(first), iteration \(iteration); actual \(coverage), expected \(expectedCoverage)")
                return
            }
        }
    }

    private func makeEvent(calendarID: String, on date: CalendarDate) -> DayEvent {
        let dayStart = date.date(in: calendar)
        return DayEvent(
            id: "\(calendarID)-\(date.julian)",
            eventIdentifier: "e-\(calendarID)",
            calendarItemIdentifier: "ci-\(calendarID)",
            title: "Event",
            location: nil,
            notes: nil,
            url: nil,
            startDate: dayStart,
            endDate: dayStart.addingTimeInterval(3600),
            slotStartDate: dayStart,
            slotEndDate: dayStart.addingTimeInterval(3600),
            isEventAllDay: false,
            isSlotAllDay: false,
            joinURL: nil,
            calendarIdentifier: calendarID,
            calendarTitle: calendarID,
            calendarColorRed: 1,
            calendarColorGreen: 0,
            calendarColorBlue: 0,
            calendarColorAlpha: 1,
            isRecurring: false,
            allowsContentModifications: true,
            participationStatus: nil
        )
    }

    func testPrepareFetchRangeReturnsNilWhenAlreadyFetched() throws {
        var cache = EventFetchCache()
        let first = CalendarDate(year: 2026, monthIndex: 5, day: 1)
        let last = CalendarDate(year: 2026, monthIndex: 5, day: 7)

        let plan = cache.prepareFetchRange(first: first, last: last, refetch: false)
        XCTAssertNotNil(plan)
        cache.commitFetch([:], plan: try XCTUnwrap(plan), calendar: calendar)
        XCTAssertNil(cache.prepareFetchRange(first: first, last: last, refetch: false))
    }

    func testUncommittedFetchRangeRemainsEligibleForRetry() throws {
        let cache = EventFetchCache()
        let first = CalendarDate(year: 2026, monthIndex: 5, day: 1)
        let last = CalendarDate(year: 2026, monthIndex: 5, day: 7)

        XCTAssertNotNil(cache.prepareFetchRange(first: first, last: last, refetch: false))
        XCTAssertNotNil(cache.prepareFetchRange(first: first, last: last, refetch: false))
    }

    func testPartialPreviousEveningInNextDaysQueryCannotReplaceACompleteCachedDay() throws {
        let civil = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay")))
        let first = CalendarDate(year: 1987, monthIndex: 9, day: 24)
        let next = first.addingDays(1)
        let repeatedEvening = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:15:00Z"))
        XCTAssertGreaterThan(repeatedEvening, next.date(in: civil))
        XCTAssertEqual(CalendarDate(date: repeatedEvening, calendar: civil), first)
        let firstKey = civil.startOfDay(for: repeatedEvening)
        let ordinary = makeEvent(calendarID: "ordinary", on: first)
        let repeated = makeEvent(calendarID: "repeated", on: first)
        let tomorrow = makeEvent(calendarID: "tomorrow", on: next)

        var cache = EventFetchCache()
        let full = try XCTUnwrap(cache.prepareFetchRange(first: first, last: next, refetch: false))
        XCTAssertTrue(cache.commitFetch([firstKey: [ordinary, repeated], next.date(in: civil): [tomorrow]],
                                        plan: full, calendar: civil))
        XCTAssertTrue(cache.publishFetchedEvents(inside: [(first, first)]))
        let extensionPlan = try XCTUnwrap(cache.prepareFetchRange(first: first, last: next, refetch: false))
        XCTAssertEqual(extensionPlan.dayJulians, IndexSet(integer: next.julian))
        // Only the repeated part of the previous evening fell inside this predicate.
        XCTAssertTrue(cache.commitFetch([firstKey: [repeated], next.date(in: civil): [tomorrow]],
                                        plan: extensionPlan, calendar: civil))
        XCTAssertTrue(cache.publishFetchedEvents(inside: [(first, next)]))
        XCTAssertEqual(cache.selectedCalendarEvents[first], [ordinary, repeated])
        XCTAssertEqual(cache.selectedCalendarEvents[next], [tomorrow])

        let longPlan = try XCTUnwrap(cache.prepareFetchRange(first: first.addingDays(-365), last: next, refetch: true))
        let chunks = longPlan.queryChunks
        XCTAssertEqual(chunks.map(\.last), [first, next])
        let results = chunks.map { chunk in
            let rows = chunk.last == first ? [firstKey: [ordinary, repeated]]
                : [firstKey: [repeated], next.date(in: civil): [tomorrow]]
            return EventFetchCache.QueryResult(days: IndexSet(integersIn: chunk.first.julian...chunk.last.julian), events: rows)
        }
        for order in [results, Array(results.reversed())] {
            XCTAssertTrue(cache.commitFetch(chunks: order, plan: longPlan, calendar: civil))
            XCTAssertTrue(cache.publishFetchedEvents(inside: [(first, next)]))
            XCTAssertEqual(cache.selectedCalendarEvents[first], [ordinary, repeated])
            XCTAssertEqual(cache.selectedCalendarEvents[next], [tomorrow])
        }
    }

    func testPrepareRefetchKeepsLastSuccessfulSnapshotUntilCommit() throws {
        var cache = EventFetchCache()
        let first = CalendarDate(year: 2026, monthIndex: 5, day: 1)
        let last = CalendarDate(year: 2026, monthIndex: 5, day: 7)
        let dayStart = first.date(in: calendar)
        let oldEvent = makeEvent(calendarID: "old", on: first)

        let initialPlan = try XCTUnwrap(cache.prepareFetchRange(first: first, last: last, refetch: false))
        cache.commitFetch([dayStart: [oldEvent]], plan: initialPlan, calendar: calendar)

        let refetchPlan = try XCTUnwrap(cache.prepareFetchRange(first: first, last: last, refetch: true))
        XCTAssertEqual(cache.eventsForDate[first]?.map(\.calendarIdentifier), ["old"])

        cache.commitFetch([:], plan: refetchPlan, calendar: calendar)
        XCTAssertNil(cache.eventsForDate[first])
    }

    func testPrepareFetchRangeExtendsPartiallyFetchedRange() throws {
        var cache = EventFetchCache()
        let weekStart = CalendarDate(year: 2026, monthIndex: 5, day: 1)
        let weekMid = CalendarDate(year: 2026, monthIndex: 5, day: 3)
        let weekEnd = CalendarDate(year: 2026, monthIndex: 5, day: 7)

        let firstFetch = try XCTUnwrap(cache.prepareFetchRange(first: weekStart, last: weekMid, refetch: false))
        XCTAssertEqual(firstFetch.dayJulians, IndexSet(integersIn: weekStart.julian...weekMid.julian))
        cache.commitFetch([:], plan: firstFetch, calendar: calendar)

        let secondFetch = try XCTUnwrap(cache.prepareFetchRange(first: weekStart, last: weekEnd, refetch: false))
        XCTAssertEqual(secondFetch.dayJulians, IndexSet(integersIn: (weekMid.julian + 1)...weekEnd.julian))
    }

    func testWideningBothEndsReadsOnlyMissingWeeksAndPreservesCoveredEvents() throws {
        let first = CalendarDate(year: 2026, monthIndex: 5, day: 1)
        let last = first.addingDays(41)
        let earlier = first.addingDays(-7)
        let later = last.addingDays(7)
        let event = makeEvent(calendarID: "work", on: first)
        var cache = EventFetchCache()
        let initial = try XCTUnwrap(cache.prepareFetchRange(first: first, last: last, refetch: false))
        cache.commitFetch([first.date(in: calendar): [event]], plan: initial, calendar: calendar)
        XCTAssertTrue(cache.publishFetchedEvents(inside: [(first, last)]))

        let extensionPlan = try XCTUnwrap(cache.prepareFetchRange(first: earlier, last: later, refetch: false))
        XCTAssertEqual(extensionPlan.queryChunks.map { $0.first.julian...$0.last.julian },
                       [earlier.julian...(first.julian - 1), (last.julian + 1)...later.julian])
        cache.commitFetch([:], plan: extensionPlan, calendar: calendar)
        XCTAssertTrue(cache.publishFetchedEvents(inside: [(earlier, later)]))
        XCTAssertEqual(cache.selectedCalendarEvents[first], [event])

        cache.invalidate()
        let full = try XCTUnwrap(cache.prepareFetchRange(first: earlier, last: later, refetch: false))
        XCTAssertEqual(full.queryChunks.map { $0.first.julian...$0.last.julian }, [earlier.julian...later.julian])
        cache.commitFetch([:], plan: full, calendar: calendar)
        XCTAssertTrue(cache.publishFetchedEvents(inside: [(earlier, later)]))
        XCTAssertNil(cache.selectedCalendarEvents[first])
    }

    func testMergeEventsOverwritesExistingDates() throws {
        var cache = EventFetchCache()
        let date = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let dayStart = date.date(in: calendar)
        let oldEvent = makeEvent(calendarID: "old", on: date)
        let newEvent = makeEvent(calendarID: "new", on: date)

        let initialPlan = try XCTUnwrap(cache.prepareFetchRange(first: date, last: date, refetch: false))
        cache.commitFetch([dayStart: [oldEvent]], plan: initialPlan, calendar: calendar)
        let refetchPlan = try XCTUnwrap(cache.prepareFetchRange(first: date, last: date, refetch: true))
        cache.commitFetch([dayStart: [newEvent]], plan: refetchPlan, calendar: calendar)

        XCTAssertEqual(cache.eventsForDate[date]?.map(\.calendarIdentifier), ["new"])
    }

    func testRefetchPreservesCachedEventsOutsideRequestedRange() throws {
        var cache = EventFetchCache()
        let first = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let distant = CalendarDate(year: 2027, monthIndex: 5, day: 10)
        let initialPlan = try XCTUnwrap(cache.prepareFetchRange(first: first, last: distant, refetch: false))
        cache.commitFetch(
            [
                first.date(in: calendar): [makeEvent(calendarID: "first", on: first)],
                distant.date(in: calendar): [makeEvent(calendarID: "distant", on: distant)],
            ],
            plan: initialPlan,
            calendar: calendar
        )

        let refetchPlan = try XCTUnwrap(cache.prepareFetchRange(first: distant, last: distant, refetch: true))
        cache.commitFetch([:], plan: refetchPlan, calendar: calendar)

        XCTAssertNotNil(cache.eventsForDate[first])
        XCTAssertNil(cache.eventsForDate[distant])
    }

    func testRetainEventsKeepsPrimaryAndTodayRangesOnly() throws {
        var cache = EventFetchCache()
        let today = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let primary = CalendarDate(year: 2027, monthIndex: 5, day: 10)
        let stale = CalendarDate(year: 2025, monthIndex: 5, day: 10)
        let days = [stale, today.addingDays(-1), today, today.addingDays(1), today.addingDays(2),
                    primary.addingDays(-1), primary, primary.addingDays(1), primary.addingDays(2), primary.addingDays(3)]
        let events = Dictionary(uniqueKeysWithValues: days.map { day in
            (day.date(in: calendar), [makeEvent(calendarID: "work", on: day), makeEvent(calendarID: "personal", on: day)])
        })
        let plan = try XCTUnwrap(cache.prepareFetchRange(first: stale, last: primary.addingDays(3), refetch: false))
        cache.commitFetch(events, plan: plan, calendar: calendar)
        XCTAssertTrue(cache.publishFetchedEvents(
            inside: [(first: primary, last: primary.addingDays(2)), (first: today, last: today.addingDays(1))]
        ))

        let retained = Set([today, today.addingDays(1), primary, primary.addingDays(1), primary.addingDays(2)])
        XCTAssertEqual(Set(cache.eventsForDate.keys), retained)
        XCTAssertEqual(cache.fetchedDayJulians, IndexSet(retained.map(\.julian)))
        cache.hideUnselectedCalendars(selectedIDs: ["work"])
        XCTAssertEqual(cache.selectedCalendarEvents,
                       Dictionary(uniqueKeysWithValues: retained.map { ($0, [makeEvent(calendarID: "work", on: $0)]) }))
        for day in days {
            XCTAssertEqual(cache.prepareFetchRange(first: day, last: day, refetch: false) == nil,
                           retained.contains(day), "Fetched coverage must match retained days: \(day)")
        }
    }

    func testApplyCalendarFilterKeepsOnlySelectedCalendars() throws {
        var cache = EventFetchCache()
        let date = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let dayStart = date.date(in: calendar)
        let plan = try XCTUnwrap(cache.prepareFetchRange(first: date, last: date, refetch: false))
        cache.commitFetch([
            dayStart: [
                makeEvent(calendarID: "work", on: date),
                makeEvent(calendarID: "personal", on: date),
            ],
        ], plan: plan, calendar: calendar)

        XCTAssertTrue(cache.publishFetchedEvents(inside: [(date, date)]))
        cache.hideUnselectedCalendars(selectedIDs: ["work"])

        XCTAssertEqual(cache.selectedCalendarEvents[date]?.map(\.calendarIdentifier), ["work"])
    }

    func testSelectedCalendarEventsMapsDateKeysToCalendarDate() throws {
        var cache = EventFetchCache()
        let date = CalendarDate(year: 2026, monthIndex: 5, day: 15)
        let dayStart = date.date(in: calendar)
        let plan = try XCTUnwrap(cache.prepareFetchRange(first: date, last: date, refetch: false))
        cache.commitFetch(
            [dayStart: [makeEvent(calendarID: "work", on: date)]],
            plan: plan,
            calendar: calendar
        )
        XCTAssertTrue(cache.publishFetchedEvents(inside: [(date, date)]))
        cache.hideUnselectedCalendars(selectedIDs: ["work"])

        let result = cache.selectedCalendarEvents
        XCTAssertEqual(result.keys.sorted { $0.julian < $1.julian }, [date])
    }

    func testClearEventsAlsoClearsStaleFetchError() throws {
        var cache = EventFetchCache()
        cache.lastFetchError = .reported("stale")

        cache.clearEvents()

        XCTAssertNil(cache.lastFetchError)
    }

    func testInvalidationRejectsSuspendedFetchWithoutLosingDisplayedEvents() throws {
        var cache = EventFetchCache()
        let date = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let plan = try XCTUnwrap(cache.prepareFetchRange(first: date, last: date, refetch: false))
        let key = date.date(in: calendar)
        let row = makeEvent(calendarID: "work", on: date)
        cache.commitFetch([key: [row]], plan: plan, calendar: calendar)
        XCTAssertTrue(cache.publishFetchedEvents(inside: [(date, date)]))
        cache.invalidate()

        XCTAssertFalse(cache.commitFetch([:], plan: plan, calendar: calendar))
        XCTAssertEqual(cache.selectedCalendarEvents[date], [row])
        XCTAssertTrue(cache.eventsForDate.isEmpty)
        XCTAssertNotNil(cache.prepareFetchRange(first: date, last: date, refetch: false))
    }

    func testRevokedAccessCannotBeRepopulatedBySuspendedFetch() throws {
        var cache = EventFetchCache()
        let date = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let plan = try XCTUnwrap(cache.prepareFetchRange(first: date, last: date, refetch: false))
        cache.clearEvents()
        XCTAssertFalse(cache.commitFetch(
            [date.date(in: calendar): [makeEvent(calendarID: "work", on: date)]],
            plan: plan, calendar: calendar
        ))
        XCTAssertTrue(cache.eventsForDate.isEmpty)
    }

    func testFailedSecondRangeAfterSelectionChangeCannotPublishPartialOrHiddenEvents() throws {
        var cache = EventFetchCache()
        let today = CalendarDate(year: 2026, monthIndex: 0, day: 1)
        let primary = today.addingDays(100)
        let retained = [(today, today), (primary, primary)]
        let old = makeEvent(calendarID: "visible", on: primary)
        let hidden = makeEvent(calendarID: "hidden", on: primary)
        let initial = try XCTUnwrap(cache.prepareFetchRange(first: today, last: primary, refetch: false))
        XCTAssertTrue(cache.commitFetch([primary.date(in: calendar): [old, hidden]], plan: initial, calendar: calendar))
        XCTAssertTrue(cache.publishFetchedEvents(inside: retained))

        cache.invalidate()
        cache.hideUnselectedCalendars(selectedIDs: ["visible"])
        XCTAssertTrue(cache.eventsForDate.isEmpty, "An unavailable source must not keep hidden calendars' payloads alive")
        XCTAssertEqual(cache.selectedCalendarEvents[primary], [old])
        let partial = try XCTUnwrap(cache.prepareFetchRange(first: primary, last: primary, refetch: false))
        XCTAssertTrue(cache.commitFetch([:], plan: partial, calendar: calendar))
        cache.lastFetchError = .reported("synthetic unavailable source")
        XCTAssertFalse(cache.publishFetchedEvents(inside: retained))
        XCTAssertTrue(cache.fetchedDayJulians.isEmpty)
        XCTAssertEqual(cache.selectedCalendarEvents[primary], [old])

        let recovery = try XCTUnwrap(cache.prepareFetchRange(first: today, last: today, refetch: false))
        XCTAssertTrue(cache.commitFetch([:], plan: recovery, calendar: calendar))
        XCTAssertTrue(cache.publishFetchedEvents(inside: retained))
        XCTAssertEqual(cache.fetchedDayJulians, IndexSet([today.julian, primary.julian]))
        XCTAssertNil(cache.lastFetchError)
        XCTAssertTrue(cache.selectedCalendarEvents.isEmpty)
    }

    func testRetainingRangeDoesNotMarkUnfetchedDaysAsLoaded() throws {
        var cache = EventFetchCache()
        let first = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let last = first.addingDays(10)
        let plan = try XCTUnwrap(cache.prepareFetchRange(first: first, last: first, refetch: false))
        cache.commitFetch([:], plan: plan, calendar: calendar)
        XCTAssertFalse(cache.publishFetchedEvents(inside: [(first, last)]))
        XCTAssertTrue(cache.fetchedDayJulians.isEmpty)
        XCTAssertNil(cache.prepareFetchRange(first: first, last: first, refetch: false))
        let remaining = try XCTUnwrap(cache.prepareFetchRange(first: first, last: last, refetch: false))
        XCTAssertEqual(remaining.dayJulians, IndexSet(integersIn: (first.julian + 1)...last.julian))
    }

    func testInvalidRangesAreRejected() throws {
        let cache = EventFetchCache()
        let date = CalendarDate.minimumSupported
        for refetch in [false, true] {
            XCTAssertNil(cache.prepareFetchRange(first: date.addingDays(1), last: date, refetch: refetch))
            XCTAssertNil(cache.prepareFetchRange(first: date.addingDays(-1), last: date, refetch: refetch))
        }
    }
}
