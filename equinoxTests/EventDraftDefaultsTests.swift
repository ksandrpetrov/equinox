import XCTest
@testable import EquinoxKit

final class EventDraftDefaultsTests: XCTestCase {
    func testReturningToTimedAfterShorteningAnOvernightEventKeepsTheChosenLastDay() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let day = CalendarDate(year: 2028, monthIndex: 1, day: 29)
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2028, month: 2, day: 29, hour: 23, minute: 45)))
        let midnight = day.addingDays(1).date(in: calendar)
        var form = NewEventFormState(dates: (start, midnight.addingTimeInterval(8 * 3600)), calendar: calendar)
        form.setAllDay(true, calendar: calendar)
        let fields = form.dateFieldCalendar(calendar)
        form.endDate = day.date(in: fields)
        form.setAllDay(false, calendar: calendar)
        XCTAssertEqual(form.startDate, start)
        XCTAssertEqual(form.endDate, midnight)
        form.setAllDay(true, calendar: calendar)
        XCTAssertEqual(CalendarDate(date: form.endDate, calendar: fields), day)
    }

    func testAllDayDurationAndDraftMovesCountRepeatedDatesOnceAndSkipMissingDates() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            CalendarDate(year: year, monthIndex: month - 1, day: day).date(in: calendar)
        }
        let repeated = date(1892, 7, 4)
        let next = date(1892, 7, 5)
        XCTAssertEqual(next.timeIntervalSince(repeated), 48 * 3600)
        XCTAssertEqual(allDayEventDayCount(start: repeated, end: next, calendar: calendar), 1)
        XCTAssertEqual(allDayEventDayCount(start: repeated, end: next.addingTimeInterval(-1), calendar: calendar), 1)

        let ordinary = date(2026, 12, 10)
        let ordinaryEnd = date(2026, 12, 11)
        let beforeSkip = date(2011, 12, 29)
        let afterSkip = date(2011, 12, 31)
        for (start, end) in [(repeated, next), (beforeSkip, afterSkip)] {
            XCTAssertEqual(EventDraftDefaults.endDatePreservingDuration(previousStart: ordinary, previousEnd: ordinaryEnd,
                           newStart: start, calendar: calendar, isAllDay: true), end)
            XCTAssertEqual(EventDraftDefaults.endDatePreservingDuration(previousStart: start, previousEnd: end,
                           newStart: ordinary, calendar: calendar, isAllDay: true), ordinaryEnd)
        }
        let civilDistance = CalendarDate(date: afterSkip, calendar: calendar).compare(CalendarDate(date: repeated, calendar: calendar))
        XCTAssertEqual(allDayEventDayCount(start: repeated, end: date(2012, 1, 1), calendar: calendar), civilDistance)
    }

    func testHiddenTimeInRepeatedEveningCannotChangeAllDayDateOrExcludeTheLastRepeat() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay")))
        let day = CalendarDate(year: 1987, monthIndex: 9, day: 24)
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:00:00Z"))
        for selection in [day.date(in: calendar), midnight.addingTimeInterval(900)] {
            let result = try XCTUnwrap(EventDraftDefaults.normalizedDates(calendar: calendar, start: selection,
                                                                         end: selection, isAllDay: true))
            XCTAssertEqual(result.start, day.date(in: calendar))
            XCTAssertEqual(result.end, midnight, "EventKit all-day end is the exclusive start of the next civil date")
            XCTAssertEqual(EventDraftDefaults.normalizedRecurrenceEnd(calendar: calendar, eventStart: selection, selectedEnd: selection),
                           midnight.addingTimeInterval(3599), "A timed repeat can occur in the second evening")
        }
    }

    func testAllDayAndRecurrenceEndStopAtFirstInstantAfterACrossMidnightClockJump() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Toronto")))
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 1919, month: 3, day: 30, hour: 12)))
        // At 04:30 UTC the local clock jumped from March 30 at 23:29:59 to March 31 at 00:30.
        let boundary = try XCTUnwrap(ISO8601DateFormatter().date(from: "1919-03-31T04:30:00Z"))
        let allDay = try XCTUnwrap(EventDraftDefaults.normalizedDates(calendar: calendar, start: noon, end: noon, isAllDay: true))

        XCTAssertEqual(allDay.end, boundary)
        XCTAssertEqual(EventDraftDefaults.normalizedRecurrenceEnd(calendar: calendar, eventStart: noon, selectedEnd: noon),
                       boundary.addingTimeInterval(-1))
        let slots = layoutEventDaySlots(event: .init(startDate: noon, endDate: boundary.addingTimeInterval(1), isAllDay: false),
                                        rangeStart: noon, rangeEnd: boundary.addingTimeInterval(1), calendar: calendar)
        XCTAssertEqual(slots.map(\.endDate), [boundary, boundary.addingTimeInterval(1)])
    }

    func testSelectingADayWhoseFinalHourIsSkippedKeepsTheDraftOnThatDay() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Nuuk")))
        let selected = CalendarDate(year: 2026, monthIndex: 2, day: 28)
        let previous = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 27, hour: 23, minute: 30)))
        let expected = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 22, minute: 30)))
        let draft = EventDraftDefaults.defaultStartAndEnd(calendar: calendar, initialDate: selected, now: previous)

        XCTAssertEqual(EventDraftDefaults.replacingDay(of: previous, with: selected, calendar: calendar), expected)
        XCTAssertEqual(draft.start, expected)
        XCTAssertEqual(draft.end.timeIntervalSince(draft.start), 3600)
    }

    func testAllDayAndRecurrenceEndStayOnSelectedDayAfterMidnightDSTJump() throws {
        // These civil days start at 01:00. Adding one day preserves that hour,
        // whereas an exclusive all-day end must be the next day's actual start.
        for (zone, year, month, day) in [
            ("America/Sao_Paulo", 2018, 11, 4),
            ("America/Santiago", 2026, 9, 6),
            ("America/Havana", 2026, 3, 8),
        ] {
            let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            let selected = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
            let interval = try XCTUnwrap(calendar.dateInterval(of: .day, for: selected))
            XCTAssertEqual(calendar.component(.hour, from: interval.start), 1, zone)
            let dates = try XCTUnwrap(EventDraftDefaults.normalizedDates(
                calendar: calendar, start: selected, end: selected, isAllDay: true
            ))
            XCTAssertEqual(dates.start, interval.start, zone)
            XCTAssertEqual(dates.end, interval.end, zone)
            let slots = layoutEventDaySlots(
                event: EventLayoutInput(startDate: dates.start, endDate: dates.end, isAllDay: true),
                rangeStart: interval.start, rangeEnd: interval.end.addingTimeInterval(86400), calendar: calendar
            )
            XCTAssertEqual(slots.count, 1, "An all-day event must not spill into tomorrow: \(zone)")
            let recurrenceEnd = try XCTUnwrap(EventDraftDefaults.normalizedRecurrenceEnd(
                calendar: calendar, eventStart: selected, selectedEnd: selected
            ))
            XCTAssertEqual(recurrenceEnd, interval.end.addingTimeInterval(-1), zone)
            XCTAssertTrue(calendar.isDate(recurrenceEnd, inSameDayAs: selected), zone)
        }
    }

    func testSelectingCurrentDayPreservesBothOccurrencesOfRepeatedHour() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        for timestamp in ["2026-11-01T08:30:00Z", "2026-11-01T09:30:00Z"] {
            let original = try XCTUnwrap(ISO8601DateFormatter().date(from: timestamp))
                .addingTimeInterval(0.25)
            let sameDay = CalendarDate(date: original, calendar: calendar)
            XCTAssertEqual(
                EventDraftDefaults.replacingDay(of: original, with: sameDay, calendar: calendar),
                original,
                "Selecting the already selected day must not move the event to the first repeated hour"
            )
        }
    }

    func testCalendarPickerPreservesWallTimeAcrossLeapDayAndDST() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let source = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 14, minute: 30)))
        for day in [CalendarDate(year: 2028, monthIndex: 1, day: 29), CalendarDate(year: 2026, monthIndex: 2, day: 8), .maximumSupported] {
            let replaced = EventDraftDefaults.replacingDay(of: source, with: day, calendar: calendar)
            XCTAssertEqual(CalendarDate(date: replaced, calendar: calendar), day)
            XCTAssertEqual(calendar.component(.hour, from: replaced), 14)
            XCTAssertEqual(calendar.component(.minute, from: replaced), 30)
        }
        let nonexistentTime = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 2, minute: 30)))
        let springDay = CalendarDate(year: 2026, monthIndex: 2, day: 8)
        let shifted = EventDraftDefaults.replacingDay(of: nonexistentTime, with: springDay, calendar: calendar)
        XCTAssertEqual(CalendarDate(date: shifted, calendar: calendar), springDay)
        XCTAssertEqual(calendar.component(.hour, from: shifted), 3)
        XCTAssertEqual(calendar.component(.minute, from: shifted), 30)
        XCTAssertEqual(EventDraftDefaults.replacingDay(of: source, with: .maximumSupported.addingDays(1), calendar: calendar), source)
    }

    func testMovedAllDayDraftRegainsPositiveDurationWhenReturningToTimed() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let previousStart = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 14)))
        let newStart = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: previousStart))
        let allDayEnd = EventDraftDefaults.endDatePreservingDuration(
            previousStart: previousStart, previousEnd: previousStart.addingTimeInterval(3600),
            newStart: newStart, calendar: calendar, isAllDay: true
        )
        XCTAssertLessThan(allDayEnd, newStart, "Moving an all-day draft clears its hidden end time")
        let timedEnd = EventDraftDefaults.endDateAfterChangingAllDay(
            start: newStart, end: allDayEnd, isAllDay: false, calendar: calendar
        )
        XCTAssertEqual(timedEnd.timeIntervalSince(newStart), 3600)
        XCTAssertNotNil(EventDraftDefaults.normalizedDates(calendar: calendar, start: newStart, end: timedEnd, isAllDay: false))
    }

    func testAllDayTogglePreservesValidDurationAndClampsSupportedBoundary() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "UTC")))
        let start = CalendarDate(year: 2026, monthIndex: 8, day: 26).date(in: calendar)
        for duration in [3600.0, 172800.0] {
            XCTAssertEqual(EventDraftDefaults.endDateAfterChangingAllDay(
                start: start, end: start.addingTimeInterval(duration), isAllDay: false, calendar: calendar
            ), start.addingTimeInterval(duration))
        }
        let lastSecond = EventDraftDefaults.supportedDateRange(calendar: calendar).upperBound
        let exclusiveEnd = lastSecond.addingTimeInterval(1)
        XCTAssertEqual(EventDraftDefaults.endDateAfterChangingAllDay(
            start: lastSecond, end: lastSecond, isAllDay: false, calendar: calendar
        ), exclusiveEnd)
        XCTAssertEqual(EventDraftDefaults.endDateAfterChangingAllDay(
            start: lastSecond, end: exclusiveEnd, isAllDay: true, calendar: calendar
        ), lastSecond)
    }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    func testDefaultStartAndEndSpanOneHour() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let initial = CalendarDate(year: 2026, monthIndex: 5, day: 21)
        let (start, end) = EventDraftDefaults.defaultStartAndEnd(calendar: cal, initialDate: initial, now: Date(timeIntervalSince1970: 1_789_214_400))
        XCTAssertEqual(cal.dateComponents([.minute], from: start, to: end).minute, 60)
        XCTAssertEqual(cal.component(.day, from: start), 21)
        XCTAssertTrue([0, 30].contains(cal.component(.minute, from: start)))
        XCTAssertEqual(cal.component(.second, from: start), 0)
    }

    func testRecurrenceDraftMapsPickerIndices() throws {
        let endDate = Date(timeIntervalSince1970: 0)
        XCTAssertNil(EventDraftDefaults.recurrenceDraft(fromIndex: 0, endDateIndex: 0, endDate: endDate))
        XCTAssertEqual(EventDraftDefaults.recurrenceDraft(fromIndex: 1, endDateIndex: 0, endDate: endDate)?.frequency, .daily)
        XCTAssertEqual(EventDraftDefaults.recurrenceDraft(fromIndex: 2, endDateIndex: 0, endDate: endDate)?.frequency, .weekly)
        XCTAssertEqual(EventDraftDefaults.recurrenceDraft(fromIndex: 4, endDateIndex: 0, endDate: endDate)?.frequency, .monthly)
        XCTAssertEqual(EventDraftDefaults.recurrenceDraft(fromIndex: 3, endDateIndex: 0, endDate: endDate)?.frequency, .biweekly)
        XCTAssertEqual(EventDraftDefaults.recurrenceDraft(fromIndex: 5, endDateIndex: 0, endDate: endDate)?.frequency, .yearly)
    }

    func testRecurrenceDraftIncludesEndDateWhenSelected() throws {
        let endDate = Date(timeIntervalSince1970: 100)
        let draft = EventDraftDefaults.recurrenceDraft(fromIndex: 2, endDateIndex: 1, endDate: endDate)
        XCTAssertEqual(draft?.endDate, endDate)
    }

    func testAlertPickerMapsEveryOptionAndRejectsOutOfRangeIndices() throws {
        let cases: [(Int, TimeInterval?)] = [
            (-1, nil), (0, nil), (1, 0), (2, -300), (3, -600), (4, -900),
            (5, -1800), (6, -3600), (7, -7200), (8, -86400), (9, -172800),
            (10, nil), (99, nil)
        ]
        for (index, expected) in cases {
            XCTAssertEqual(EventDraftDefaults.alertOffset(forPickerIndex: index), expected, "Picker index \(index)")
        }
    }

    func testDefaultStartRoundsUpInsteadOfIntoThePast() throws {
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 10, minute: 1))!
        let initial = CalendarDate(year: 2026, monthIndex: 5, day: 21)

        let (start, end) = EventDraftDefaults.defaultStartAndEnd(
            calendar: calendar,
            initialDate: initial,
            now: now
        )

        XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: start).hour, 10)
        XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: start).minute, 30)
        XCTAssertGreaterThanOrEqual(start, now)
        XCTAssertEqual(end.timeIntervalSince(start), 60 * 60)
    }

    func testDefaultStartKeepsExactHalfHourBoundary() throws {
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 10, minute: 30))!
        let initial = CalendarDate(year: 2026, monthIndex: 5, day: 21)

        let (start, _) = EventDraftDefaults.defaultStartAndEnd(
            calendar: calendar,
            initialDate: initial,
            now: now
        )

        XCTAssertEqual(start, now)
    }

    func testDefaultStartRollsLateTodayIntoTomorrow() throws {
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 23, minute: 50))!
        let initial = CalendarDate(year: 2026, monthIndex: 5, day: 21)

        let (start, _) = EventDraftDefaults.defaultStartAndEnd(
            calendar: calendar,
            initialDate: initial,
            now: now
        )

        XCTAssertEqual(
            calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start),
            DateComponents(year: 2026, month: 6, day: 22, hour: 0, minute: 0)
        )
    }

    func testChangingStartPreservesPositiveDuration() throws {
        let previousStart = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 9))!
        let previousEnd = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 10, minute: 30))!
        let newStart = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 13))!

        let newEnd = EventDraftDefaults.endDatePreservingDuration(
            previousStart: previousStart,
            previousEnd: previousEnd,
            newStart: newStart,
            calendar: calendar
        )

        XCTAssertEqual(newEnd.timeIntervalSince(newStart), 90 * 60)
    }

    func testChangingStartFallsBackToOneHourForInvalidDuration() throws {
        let previousStart = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 10))!
        let previousEnd = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 9))!
        let newStart = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 13))!

        let newEnd = EventDraftDefaults.endDatePreservingDuration(
            previousStart: previousStart,
            previousEnd: previousEnd,
            newStart: newStart,
            calendar: calendar
        )

        XCTAssertEqual(newEnd.timeIntervalSince(newStart), 60 * 60)
    }

    func testRecurrenceDraftOmitsEndDateWhenNotSelected() throws {
        let endDate = Date(timeIntervalSince1970: 100)
        let draft = EventDraftDefaults.recurrenceDraft(fromIndex: 2, endDateIndex: 0, endDate: endDate)
        XCTAssertNil(draft?.endDate)
    }

    func testDefaultStartAndEndWithoutInitialDateSpansOneHour() throws {
        let (start, end) = EventDraftDefaults.defaultStartAndEnd(calendar: calendar, initialDate: nil, now: Date(timeIntervalSince1970: 1_789_214_400))
        XCTAssertEqual(calendar.dateComponents([.minute], from: start, to: end).minute, 60)
        XCTAssertTrue([0, 30].contains(calendar.component(.minute, from: start)))
    }

    func testSingleDayAllDayDatesUseMidnightAndExclusiveEnd() throws {
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 14))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 15))!

        let normalized = try XCTUnwrap(EventDraftDefaults.normalizedDates(
            calendar: calendar,
            start: start,
            end: end,
            isAllDay: true
        ))

        XCTAssertEqual(calendar.dateComponents([.hour], from: normalized.start).hour, 0)
        XCTAssertEqual(calendar.dateComponents([.day], from: normalized.start, to: normalized.end).day, 1)
    }

    func testAllDayNormalizationIsCalendarAwareAcrossDST() throws {
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let date = losAngeles.date(from: DateComponents(year: 2025, month: 3, day: 9, hour: 12))!

        let normalized = try XCTUnwrap(EventDraftDefaults.normalizedDates(
            calendar: losAngeles,
            start: date,
            end: date,
            isAllDay: true
        ))

        XCTAssertEqual(losAngeles.component(.day, from: normalized.start), 9)
        XCTAssertEqual(losAngeles.component(.day, from: normalized.end), 10)
        XCTAssertEqual(normalized.end.timeIntervalSince(normalized.start), 23 * 60 * 60)
    }

    func testAllDayEndBeforeStartIsRejected() throws {
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 22))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21))!
        XCTAssertNil(EventDraftDefaults.normalizedDates(calendar: calendar, start: start, end: end, isAllDay: true))
    }

    func testEventURLMustBeAbsolute() throws {
        XCTAssertNil(EventDraftDefaults.absoluteURL(from: "zoom.us/j/123"))
        XCTAssertNil(EventDraftDefaults.absoluteURL(from: "https:///missing-host"))
        XCTAssertEqual(EventDraftDefaults.absoluteURL(from: "https://zoom.us/j/123")?.host(), "zoom.us")
        XCTAssertEqual(EventDraftDefaults.absoluteURL(from: "tel:+123")?.scheme, "tel")
    }

    func testHTTPURLsRequireANonemptyHost() throws {
        for value in ["https://:80/a", "http://:443/a", "https://user@:80/a", "https:///a"] {
            XCTAssertNil(EventDraftDefaults.absoluteURL(from: value), value)
        }
        for value in ["https://example.com:8443/a", "http://localhost:80/a", "https://[::1]/a",
                      "tel:+123", "mailto:test@example.com", "equinox://date/2026-09-12"] {
            XCTAssertNotNil(EventDraftDefaults.absoluteURL(from: value), value)
        }
    }

    func testDefaultStartPreservesBothOccurrencesOfRepeatedHour() throws {
        var calendar = calendar
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let cases = [
            ("2026-11-01T08:10:00Z", "2026-11-01T08:30:00Z"),
            ("2026-11-01T09:10:00Z", "2026-11-01T09:30:00Z"),
            ("2026-11-01T08:30:00Z", "2026-11-01T08:30:00Z"),
            ("2026-11-01T09:30:00Z", "2026-11-01T09:30:00Z"),
            ("2026-11-01T08:50:00Z", "2026-11-01T09:00:00Z"),
            ("2026-11-01T09:30:01Z", "2026-11-01T10:00:00Z"),
            ("2026-11-02T07:50:00Z", "2026-11-02T08:00:00Z"),
            ("2026-03-08T09:50:00Z", "2026-03-08T10:00:00Z"),
        ]
        for (input, expected) in cases {
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: input))
            let expectedStart = try XCTUnwrap(ISO8601DateFormatter().date(from: expected))
            for initialDate in [nil, CalendarDate(date: now, calendar: calendar)] {
                let dates = EventDraftDefaults.defaultStartAndEnd(calendar: calendar, initialDate: initialDate, now: now)
                XCTAssertEqual(dates.start, expectedStart, input)
                XCTAssertGreaterThanOrEqual(dates.start, now, input)
                XCTAssertEqual(dates.end.timeIntervalSince(dates.start), 3600, input)
            }
        }
    }

    func testDefaultStartRoundsOnTheLocalClockAcrossOffsetChanges() throws {
        let cases = [
            ("Asia/Kathmandu", "1985-12-31T18:29:00Z", "1985-12-31T18:45:00Z"),
            ("Asia/Kathmandu", "1985-12-31T18:30:00Z", "1985-12-31T18:45:00Z"),
            ("Africa/Abidjan", "1911-12-31T23:46:08Z", "1911-12-31T23:46:08Z"),
            ("Africa/Abidjan", "1912-01-01T00:16:07Z", "1912-01-01T00:30:00Z"),
        ]
        let formatter = ISO8601DateFormatter()
        for (zone, input, expected) in cases {
            let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            let now = try XCTUnwrap(formatter.date(from: input))
            let dates = EventDraftDefaults.defaultStartAndEnd(calendar: calendar, initialDate: nil, now: now)
            XCTAssertEqual(dates.start, try XCTUnwrap(formatter.date(from: expected)), "\(zone) \(input)")
            XCTAssertEqual(dates.end.timeIntervalSince(dates.start), 3600)
        }
    }

    func testDefaultStartRoundsFractionalSecondsAndKeepsExplicitOtherDay() throws {
        let boundary = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-12T23:30:00Z"))
        let dates = EventDraftDefaults.defaultStartAndEnd(
            calendar: calendar, initialDate: nil, now: boundary.addingTimeInterval(0.25)
        )
        XCTAssertEqual(dates.start, boundary.addingTimeInterval(1800))
        let chosenDay = CalendarDate(year: 2027, monthIndex: 0, day: 1)
        let chosen = EventDraftDefaults.defaultStartAndEnd(
            calendar: calendar, initialDate: chosenDay, now: boundary.addingTimeInterval(0.25)
        )
        XCTAssertEqual(chosen.start, chosenDay.date(in: calendar))
    }

    func testMovingAllDayDraftPreservesCivilDayCountRegardlessOfHiddenTimes() throws {
        var calendar = calendar
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for startDay in [7, 8, 9] {
            for daySpan in [0, 1, 3] {
                let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: startDay, hour: 23, minute: 30)))
                let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: startDay + daySpan, hour: 0, minute: 30)))
                for offset in [-2, 1, 7] {
                    let newStart = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: start))
                    let newEnd = EventDraftDefaults.endDatePreservingDuration(
                        previousStart: start, previousEnd: end, newStart: newStart, calendar: calendar, isAllDay: true
                    )
                    let normalized = try XCTUnwrap(EventDraftDefaults.normalizedDates(
                        calendar: calendar, start: newStart, end: newEnd, isAllDay: true
                    ))
                    XCTAssertEqual(calendar.dateComponents([.day], from: normalized.start, to: normalized.end).day, daySpan + 1)
                }
            }
        }
    }

    func testMovingAllDayDraftKeepsTheOccupiedDaysAcrossMidnightTransitions() throws {
        let cases = [
            // First day starts at 01:00, last day at 00:00.
            ("America/Sao_Paulo", 2018, 11, 4, 5, 12, 13),
            ("America/Havana", 2026, 3, 8, 10, 12, 14),
            // Destination starts at 01:00. Its end must still use the next day's start.
            ("America/Santiago", 2026, 9, 2, 3, 6, 7),
            // December 30 did not exist in Apia. December 29–31 covers two local days.
            ("Pacific/Apia", 2011, 12, 29, 31, 20, 21),
            ("Pacific/Apia", 2011, 12, 20, 21, 29, 31),
        ]
        for (zone, year, month, first, last, destination, expectedEnd) in cases {
            let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            func noon(_ day: Int) throws -> Date {
                try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
            }
            let movedEnd = try EventDraftDefaults.endDatePreservingDuration(
                previousStart: noon(first), previousEnd: noon(last), newStart: noon(destination),
                calendar: calendar, isAllDay: true
            )
            XCTAssertEqual(movedEnd, try calendar.startOfDay(for: noon(expectedEnd)), zone)
        }
    }

    func testMovingTimedMultidayDraftPreservesSecondsAcrossDST() throws {
        var calendar = calendar
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-31T07:30:00Z"))
        let end = start.addingTimeInterval(49 * 3600)
        let newStart = try XCTUnwrap(calendar.date(byAdding: .day, value: 5, to: start))
        let newEnd = EventDraftDefaults.endDatePreservingDuration(
            previousStart: start, previousEnd: end, newStart: newStart, calendar: calendar, isAllDay: false
        )
        XCTAssertEqual(newEnd.timeIntervalSince(newStart), 49 * 3600)
    }

    func testMovingAllDayDraftAcrossFallBackPreservesDaysInsteadOfHours() throws {
        var calendar = calendar
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T06:30:00Z"))
        let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        XCTAssertEqual(end.timeIntervalSince(start), 25 * 3600)
        let newStart = try XCTUnwrap(calendar.date(byAdding: .day, value: 5, to: start))
        let newEnd = EventDraftDefaults.endDatePreservingDuration(
            previousStart: start, previousEnd: end, newStart: newStart, calendar: calendar, isAllDay: true
        )
        let normalized = try XCTUnwrap(EventDraftDefaults.normalizedDates(
            calendar: calendar, start: newStart, end: newEnd, isAllDay: true
        ))
        XCTAssertEqual(calendar.dateComponents([.day], from: normalized.start, to: normalized.end).day, 2)
    }

    func testRecurrenceEndCoversTheSelectedCalendarDay() throws {
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 18))!
        let selectedEnd = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 8))!
        let normalized = try XCTUnwrap(EventDraftDefaults.normalizedRecurrenceEnd(
            calendar: calendar,
            eventStart: start,
            selectedEnd: selectedEnd
        ))

        XCTAssertEqual(calendar.component(.day, from: normalized), 21)
        XCTAssertEqual(calendar.component(.hour, from: normalized), 23)
        XCTAssertGreaterThan(normalized, start)
    }

    func testRecurrenceEndBeforeEventDayIsRejected() throws {
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 22))!
        let selectedEnd = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21))!
        XCTAssertNil(
            EventDraftDefaults.normalizedRecurrenceEnd(
                calendar: calendar,
                eventStart: start,
                selectedEnd: selectedEnd
            )
        )
    }

    func testDraftCalendarRequiresExplicitSelectionAfterLosingDestination() {
        var selection = DraftCalendarSelection.initial
        selection.reconcile(available: [], defaultIdentifier: "work")
        XCTAssertEqual(selection, .initial)
        selection.reconcile(available: ["personal", "work"], defaultIdentifier: "work")
        XCTAssertEqual(selection, .selected("work"))
        selection.reconcile(available: ["work", "personal"], defaultIdentifier: "personal")
        XCTAssertEqual(selection, .selected("work"))
        XCTAssertNil(selection.selectedIdentifier(in: ["shared"]), "Return must be safe before the picker updates")
        selection.reconcile(available: ["shared"], defaultIdentifier: "shared")
        selection.reconcile(available: ["work", "shared"], defaultIdentifier: "work")
        XCTAssertEqual(selection, .needsSelection)
        selection = .selected("shared")
        XCTAssertEqual(selection.selectedIdentifier(in: ["work", "shared"]), "shared")
    }

    func testDraftCalendarInitiallyUsesFirstWritableWhenSystemDefaultIsMissing() {
        var selection = DraftCalendarSelection.initial
        selection.reconcile(available: ["personal", "work"], defaultIdentifier: "missing")
        XCTAssertEqual(selection, .selected("personal"))
    }

    func testAllDaySwitchUsesDaysOccupiedByTheTimedInterval() throws {
        for (zone, year, month, day) in [("Europe/Moscow", 2031, 2, 13), ("America/Santiago", 2026, 9, 5)] {
            let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 23)))
            let boundary = try XCTUnwrap(calendar.dateInterval(of: .day, for: start)).end
            for offset in [-60.0, 0, 0.25, 60] {
                let end = EventDraftDefaults.endDateAfterChangingAllDay(
                    start: start, end: boundary.addingTimeInterval(offset), isAllDay: true, calendar: calendar
                )
                let dates = try XCTUnwrap(EventDraftDefaults.normalizedDates(calendar: calendar, start: start, end: end, isAllDay: true))
                let expected = offset > 0 ? try XCTUnwrap(calendar.dateInterval(of: .day, for: boundary)).end : boundary
                XCTAssertEqual(dates.end, expected, "\(zone), offset \(offset)")
            }
        }
    }

    func testAllDayPickerOffersTheNearestSupportedDateAfterTravelBeyondEitherYearLimit() throws {
        let west = try XCTUnwrap(TimeZone(secondsFromGMT: -10 * 3600))
        let east = try XCTUnwrap(TimeZone(secondsFromGMT: 14 * 3600))
        let cases: [(CalendarDate, TimeZone, TimeZone)] = [(.minimumSupported, east, west), (.maximumSupported, west, east)]
        for (edge, from, to) in cases {
            let origin = Calendar.equinoxGregorian(timeZone: from)
            let destination = Calendar.equinoxGregorian(timeZone: to)
            let start = edge.date(in: origin).addingTimeInterval(3600)
            var form = NewEventFormState(dates: (start, start.addingTimeInterval(3600)), calendar: origin)
            form.setAllDay(true, calendar: destination)
            let fields = form.dateFieldCalendar(destination)
            let entered = CalendarDate(date: form.startDate, calendar: fields)
            XCTAssertFalse(entered.isValid)
            let range = EventDraftDefaults.supportedDateRange(calendar: fields, startingOn: entered)
            XCTAssertEqual(range.lowerBound, edge.date(in: fields))
            XCTAssertNil(EventDraftDefaults.normalizedDates(calendar: destination, start: form.startDate, end: form.endDate,
                                                            isAllDay: true, dateFieldCalendar: fields))
            form.moveStart(to: range.lowerBound, calendar: destination, latestEnd: range.upperBound)
            let corrected = try XCTUnwrap(EventDraftDefaults.normalizedDates(calendar: destination, start: form.startDate,
                                                                              end: form.endDate, isAllDay: true, dateFieldCalendar: fields))
            XCTAssertEqual(corrected.start, edge.date(in: destination))
            XCTAssertEqual(corrected.end, edge.addingDays(1).date(in: destination))
        }
    }

    func testAllDayDraftWithASkippedDestinationDateCanBeCorrectedOrRestoredToItsTimedInterval() throws {
        let origin = Calendar.equinoxGregorian(timeZone: .gmt)
        let destination = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        let day = CalendarDate(year: 2011, monthIndex: 11, day: 30)
        let original = day.date(in: origin).addingTimeInterval(3600)
        var form = NewEventFormState(dates: (original, original.addingTimeInterval(3600)), calendar: origin)
        form.setAllDay(true, calendar: origin)
        let fields = form.dateFieldCalendar(destination)
        func interval(_ form: NewEventFormState) -> (start: Date, end: Date)? {
            EventDraftDefaults.normalizedDates(calendar: destination, start: form.startDate, end: form.endDate,
                                               isAllDay: true, dateFieldCalendar: fields)
        }
        XCTAssertEqual(CalendarDate(date: form.startDate, calendar: fields), day)
        XCTAssertNil(interval(form))
        var timed = form
        timed.setAllDay(false, calendar: destination)
        XCTAssertEqual(timed.startDate, original)
        XCTAssertEqual(timed.endDate, original.addingTimeInterval(3600))

        let next = day.addingDays(1)
        form.moveStart(to: next.date(in: fields), calendar: destination,
                       latestEnd: EventDraftDefaults.supportedDateRange(calendar: fields).upperBound)
        let corrected = try XCTUnwrap(interval(form))
        XCTAssertEqual(corrected.start, next.date(in: destination))
        XCTAssertEqual(corrected.end, next.addingDays(1).date(in: destination))
    }

    func testMovingAnAllDayDraftRestoresItsChosenClockTimesWhenReturningToTimed() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 9)))
        let next = CalendarDate(date: start, calendar: calendar).addingDays(1)
        func movedForm(from first: Date, through end: Date, selecting days: [CalendarDate]) -> NewEventFormState {
            var form = NewEventFormState(dates: (first, end))
            form.setAllDay(true, calendar: calendar)
            let fields = form.dateFieldCalendar(calendar)
            for day in days {
                form.moveStart(to: day.date(in: fields), calendar: calendar, latestEnd: EventDraftDefaults.supportedDateRange(calendar: fields).upperBound)
            }
            form.setAllDay(false, calendar: calendar)
            return form
        }
        let end = start.addingTimeInterval(6 * 3600)
        XCTAssertEqual(movedForm(from: start, through: end, selecting: [next, next.addingDays(-1)]).endDate, end)
        XCTAssertEqual(movedForm(from: start, through: end, selecting: [next]).endDate,
                       calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 15)))
        XCTAssertEqual(movedForm(from: start, through: next.date(in: calendar), selecting: [next]).endDate,
                       next.addingDays(1).date(in: calendar))
        let early = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 2, minute: 30)))
        let short = movedForm(from: early, through: early.addingTimeInterval(1800), selecting: [next])
        XCTAssertEqual(short.endDate.timeIntervalSince(short.startDate), 1800)
        let returned = movedForm(from: early, through: end, selecting: [next, next.addingDays(-1)])
        XCTAssertEqual(returned.startDate, early)
        XCTAssertEqual(returned.endDate, end)
    }

    func testMidnightRoundTripPreservesTheTimeAndAnExplicitSecondDayStillCounts() throws {
        let day = CalendarDate(year: 2031, monthIndex: 1, day: 13).date(in: calendar)
        let midnight = try XCTUnwrap(calendar.dateInterval(of: .day, for: day)).end
        var form = NewEventFormState(dates: (midnight.addingTimeInterval(-3600), midnight))
        form.setAllDay(true, calendar: calendar)
        let fields = form.dateFieldCalendar(calendar)
        XCTAssertEqual(CalendarDate(date: form.endDate, calendar: fields), CalendarDate(date: day, calendar: calendar))
        form.setAllDay(false, calendar: calendar)
        XCTAssertEqual(form.endDate, midnight)
        form.setAllDay(true, calendar: calendar)
        form.endDate = CalendarDate(date: midnight, calendar: calendar).date(in: fields)
        let days = try XCTUnwrap(EventDraftDefaults.normalizedDates(calendar: calendar, start: form.startDate,
                                                                    end: form.endDate, isAllDay: true, dateFieldCalendar: fields))
        XCTAssertEqual(days.end, try XCTUnwrap(calendar.dateInterval(of: .day, for: midnight)).end)
        form.setAllDay(false, calendar: calendar)
        XCTAssertEqual(form.endDate, days.end, "The timed end must include the explicitly added day")
    }
}
