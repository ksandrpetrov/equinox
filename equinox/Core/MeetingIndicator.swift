import Foundation

enum MeetingIndicator {
    private static let defaultLookaheadMinutes = 30

    /// The ongoing or next call to highlight, across every local date visited in the lookahead.
    static func nextUrgentMeetingID(
        eventsByDate: [CalendarDate: [DayEvent]],
        now: Date = Date(),
        calendar: Calendar = .equinoxGregorian(),
        lookaheadMinutes: Int = defaultLookaheadMinutes
    ) -> String? {
        guard !eventsByDate.isEmpty, lookaheadMinutes >= 0 else { return nil }
        let end = calendar.date(byAdding: .minute, value: lookaheadMinutes, to: now) ?? now
        var next: DayEvent?
        var instant = now
        while instant <= end {
            let day = CalendarDate(date: instant, calendar: calendar)
            for event in eventsByDate[day] ?? [] where isJoinActionUrgent(event, now: now, through: end) {
                if let next, next.slotStartDate <= event.slotStartDate { continue }
                next = event
            }
            guard let boundary = calendar.equinoxDaySegment(for: instant)?.end else { break }
            instant = boundary
        }
        return next?.id
    }

    /// The panel shows timed events starting and ending. The menu bar only shows whether any call is urgent.
    static func nextRefreshBeforeMidnight(
        eventsByDate: [CalendarDate: [DayEvent]], now: Date, calendar: Calendar, panelIsVisible: Bool = false
    ) -> Date? {
        guard !eventsByDate.isEmpty, let today = calendar.equinoxDaySegment(for: now) else { return nil }
        var nextChange = today.end
        var lastActiveEnd: Date?
        for dayStart in [today.start, today.end] {
            let day = CalendarDate(date: dayStart, calendar: calendar)
            guard let events = eventsByDate[day] else { continue }
            for event in events where panelIsVisible || event.joinURL != nil {
                let boundary: Date
                switch AgendaFocus.temporalState(for: event, now: now) {
                case .upcoming: boundary = event.slotStartDate
                case .ongoing: boundary = event.slotEndDate
                case .past, .notApplicable: continue
                }
                if panelIsVisible { nextChange = min(nextChange, boundary) }
                guard event.joinURL != nil else { continue }
                // A partial slot on the next local day only participates once
                // the lookahead reaches that day, even if the event began earlier.
                let begins = event.slotStartDate.addingTimeInterval(-TimeInterval(defaultLookaheadMinutes * 60))
                if begins > now {
                    nextChange = min(nextChange, begins)
                } else if !panelIsVisible {
                    lastActiveEnd = max(lastActiveEnd ?? event.slotEndDate, event.slotEndDate)
                }
            }
        }
        let next = lastActiveEnd ?? nextChange
        return next < today.end ? next : nil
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
