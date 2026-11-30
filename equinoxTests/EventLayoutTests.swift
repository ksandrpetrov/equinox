import XCTest
@testable import EquinoxKit

private actor JoinResolutionRecorder {
    private(set) var urls: [URL] = []
    func record(_ url: URL) { urls.append(url) }
}

final class EventLayoutTests: XCTestCase {
    func testRowsAndIdentifiersSurviveBothVisitsToTheSameDate() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay")))
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:00:00Z"))
        let first = CalendarDate(year: 1987, monthIndex: 9, day: 24)
        let second = first.addingDays(1)
        // The clock went from 00:00:59 on the 25th to 23:01 on the 24th.
        let start = midnight.addingTimeInterval(-30)
        let end = midnight.addingTimeInterval(3630)
        let meeting = source(identifier: "meeting", start: start, end: end, notes: "https://zoom.us/j/123")
        let holiday = source(identifier: "holiday", start: midnight, end: second.addingDays(1).date(in: calendar), isAllDay: true)
        func fetch(_ lower: CalendarDate, _ upper: CalendarDate) async -> [Date: [DayEvent]] {
            await DayEventBuilder.buildDayEvents(from: [meeting, holiday], rangeStart: lower.date(in: calendar),
                                                  rangeEnd: EventFetchRange.queryEnd(after: upper, calendar: calendar),
                                                  calendar: calendar, resolveNativeJoinURL: { _ in nil })
        }
        let together = await fetch(first, second)
        var ids = Set<String>()
        for (day, expected) in [(first, [-30, 0, 60, 3600]), (second, [0, 60, 3600, 3630])] {
            let key = day.date(in: calendar)
            let rows = try XCTUnwrap(together[key])
            let times = rows.filter { $0.eventIdentifier == "meeting" }
            XCTAssertEqual(times.flatMap { [$0.slotStartDate, $0.slotEndDate] }, expected.map { midnight.addingTimeInterval(Double($0)) })
            XCTAssertTrue(times.allSatisfy { !$0.displaysAsAllDay })
            XCTAssertEqual(rows.filter { $0.isEventAllDay }.count, day == second ? 1 : 0)
            XCTAssertEqual(Set(times.map(\.id)).count, times.count)
            ids.formUnion(times.map(\.id))
            let separate = await fetch(day, day)
            XCTAssertEqual(separate[key], rows, "A narrower fetch must keep the complete rows and their identities")
        }
        XCTAssertEqual(ids.count, 4)
    }

    func testEventInsidePreviousEveningRepeatedAfterMidnightKeepsItsDayAndDuration() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay")))
        // At 00:01 on October 25, 1987 the clock returned to October 24 at 23:01.
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:15:00Z"))
        let end = start.addingTimeInterval(1800)
        let localDay = CalendarDate(year: 1987, monthIndex: 9, day: 24)
        let slots = layoutEventDaySlots(event: .init(startDate: start, endDate: end, isAllDay: false),
                                        rangeStart: start, rangeEnd: end, calendar: calendar)
        let rollback = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:01:00Z"))
        XCTAssertEqual(slots, [EventDaySlot(dayStart: localDay.date(in: calendar), segmentStart: rollback, startDate: start,
                                           endDate: end, displaysAsAllDay: false)])
    }

    func testPointEventBelongsToExactlyOneFetchRangeOnAMidnightDSTJump() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Havana")))
        let day = CalendarDate(year: 2026, monthIndex: 2, day: 8)
        let instant = day.date(in: calendar)
        XCTAssertEqual(calendar.component(.hour, from: instant), 1)
        let point = source(identifier: "point", start: instant, end: instant)
        let preceding = await DayEventBuilder.buildDayEvents(
            from: [point], rangeStart: day.addingDays(-1).date(in: calendar), rangeEnd: instant,
            calendar: calendar, resolveNativeJoinURL: { _ in nil }
        )
        XCTAssertTrue(preceding.isEmpty)
        let selected = await DayEventBuilder.buildDayEvents(
            from: [point], rangeStart: instant, rangeEnd: day.addingDays(1).date(in: calendar),
            calendar: calendar, resolveNativeJoinURL: { _ in nil }
        )
        let event = try XCTUnwrap(selected[instant]?.first)
        XCTAssertEqual(selected.values.flatMap { $0 }.count, 1)
        XCTAssertEqual(event.slotStartDate, instant)
        XCTAssertEqual(event.slotEndDate, instant)
        XCTAssertFalse(event.displaysAsAllDay)
    }

    func testReversedEventAndEmptyFetchWindowStayEmpty() {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let start = CalendarDate(year: 2026, monthIndex: 0, day: 1).date(in: calendar)
        let end = start.addingTimeInterval(3600)
        XCTAssertTrue(layoutEventDaySlots(event: .init(startDate: end, endDate: start, isAllDay: false),
                                          rangeStart: start, rangeEnd: end, calendar: calendar).isEmpty)
        XCTAssertTrue(layoutEventDaySlots(event: .init(startDate: start, endDate: start, isAllDay: false),
                                          rangeStart: start, rangeEnd: start, calendar: calendar).isEmpty)
    }

    func testSlotsRespectDayIntervalsAtEveryKnownTimeZoneTransition() throws {
        let formatter = ISO8601DateFormatter()
        let first = try XCTUnwrap(formatter.date(from: "2025-01-01T00:00:00Z"))
        let last = try XCTUnwrap(formatter.date(from: "2028-01-01T00:00:00Z"))
        var checked = 0
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            let zone = try XCTUnwrap(TimeZone(identifier: identifier))
            let calendar = Calendar.equinoxGregorian(timeZone: zone)
            var cursor = first
            while let transition = zone.nextDaylightSavingTimeTransition(after: cursor), transition < last {
                XCTAssertGreaterThan(transition, cursor, identifier)
                guard transition > cursor else { break }
                cursor = transition.addingTimeInterval(1)
                let lower = transition.addingTimeInterval(-36 * 3600)
                let upper = transition.addingTimeInterval(60 * 3600)
                let slots = layoutEventDaySlots(
                    event: EventLayoutInput(startDate: lower, endDate: upper, isAllDay: false),
                    rangeStart: lower, rangeEnd: upper, calendar: calendar
                )
                XCTAssertEqual(slots.first?.startDate, lower, identifier)
                XCTAssertEqual(slots.last?.endDate, upper, identifier)
                XCTAssertEqual(Set(slots.map(\.dayStart)).count, slots.count, identifier)
                XCTAssertEqual(slots.reduce(0) { $0 + $1.endDate.timeIntervalSince($1.startDate) },
                               upper.timeIntervalSince(lower), accuracy: 0.001, identifier)
                for (index, slot) in slots.enumerated() {
                    let interval = try XCTUnwrap(calendar.dateInterval(of: .day, for: slot.startDate))
                    XCTAssertEqual(slot.dayStart, interval.start, identifier)
                    XCTAssertLessThanOrEqual(slot.endDate, interval.end, identifier)
                    XCTAssertEqual(slot.displaysAsAllDay, slot.startDate == interval.start && slot.endDate == interval.end)
                    if index > 0 { XCTAssertEqual(slot.startDate, slots[index - 1].endDate, identifier) }
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 100, "The transition corpus must not silently become empty")
        let evidence = XCTAttachment(string: "Validated \(checked) transitions across all known time zones, 2025–2027")
        evidence.name = "time-zone-transition-corpus"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testDayEventBuilderKeepsEveryOccurrenceAndStableOrderAcrossDST() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Havana")))
        let day = CalendarDate(year: 2026, monthIndex: 2, day: 8)
        let first = day.date(in: calendar)
        let last = day.addingDays(3).date(in: calendar)
        let sources = [
            source(identifier: "series", start: first.addingTimeInterval(7200), end: first.addingTimeInterval(10800)),
            source(identifier: "all-day", start: day.addingDays(-1).date(in: calendar), end: last, isAllDay: true),
            source(identifier: "series", start: first.addingTimeInterval(3600), end: first.addingTimeInterval(5400)),
        ]
        let built = await DayEventBuilder.buildDayEvents(
            from: sources, rangeStart: first, rangeEnd: last, calendar: calendar, resolveNativeJoinURL: { _ in nil }
        )
        let reversed = await DayEventBuilder.buildDayEvents(
            from: sources.reversed(), rangeStart: first, rangeEnd: last, calendar: calendar, resolveNativeJoinURL: { _ in nil }
        )
        XCTAssertEqual(built, reversed, "EventKit result order must not affect presentation")
        XCTAssertEqual(built.count, 3)
        XCTAssertEqual(built.values.flatMap { $0 }.count, 5)
        XCTAssertEqual(Set(built.values.flatMap { $0 }.map(\.id)).count, 5)
        let firstDay = try XCTUnwrap(built[first])
        XCTAssertEqual(firstDay.map(\.eventIdentifier), ["all-day", "series", "series"])
        guard firstDay.count == 3 else { return }
        XCTAssertLessThan(firstDay[1].startDate, firstDay[2].startDate)
        XCTAssertEqual(firstDay[0].startDate, day.addingDays(-1).date(in: calendar))
        XCTAssertEqual(firstDay[0].slotStartDate, first)
        XCTAssertEqual(firstDay[0].slotEndDate, day.addingDays(1).date(in: calendar))
    }

    func testDayEventBuilderResolvesRepeatedJoinURLOnceAndIgnoresClippedEvents() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "UTC")))
        let first = CalendarDate(year: 2026, monthIndex: 9, day: 2).date(in: calendar)
        let web = try XCTUnwrap(URL(string: "https://zoom.us/j/123?pwd=a%2Bb"))
        let native = try XCTUnwrap(URL(string: "zoommtg://zoom.us/join?confno=123&pwd=a%2Bb"))
        let recorder = JoinResolutionRecorder()
        let notes = "Keep this paragraph.\n\(web.absoluteString)"
        var sources = (0..<3).map { index in
            source(identifier: "event-\(index)", start: first.addingTimeInterval(Double(index) * 3600),
                   end: first.addingTimeInterval(Double(index + 1) * 3600), notes: notes)
        }
        sources.append(source(identifier: "outside", start: first.addingTimeInterval(-7200),
                              end: first, notes: "https://zoom.us/j/999"))
        let built = await DayEventBuilder.buildDayEvents(
            from: sources, rangeStart: first, rangeEnd: first.addingTimeInterval(86400), calendar: calendar,
            resolveNativeJoinURL: { url in await recorder.record(url); return native }
        )
        let resolved = await recorder.urls
        XCTAssertEqual(resolved, [web])
        let events = try XCTUnwrap(built[first])
        XCTAssertEqual(events.count, 3)
        XCTAssertTrue(events.allSatisfy { $0.joinURL == native && $0.notes == notes })
        XCTAssertTrue(events.allSatisfy { $0.calendarIdentifier == "work" && $0.calendarColorRed == 0.2 })
    }

    private func source(
        identifier: String, start: Date, end: Date, isAllDay: Bool = false, notes: String? = nil
    ) -> DayEventSource {
        DayEventSource(
            fields: EventKitEventFields(
                eventIdentifier: identifier, calendarItemIdentifier: identifier, title: "QA \(identifier)",
                location: nil, notes: notes, url: nil,
                startDate: start, endDate: end, isAllDay: isAllDay,
                calendarIdentifier: "work", calendarTitle: "Work", isRecurring: identifier == "series",
                allowsContentModifications: true, participationRawValue: nil
            ),
            calendarColorRed: 0.2, calendarColorGreen: 0.5, calendarColorBlue: 0.8, calendarColorAlpha: 1
        )
    }

    func testAllDayDisplayEndAcceptsInclusiveAndExclusiveEventKitDates() throws {
        for zone in ["UTC", "America/Los_Angeles", "Europe/Moscow"] {
            let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
            for days in [1, 3] {
                let exclusiveEnd = try XCTUnwrap(calendar.date(byAdding: .day, value: days, to: start))
                let expected = try XCTUnwrap(calendar.date(byAdding: .day, value: days - 1, to: start))
                for end in [exclusiveEnd, exclusiveEnd.addingTimeInterval(-1)] {
                    XCTAssertEqual(inclusiveAllDayEnd(start: start, end: end, calendar: calendar), expected)
                }
            }
            XCTAssertEqual(inclusiveAllDayEnd(start: start, end: start, calendar: calendar), start)
        }
    }

    private let calendar = Calendar(identifier: .gregorian)

    func testSlotsPartitionClippedEventsAcrossTimeZoneTransitions() throws {
        let transitions = [
            ("America/Los_Angeles", 2026, 3, 8),
            ("America/Los_Angeles", 2026, 11, 1),
            ("Australia/Lord_Howe", 2026, 4, 5),
            ("Australia/Lord_Howe", 2026, 10, 4),
            ("Pacific/Apia", 2011, 12, 29),
            ("Europe/Moscow", 2026, 9, 12),
        ]
        for (zone, year, month, day) in transitions {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day)))
            let rangeStart = anchor.addingTimeInterval(-12 * 3600)
            let rangeEnd = anchor.addingTimeInterval(60 * 3600)
            for offset in [-36, -12, 0, 1, 12, 23, 24, 48, 60, 72] {
                for duration in [0, 1, 12, 24, 25, 49, 96] {
                    let start = anchor.addingTimeInterval(Double(offset * 3600))
                    let end = start.addingTimeInterval(Double(duration * 3600))
                    let slots = layoutEventDaySlots(
                        event: EventLayoutInput(startDate: start, endDate: end, isAllDay: false),
                        rangeStart: rangeStart, rangeEnd: rangeEnd, calendar: calendar
                    )
                    if duration == 0 {
                        let expected = (rangeStart..<rangeEnd).contains(start)
                            ? [EventDaySlot(dayStart: calendar.startOfDay(for: start), segmentStart: calendar.startOfDay(for: start),
                                            startDate: start, endDate: start, displaysAsAllDay: false)]
                            : []
                        XCTAssertEqual(slots, expected, "\(zone): point at offset \(offset)")
                        continue
                    }
                    let expectedStart = max(start, rangeStart)
                    let expectedEnd = min(end, rangeEnd)
                    if expectedStart >= expectedEnd {
                        XCTAssertTrue(slots.isEmpty, "\(zone): \(offset), \(duration)")
                        continue
                    }
                    XCTAssertEqual(slots.first?.startDate, expectedStart)
                    XCTAssertEqual(slots.last?.endDate, expectedEnd)
                    XCTAssertEqual(Set(slots.map(\.dayStart)).count, slots.count)
                    XCTAssertEqual(slots.reduce(0) { $0 + $1.endDate.timeIntervalSince($1.startDate) },
                                   expectedEnd.timeIntervalSince(expectedStart), accuracy: 0.001)
                    for (index, slot) in slots.enumerated() {
                        XCTAssertLessThan(slot.startDate, slot.endDate)
                        XCTAssertEqual(calendar.startOfDay(for: slot.startDate), slot.dayStart)
                        if index > 0 { XCTAssertEqual(slots[index - 1].endDate, slot.startDate) }
                    }
                }
            }
        }
    }

    func testSingleDayEventProducesOneSlot() {
        var components = DateComponents()
        components.year = 2024
        components.month = 6
        components.day = 10
        components.hour = 10
        let start = calendar.date(from: components)!
        let end = calendar.date(byAdding: .hour, value: 1, to: start)!

        let slots = layoutEventDaySlots(
            event: EventLayoutInput(startDate: start, endDate: end, isAllDay: false),
            rangeStart: calendar.startOfDay(for: start),
            rangeEnd: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start))!,
            calendar: calendar
        )

        XCTAssertEqual(slots.count, 1)
        guard slots.count == 1 else { return }
        XCTAssertFalse(slots[0].displaysAsAllDay)
        XCTAssertEqual(slots[0].startDate, start)
        XCTAssertEqual(slots[0].endDate, end)
    }

    func testAllDayEventsAndFullDaySlotsSortBeforePartialSlots() {
        let start = Date(timeIntervalSince1970: 100)
        // Reverse both text and start-time order so neither can accidentally
        // satisfy the event/slot priority contract.
        let ordered = [
            sortKey(isEventAllDay: true, isSlotAllDay: true, calendarTitle: "Zulu",
                    startDate: start.addingTimeInterval(200), id: "all-day-event"),
            sortKey(isSlotAllDay: true, calendarTitle: "Middle",
                    startDate: start.addingTimeInterval(100), id: "full-day-slot"),
            sortKey(calendarTitle: "Alpha", startDate: start, id: "partial-slot"),
        ]
        for (index, earlier) in ordered.enumerated() {
            XCTAssertFalse(precedesInDisplayOrder(earlier, earlier), earlier.stableIdentifier)
            for later in ordered.dropFirst(index + 1) {
                let context = "\(earlier.stableIdentifier) before \(later.stableIdentifier)"
                XCTAssertTrue(precedesInDisplayOrder(earlier, later), context)
                XCTAssertFalse(precedesInDisplayOrder(later, earlier), context)
            }
        }
    }

    func testTimedEventsSortByStartDate() {
        let earlier = sortKey(isEventAllDay: false, isSlotAllDay: false, calendarTitle: "A", startDate: Date(timeIntervalSince1970: 100))
        let later = sortKey(isEventAllDay: false, isSlotAllDay: false, calendarTitle: "A", startDate: Date(timeIntervalSince1970: 200))
        XCTAssertTrue(precedesInDisplayOrder(earlier, later))
    }

    func testSimultaneousTimedEventsSortByCalendarTitle() {
        let start = Date(timeIntervalSince1970: 100)
        let alpha = sortKey(isEventAllDay: false, isSlotAllDay: false, calendarTitle: "Alpha", startDate: start)
        let beta = sortKey(isEventAllDay: false, isSlotAllDay: false, calendarTitle: "Beta", startDate: start)
        XCTAssertTrue(precedesInDisplayOrder(alpha, beta))
        XCTAssertFalse(precedesInDisplayOrder(beta, alpha))
    }

    func testSimultaneousEventsPreserveFoundationOrderForDifferentUnicodeSpellings() {
        let composed = "Événement"
        let decomposed = "E\u{301}vénement"
        let start = Date(timeIntervalSince1970: 100)
        let first = sortKey(calendarTitle: "Work", startDate: start, title: composed, id: "a")
        let second = sortKey(calendarTitle: "Work", startDate: start, title: decomposed, id: "z")
        let collation = composed.localizedStandardCompare(decomposed)
        // When the platform collates them equally, the stable identifier breaks the tie.
        XCTAssertEqual(precedesInDisplayOrder(first, second), collation != .orderedDescending)
        XCTAssertEqual(precedesInDisplayOrder(second, first), collation == .orderedDescending)
    }

    func testSimultaneousEventsInSameCalendarSortByTitleThenIdentifier() {
        let start = Date(timeIntervalSince1970: 100)
        let alpha = sortKey(calendarTitle: "Work", startDate: start, title: "Alpha", id: "z")
        let beta = sortKey(calendarTitle: "Work", startDate: start, title: "Beta", id: "a")
        let firstCopy = sortKey(calendarTitle: "Work", startDate: start, title: "Alpha", id: "a")

        XCTAssertTrue(precedesInDisplayOrder(alpha, beta))
        XCTAssertTrue(precedesInDisplayOrder(firstCopy, alpha))
        XCTAssertFalse(precedesInDisplayOrder(alpha, firstCopy))
    }

    func testMultiDayEventProducesMultipleSlots() {
        var startComponents = DateComponents()
        startComponents.year = 2024
        startComponents.month = 6
        startComponents.day = 10
        startComponents.hour = 22
        let start = calendar.date(from: startComponents)!

        var endComponents = DateComponents()
        endComponents.year = 2024
        endComponents.month = 6
        endComponents.day = 12
        endComponents.hour = 8
        let end = calendar.date(from: endComponents)!

        let rangeStart = calendar.startOfDay(for: start)
        let rangeEnd = calendar.date(byAdding: .day, value: 5, to: rangeStart)!

        let slots = layoutEventDaySlots(
            event: EventLayoutInput(startDate: start, endDate: end, isAllDay: false),
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            calendar: calendar
        )

        let june11 = calendar.date(byAdding: .day, value: 1, to: rangeStart)!
        let june12 = calendar.date(byAdding: .day, value: 2, to: rangeStart)!

        XCTAssertEqual(slots.count, 3)
        XCTAssertEqual(slots.map(\.displaysAsAllDay), [false, true, false])
        XCTAssertEqual(slots.map(\.startDate), [start, june11, june12])
        XCTAssertEqual(slots.map(\.endDate), [june11, june12, end])
    }

    func testTimedEventCoveringExactCivilDayDisplaysAsAllDaySlot() {
        var components = DateComponents()
        components.year = 2024
        components.month = 6
        components.day = 10
        let start = calendar.date(from: components)!
        let end = calendar.date(byAdding: .day, value: 1, to: start)!

        let slots = layoutEventDaySlots(
            event: EventLayoutInput(startDate: start, endDate: end, isAllDay: false),
            rangeStart: start,
            rangeEnd: end,
            calendar: calendar
        )

        XCTAssertEqual(slots.count, 1)
        guard slots.count == 1 else { return }
        XCTAssertTrue(slots[0].displaysAsAllDay)
        XCTAssertEqual(slots[0].startDate, start)
        XCTAssertEqual(slots[0].endDate, end)
    }

    func testTimedEventCoveringDSTCivilDayDisplaysAsAllDaySlot() {
        var dstCalendar = Calendar(identifier: .gregorian)
        dstCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let start = dstCalendar.date(from: DateComponents(year: 2024, month: 3, day: 10))!
        let end = dstCalendar.date(byAdding: .day, value: 1, to: start)!

        let slots = layoutEventDaySlots(
            event: EventLayoutInput(startDate: start, endDate: end, isAllDay: false),
            rangeStart: start,
            rangeEnd: end,
            calendar: dstCalendar
        )

        XCTAssertEqual(end.timeIntervalSince(start), 23 * 60 * 60)
        XCTAssertEqual(slots.count, 1)
        guard slots.count == 1 else { return }
        XCTAssertTrue(slots[0].displaysAsAllDay)
        XCTAssertEqual(slots[0].startDate, start)
        XCTAssertEqual(slots[0].endDate, end)
    }

    private func sortKey(
        isEventAllDay: Bool = false,
        isSlotAllDay: Bool = false,
        calendarTitle: String,
        startDate: Date,
        title: String = "Event",
        id: String = "id"
    ) -> EventSortKey {
        EventSortKey(
            isEventAllDay: isEventAllDay,
            isSlotAllDay: isSlotAllDay,
            calendarTitle: calendarTitle,
            startDate: startDate,
            title: title,
            stableIdentifier: id
        )
    }
}
