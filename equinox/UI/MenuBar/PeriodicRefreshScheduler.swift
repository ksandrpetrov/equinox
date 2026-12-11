import Foundation

@MainActor
final class PeriodicRefreshScheduler {
    enum Cadence {
        case minute, day, meetings

        init(panelIsVisible: Bool, clockFormat: String?, showsMeetingIndicator: Bool) {
            if panelIsVisible || clockFormat?.isEmpty == false {
                self = .minute
            } else {
                self = showsMeetingIndicator ? .meetings : .day
            }
        }
    }

    typealias Schedule = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Timer
    private var timer: Timer?
    private let onTick: () -> Void
    private let schedule: Schedule
    private let now: () -> Date
    private let calendar: Calendar
    private var cadence: Cadence?
    private var nextEventRefresh: Date?
    private var generation = 0

    init(
        schedule: @escaping Schedule = PeriodicRefreshScheduler.scheduleTimer,
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .autoupdatingCurrent,
        onTick: @escaping () -> Void
    ) {
        self.schedule = schedule
        self.now = now
        self.calendar = calendar
        self.onTick = onTick
    }

    func start(every cadence: Cadence, nextEvent: Date? = nil) {
        guard self.cadence != cadence || nextEventRefresh != nextEvent else { return }
        self.cadence = cadence
        nextEventRefresh = nextEvent
        generation &+= 1
        scheduleNextTick(cadence)
    }

    func stop() {
        cadence = nil
        nextEventRefresh = nil
        generation &+= 1
        timer?.invalidate()
        timer = nil
    }

    private func scheduleNextTick(_ cadence: Cadence) {
        timer?.invalidate()
        let now = now()
        let dayOrMinuteEnd = cadence == .minute ? calendar.dateInterval(of: .minute, for: now)?.end : calendar.equinoxDaySegment(for: now)?.end
        let boundary = dayOrMinuteEnd ?? now.addingTimeInterval(30)
        // The regular clock tick can wait a second, but an event might start and end in that interval.
        let clockDeadline = max(boundary, now.addingTimeInterval(1))
        let deadline = min(nextEventRefresh ?? clockDeadline, clockDeadline)
        let interval = max(0, deadline.timeIntervalSince(now))
        let generation = generation
        timer = schedule(interval) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.onTick()
            guard self.generation == generation else { return }
            if self.nextEventRefresh == deadline { self.nextEventRefresh = nil }
            self.scheduleNextTick(cadence)
        }
    }

    private static func scheduleTimer(interval: TimeInterval, tick: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: false) { _ in
            Task { @MainActor in tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

}
