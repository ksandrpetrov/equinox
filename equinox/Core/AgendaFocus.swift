import Foundation

enum AgendaEventTemporalState: Equatable {
    case notApplicable
    case past
    case ongoing
    case upcoming
}

enum AgendaFocus {
    /// Keep month-button bursts responsive; only the final destination needs an agenda refresh.
    static let navigationCoalescingDelay: Duration = .milliseconds(120)

    /// The view always includes the selected day, even when it has no events.
    /// A missing day means navigation has changed before the displayed sections caught up.
    static func focusEventID(
        from firstDate: CalendarDate,
        in sections: [(date: CalendarDate, events: [DayEvent])],
        now: Date = Date()
    ) -> String? {
        guard let first = sections.firstIndex(where: { $0.date == firstDate }) else { return nil }
        for section in sections[first...] {
            if let id = focusEventID(in: section.events, now: now) { return id }
        }
        return nil
    }

    /// Timed event to scroll to: ongoing first, else next upcoming; nil → scroll to day header.
    static func focusEventID(in events: [DayEvent], now: Date = Date()) -> String? {
        // Every ongoing event started before every upcoming one. Keep the first
        // displayed event when two eligible starts are equal.
        events.lazy.filter {
            switch temporalState(for: $0, now: now) {
            case .ongoing, .upcoming: true
            case .past, .notApplicable: false
            }
        }.min { $0.slotStartDate < $1.slotStartDate }?.id
    }

    static func temporalState(for event: DayEvent, now: Date = Date()) -> AgendaEventTemporalState {
        guard !event.displaysAsAllDay, event.participationStatus != .declined else {
            return .notApplicable
        }
        if event.slotEndDate <= now { return .past }
        if event.slotStartDate <= now { return .ongoing }
        return .upcoming
    }
}
