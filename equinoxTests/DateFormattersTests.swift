import XCTest
@testable import EquinoxKit

final class DateFormattersTests: XCTestCase {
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

    func testSkippedCivilDateKeepsItsOwnLabelAndOnlyTheNextExistingDayIsTomorrow() throws {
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
        XCTAssertNil(EquinoxFormatters.relativeDayLabel(skipped, now: now, calendar: calendar))
        XCTAssertEqual(EquinoxFormatters.relativeDayLabel(skipped.addingDays(-1), now: now, calendar: calendar),
                       String(localized: "Today", bundle: .equinox, comment: ""))
        XCTAssertEqual(EquinoxFormatters.relativeDayLabel(skipped.addingDays(1), now: now, calendar: calendar),
                       String(localized: "Tomorrow", bundle: .equinox, comment: "Agenda section header"))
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

    func testRelativeTimeNeverShowsZeroMinutes() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let eventStart = now.addingTimeInterval(15)
        let expected = String(
            format: String(localized: "In %lld min", bundle: .equinox, comment: "Relative event time"),
            1
        )

        XCTAssertEqual(
            EquinoxFormatters.relativeTime(until: eventStart, from: now),
            expected
        )
    }

    func testAgendaCountdownKeepsMinutesAndRoundsOnceAtTheHourBoundary() {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let now = Date(timeIntervalSinceReferenceDate: 12 * 3600)
        let russian = Bundle.equinox.preferredLocalizations.first == "ru"
        let cases: [(TimeInterval, String, String)] = [
            (3540, "In 59 min", "Через 59 мин"),
            (3599, "In 1 h", "Через 1 ч"),
            (3600, "In 1 h", "Через 1 ч"),
            (3601, "In 1 h 1 min", "Через 1 ч 1 мин"),
            (6300, "In 1 h 45 min", "Через 1 ч 45 мин")
        ]
        for (seconds, en, ru) in cases {
            XCTAssertEqual(EquinoxFormatters.relativeTime(until: now.addingTimeInterval(seconds), from: now, calendar: calendar),
                           russian ? ru : en)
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
