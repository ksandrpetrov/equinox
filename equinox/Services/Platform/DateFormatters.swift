import Foundation

enum EquinoxFormatters {
    // A civil label must retain its weekday and numeral even when a time zone
    // skipped the whole date. UTC is only the carrier for these date-only strings.
    private static let civilCalendar = Calendar.equinoxGregorian(timeZone: .gmt)
    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var cachedLocaleIdentifier: String?
    private nonisolated(unsafe) static var cachedTimeZoneIdentifier: String?
    private nonisolated(unsafe) static var formatters: [String: DateFormatter] = [:]

    static var appLocale: Locale {
        EquinoxLocalization.shared.language.locale(matching: .autoupdatingCurrent)
    }

    static func invalidateCache() {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        formatters.removeAll()
        cachedLocaleIdentifier = nil
        cachedTimeZoneIdentifier = nil
    }

    static func formatter(
        key: String,
        locale: Locale = appLocale,
        timeZone: TimeZone = .autoupdatingCurrent,
        configure: (DateFormatter) -> Void
    ) -> DateFormatter {
        let localeID = locale.identifier
        cacheLock.lock()
        defer { cacheLock.unlock() }

        if cachedLocaleIdentifier != localeID || cachedTimeZoneIdentifier != timeZone.identifier {
            formatters.removeAll()
            cachedLocaleIdentifier = localeID
            cachedTimeZoneIdentifier = timeZone.identifier
        }

        if let existing = formatters[key] {
            return existing
        }

        let formatter = makeFormatter(
            locale: locale,
            timeZone: timeZone,
            configure: configure
        )
        formatters[key] = formatter
        return formatter
    }

