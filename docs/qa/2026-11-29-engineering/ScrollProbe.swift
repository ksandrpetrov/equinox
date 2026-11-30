import Foundation
@testable import EquinoxKit

@MainActor
private final class Fixture: AgendaScrollContext {
    let todayDate = CalendarDate(year: 2026, monthIndex: 8, day: 12)
    var selectedDate: CalendarDate { todayDate }
    let agendaFocusesDayStart = false
    let agendaScrollToken = 0
    var eventsByDate: [CalendarDate: [DayEvent]] = [:]
    func events(for day: CalendarDate) -> [DayEvent] { eventsByDate[day] ?? [] }
    func syncSelectionFromAgendaScroll(_ date: CalendarDate) {}
    func updateAgendaVisibleRange(first: CalendarDate, last: CalendarDate) {}
}

@main
struct Benchmark {
    @MainActor static func main() {
        for days in [7, 60, 366] {
            let data = Fixture()
            let items = 40
            let calendar = Calendar.equinoxGregorian(timeZone: TimeZone(secondsFromGMT: 0)!)
            var targets = [AgendaScrollTarget]()
            for k in 0..<days {
                let day = data.todayDate.addingDays(k)
                let start = day.date(in: calendar)
                for n in 0..<items {
                    let id = "day-\(k)-row-\(n)"
                    let end = start.addingTimeInterval(60)
                    data.eventsByDate[day, default: []].append(
                        DayEvent(id: id, eventIdentifier: id, calendarItemIdentifier: id, title: id,
                                  location: nil, notes: nil, url: nil, startDate: start, endDate: end,
                                  slotStartDate: start, slotEndDate: end, isEventAllDay: false, isSlotAllDay: false,
                                  joinURL: nil, calendarIdentifier: "work", calendarTitle: "Work",
                                  calendarColorRed: 0, calendarColorGreen: 0, calendarColorBlue: 0, calendarColorAlpha: 1,
                                  isRecurring: false, allowsContentModifications: true, participationStatus: nil)
                    )
                    #if NEW
                    targets.append(.event(id: id, julian: day.julian))
                    #else
                    targets.append(.event(id: id))
                    #endif
                }
            }
            let coordinator = AgendaScrollCoordinator()
            coordinator.bootstrapRangeIfNeeded(anchor: data.todayDate)
            var milliseconds = [Double]()
            for run in 0..<8 {
                let start = DispatchTime.now().uptimeNanoseconds
                for i in 0..<1024 {
                    coordinator.handleAgendaScroll(to: targets[(i * 241) % targets.count], anchor: data.todayDate, events: data)
                }
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                if run > 0 { milliseconds.append(elapsed) }
            }
            let final = coordinator.displayRange(anchor: data.todayDate)
            print("days", days, "rows", targets.count, "ms for 1024", milliseconds, "range", final.first.julian, final.last.julian)
        }
    }
}
