import Foundation
@testable import EquinoxKit

let calendar = Calendar.equinoxGregorian(timeZone: TimeZone(secondsFromGMT: 0)!)
let first = CalendarDate(year: 2026, monthIndex: 5, day: 1)
let start = first.date(in: calendar)
let end = first.addingDays(42).date(in: calendar)
let web = URL(string: "https://meet.jit.si/synthetic-fixture")!
let ordinary = URL(string: "https://example.org/agenda")!
var sources = [DayEventSource]()
for day in 0..<42 {
    let midnight = first.addingDays(day).date(in: calendar)
    for index in (0..<12).reversed() {
        let instant = midnight.addingTimeInterval(Double(8 * 3600 + index * 900))
        let note: String?
        switch index % 4 {
        case 0: note = nil
        case 1: note = "Synthetic meeting at " + web.absoluteString
        case 2: note = "Synthetic reference " + ordinary.absoluteString
        default: note = "Synthetic notes."
        }
        let id = "item-\(day)-\(index)"
        let fields = EventKitEventFields(
            eventIdentifier: id, calendarItemIdentifier: id, title: "Fixture", location: nil, notes: note,
            hasNotes: note != nil, url: nil, startDate: instant, endDate: instant.addingTimeInterval(1800),
            isAllDay: false, calendarIdentifier: "test", calendarTitle: "Test", isRecurring: false,
            allowsContentModifications: true, participationRawValue: nil
        )
        sources.append(DayEventSource(fields: fields, calendarColorRed: 0, calendarColorGreen: 1,
                                      calendarColorBlue: 0, calendarColorAlpha: 1))
    }
}
var samples = [Int]()
for run in 0..<8 {
    let before = DispatchTime.now().uptimeNanoseconds
    let built = await DayEventBuilder.buildDayEvents(from: sources, rangeStart: start, rangeEnd: end,
                                                     calendar: calendar, resolveNativeJoinURL: { _ in nil })
    let elapsed = DispatchTime.now().uptimeNanoseconds - before
    let flat = built.values.flatMap { $0 }
    precondition(built.count == 42 && flat.count == 504 && flat.filter { $0.joinURL == web }.count == 126)
    if run > 0 { samples.append(Int(elapsed)) }
}
print(samples)
