import Foundation

enum MeetingIndicator {
    private static let defaultLookaheadMinutes = 30

    /// Returns whether any timed event with a join URL overlaps the next `lookaheadMinutes`.
    static func shouldShow(
        eventsByDate: [CalendarDate: [DayEvent]],
        now: Date = Date(),
        calendar: Calendar = .equinoxGregorian(),
        lookaheadMinutes: Int = defaultLookaheadMinutes
    ) -> Bool {
        guard !eventsByDate.isEmpty, lookaheadMinutes >= 0 else { return false }
        let end = calendar.date(byAdding: .minute, value: lookaheadMinutes, to: now) ?? now
        var instant = now
        while instant <= end {
            let day = CalendarDate(date: instant, calendar: calendar)
            if let events = eventsByDate[day],
               events.contains(where: { isJoinActionUrgent($0, now: now, through: end) }) {
                return true
            }
            guard let boundary = calendar.equinoxDaySegment(for: instant)?.end else { break }
            instant = boundary
        }
        return false
    }

    /// While the panel and clock are hidden, recheck when a meeting can first
    /// become urgent or the last currently urgent meeting ends. Midnight has
    /// its own refresh, including on days that skip or repeat local hours.
    static func nextRefreshBeforeMidnight(
        eventsByDate: [CalendarDate: [DayEvent]], now: Date, calendar: Calendar
    ) -> Date? {
        guard !eventsByDate.isEmpty, let today = calendar.equinoxDaySegment(for: now) else { return nil }
        var firstUpcoming: Date?
        var lastActiveEnd: Date?
        for dayStart in [today.start, today.end] {
            let day = CalendarDate(date: dayStart, calendar: calendar)
            guard let events = eventsByDate[day] else { continue }
            for event in events where isEligible(event, now: now) {
                // A partial slot on the next local day only participates once
                // the lookahead reaches that day, even if the event began earlier.
                let begins = event.slotStartDate.addingTimeInterval(-TimeInterval(defaultLookaheadMinutes * 60))
                if begins <= now {
                    lastActiveEnd = max(lastActiveEnd ?? event.slotEndDate, event.slotEndDate)
                } else {
                    firstUpcoming = min(firstUpcoming ?? begins, begins)
                }
            }
        }
        guard let next = lastActiveEnd ?? firstUpcoming, next < today.end else { return nil }
        return next
    }

    static func isJoinActionUrgent(
        _ event: DayEvent,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        lookaheadMinutes: Int = defaultLookaheadMinutes
    ) -> Bool {
        guard lookaheadMinutes >= 0 else { return false }
        let end = calendar.date(byAdding: .minute, value: lookaheadMinutes, to: now) ?? now
        return isJoinActionUrgent(event, now: now, through: end)
    }

    private static func isJoinActionUrgent(_ event: DayEvent, now: Date, through end: Date) -> Bool {
        event.slotStartDate <= end && isEligible(event, now: now)
    }

    private static func isEligible(_ event: DayEvent, now: Date) -> Bool {
        guard event.joinURL != nil else { return false }
        switch AgendaFocus.temporalState(for: event, now: now) {
        case .ongoing, .upcoming: return true
        case .past, .notApplicable: return false
        }
    }
}
