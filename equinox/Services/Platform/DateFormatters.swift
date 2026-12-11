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
        let first = shortTime(start, timeZone: timeZone)
        guard start != end else { return first }
        return intervalLabel(first, shortTime(end, timeZone: timeZone),
                             offsets: clockChangeOffsets(from: start, to: end, timeZone: timeZone))
    }

    /// Qualify both clock readings when an interval spans a change in the display time zone's offset.
    static func clockChangeOffsets(from start: Date, to end: Date, timeZone: TimeZone) -> (start: String, end: String)? {
        guard end > start, timeZone.secondsFromGMT(for: start) != timeZone.secondsFromGMT(for: end) else { return nil }
        let offset = formatter(key: "zone.shortGMT", timeZone: timeZone) { $0.dateFormat = "O" }
        return (offset.string(from: start), offset.string(from: end))
    }

    private static func intervalLabel(_ first: String, _ last: String, offsets: (start: String, end: String)?,
                                      separator: String = " – ") -> String {
        guard let offsets else { return first + separator + last }
        return "\(first) \(offsets.start)\(separator)\(last) \(offsets.end)"
    }

    static func dayEventSummary(_ event: DayEvent, calendar: Calendar) -> String {
        let preview = dayEventPreview(event, calendar: calendar)
        return "\(preview.time) · \(preview.title)"
    }

    static func eventTitle(_ title: String) -> String {
        singleLineEventTitle(title) ?? String(localized: "Untitled event", bundle: .equinox, comment: "Calendar event without a title")
    }

    static func joinMeetingLabel(for event: DayEvent, calendar: Calendar, calendarTitle: String) -> String {
        if let title = singleLineEventTitle(event.title) {
            return String(format: String(localized: "Join meeting “%@”", bundle: .equinox,
                                         comment: "Join action for a specific event, including its title"), title)
        }
        let action = String(localized: "Join Meeting", bundle: .equinox, comment: "")
        return [action, eventInterval(for: event, calendar: calendar), calendarTitle]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private static func singleLineEventTitle(_ title: String) -> String? {
        let lines = title.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    static func dayEventPreview(_ event: DayEvent, calendar: Calendar) -> (time: String, title: String) {
        let time: String
        if event.displaysAsAllDay {
            time = String(localized: "All-day", bundle: .equinox, comment: "")
        } else if event.startDate < event.slotStartDate && event.endDate > event.slotEndDate {
            time = String(localized: "Continues", bundle: .equinox, comment: "An event spans this entire day segment")
        } else if event.startDate < event.slotStartDate {
            let end = shortTime(event.endDate, timeZone: calendar.timeZone)
            time = String(format: String(localized: "Ends %@", bundle: .equinox, comment: ""), end)
        } else {
            time = shortTime(event.startDate, timeZone: calendar.timeZone)
        }
        return (time, eventTitle(event.title))
    }

    static func eventDuration(from start: Date, to end: Date, isAllDay: Bool, calendar: Calendar,
                              locale: Locale = appLocale) -> String? {
        guard end > start else { return nil }
        var localizedCalendar = calendar
        localizedCalendar.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = localizedCalendar
        if isAllDay {
            let days = allDayEventDayCount(start: start, end: end, calendar: calendar)
            formatter.allowedUnits = [.day]
            formatter.unitsStyle = .full
            return formatter.string(from: DateComponents(day: days))
        }
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .short
        return formatter.string(from: end.timeIntervalSince(start))
    }

    static func eventDurationLabel(for event: DayEvent, calendar: Calendar) -> String? {
        if event.isEventAllDay {
            let last = inclusiveAllDayEnd(start: event.startDate, end: event.endDate, calendar: calendar)
            if calendar.isSameCivilDay(event.startDate, last) { return nil }
        }
        return eventDuration(from: event.startDate, to: event.endDate, isAllDay: event.isEventAllDay, calendar: calendar)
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
        let first = formatter.string(from: start)
        if start == end { return first }
        let sameDay = formatter.calendar.isSameCivilDay(start, end)
        let last = sameDay ? shortTime(end, timeZone: timeZone) : formatter.string(from: end)
        return intervalLabel(first, last, offsets: clockChangeOffsets(from: start, to: end, timeZone: timeZone),
                             separator: splitOvernight && !sameDay ? " –\n" : " – ")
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

    static func agendaWeekday(_ day: CalendarDate, locale: Locale = appLocale,
                              capitalization: FormatStyleCapitalizationContext = .beginningOfSentence) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: civilCalendar, timeZone: .gmt,
                                     capitalizationContext: capitalization).weekday(.wide)
        return style.format(day.date(in: civilCalendar))
    }

    static func relativeDayLabel(_ day: CalendarDate, now: Date, calendar: Calendar) -> String? {
        let today = CalendarDate(date: now, calendar: calendar)
        if day == today { return String(localized: "Today", bundle: .equinox, comment: "") }
        let direction = day < today ? -1 : 1
        // Step through civil labels: a date-line change can repeat a day or skip one entirely.
        var neighbor = today.addingDays(direction)
        while neighbor.isValid && !neighbor.exists(in: calendar) {
            neighbor = neighbor.addingDays(direction)
        }
        guard neighbor.isValid, day == neighbor else { return nil }
        return direction < 0
            ? String(localized: "Yesterday", bundle: .equinox, comment: "Day before today in the calendar")
            : String(localized: "Tomorrow", bundle: .equinox, comment: "Agenda section header")
    }

    static func weekdaySymbols() -> [String] {
        formatter(key: "weekday.shortStandalone") { _ in }.shortStandaloneWeekdaySymbols
    }

    static func relativeTime(until eventStart: Date, from now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) -> String? {
        guard calendar.isSameCivilDay(eventStart, now),
              let duration = agendaDuration(eventStart.timeIntervalSince(now)) else { return nil }
        return String(format: String(localized: "In %@", bundle: .equinox, comment: "Time until an upcoming event"), duration)
    }

    static func timeRemaining(until end: Date, from now: Date, calendar: Calendar) -> String? {
        let interval = end.timeIntervalSince(now)
        // A date is easier to scan than a countdown spanning several days.
        if interval >= 24 * 3600 && !calendar.isSameCivilDay(end, now) {
            let style = Date.FormatStyle(locale: appLocale, calendar: calendar, timeZone: calendar.timeZone)
                .day().month(.abbreviated)
            let sameYear = calendar.component(.year, from: end) == calendar.component(.year, from: now)
            let date = (sameYear ? style : style.year()).format(end)
            return String(format: String(localized: "Ends %@", bundle: .equinox, comment: "End date of an ongoing multi-day event"), date)
        }
        guard let duration = agendaDuration(interval) else { return nil }
        return String(format: String(localized: "%@ left", bundle: .equinox, comment: "Time left in an ongoing event"), duration)
    }

    private static func agendaDuration(_ interval: TimeInterval) -> String? {
        guard interval.isFinite, interval > 0 else { return nil }
        let minutes = Int(ceil(interval / 60))
        if minutes < 60 {
            return String(format: String(localized: "%lld min", bundle: .equinox, comment: "Compact duration in minutes"), minutes)
        }
        let (hours, remainingMinutes) = minutes.quotientAndRemainder(dividingBy: 60)
        if remainingMinutes == 0 {
            return String(format: String(localized: "%lld h", bundle: .equinox, comment: "Compact duration in hours"), hours)
        }
        return String(format: String(localized: "%lld h %lld min", bundle: .equinox, comment: "Compact duration in hours and minutes"),
                      hours, remainingMinutes)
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
