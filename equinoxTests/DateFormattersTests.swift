import XCTest
@testable import EquinoxKit

final class DateFormattersTests: XCTestCase {
    func testEventTitleJoinsImportedLinesAndPreservesTypographyWithinEachLine() {
        let subject = "Эскиз № 2  ✏️"
        XCTAssertEqual(EquinoxFormatters.eventTitle("  \(subject)  \r\n\t \n  для печати\u{2028}"),
                       "\(subject) для печати")
        for empty in ["", " \t", "\r\n \u{2028}"] {
            XCTAssertEqual(EquinoxFormatters.eventTitle(empty), String(localized: "Untitled event", bundle: .equinox))
        }
    }

    func testDayEventSummaryUsesTheVisibleEndpointOfAnOvernightEvent() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Kathmandu"))
        let calendar = Calendar.equinoxGregorian(timeZone: zone)
        let midnight = CalendarDate(year: 2026, monthIndex: 8, day: 29).date(in: calendar)
        let start = midnight.addingTimeInterval(-3600)
        let end = midnight.addingTimeInterval(5400)
        let event = DayEvent(id: "train", eventIdentifier: nil, calendarItemIdentifier: "train", title: " \n ",
                             location: nil, notes: nil, url: nil, startDate: start, endDate: end,
                             slotStartDate: midnight, slotEndDate: end, isEventAllDay: false, isSlotAllDay: false,
                             joinURL: nil, calendarIdentifier: "trips", calendarTitle: "Trips", calendarColorRed: 0,
                             calendarColorGreen: 0, calendarColorBlue: 0, calendarColorAlpha: 1, isRecurring: false,
                             allowsContentModifications: false, participationStatus: nil)
        let endpoint = String(format: String(localized: "Ends %@", bundle: .equinox),
                              EquinoxFormatters.shortTime(end, timeZone: zone))
        let untitled = String(localized: "Untitled event", bundle: .equinox)
        XCTAssertEqual(EquinoxFormatters.dayEventSummary(event, calendar: calendar), "\(endpoint) · \(untitled)")
    }

    func testEventDurationUsesElapsedTimeForMeetingsAndLocalDaysForAllDayEvents() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Havana"))
        let calendar = Calendar.equinoxGregorian(timeZone: zone)
        // The clocks skipped midnight. This local day began at 01:00 and lasted 23 hours.
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2019, month: 3, day: 10)))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2019, month: 3, day: 11)))
        XCTAssertEqual(end.timeIntervalSince(start), 23 * 3600)
        for (localeID, fullDay, hours, shortMeeting) in [
            ("ru_RU", "1 день", "23 ч", "1 ч 30 мин"), ("en_US", "1 day", "23 hr", "1 hr, 30 min")
        ] {
            let locale = Locale(identifier: localeID)
            func duration(to end: Date, allDay: Bool) -> String? {
                EquinoxFormatters.eventDuration(from: start, to: end, isAllDay: allDay, calendar: calendar, locale: locale)
            }
            XCTAssertEqual(duration(to: end, allDay: true), fullDay)
            XCTAssertEqual(duration(to: end, allDay: false), hours)
            XCTAssertEqual(duration(to: start.addingTimeInterval(5400), allDay: false), shortMeeting)
            XCTAssertNil(duration(to: start, allDay: false))
        }
    }

    func testAllDayDurationCountsOccupiedLocalDaysForBothEventKitEndConventions() throws {
        let cases = [
            ("UTC", "2026-12-31", "2027-01-02", "2 days"),
            ("Europe/London", "2026-03-29", "2026-03-30", "1 day"),
            ("Europe/London", "2026-10-25", "2026-10-26", "1 day"),
            ("America/Havana", "2019-03-10", "2019-03-12", "2 days"),
            ("Pacific/Apia", "2011-12-29", "2012-01-01", "2 days")
        ]
        for (zone, first, afterLast, expected) in cases {
            let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            let start = try XCTUnwrap(CalendarDateParsing.parseDayString(first)).date(in: calendar)
            let boundary = try XCTUnwrap(CalendarDateParsing.parseDayString(afterLast)).date(in: calendar)
            for end in [boundary, boundary.addingTimeInterval(-1)] {
                let duration = EquinoxFormatters.eventDuration(from: start, to: end, isAllDay: true,
                                                              calendar: calendar, locale: Locale(identifier: "en_US"))
                XCTAssertEqual(duration, expected, "\(zone), \(first), \(end)")
            }
        }
    }

    func testClockIntervalsIdentifyBothOffsetsOnlyWhenTheyChange() throws {
        let iso = ISO8601DateFormatter()
        for (zoneID, from, until) in [
            ("America/Los_Angeles", "2026-11-01T08:45:00Z", "2026-11-01T09:15:00Z"),
            ("America/Los_Angeles", "2026-03-08T09:45:00Z", "2026-03-08T10:15:00Z"),
            ("Australia/Lord_Howe", "2026-04-04T14:50:00Z", "2026-04-04T15:10:00Z")
        ] {
            let zone = try XCTUnwrap(TimeZone(identifier: zoneID))
            let start = try XCTUnwrap(iso.date(from: from))
            let end = try XCTUnwrap(iso.date(from: until))
            let offset = EquinoxFormatters.makeFormatter(locale: EquinoxFormatters.appLocale, timeZone: zone) {
                $0.dateFormat = "O"
            }
            let first = offset.string(from: start)
            let last = offset.string(from: end)
            XCTAssertNotEqual(first, last)
            let startTime = EquinoxFormatters.shortTime(start, timeZone: zone)
            let endTime = EquinoxFormatters.shortTime(end, timeZone: zone)
            let expected = "\(startTime) \(first) – \(endTime) \(last)"
            XCTAssertEqual(EquinoxFormatters.timeRange(from: start, to: end, timeZone: zone), expected)
            XCTAssertTrue(EquinoxFormatters.mediumDateTime(from: start, to: end, timeZone: zone).contains(expected))
            let earlier = start.addingTimeInterval(-86_400)
            let overnight = EquinoxFormatters.mediumDateTime(from: earlier, to: end, timeZone: zone, splitOvernight: true)
            XCTAssertTrue(overnight.contains("\(first) –\n"))
            XCTAssertTrue(overnight.hasSuffix(last))
            XCTAssertEqual(EquinoxFormatters.timeRange(from: end, to: end, timeZone: zone), endTime)
            let later = end.addingTimeInterval(3600)
            XCTAssertEqual(EquinoxFormatters.timeRange(from: end, to: later, timeZone: zone),
                           "\(endTime) – \(EquinoxFormatters.shortTime(later, timeZone: zone))")
        }
    }

    func testAgendaRangeIncludesBothCivilDatesAcrossNewYear() {
        let first = CalendarDate(year: 2026, monthIndex: 11, day: 31)
        let last = CalendarDate(year: 2027, monthIndex: 0, day: 2)
        for language in ["ru_RU", "en_US"] {
            let label = EquinoxFormatters.dateRange(from: first, through: last, locale: Locale(identifier: language))
            let numbers = label.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            XCTAssertEqual(numbers, [31, 2026, 2, 2027], label)
        }
    }

    func testRepeatedEveningUsesTheSameDateForDetailsAndRelativeTime() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay"))
        let calendar = Calendar.equinoxGregorian(timeZone: zone)
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:00:00Z"))
        let now = midnight.addingTimeInterval(900)
        let evening = midnight.addingTimeInterval(3000)
        let nextDay = midnight.addingTimeInterval(3660)
        XCTAssertNotNil(EquinoxFormatters.relativeTime(until: evening, from: now, calendar: calendar))
        XCTAssertNil(EquinoxFormatters.relativeTime(until: nextDay, from: now, calendar: calendar))
        let formatter = EquinoxFormatters.makeFormatter(locale: EquinoxFormatters.appLocale, timeZone: zone) {
            $0.dateStyle = .medium
            $0.timeStyle = .short
        }
        XCTAssertEqual(EquinoxFormatters.mediumDateTime(from: now, to: evening, timeZone: zone),
                       "\(formatter.string(from: now)) – \(EquinoxFormatters.shortTime(evening, timeZone: zone))")
        XCTAssertEqual(EquinoxFormatters.mediumDateTime(from: now, to: nextDay, timeZone: zone),
                       "\(formatter.string(from: now)) – \(formatter.string(from: nextDay))")
    }

    func testRelativeDayLabelsFollowTheExistingLocalDaysAcrossASkippedDate() throws {
        let locale = Locale(identifier: "en_US")
        let zone = try XCTUnwrap(TimeZone(identifier: "Pacific/Apia"))
        let calendar = Calendar.equinoxGregorian(locale: locale, timeZone: zone)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2011-12-30T09:00:00Z"))
        let skipped = CalendarDate(year: 2011, monthIndex: 11, day: 30)

        XCTAssertFalse(skipped.exists(in: calendar))
        XCTAssertEqual(EquinoxFormatters.fullDate(skipped, locale: locale), "Friday, December 30, 2011")
        XCTAssertEqual(EquinoxFormatters.agendaHeader(skipped, locale: locale), "Dec 30")
        XCTAssertEqual(EquinoxFormatters.agendaWeekday(skipped, locale: locale), "Friday")
        XCTAssertEqual(EquinoxFormatters.agendaWeekday(skipped, locale: Locale(identifier: "ru_RU")), "Пятница")
        XCTAssertEqual(EquinoxFormatters.agendaWeekday(skipped, locale: Locale(identifier: "ru_RU"),
                                                       capitalization: .middleOfSentence), "пятница")
        XCTAssertNil(EquinoxFormatters.relativeDayLabel(skipped, now: now, calendar: calendar))
        XCTAssertEqual(EquinoxFormatters.relativeDayLabel(skipped.addingDays(-1), now: now, calendar: calendar),
                       String(localized: "Today", bundle: .equinox, comment: ""))
        XCTAssertEqual(EquinoxFormatters.relativeDayLabel(skipped.addingDays(1), now: now, calendar: calendar),
                       String(localized: "Tomorrow", bundle: .equinox, comment: "Agenda section header"))
        let nextMorning = try XCTUnwrap(ISO8601DateFormatter().date(from: "2011-12-30T16:00:00Z"))
        XCTAssertEqual(CalendarDate(date: nextMorning, calendar: calendar), skipped.addingDays(1))
        XCTAssertNil(EquinoxFormatters.relativeDayLabel(skipped, now: nextMorning, calendar: calendar))
        XCTAssertEqual(EquinoxFormatters.relativeDayLabel(skipped.addingDays(-1), now: nextMorning, calendar: calendar),
                       String(localized: "Yesterday", bundle: .equinox))
        XCTAssertNil(EquinoxFormatters.relativeDayLabel(skipped.addingDays(-2), now: nextMorning, calendar: calendar))
    }

    func testRelativeDayLabelsStayWithTheirCivilDatesWhenTheDateLineRepeatsADay() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        let fourth = CalendarDate(year: 1892, monthIndex: 6, day: 4)
        let firstVisit = try XCTUnwrap(ISO8601DateFormatter().date(from: "1892-07-04T00:00:00Z"))
        for now in [firstVisit, firstVisit.addingTimeInterval(86_400)] {
            XCTAssertEqual(CalendarDate(date: now, calendar: calendar), fourth)
            XCTAssertEqual(EquinoxFormatters.relativeDayLabel(fourth.addingDays(-1), now: now, calendar: calendar),
                           String(localized: "Yesterday", bundle: .equinox))
            XCTAssertEqual(EquinoxFormatters.relativeDayLabel(fourth.addingDays(1), now: now, calendar: calendar),
                           String(localized: "Tomorrow", bundle: .equinox))
            XCTAssertNil(EquinoxFormatters.relativeDayLabel(fourth.addingDays(2), now: now, calendar: calendar))
        }
    }

    func testTomorrowKeepsItsCivilDateWhenTheNextDaySkipsTheLateHour() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Nuuk")))
        let fridayNight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-03-30T01:30:00Z"))
        let saturday = CalendarDate(year: 2024, monthIndex: 2, day: 30)
        XCTAssertEqual(EquinoxFormatters.relativeDayLabel(saturday, now: fridayNight, calendar: calendar),
                       String(localized: "Tomorrow", bundle: .equinox))
        XCTAssertNil(EquinoxFormatters.relativeDayLabel(saturday.addingDays(1), now: fridayNight, calendar: calendar))
    }

    func testConcurrentFormattingAndCacheInvalidationKeepStableResults() async {
        let date = Date(timeIntervalSince1970: 1_791_000_000)
        let expected = EquinoxFormatters.shortTime(date)
        let results = await withTaskGroup(of: Bool.self, returning: [Bool].self) { group in
            for worker in 0..<8 {
                group.addTask {
                    for iteration in 0..<100 {
                        if (worker + iteration) % 7 == 0 { EquinoxFormatters.invalidateCache() }
                        guard EquinoxFormatters.shortTime(date) == expected else { return false }
                    }
                    return true
                }
            }
            var results: [Bool] = []
            for await result in group { results.append(result) }
            return results
        }
        XCTAssertEqual(results.count, 8)
        XCTAssertTrue(results.allSatisfy { $0 })
    }

    func testSameDayEventShowsItsDateOnlyOnce() {
        let calendar = Calendar.equinoxGregorian()
        let start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 28, hour: 11))!
        let end = start.addingTimeInterval(3600)
        let date = EquinoxFormatters.formatter(key: "test.date-only") { $0.dateStyle = .medium }.string(from: start)
        let text = EquinoxFormatters.mediumDateTime(from: start, to: end)
        XCTAssertEqual(text.components(separatedBy: date).count - 1, 1)
        XCTAssertTrue(text.contains(EquinoxFormatters.shortTime(start)))
        XCTAssertTrue(text.hasSuffix(EquinoxFormatters.shortTime(end)))
        XCTAssertEqual(EquinoxFormatters.mediumDateTime(from: start, to: end, splitOvernight: true), text)
    }

    func testOvernightEventKeepsBothDates() {
        let calendar = Calendar.equinoxGregorian()
        let start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 28, hour: 23))!
        let end = start.addingTimeInterval(7200)
        let date = EquinoxFormatters.formatter(key: "test.date-only") { $0.dateStyle = .medium }
        let text = EquinoxFormatters.mediumDateTime(from: start, to: end)
        XCTAssertTrue(text.contains(date.string(from: start)))
        XCTAssertTrue(text.contains(date.string(from: end)))
        let lines = EquinoxFormatters.mediumDateTime(from: start, to: end, splitOvernight: true).components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.joined(separator: " "), text)
        XCTAssertTrue(lines.last?.hasPrefix(date.string(from: end)) == true)
    }

    func testOnlyAnActualInstantCollapsesToOneTime() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // The autumn clock change visits 01:30 twice.
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T05:30:00Z"))
        let end = start.addingTimeInterval(3600)
        let clock = EquinoxFormatters.shortTime(start, timeZone: zone)
        let first = EquinoxFormatters.makeFormatter(locale: EquinoxFormatters.appLocale, timeZone: zone) {
            $0.dateStyle = .medium
            $0.timeStyle = .short
        }.string(from: start)
        let offset = EquinoxFormatters.makeFormatter(locale: EquinoxFormatters.appLocale, timeZone: zone) { $0.dateFormat = "O" }
        let firstOffset = offset.string(from: start)
        let lastOffset = offset.string(from: end)
        XCTAssertEqual(EquinoxFormatters.shortTime(end, timeZone: zone), clock)
        XCTAssertEqual(EquinoxFormatters.timeRange(from: start, to: start, timeZone: zone), clock)
        XCTAssertEqual(EquinoxFormatters.timeRange(from: start, to: end, timeZone: zone), "\(clock) \(firstOffset) – \(clock) \(lastOffset)")
        for split in [true, false] {
            XCTAssertEqual(EquinoxFormatters.mediumDateTime(from: start, to: start, timeZone: zone, splitOvernight: split), first)
            XCTAssertEqual(EquinoxFormatters.mediumDateTime(from: start, to: end, timeZone: zone, splitOvernight: split),
                           "\(first) \(firstOffset) – \(clock) \(lastOffset)")
        }
    }

    func testExplicitInvalidationReleasesCachedFormatterAndReconfiguresIt() {
        EquinoxFormatters.invalidateCache()
        defer { EquinoxFormatters.invalidateCache() }
        weak var first: DateFormatter?
        autoreleasepool {
            let formatter = EquinoxFormatters.formatter(key: "test.locale-overrides") { $0.dateFormat = "HH" }
            first = formatter
            EquinoxFormatters.invalidateCache()
        }
        XCTAssertNil(first, "Invalidation must release cached formatters before the next lookup")
        let second = EquinoxFormatters.formatter(key: "test.locale-overrides") { $0.dateFormat = "hh" }
        XCTAssertEqual(second.dateFormat, "hh")
    }

    func testCacheRefreshesWhenEitherLocaleOrTimeZoneChangesAndReusesUnchangedContext() {
        EquinoxFormatters.invalidateCache()
        defer { EquinoxFormatters.invalidateCache() }
        let english = Locale(identifier: "en_US_POSIX")
        let russian = Locale(identifier: "ru_RU")
        let utc = TimeZone(secondsFromGMT: 0)!
        let plusThree = TimeZone(secondsFromGMT: 3 * 3600)!
        let contexts = [
            (english, utc, "00:00"),
            (russian, utc, "00:00"),
            (russian, plusThree, "03:00"),
            (russian, utc, "00:00"),
            (english, utc, "00:00"),
        ]
        var previous: DateFormatter?
        for (locale, timeZone, expectedTime) in contexts {
            let formatter = EquinoxFormatters.formatter(key: "test.context", locale: locale, timeZone: timeZone) {
                $0.dateFormat = "HH:mm"
            }
            XCTAssertFalse(formatter === previous, "A changed context must rebuild the cached formatter")
            XCTAssertEqual(formatter.locale.identifier, locale.identifier)
            XCTAssertEqual(formatter.timeZone.identifier, timeZone.identifier)
            XCTAssertEqual(formatter.string(from: Date(timeIntervalSince1970: 0)), expectedTime)
            let reused = EquinoxFormatters.formatter(key: "test.context", locale: locale, timeZone: timeZone) { _ in
                XCTFail("An unchanged context must reuse the formatter without reconfiguring it")
            }
            XCTAssertTrue(formatter === reused)
            previous = formatter
        }
    }

    func testAgendaCountdownKeepsMinutesAndRoundsOnceAtTheHourBoundary() {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let now = Date(timeIntervalSinceReferenceDate: 12 * 3600)
        let russian = Bundle.equinox.preferredLocalizations.first == "ru"
        let cases: [(TimeInterval, String, String)] = [
            (15, "1 min", "1 мин"),
            (3540, "59 min", "59 мин"),
            (3599, "1 h", "1 ч"),
            (3600, "1 h", "1 ч"),
            (3601, "1 h 1 min", "1 ч 1 мин"),
            (6300, "1 h 45 min", "1 ч 45 мин")
        ]
        for (seconds, en, ru) in cases {
            let end = now.addingTimeInterval(seconds)
            XCTAssertEqual(EquinoxFormatters.relativeTime(until: end, from: now, calendar: calendar),
                           russian ? "Через \(ru)" : "In \(en)")
            XCTAssertEqual(EquinoxFormatters.timeRemaining(until: end, from: now, calendar: calendar),
                           russian ? "Ещё \(ru)" : "\(en) left")
        }
        XCTAssertNil(EquinoxFormatters.timeRemaining(until: now, from: now, calendar: calendar))
        XCTAssertNil(EquinoxFormatters.timeRemaining(until: now.addingTimeInterval(-1), from: now, calendar: calendar))
    }

    func testLongOngoingEventsShowTheLocalEndDateAndIncludeTheYearAcrossNewYear() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let calendar = Calendar.equinoxGregorian(timeZone: zone)
        let day = CalendarDate(year: 2026, monthIndex: 11, day: 30)
        let now = day.date(in: calendar)
        let russian = Bundle.equinox.preferredLocalizations.first == "ru"
        let style = Date.FormatStyle(locale: EquinoxFormatters.appLocale, calendar: calendar, timeZone: zone).day().month(.abbreviated)
        for offset in [1, 2] {
            let end = day.addingDays(offset).date(in: calendar)
            let date = (offset == 1 ? style : style.year()).format(end)
            XCTAssertEqual(EquinoxFormatters.timeRemaining(until: end, from: now, calendar: calendar),
                           russian ? "До \(date)" : "Ends \(date)")
        }
    }

    func testCachedFormattersUseAutoupdatingSystemTimeZone() {
        let formatter = EquinoxFormatters.formatter(key: "test.autoupdating-time-zone") {
            $0.timeStyle = .short
        }

        XCTAssertEqual(formatter.timeZone.identifier, TimeZone.autoupdatingCurrent.identifier)
    }

    func testFormatterKeepsGregorianYearForNonGregorianLocale() {
        let timeZone = TimeZone(secondsFromGMT: 0)!
        let formatter = EquinoxFormatters.makeFormatter(
            locale: Locale(identifier: "ja_JP@calendar=japanese"),
            timeZone: timeZone
        ) {
            $0.dateFormat = "yyyy"
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = calendar.date(from: DateComponents(year: 2026, month: 8, day: 30))!

        XCTAssertEqual(formatter.calendar.identifier, .gregorian)
        XCTAssertEqual(formatter.string(from: date), "2026")
    }
}
