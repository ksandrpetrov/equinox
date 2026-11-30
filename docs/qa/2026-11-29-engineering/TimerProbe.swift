import Foundation
@testable import EquinoxKit

@main
struct TimerProbe {
    @MainActor static func main() {
        let scenarios: [(String, Bool, String?, Bool)] = [
            ("static", false, nil, false),
            ("clock", false, "HH:mm", false),
            ("indicator", false, nil, true),
            ("visible", true, nil, false)
        ]
        for (name, visible, clockFormat, indicator) in scenarios {
            var now = Date(timeIntervalSince1970: 1_789_214_400)
            let end = now.addingTimeInterval(3600)
            var deadline: Date?
            var callback: (@MainActor () -> Void)?
            var ticks = 0
            let scheduler = PeriodicRefreshScheduler(schedule: { delay, tick in
                deadline = now.addingTimeInterval(delay)
                callback = tick
                return Timer(timeInterval: delay, repeats: false) { _ in }
            }, now: { now }, calendar: .equinoxGregorian(timeZone: .gmt), onTick: { ticks += 1 })
            #if BASELINE
            scheduler.start()
            #else
            scheduler.start(every: .init(panelIsVisible: visible, clockFormat: clockFormat,
                                         showsMeetingIndicator: indicator))
            #endif
            while let next = deadline, let callback, next <= end {
                now = next
                callback()
            }
            scheduler.stop()
            print(name, ticks)
        }
    }
}
