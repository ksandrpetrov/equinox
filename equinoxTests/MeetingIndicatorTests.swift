import XCTest
@testable import EquinoxKit

final class MeetingIndicatorTests: XCTestCase {
    func testLookaheadVisitsBothCalendarDatesDuringAMidnightRollback() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay")))
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:00:00Z"))
        let day = CalendarDate(year: 1987, monthIndex: 9, day: 24)
        let join = try XCTUnwrap(URL(string: "https://zoom.us/j/123"))
        let evening = sampleEvent(start: midnight.addingTimeInterval(900), end: midnight.addingTimeInterval(1200), joinURL: join)
        let earlyMorning = sampleEvent(start: midnight, end: midnight.addingTimeInterval(60), joinURL: join)
        let now = midnight.addingTimeInterval(30)
        XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: [day: [evening]], now: now, calendar: calendar))
        XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: [day.addingDays(1): [earlyMorning]],
                                                   now: midnight.addingTimeInterval(-300), calendar: calendar))
        let monitor = EventFetchRange.meetingMonitorDays(now: now, calendar: calendar)
        XCTAssertEqual(monitor.first, day)
        XCTAssertEqual(monitor.last, day.addingDays(1))
        let before = midnight.addingTimeInterval(-300)
        XCTAssertNil(MeetingIndicator.nextRefreshBeforeMidnight(eventsByDate: [day: [evening]], now: before, calendar: calendar))
        XCTAssertFalse(MeetingIndicator.isJoinActionUrgent(evening, now: evening.startDate.addingTimeInterval(90),
                                                           calendar: calendar, lookaheadMinutes: -1))
    }

    func testShowsIndicatorForJoinURLWithinWindow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let event = sampleEvent(
            start: now.addingTimeInterval(10 * 60),
            end: now.addingTimeInterval(40 * 60),
            joinURL: URL(string: "https://zoom.us/j/123")
        )
        let eventsByDate = [CalendarDate(date: now, calendar: calendar): [event]]

        XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(
            eventsByDate: eventsByDate,
            now: now,
            calendar: calendar
        ))
    }

    func testHidesIndicatorWithoutJoinURL() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let event = sampleEvent(
            start: now.addingTimeInterval(10 * 60),
            end: now.addingTimeInterval(40 * 60),
            joinURL: nil
        )
        let eventsByDate = [CalendarDate(date: now, calendar: calendar): [event]]

        XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(
            eventsByDate: eventsByDate,
            now: now,
            calendar: calendar
        ))
    }

    func testHidesIndicatorForAllDayEvents() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let event = sampleEvent(
            start: now.addingTimeInterval(10 * 60),
            end: now.addingTimeInterval(40 * 60),
            joinURL: URL(string: "https://zoom.us/j/123"),
            isEventAllDay: true
        )
        let eventsByDate = [CalendarDate(date: now, calendar: calendar): [event]]

        XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(
            eventsByDate: eventsByDate,
            now: now,
            calendar: calendar
        ))
    }

    func testHidesIndicatorForDeclinedMeeting() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let event = sampleEvent(
            start: now.addingTimeInterval(10 * 60),
            end: now.addingTimeInterval(40 * 60),
            joinURL: URL(string: "https://zoom.us/j/123"),
            participationStatus: .declined
        )

        XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(
            eventsByDate: [CalendarDate(date: now, calendar: calendar): [event]],
            now: now,
            calendar: calendar
        ))
    }

    func testHidesIndicatorWhenMeetingStartsAfterLookaheadWindow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let event = sampleEvent(
            start: now.addingTimeInterval(45 * 60),
            end: now.addingTimeInterval(75 * 60),
            joinURL: URL(string: "https://zoom.us/j/123")
        )
        let eventsByDate = [CalendarDate(date: now, calendar: calendar): [event]]

        XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(
            eventsByDate: eventsByDate,
            now: now,
            calendar: calendar,
            lookaheadMinutes: 30
        ))
    }

    func testHidesIndicatorWhenMeetingAlreadyEnded() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let event = sampleEvent(
            start: now.addingTimeInterval(-60 * 60),
            end: now.addingTimeInterval(-5 * 60),
            joinURL: URL(string: "https://zoom.us/j/123")
        )
        let eventsByDate = [CalendarDate(date: now, calendar: calendar): [event]]

        XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(
            eventsByDate: eventsByDate,
            now: now,
            calendar: calendar
        ))
    }

    func testShowsIndicatorForInProgressMeeting() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let event = sampleEvent(
            start: now.addingTimeInterval(-10 * 60),
            end: now.addingTimeInterval(20 * 60),
            joinURL: URL(string: "https://zoom.us/j/123")
        )
        let eventsByDate = [CalendarDate(date: now, calendar: calendar): [event]]

        XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(
            eventsByDate: eventsByDate,
            now: now,
            calendar: calendar
        ))
    }

    func testLookaheadIncludesNextLocalDayAtTheDeadline() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let tomorrow = CalendarDate(year: 2026, monthIndex: 10, day: 1)
        let midnight = tomorrow.date(in: calendar)
        let now = midnight.addingTimeInterval(-15 * 60)
        let event = sampleEvent(start: midnight.addingTimeInterval(15 * 60),
                                end: midnight.addingTimeInterval(45 * 60),
                                joinURL: URL(string: "https://zoom.us/j/123"))
        XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: [tomorrow: [event]], now: now, calendar: calendar))
        XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: [tomorrow: [event]],
                                                  now: now.addingTimeInterval(-1), calendar: calendar))
    }

    func testPartialSlotsFromOtherDaysCannotMarkAFullDaySlotAsUrgent() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let today = CalendarDate(year: 2026, monthIndex: 10, day: 1)
        let yesterday = today.addingDays(-1)
        let tomorrow = today.addingDays(1)
        let start = yesterday.date(in: calendar).addingTimeInterval(17 * 3600)
        let end = tomorrow.date(in: calendar).addingTimeInterval(9 * 3600)
        let joinURL = try XCTUnwrap(URL(string: "https://zoom.us/j/123"))
        let slots = layoutEventDaySlots(event: EventLayoutInput(startDate: start, endDate: end, isAllDay: false),
                                        rangeStart: start, rangeEnd: end, calendar: calendar)
        let byDay = Dictionary(uniqueKeysWithValues: slots.map { slot in
            (CalendarDate(date: slot.dayStart, calendar: calendar), [sampleEvent(
                start: start, end: end, joinURL: joinURL, slot: slot
            )])
        })

        XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: byDay, now: start, calendar: calendar))
        XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: byDay,
                                                  now: today.date(in: calendar).addingTimeInterval(12 * 3600),
                                                  calendar: calendar))
        XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: byDay,
                                                 now: tomorrow.date(in: calendar), calendar: calendar))
    }

    func testJoinUrgencyUsesSameEligibilityAsIndicator() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let urgent = sampleEvent(
            start: now.addingTimeInterval(30 * 60),
            end: now.addingTimeInterval(60 * 60),
            joinURL: URL(string: "https://zoom.us/j/123")
        )
        let distant = sampleEvent(
            start: now.addingTimeInterval(31 * 60),
            end: now.addingTimeInterval(61 * 60),
            joinURL: URL(string: "https://zoom.us/j/123")
        )

        XCTAssertTrue(MeetingIndicator.isJoinActionUrgent(urgent, now: now, calendar: calendar))
        XCTAssertFalse(MeetingIndicator.isJoinActionUrgent(distant, now: now, calendar: calendar))
    }

    func testJoinUrgencyAndBackgroundRefreshUseTheVisiblePartOfAnOvernightMeeting() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let tomorrow = CalendarDate(year: 2026, monthIndex: 10, day: 2)
        let midnight = tomorrow.date(in: calendar)
        let start = midnight.addingTimeInterval(-8 * 3600)
        let end = midnight.addingTimeInterval(8 * 3600)
        let url = try XCTUnwrap(URL(string: "https://example.test/meeting"))
        let slots = layoutEventDaySlots(event: .init(startDate: start, endDate: end, isAllDay: false),
                                        rangeStart: start, rangeEnd: end, calendar: calendar)
        let evening = sampleEvent(start: start, end: end, joinURL: url, slot: try XCTUnwrap(slots.first))
        let morning = sampleEvent(start: start, end: end, joinURL: url, slot: try XCTUnwrap(slots.last))

        XCTAssertTrue(MeetingIndicator.isJoinActionUrgent(evening, now: start, calendar: calendar))
        XCTAssertFalse(MeetingIndicator.isJoinActionUrgent(morning, now: start, calendar: calendar))
        XCTAssertFalse(MeetingIndicator.isJoinActionUrgent(evening, now: midnight, calendar: calendar))
        XCTAssertTrue(MeetingIndicator.isJoinActionUrgent(morning, now: midnight, calendar: calendar))

        let later = [tomorrow: [morning]]
        let deadline = midnight.addingTimeInterval(-30 * 60)
        XCTAssertEqual(MeetingIndicator.nextRefreshBeforeMidnight(eventsByDate: later, now: start, calendar: calendar), deadline)
        XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: later, now: deadline.addingTimeInterval(-1), calendar: calendar))
        XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: later, now: deadline, calendar: calendar))
        XCTAssertEqual(MeetingIndicator.nextRefreshBeforeMidnight(eventsByDate: later, now: midnight, calendar: calendar), end)
    }

    func testNextBackgroundRefreshHonorsLookaheadOverlapAndExclusiveEndAcrossClockChanges() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let joinURL = try XCTUnwrap(URL(string: "https://example.test/meeting"))
        for instant in ["2026-03-08T09:45:00Z", "2026-11-01T08:45:00Z"] {
            let before = try XCTUnwrap(ISO8601DateFormatter().date(from: instant))
            let first = sampleEvent(start: before.addingTimeInterval(45 * 60), end: before.addingTimeInterval(75 * 60), joinURL: joinURL, id: "first")
            let second = sampleEvent(start: before.addingTimeInterval(55 * 60), end: before.addingTimeInterval(90 * 60), joinURL: joinURL, id: "second")
            let withoutLink = sampleEvent(start: before, end: before.addingTimeInterval(3 * 3600), joinURL: nil)
            let entries = [CalendarDate(date: before, calendar: calendar): [withoutLink, second, first]]
            let begins = before.addingTimeInterval(15 * 60)
            func next(_ now: Date) -> Date? {
                MeetingIndicator.nextRefreshBeforeMidnight(eventsByDate: entries, now: now, calendar: calendar)
            }
            XCTAssertEqual(next(before), begins)
            XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: entries, now: begins.addingTimeInterval(-0.1), calendar: calendar))
            XCTAssertEqual(MeetingIndicator.nextUrgentMeetingID(eventsByDate: entries, now: begins, calendar: calendar), first.id)
            XCTAssertEqual(MeetingIndicator.nextUrgentMeetingID(eventsByDate: entries, now: second.startDate, calendar: calendar), first.id)
            XCTAssertEqual(next(begins), first.endDate)
            XCTAssertEqual(MeetingIndicator.nextUrgentMeetingID(eventsByDate: entries, now: first.endDate, calendar: calendar), second.id)
            XCTAssertEqual(next(first.endDate), second.endDate)
            XCTAssertNotNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: entries, now: second.endDate.addingTimeInterval(-0.1), calendar: calendar))
            XCTAssertNil(MeetingIndicator.nextUrgentMeetingID(eventsByDate: entries, now: second.endDate, calendar: calendar))
            XCTAssertNil(next(second.endDate))
        }
    }

    private func sampleEvent(
        start: Date,
        end: Date,
        joinURL: URL?,
        isEventAllDay: Bool = false,
        participationStatus: EventParticipationStatus? = nil,
        slot: EventDaySlot? = nil,
        id: String = "test"
    ) -> DayEvent {
        DayEvent(
            id: id,
            eventIdentifier: "evt-1",
            calendarItemIdentifier: "item-1",
            title: "Standup",
            location: nil,
            notes: nil,
            url: nil,
            startDate: start,
            endDate: end,
            slotStartDate: slot?.startDate ?? start,
            slotEndDate: slot?.endDate ?? end,
            isEventAllDay: isEventAllDay,
            isSlotAllDay: slot?.displaysAsAllDay ?? false,
            joinURL: joinURL,
            calendarIdentifier: "cal-1",
            calendarTitle: "Work",
            calendarColorRed: 1,
            calendarColorGreen: 0,
            calendarColorBlue: 0,
            calendarColorAlpha: 1,
            isRecurring: false,
            allowsContentModifications: true,
            participationStatus: participationStatus
        )
    }
}
