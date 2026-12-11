import Foundation

enum EventDraftDefaults {
    static func replacingDay(of date: Date, with day: CalendarDate, calendar: Calendar) -> Date {
        guard day.isValid else { return date }
        // Rebuilding the same wall time can choose the other occurrence of a DST
        // repeated hour. Selecting the current day must preserve the exact instant.
        guard day != CalendarDate(date: date, calendar: calendar) else { return date }
        var components = calendar.dateComponents([.hour, .minute, .second], from: date)
        components.year = day.year
        components.month = day.monthIndex + 1
        components.day = day.day
        guard let resolved = calendar.date(from: components) else { return date }
        if CalendarDate(date: resolved, calendar: calendar) == day { return resolved }

        // In Nuuk the spring jump skips the final hour of a civil day. Foundation
        // moves 23:30 onto tomorrow. Move back by the clock change to keep 22:30
        // on the selected day. A completely skipped date cannot be selected.
        let zone = calendar.timeZone
        let offsetChange = zone.secondsFromGMT(for: resolved) - zone.secondsFromGMT(for: day.date(in: calendar))
        let earlier = resolved.addingTimeInterval(-Double(offsetChange))
        return CalendarDate(date: earlier, calendar: calendar) == day ? earlier : date
    }

    /// Picker bounds; the following midnight remains a valid exclusive event end.
    static func supportedDateRange(calendar: Calendar, startingOn day: CalendarDate = .minimumSupported) -> ClosedRange<Date> {
        let first = min(max(day, .minimumSupported), .maximumSupported)
        return first.date(in: calendar)...CalendarDate.maximumSupported
            .addingDays(1).date(in: calendar).addingTimeInterval(-1)
    }

    static func normalizedDates(
        calendar: Calendar,
        start: Date,
        end: Date,
        isAllDay: Bool,
        dateFieldCalendar: Calendar? = nil
    ) -> (start: Date, end: Date)? {
        guard start.timeIntervalSinceReferenceDate.isFinite,
              end.timeIntervalSinceReferenceDate.isFinite else { return nil }
        guard isAllDay else {
            return end > start ? (start, end) : nil
        }

        let fields = dateFieldCalendar ?? calendar
        let first = CalendarDate(date: start, calendar: fields)
        let last = CalendarDate(date: end, calendar: fields)
        guard first <= last, first.exists(in: calendar), last.exists(in: calendar) else { return nil }
        // Some days start at 01:00 after a midnight DST jump. Adding a day
        // preserves that hour and would include part of the following day.
        return (first.date(in: calendar), last.addingDays(1).date(in: calendar))
    }

    static func absoluteURL(from value: String) -> URL? {
        guard let url = URL(string: value), let scheme = url.scheme, !scheme.isEmpty else { return nil }
        if scheme.lowercased() == "http" || scheme.lowercased() == "https" {
            guard let host = url.host(), !host.isEmpty else { return nil }
        }
        return url
    }

    static func normalizedRecurrenceEnd(
        calendar: Calendar,
        eventStart: Date,
        selectedEnd: Date
    ) -> Date? {
        let eventStartDay = calendar.startOfDay(for: eventStart)
        let selectedEndDay = calendar.startOfDay(for: selectedEnd)
        guard selectedEndDay >= eventStartDay else { return nil }
        let last = CalendarDate(date: selectedEnd, calendar: calendar)
        return EventFetchRange.queryEnd(after: last, calendar: calendar).addingTimeInterval(-1)
    }

    static func defaultStartAndEnd(
        calendar: Calendar,
        initialDate: CalendarDate?,
        now: Date = Date()
    ) -> (start: Date, end: Date) {
        let roundedNow = roundedUpToHalfHour(now, calendar: calendar)
        let roundedStart: Date
        if let initial = initialDate, initial != CalendarDate(date: now, calendar: calendar) {
            roundedStart = replacingDay(of: roundedNow, with: initial, calendar: calendar)
        } else {
            roundedStart = roundedNow
        }
        let supported = supportedDateRange(calendar: calendar)
        let start = min(max(roundedStart, supported.lowerBound), supported.upperBound)
        let end = calendar.date(byAdding: .minute, value: 60, to: start) ?? start
        return (start, min(end, supported.upperBound.addingTimeInterval(1)))
    }