    static func makeFormatter(
        locale: Locale,
        timeZone: TimeZone,
        configure: (DateFormatter) -> Void
    ) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = Calendar.equinoxGregorian(locale: locale, timeZone: timeZone)
        formatter.timeZone = timeZone
        configure(formatter)
        return formatter
    }

    static func timeRange(from start: Date, to end: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        "\(shortTime(start, timeZone: timeZone)) – \(shortTime(end, timeZone: timeZone))"
    }

    static func eventDuration(from start: Date, to end: Date, isAllDay: Bool, calendar: Calendar,
                              locale: Locale = appLocale) -> String? {
        guard end > start else { return nil }
        var localizedCalendar = calendar
        localizedCalendar.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = localizedCalendar
        if isAllDay {
            // Count local days up to the exclusive end, including days shorter than 24 hours.
            guard let first = calendar.ordinality(of: .day, in: .era, for: start),
                  let pastLast = calendar.ordinality(of: .day, in: .era, for: end) else { return nil }
            formatter.allowedUnits = [.day]
            formatter.unitsStyle = .full
            return formatter.string(from: DateComponents(day: pastLast - first))
        }
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .short
        return formatter.string(from: end.timeIntervalSince(start))
    }

    static func shortTime(_ date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        formatter(key: "time.short", timeZone: timeZone) { $0.timeStyle = .short; $0.dateStyle = .none }
            .string(from: date)
    }

    static func mediumDateTime(from start: Date, to end: Date, timeZone: TimeZone = .autoupdatingCurrent,
                               splitOvernight: Bool = false) -> String {
        let formatter = formatter(key: "datetime.medium", timeZone: timeZone) {
            $0.dateStyle = .medium
            $0.timeStyle = .short
        }
        if formatter.calendar.isSameCivilDay(start, end) {
            return "\(formatter.string(from: start)) – \(shortTime(end, timeZone: timeZone))"
        }
        let separator = splitOvernight ? " –\n" : " – "
        return formatter.string(from: start) + separator + formatter.string(from: end)
    }

    static func eventInterval(for event: DayEvent, calendar: Calendar, splitOvernight: Bool = false) -> String {
        guard event.isEventAllDay else {
            return mediumDateTime(from: event.startDate, to: event.endDate, timeZone: calendar.timeZone,
                                  splitOvernight: splitOvernight)
        }
        let formatter = formatter(key: "date.medium", timeZone: calendar.timeZone) { $0.dateStyle = .medium }
        let lastDay = inclusiveAllDayEnd(start: event.startDate, end: event.endDate, calendar: calendar)
        let first = formatter.string(from: event.startDate)
        let dates = calendar.isSameCivilDay(event.startDate, lastDay)
            ? first : "\(first) – \(formatter.string(from: lastDay))"
        return "\(String(localized: "All-day", bundle: .equinox, comment: "")) · \(dates)"
    }

    static func fullDate(_ day: CalendarDate, locale: Locale = appLocale) -> String {
        let style = Date.FormatStyle(date: .complete, time: .omitted, locale: locale, calendar: civilCalendar,
                                     timeZone: .gmt, capitalizationContext: .beginningOfSentence)
        return style.format(day.date(in: civilCalendar))
    }

    static func compactWeekdayDate(_ day: CalendarDate, locale: Locale = appLocale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: civilCalendar, timeZone: .gmt,
                                     capitalizationContext: .beginningOfSentence)
            .weekday(.abbreviated).day().month(.abbreviated).year()
        return style.format(day.date(in: civilCalendar))
    }

    static func agendaHeader(_ day: CalendarDate, locale: Locale = appLocale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: civilCalendar, timeZone: .gmt).month(.abbreviated).day()
        return style.format(day.date(in: civilCalendar))
    }

    static func dateRange(from first: CalendarDate, through last: CalendarDate, locale: Locale = appLocale) -> String {
        let style = Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: civilCalendar, timeZone: .gmt)
        return style.format(first.date(in: civilCalendar)..<last.date(in: civilCalendar))
    }

    static func agendaDayRange(for event: DayEvent, calendar: Calendar) -> String? {
        let first = CalendarDate(date: event.startDate, calendar: calendar)
        let last = CalendarDate(date: inclusiveAllDayEnd(start: event.startDate, end: event.endDate, calendar: calendar),
                                calendar: calendar)
        guard first < last else { return nil }
        let locale = calendar.locale ?? appLocale
        if first.year != last.year { return dateRange(from: first, through: last, locale: locale) }
        let style = Date.IntervalFormatStyle(locale: locale, calendar: civilCalendar, timeZone: .gmt)
            .month(.abbreviated).day()
        return style.format(first.date(in: civilCalendar)..<last.date(in: civilCalendar))
    }

    static func agendaWeekday(_ day: CalendarDate, locale: Locale = appLocale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: civilCalendar, timeZone: .gmt).weekday(.wide)
        return style.format(day.date(in: civilCalendar)).capitalized(with: locale)
    }

    static func relativeDayLabel(_ day: CalendarDate, now: Date, calendar: Calendar) -> String? {
        let today = CalendarDate(date: now, calendar: calendar)
        if day == today { return String(localized: "Today", bundle: .equinox, comment: "") }
        guard day > today, day == CalendarDate(date: today.addingDays(1).date(in: calendar), calendar: calendar) else { return nil }
        return String(localized: "Tomorrow", bundle: .equinox, comment: "Agenda section header")
    }

    static func weekdaySymbols() -> [String] {
        formatter(key: "weekday.shortStandalone") { _ in }.shortStandaloneWeekdaySymbols
    }

    static func relativeTime(until eventStart: Date, from now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) -> String? {
        guard calendar.isSameCivilDay(eventStart, now) else { return nil }
        if eventStart <= now {
            return nil
        }
        let interval = eventStart.timeIntervalSince(now)
        let minutes = max(1, Int(ceil(interval / 60)))
        if minutes < 60 {
            return String(format: String(localized: "In %lld min", bundle: .equinox, comment: "Relative event time"), minutes)
        }
        let (hours, remainingMinutes) = minutes.quotientAndRemainder(dividingBy: 60)
        if remainingMinutes == 0 {
            return String(format: String(localized: "In %lld h", bundle: .equinox, comment: "Relative event time hours"), hours)
        }
        return String(format: String(localized: "In %lld h %lld min", bundle: .equinox, comment: "Hours and minutes until an event"),
                      hours, remainingMinutes)
    }

    static func relativeTimeDuringEvent() -> String {
        String(localized: "Now", bundle: .equinox, comment: "Event happening now")
    }

    static func eventCount(_ count: Int) -> String {
        String(
            format: String(localized: "%lld events", bundle: .equinox, comment: "Event count"),
            locale: appLocale, arguments: [Int64(count)]
        )
    }

    static func calendarTitlesWithSource(in entries: [CalendarListEntry]) -> [String: String] {
        let byTitle = Dictionary(grouping: entries.compactMap(\.calendar)) {
            $0.title.folding(options: .caseInsensitive, locale: appLocale)
        }
        var titles: [String: String] = [:]
        for calendars in byTitle.values where Set(calendars.map(\.sourceTitle)).count > 1 {
            for calendar in calendars where !calendar.sourceTitle.isEmpty {
                titles[calendar.id] = String(
                    format: String(localized: "%@ (%@)", bundle: .equinox, comment: "Calendar and source when calendars share a name"),
                    calendar.title, calendar.sourceTitle
                )
            }
        }
        return titles
    }
}
