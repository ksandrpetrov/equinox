import EventKit
import XCTest
@testable import EquinoxKit

final class EventKitCalendarMappingTests: XCTestCase {
    @MainActor
    func testOneDayQueryIncludesAReturnedEveningAndPublishesOnlyItsOwnRows() async throws {
        let civil = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay")))
        let day = CalendarDate(year: 1987, monthIndex: 9, day: 24)
        let store = EKEventStore()
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "Fixture"
        let iso = ISO8601DateFormatter()
        let events = try [("Ordinary", "1987-10-24T18:00:00Z"), ("Next date", "1987-10-25T03:00:15Z"),
                          ("Returned evening", "1987-10-25T03:15:00Z"), ("Outside", "1987-10-25T04:15:00Z")].map { title, time in
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.title = title
            event.startDate = try XCTUnwrap(iso.date(from: time))
            event.endDate = event.startDate.addingTimeInterval(15)
            return event
        }
        let start = day.date(in: civil)
        let end = EventFetchRange.queryEnd(after: day, calendar: civil)
        // EventKit's predicate is a continuous interval of instants.
        let matches = events.filter { $0.startDate < end && $0.endDate > start }
        let rows = await DayEventBuilder.buildDayEvents(from: DayEventSource.extract(from: matches), rangeStart: start,
                                                        rangeEnd: end, calendar: civil, resolveNativeJoinURL: { _ in nil })
        XCTAssertEqual(rows[day.addingDays(1).date(in: civil)]?.map(\.title), ["Next date"])
        var cache = EventFetchCache()
        let plan = try XCTUnwrap(cache.prepareFetchRange(first: day, last: day, refetch: false))
        XCTAssertTrue(cache.commitFetch(chunks: [.init(days: plan.dayJulians, events: rows)], plan: plan, calendar: civil))
        XCTAssertTrue(cache.publishFetchedEvents(inside: [(day, day)]))
        XCTAssertEqual(cache.selectedCalendarEvents[day]?.map(\.title), ["Ordinary", "Returned evening"])
        XCTAssertNil(cache.selectedCalendarEvents[day.addingDays(1)])
    }

    @MainActor
    func testBatchExtractionKeepsCalendarAndNotesPerEventAndReadsEditsOnTheNextFetch() async throws {
        let civil = Calendar.equinoxGregorian(timeZone: .gmt)
        let day = CalendarDate(year: 2026, monthIndex: 5, day: 10).date(in: civil)
        let store = EKEventStore()
        let first = EKCalendar(for: .event, eventStore: store)
        let second = EKCalendar(for: .event, eventStore: store)
        first.title = "Work"
        second.title = "Work"
        first.cgColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        second.cgColor = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        let meeting = try XCTUnwrap(URL(string: "https://meet.google.com/abc-defg-hij"))
        let notes: [String?] = [nil, "", "Join \(meeting.absoluteString)"]
        let events = notes.enumerated().map { index, note in
            let event = EKEvent(eventStore: store)
            event.calendar = index == 1 ? second : first
            event.title = "Fixture \(index)"
            event.startDate = day.addingTimeInterval(Double(index * 3600))
            event.endDate = event.startDate.addingTimeInterval(300)
            event.notes = note
            return event
        }
        let missingDates = EKEvent(eventStore: store)
        missingDates.calendar = first
        let sources = DayEventSource.extract(from: events + [missingDates])
        XCTAssertEqual(sources.map(\.fields.calendarIdentifier), [first, second, first].map(\.calendarIdentifier))
        XCTAssertEqual(sources.map(\.calendarColorRed), [1, 0, 1])
        XCTAssertEqual(sources.map(\.fields.notes), events.map(\.notes))
        let mapped = await DayEventBuilder.buildDayEvents(
            from: sources, rangeStart: day, rangeEnd: day.addingTimeInterval(86400),
            calendar: civil, resolveNativeJoinURL: { _ in nil }
        )
        let rows = try XCTUnwrap(mapped[day])
        XCTAssertEqual(rows.map(\.notes), events.map(\.notes))
        XCTAssertEqual(rows.map(\.sourceJoinURL), [nil, nil, meeting])

        first.title = "Renamed"
        first.cgColor = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        let next = DayEventSource.extract(from: events)
        XCTAssertEqual(next.map(\.fields.calendarTitle), ["Renamed", "Work", "Renamed"])
        XCTAssertEqual(next.map(\.calendarColorGreen), [1, 0, 1])
        XCTAssertEqual(sources.map(\.fields.calendarTitle), ["Work", "Work", "Work"])
    }