    static func endDatePreservingDuration(
        previousStart: Date,
        previousEnd: Date,
        newStart: Date,
        calendar: Calendar,
        isAllDay: Bool = false
    ) -> Date {
        if isAllDay {
            // The draft's end day is inclusive; hidden clock values must not add a day.
            guard previousStart.timeIntervalSinceReferenceDate.isFinite,
                  previousEnd.timeIntervalSinceReferenceDate.isFinite,
                  newStart.timeIntervalSinceReferenceDate.isFinite else { return newStart }
            let exclusiveEnd = CalendarDate(date: previousEnd, calendar: calendar).addingDays(1).date(in: calendar)
            let dayCount = allDayEventDayCount(start: previousStart, end: exclusiveEnd, calendar: calendar)
            let first = CalendarDate(date: newStart, calendar: calendar)
            var last = first.addingDays(dayCount - 1)
            var occupied = first.existingDayCount(through: last, in: calendar)
            while occupied < dayCount {
                last = last.addingDays(dayCount - occupied)
                occupied = first.existingDayCount(through: last, in: calendar)
            }
            return last.date(in: calendar)
        }

        let duration = previousEnd.timeIntervalSince(previousStart)
        if duration.isFinite, duration > 0 {
            let preservedEnd = newStart.addingTimeInterval(duration)
            if preservedEnd.timeIntervalSinceReferenceDate.isFinite, preservedEnd > newStart {
                return preservedEnd
            }
        }

        if let fallback = calendar.date(byAdding: .minute, value: 60, to: newStart), fallback > newStart {
            return fallback
        }
        return newStart.addingTimeInterval(60 * 60)
    }

    static func recurrenceDraft(fromIndex index: Int, endDateIndex: Int, endDate: Date) -> RecurrenceDraft? {
        guard index > 0 else { return nil }
        let frequency: RecurrenceFrequency
        switch index {
        case 1: frequency = .daily
        case 2: frequency = .weekly
        case 3: frequency = .biweekly
        case 4: frequency = .monthly
        default: frequency = .yearly
        }
        let resolvedEndDate = endDateIndex == 1 ? endDate : nil
        return RecurrenceDraft(frequency: frequency, endDate: resolvedEndDate)
    }

    static func endDateAfterChangingAllDay(
        start: Date,
        end: Date,
        isAllDay: Bool,
        calendar: Calendar,
        originalTimedDates: (start: Date, end: Date)? = nil
    ) -> Date {
        let lastSupportedTime = supportedDateRange(calendar: calendar).upperBound
        if isAllDay {
            // A timed interval ending at midnight does not occupy that day.
            if end > start, end == calendar.startOfDay(for: end) {
                return min(max(start, end.addingTimeInterval(-1)), lastSupportedTime)
            }
            return min(end, lastSupportedTime)
        }

        let lastDay = CalendarDate(date: end, calendar: calendar)
        let exclusiveEnd = lastDay.addingDays(1).date(in: calendar)
        if let original = originalTimedDates, original.end > original.start {
            // Restore the chosen time on the inclusive last day. A timed end at
            // the next day boundary belongs just outside the occupied dates.
            let timedEnd = original.end == calendar.startOfDay(for: original.end)
                ? exclusiveEnd
                : replacingDay(of: original.end, with: lastDay, calendar: calendar)
            if timedEnd > start { return timedEnd }
            // A skipped hour can move the start past the chosen end clock time.
            // Keep the original duration when it still fits the selected dates.
            let movedEnd = endDatePreservingDuration(previousStart: original.start, previousEnd: original.end,
                                                     newStart: start, calendar: calendar)
            if calendar.isDate(movedEnd, inSameDayAs: end) || movedEnd == exclusiveEnd {
                return movedEnd
            }
        }
        let fallback = endDatePreservingDuration(
            previousStart: start, previousEnd: end, newStart: start, calendar: calendar
        )
        let supportedEnd = lastSupportedTime.addingTimeInterval(1)
        return min(fallback, supportedEnd, exclusiveEnd > start ? exclusiveEnd : supportedEnd)
    }

    static func alertOffset(forPickerIndex index: Int) -> TimeInterval? {
        let offsets: [TimeInterval?] = [nil, 0, -300, -600, -900, -1800, -3600, -7200, -86400, -172800]
        guard offsets.indices.contains(index) else { return nil }
        return offsets[index]
    }

    private static func roundedUpToHalfHour(_ date: Date, calendar: Calendar) -> Date {
        let halfHour: TimeInterval = 30 * 60
        let zone = calendar.timeZone
        var start = date
        while true {
            let offset = zone.secondsFromGMT(for: start)
            let localSeconds = start.timeIntervalSinceReferenceDate + Double(offset)
            let boundary = Date(timeIntervalSinceReferenceDate: floor(localSeconds / halfHour) * halfHour - Double(offset))
            let candidate = boundary < start ? boundary.addingTimeInterval(halfHour) : boundary
            // A clock change can skip the candidate or expose an earlier local half hour.
            guard zone.secondsFromGMT(for: candidate) != offset,
                  let change = zone.nextDaylightSavingTimeTransition(after: start),
                  change > start, change <= candidate else { return candidate }
            start = change
        }
    }
}
