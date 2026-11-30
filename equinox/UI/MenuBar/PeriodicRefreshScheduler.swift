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
    private var nextMeetingRefresh: Date?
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

    func start(every cadence: Cadence, meetingRefresh: () -> Date? = { nil }) {
        let next = cadence == .meetings ? meetingRefresh() : nil
        guard self.cadence != cadence || nextMeetingRefresh != next else { return }
        self.cadence = cadence
        nextMeetingRefresh = next
        generation &+= 1
        scheduleNextTick(cadence)
    }

    func stop() {
        cadence = nil
        nextMeetingRefresh = nil
        generation &+= 1
        timer?.invalidate()
        timer = nil
    }

    private func scheduleNextTick(_ cadence: Cadence) {
        timer?.invalidate()
        let now = now()
        let dayOrMinuteEnd = cadence == .minute ? calendar.dateInterval(of: .minute, for: now)?.end : calendar.equinoxDaySegment(for: now)?.end
        let boundary = dayOrMinuteEnd ?? now.addingTimeInterval(30)
        let deadline = min(nextMeetingRefresh ?? boundary, boundary)
        let interval = max(nextMeetingRefresh == deadline ? 0 : 1, deadline.timeIntervalSince(now))
        let generation = generation
        timer = schedule(interval) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.onTick()
            guard self.generation == generation else { return }
            if self.nextMeetingRefresh == deadline { self.nextMeetingRefresh = nil }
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
