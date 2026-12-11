import Foundation

struct EventLayoutInput: Sendable {
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
}

struct EventDaySlot: Sendable, Equatable {
    let dayStart: Date
    /// Identifies a timed row when the clock visits its civil date twice.
    let segmentStart: Date
    let startDate: Date
    let endDate: Date
    let displaysAsAllDay: Bool
}

/// EventKit on macOS can return 23:59:59 for an all-day end, while imported
/// events can use the following midnight. Both identify the same last day.
func inclusiveAllDayEnd(start: Date, end: Date, calendar: Calendar) -> Date {
    calendar.startOfDay(for: max(start, end.addingTimeInterval(-1)))
}

/// EventKit uses either an exclusive midnight or the final second of the last day.
func allDayEventDayCount(start: Date, end: Date, calendar: Calendar) -> Int {
    let first = CalendarDate(date: start, calendar: calendar)
    let lastInstant = max(start, end.addingTimeInterval(-1))
    let last = CalendarDate(date: lastInstant, calendar: calendar)
    return max(1, first.existingDayCount(through: last, in: calendar))
}

/// Buckets a single event into per-day slots within a fetch range.
func layoutEventDaySlots(
    event: EventLayoutInput,
    rangeStart: Date,
    rangeEnd: Date,
    calendar: Calendar
) -> [EventDaySlot] {
    guard event.startDate.timeIntervalSinceReferenceDate.isFinite,
          event.endDate.timeIntervalSinceReferenceDate.isFinite,
          rangeStart.timeIntervalSinceReferenceDate.isFinite,
          rangeEnd.timeIntervalSinceReferenceDate.isFinite else { return [] }
    var slotStart = max(event.startDate, rangeStart)
    let end = min(event.endDate, rangeEnd)
    guard slotStart < end else {
        // An imported timed VEVENT without DTEND can represent a single instant.
        guard !event.isAllDay, event.startDate == event.endDate,
              rangeStart <= event.startDate, event.startDate < rangeEnd else { return [] }
        guard let day = calendar.equinoxDaySegment(for: event.startDate) else { return [] }
        return [EventDaySlot(dayStart: day.dayStart, segmentStart: day.start,
                             startDate: event.startDate, endDate: event.endDate, displaysAsAllDay: false)]
    }

    var slots: [EventDaySlot] = []
    while slotStart < end {
        guard let day = calendar.equinoxDaySegment(for: slotStart) else { break }
        let slotEnd = min(end, day.end)
        defer { slotStart = slotEnd }
        let dayStart = day.dayStart
        if event.isAllDay, day.bordersDateRollback {
            // EventKit all-day dates are inclusive civil labels. A repeated evening outside
            // those dates adds no row, and two visits to the same date share one all-day row.
            let first = calendar.startOfDay(for: event.startDate)
            let last = inclusiveAllDayEnd(start: event.startDate, end: event.endDate, calendar: calendar)
            guard first <= dayStart, dayStart <= last else { continue }
            if day.start != dayStart, let index = slots.lastIndex(where: { $0.dayStart == dayStart }) {
                slots[index] = EventDaySlot(dayStart: dayStart, segmentStart: dayStart, startDate: slots[index].startDate,
                                            endDate: slotEnd, displaysAsAllDay: true)
                continue
            }
        }
        let isFullDay = event.isAllDay || (slotStart == dayStart && slotEnd == day.end && !day.bordersDateRollback &&
            calendar.repeatedSegment(afterMidnight: slotEnd)?.dayStart != dayStart)
        slots.append(EventDaySlot(dayStart: dayStart, segmentStart: event.isAllDay ? dayStart : day.start,
                                  startDate: slotStart, endDate: slotEnd, displaysAsAllDay: isFullDay))
    }
    return slots
}

struct EventSortKey: Sendable {
    let isEventAllDay: Bool
    let isSlotAllDay: Bool
    let calendarTitle: String
    let startDate: Date
    let title: String
    let stableIdentifier: String
}

/// Sort order for events displayed on a single day (all-day first, then by start time, then calendar title).
func precedesInDisplayOrder(_ lhs: EventSortKey, _ rhs: EventSortKey) -> Bool {
    if lhs.isEventAllDay && rhs.isEventAllDay {
        return precedesByStableTextOrder(lhs, rhs)
    }
    if lhs.isEventAllDay && !rhs.isEventAllDay { return true }
    if !lhs.isEventAllDay && rhs.isEventAllDay { return false }
    if lhs.isSlotAllDay && rhs.isSlotAllDay {
        return precedesByStableTextOrder(lhs, rhs)
    }
    if lhs.isSlotAllDay { return true }
    if rhs.isSlotAllDay { return false }
    if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
    return precedesByStableTextOrder(lhs, rhs)
}

private func precedesByStableTextOrder(_ lhs: EventSortKey, _ rhs: EventSortKey) -> Bool {
    for pair in [(lhs.calendarTitle, rhs.calendarTitle), (lhs.title, rhs.title)] {
        // Identical bytes need no localized collation. Foundation can order
        // composed and decomposed spellings even when Swift String equality holds.
        if pair.0.utf8.elementsEqual(pair.1.utf8) { continue }
        switch pair.0.localizedStandardCompare(pair.1) {
        case .orderedAscending:
            return true
        case .orderedDescending:
            return false
        case .orderedSame:
            if pair.0 != pair.1 { return pair.0 < pair.1 }
        }
    }
    return lhs.stableIdentifier < rhs.stableIdentifier
}
