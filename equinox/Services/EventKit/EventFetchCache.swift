import Foundation

/// Incremental EventKit fetch cache and selected-calendar filtering for `CalendarStore`.
struct EventFetchCache {
    struct QueryResult {
        let days: IndexSet
        let events: [Date: [DayEvent]]
    }

    struct FetchPlan {
        let dayJulians: IndexSet
        fileprivate let generation: UUID

        var queryChunks: [(first: CalendarDate, last: CalendarDate)] {
            dayJulians.rangeView.flatMap { days in
                EventFetchRange.chunks(first: CalendarDate(julian: days.lowerBound),
                                       last: CalendarDate(julian: days.upperBound - 1))
            }
        }
    }

    private(set) var eventsForDate: [CalendarDate: [DayEvent]] = [:]
    private(set) var selectedCalendarEvents: [CalendarDate: [DayEvent]] = [:]
    private(set) var fetchedDayJulians = IndexSet()
    private var previouslyFetchedJulians = IndexSet()
    private var generation = UUID()
    var revision: UUID { generation }
    var lastFetchError: CalendarErrorMessage?

    mutating func clearEvents() {
        invalidate()
        selectedCalendarEvents = [:]
        lastFetchError = nil
    }

    /// Keep the published snapshot for display. Staged rows cannot be reused in the new generation.
    mutating func invalidate() {
        generation = UUID()
        eventsForDate = [:]
        previouslyFetchedJulians = IndexSet()
        fetchedDayJulians = IndexSet()
    }

    /// Plans an inclusive calendar-day fetch without changing the last successful snapshot.
    func prepareFetchRange(first: CalendarDate, last: CalendarDate, refetch: Bool) -> FetchPlan? {
        guard first.isValid, last.isValid, first <= last else { return nil }
        let dateRange = first.julian..<(last.julian + 1)
        if !refetch, previouslyFetchedJulians.contains(integersIn: dateRange) {
            return nil
        }

        var days = IndexSet(integersIn: dateRange)
        if !refetch { days.subtract(previouslyFetchedJulians) }
        return FetchPlan(dayJulians: days, generation: generation)
    }

    mutating func commitFetch(chunks: [QueryResult], plan: FetchPlan, calendar: Calendar) -> Bool {
        guard plan.generation == generation else { return false }
        let datesToReplace = eventsForDate.keys.filter { plan.dayJulians.contains($0.julian) }
        for date in datesToReplace {
            eventsForDate.removeValue(forKey: date)
        }
        for chunk in chunks {
            // A midnight rollback can put part of a neighboring day inside a Date predicate.
            // Only the civil days owned by this query may replace complete cached rows.
            let days = chunk.days.intersection(plan.dayJulians)
            for (date, events) in chunk.events {
                let day = CalendarDate(date: date, calendar: calendar)
                guard days.contains(day.julian) else { continue }
                eventsForDate[day] = events
            }
        }

        previouslyFetchedJulians.formUnion(plan.dayJulians)
        lastFetchError = nil
        return true
    }

    /// Each query is restricted to the selected calendars. Publish their existing
    /// arrays together once both the visible range and meeting-monitor range are ready.
    mutating func publishFetchedEvents(inside ranges: [(first: CalendarDate, last: CalendarDate)]) -> Bool {
        var retained = IndexSet()
        for range in ranges {
            guard range.first <= range.last else { return false }
            let days = range.first.julian..<(range.last.julian + 1)
            guard previouslyFetchedJulians.contains(integersIn: days) else { return false }
            retained.insert(integersIn: days)
        }
        let obsoleteDays = eventsForDate.keys.filter { !retained.contains($0.julian) }
        for day in obsoleteDays { eventsForDate.removeValue(forKey: day) }
        previouslyFetchedJulians = retained
        selectedCalendarEvents = eventsForDate
        fetchedDayJulians = retained
        return true
    }

    /// Hide deselected calendars immediately without exposing a partially read range.
    mutating func hideUnselectedCalendars(selectedIDs: Set<String>) {
        selectedCalendarEvents = selectedCalendarEvents.compactMapValues { events in
            let visible = events.filter { selectedIDs.contains($0.calendarIdentifier) }
            return visible.isEmpty ? nil : visible
        }
    }
}
