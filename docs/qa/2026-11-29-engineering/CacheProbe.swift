import Darwin
import Foundation
@testable import EquinoxKit

let utc = Calendar.equinoxGregorian(timeZone: TimeZone(secondsFromGMT: 0)!)
let first = CalendarDate(year: 2026, monthIndex: 5, day: 1)
let last = first.addingDays(41)
var incoming: [Date: [DayEvent]] = [:]
for offset in 0..<42 {
    let date = first.addingDays(offset).date(in: utc)
    incoming[date] = (0..<240).map { index in
        let id = "synthetic-\(offset)-\(index)"
        let start = date.addingTimeInterval(Double(index) * 60)
        let end = start.addingTimeInterval(600)
        return DayEvent(
            id: id, eventIdentifier: id, calendarItemIdentifier: id, title: "Fixture \(index)",
            location: nil, notes: nil, url: nil, startDate: start, endDate: end,
            slotStartDate: start, slotEndDate: end, isEventAllDay: false, isSlotAllDay: false, joinURL: nil,
            calendarIdentifier: "work", calendarTitle: "Work", calendarColorRed: 1, calendarColorGreen: 0,
            calendarColorBlue: 0, calendarColorAlpha: 1, isRecurring: false, allowsContentModifications: true,
            participationStatus: nil
        )
    }
}
var cache = EventFetchCache()
let plan = cache.prepareFetchRange(first: first, last: last, refetch: false)!
precondition(cache.commitFetch(incoming, plan: plan, calendar: utc))
incoming.removeAll()
@inline(never) func publish(_ cache: inout EventFetchCache) -> Int {
#if BASELINE
    cache.retainEvents(inside: [(first, last)], calendar: utc)
    cache.applyCalendarFilter(selectedCalendarIDs: ["work"])
    let snapshot = cache.selectedCalendarEvents(calendar: utc)
#else
    precondition(cache.publishFetchedEvents(inside: [(first, last)]))
    let snapshot = cache.selectedCalendarEvents
#endif
    return snapshot.values.reduce(0) { $0 + $1.count }
}
let clock = ContinuousClock()
func footprintMiB() -> Double {
    var usage = rusage_info_v0()
    let result = withUnsafeMutablePointer(to: &usage) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V0, $0)
        }
    }
    precondition(result == 0)
    return Double(usage.ri_phys_footprint) / 1_048_576
}
let footprintBeforePublication = footprintMiB()
let cold = clock.now
precondition(publish(&cache) == 10080)
let coldTime = cold.duration(to: clock.now)
let footprintAfterPublication = footprintMiB()
let warm = clock.now
for _ in 0..<100 { precondition(publish(&cache) == 10080) }
let warmTime = warm.duration(to: clock.now)
func ms(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}
print(String(format: "%.6f %.6f %.6f",
             ms(coldTime), ms(warmTime) / 100, footprintAfterPublication - footprintBeforePublication))
