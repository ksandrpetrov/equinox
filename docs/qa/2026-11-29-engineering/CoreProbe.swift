import Foundation
@testable import EquinoxKit

// All time samples are nanoseconds per call, computed from a warmed batch.
let calendar = Calendar.equinoxGregorian(timeZone: TimeZone(secondsFromGMT: 0)!)
let day = CalendarDate(year: 2026, monthIndex: 10, day: 29)
let midnight = day.date(in: calendar)
let now = midnight.addingTimeInterval(12 * 3600)
func event(_ id: Int, at start: Date) -> DayEvent {
    let end = start.addingTimeInterval(1800)
    return DayEvent(
        id: String(id), eventIdentifier: "event-\(id)", calendarItemIdentifier: "series-\(id)",
        title: "Fixture", location: nil, notes: nil, url: nil, startDate: start, endDate: end,
        slotStartDate: start, slotEndDate: end, isEventAllDay: false, isSlotAllDay: false,
        joinURL: nil, calendarIdentifier: "test", calendarTitle: "Test",
        calendarColorRed: 0.2, calendarColorGreen: 0.4, calendarColorBlue: 0.6, calendarColorAlpha: 1,
        isRecurring: false, allowsContentModifications: true, participationStatus: nil
    )
}
var days: [CalendarDate: [DayEvent]] = [:]
for d in -30..<60 {
    let date = day.addingDays(d)
    let base = date.date(in: calendar)
    days[date] = (0..<80).map { i in
        event((d + 30) * 80 + i, at: base.addingTimeInterval(8 * 3600 + Double(i) * 300))
    }
}
let denseDay = (0..<200).map { i in event(i, at: midnight.addingTimeInterval(8 * 3600 + Double(i) * 120)) }
var checksum = 0
func measure(_ iterations: Int, _ body: () -> Int) -> [Int] {
    var samples: [Int] = []
    for run in 0..<10 {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<iterations { checksum += body() }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        if run > 0 { samples.append(Int(elapsed) / iterations) }
    }
    return samples
}
let indicator = measure(200) { MeetingIndicator.shouldShow(eventsByDate: days, now: now, calendar: calendar) ? 1 : 0 }
let focus = measure(500) { AgendaFocus.focusEventID(in: denseDay, now: now) == "106" ? 1 : 0 }
precondition(checksum == 5000)
let result: [String: Any] = ["indicator_ns": indicator, "focus_ns": focus, "checksum": checksum]
print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