    @MainActor
    func testUnsavedCalendarMapsItsIdentityAndDisplayColorWithoutSourceLookup() {
        let store = EKEventStore()
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "Fixture"
        calendar.cgColor = CGColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)
        let item = SelectableCalendar.from(calendar)
        XCTAssertEqual(item.id, calendar.calendarIdentifier)
        XCTAssertEqual(item.title, "Fixture")
        XCTAssertEqual(item.sourceTitle, "")
        XCTAssertEqual(item.sourceIdentifier, "")
        XCTAssertEqual(item.colorRed, 1, accuracy: 0.01)
        XCTAssertEqual(item.colorGreen, 0.5, accuracy: 0.01)
        XCTAssertEqual(item.colorBlue, 0, accuracy: 0.01)
        XCTAssertEqual(item.allowsContentModifications, calendar.allowsContentModifications)
    }

    @MainActor
    func testCalendarMapsProfiledGrayToSRGBAndPreservesLegacyGrayLevels() throws {
        let store = EKEventStore()
        let calendar = EKCalendar(for: .event, eventStore: store)
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let spaces = try [CGColorSpace.linearGray, CGColorSpace.extendedLinearGray].map { try XCTUnwrap(CGColorSpace(name: $0)) }
        let genericGray = try XCTUnwrap(CGColor(gray: 0.25, alpha: 0.4).colorSpace)
        for space in spaces + [genericGray, CGColorSpaceCreateDeviceGray()] {
            calendar.cgColor = try XCTUnwrap(CGColor(colorSpace: space, components: [0.25, 0.4]))
            let returned = try XCTUnwrap(calendar.cgColor)
            let converted = try XCTUnwrap(returned.converted(to: srgb, intent: .defaultIntent, options: nil)?.components)
            let isLinear = space.name == CGColorSpace.linearGray || space.name == CGColorSpace.extendedLinearGray
            let expected = isLinear ? converted[0] : 0.25
            if isLinear { XCTAssertGreaterThan(expected, 0.5) }
            let item = SelectableCalendar.from(calendar)
            XCTAssertEqual(item.colorRed, expected, accuracy: 0.001)
            XCTAssertEqual(item.colorGreen, expected, accuracy: 0.001)
            XCTAssertEqual(item.colorBlue, expected, accuracy: 0.001)
            XCTAssertEqual(item.colorAlpha, 0.4, accuracy: 0.001)
        }
    }

    func testCanceledStatusIsExcludedButTentativeAndConfirmedMeetingsRemainActive() {
        XCTAssertFalse(EventKitEventFields.isActive(status: .canceled))
        for status: EKEventStatus in [.none, .tentative, .confirmed] {
            XCTAssertTrue(EventKitEventFields.isActive(status: status))
        }
    }

    func testBatchExtractionDropsACanceledEventWithOtherwiseDisplayableFields() throws {
        final class CanceledEvent: EKEvent {
            override var status: EKEventStatus { .canceled }
        }
        let store = EKEventStore()
        let calendar = EKCalendar(for: .event, eventStore: store)
        // Swift imports the public Objective-C factory as a concrete EKEvent initializer.
        let canceled = try XCTUnwrap(CanceledEvent.perform(#selector(EKEvent.init(eventStore:)), with: store)?
            .takeUnretainedValue() as? CanceledEvent)
        let active = EKEvent(eventStore: store)
        let start = Date(timeIntervalSince1970: 1_789_214_400)
        for (event, title) in [(canceled as EKEvent, "Canceled"), (active, "Active")] {
            event.calendar = calendar
            event.title = title
            event.startDate = start
            event.endDate = start.addingTimeInterval(3600)
        }
        XCTAssertNotNil(EventKitEventFields.extract(from: canceled, calendar: SelectableCalendar.from(calendar)))
        XCTAssertEqual(DayEventSource.extract(from: [canceled, active]).map(\.fields.title), ["Active"])
    }

    func testMovedRepeatsShareAStartButKeepTheirOriginalIdentityAndWebJoinFallback() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let start = CalendarDate(year: 2026, monthIndex: 4, day: 5).date(in: calendar)
        let web = try XCTUnwrap(URL(string: "https://zoom.us/j/123"))
        let native = try XCTUnwrap(URL(string: "zoommtg://zoom.us/join?confno=123"))
        func source(start: Date, occurrence: Date?) -> DayEventSource {
            DayEventSource(fields: EventKitEventFields(
                eventIdentifier: "series", calendarItemIdentifier: "item", title: "Repeat",
                location: nil, notes: nil, url: web,
                startDate: start, endDate: start.addingTimeInterval(600), isAllDay: false,
                calendarIdentifier: "work", calendarTitle: "Work", isRecurring: true,
                allowsContentModifications: true, participationRawValue: nil, originalOccurrenceDate: occurrence
            ), calendarColorRed: 1, calendarColorGreen: 1, calendarColorBlue: 1, calendarColorAlpha: 1)
        }
        let previousDay = start.addingTimeInterval(-86400)
        let movedStart = start.addingTimeInterval(3600)
        let slots = await DayEventBuilder.buildDayEvents(
            from: [source(start: start, occurrence: start), source(start: start, occurrence: previousDay),
                   source(start: start, occurrence: nil)],
            rangeStart: start, rangeEnd: start.addingTimeInterval(86400), calendar: calendar,
            resolveNativeJoinURL: { _ in native }
        )
        let events = try XCTUnwrap(slots[start])
        XCTAssertEqual(events.count, 3)
        let moved = try XCTUnwrap(events.first { $0.originalOccurrenceDate == previousDay })
        let regular = try XCTUnwrap(events.first { $0.originalOccurrenceDate == start })
        XCTAssertNotEqual(moved.id, regular.id)
        XCTAssertFalse(moved.representsSameOccurrence(as: regular))
        XCTAssertEqual(moved.deletionTarget, EventDeletionTarget(identifier: "series", calendarIdentifier: "work",
                                                                 startDate: start, occurrenceDate: previousDay))
        XCTAssertNotEqual(moved.deletionTarget, regular.deletionTarget)
        let incomplete = try XCTUnwrap(events.first { $0.originalOccurrenceDate == nil })
        XCTAssertNotEqual(incomplete.id, regular.id)
        XCTAssertNil(incomplete.deletionTarget, "A repeat missing its original date cannot identify a deletion")
        XCTAssertFalse(incomplete.representsSameOccurrence(as: regular))
        XCTAssertEqual(moved.sourceJoinURL, web)
        XCTAssertEqual(moved.joinURL, native)

        let updated = await DayEventBuilder.buildDayEvents(
            from: [source(start: movedStart, occurrence: previousDay)],
            rangeStart: start, rangeEnd: start.addingTimeInterval(86400), calendar: calendar,
            resolveNativeJoinURL: { _ in nil }
        )
        let movedAgain = try XCTUnwrap(updated[start]?.first)
        XCTAssertTrue(movedAgain.representsSameOccurrence(as: moved))
        XCTAssertNotEqual(movedAgain.deletionTarget, moved.deletionTarget, "An old confirmation cannot remove a rescheduled event")
        XCTAssertEqual(movedAgain.joinURL, web)
    }
}
