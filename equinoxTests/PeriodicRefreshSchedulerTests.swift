import XCTest
@testable import EquinoxKit

@MainActor
final class PeriodicRefreshSchedulerTests: XCTestCase {
    func testVisiblePanelShowsAnInPersonAppointmentThatStartsAndEndsBetweenMinuteTicks() async throws {
        var now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-12T10:00:00Z"))
        let context = try CalendarTestContext(clock: { now })
        defer { context.cleanUp() }
        let state = context.appState
        let event = context.event(start: now.addingTimeInterval(10), end: now.addingTimeInterval(30), joinURL: nil)
        context.showWorkEvents([event], on: state.events.todayDate)
        await context.finishInitialization()
        state.panel.isPanelVisible = true
        state.preferences.showMeetingIndicator = true
        let controller = StatusItemController(appState: state)
        var delay: TimeInterval?
        var tick: (@MainActor () -> Void)?
        let scheduler = PeriodicRefreshScheduler(schedule: { interval, callback in
            delay = interval
            tick = callback
            return Timer(timeInterval: interval, repeats: false) { _ in }
        }, now: { now }, calendar: state.calendar, onTick: state.events.refreshTodayAndMeetingIndicator)
        defer { scheduler.stop() }
        controller.startPeriodicRefresh(using: scheduler)
        for (interval, expected) in [(10.0, AgendaEventTemporalState.ongoing), (20.0, .past)] {
            let scheduled = try XCTUnwrap(delay)
            XCTAssertEqual(scheduled, interval)
            now = now.addingTimeInterval(scheduled)
            try XCTUnwrap(tick)()
            XCTAssertEqual(AgendaFocus.temporalState(for: event, now: state.events.currentTime), expected)
            XCTAssertFalse(state.events.shouldShowMeetingIndicator)
        }
        XCTAssertEqual(delay, 30)
        state.panel.isPanelVisible = false
        await state.events.syncFromCalendarStore()
        let midnight = try XCTUnwrap(state.calendar.dateInterval(of: .day, for: now)?.end)
        XCTAssertEqual(delay, midnight.timeIntervalSince(now), "An in-person event has no menu bar indicator to refresh")
    }

    func testClockAndVisibleAgendaRefreshAtMeetingBoundariesWithinTheMinute() async throws {
        var now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-12T10:00:00Z"))
        let context = try CalendarTestContext(clock: { now })
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let day = state.events.todayDate
        state.preferences.clockFormat = "HH:mm"
        state.preferences.showMeetingIndicator = true
        let controller = StatusItemController(appState: state)
        var interval: TimeInterval?
        var tick: (@MainActor () -> Void)?
        let scheduler = PeriodicRefreshScheduler(schedule: { delay, callback in
            interval = delay
            tick = callback
            return Timer(timeInterval: delay, repeats: false) { _ in }
        }, now: { now }, calendar: state.calendar, onTick: state.events.refreshTodayAndMeetingIndicator)
        defer { scheduler.stop() }
        controller.startPeriodicRefresh(using: scheduler)

        let call = context.event(start: now.addingTimeInterval(1812))
        context.showWorkEvents([call], on: day)
        await state.events.syncFromCalendarStore()
        XCTAssertFalse(state.events.shouldShowMeetingIndicator)
        XCTAssertEqual(interval, 12, "Turning on the clock must not delay the meeting indicator")
        now = now.addingTimeInterval(12)
        try XCTUnwrap(tick)()
        XCTAssertTrue(state.events.shouldShowMeetingIndicator)
        XCTAssertEqual(interval, 48, "The clock still updates on the minute")

        let first = context.event(start: now.addingTimeInterval(-120), end: now.addingTimeInterval(5))
        let second = context.event(start: now.addingTimeInterval(-60), end: now.addingTimeInterval(20))
        context.showWorkEvents([second, first], on: day)
        state.panel.isPanelVisible = true
        state.preferences.showMeetingIndicator = false
        await state.events.syncFromCalendarStore()
        XCTAssertEqual(state.events.nextUrgentMeetingID, first.id)
        XCTAssertEqual(interval, 5, "The agenda must transfer its join action when the first call ends")
        now = now.addingTimeInterval(5)
        try XCTUnwrap(tick)()
        XCTAssertEqual(state.events.nextUrgentMeetingID, second.id)
        XCTAssertEqual(interval, 15)
        state.panel.isPanelVisible = false
        await state.events.syncFromCalendarStore()
        XCTAssertEqual(interval, 43, "The clock alone has no meeting deadlines")
    }

    func testImminentEventDeadlineTakesPriorityOverTheMinimumClockInterval() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "UTC")))
        let minute = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-12T10:01:00Z"))
        var now = minute.addingTimeInterval(-0.25)
        let eventStart = minute.addingTimeInterval(0.25)
        var delay: TimeInterval?
        var tick: (@MainActor () -> Void)?
        var observed: [Date] = []
        let scheduler = PeriodicRefreshScheduler(schedule: { interval, callback in
            delay = interval
            tick = callback
            return Timer(timeInterval: interval, repeats: false) { _ in }
        }, now: { now }, calendar: calendar, onTick: { observed.append(now) })
        defer { scheduler.stop() }
        scheduler.start(every: .minute, nextEvent: eventStart)
        now = now.addingTimeInterval(try XCTUnwrap(delay))
        try XCTUnwrap(tick)()
        XCTAssertEqual(observed, [eventStart])
        XCTAssertEqual(delay, 59.75)
    }

    func testDayTimerFollowsMidnightThenTheReturnOfThePreviousEvening() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay")))
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:00:00Z"))
        var now = midnight.addingTimeInterval(-30)
        var delay: TimeInterval?
        var tick: (@MainActor () -> Void)?
        var dates: [Int] = []
        let timer = PeriodicRefreshScheduler(schedule: { interval, callback in
            delay = interval
            tick = callback
            return Timer(timeInterval: interval, repeats: false) { _ in }
        }, now: { now }, calendar: calendar, onTick: { dates.append(calendar.component(.day, from: now)) })
        defer { timer.stop() }
        timer.start(every: .day)
        for expected in [30.0, 60.0, 3540.0] {
            XCTAssertEqual(delay, expected)
            now = now.addingTimeInterval(expected)
            try XCTUnwrap(tick)()
        }
        XCTAssertEqual(dates, [25, 24, 25])
    }

    func testDeadlineCrossedBetweenSnapshotAndSchedulingUpdatesOnceAndKeepsTheNewGlyph() async throws {
        var snapshotTime = Date(timeIntervalSince1970: 1_789_214_400)
        var timerTime = snapshotTime
        let context = try CalendarTestContext(clock: { snapshotTime })
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.preferences.showMeetingIndicator = true
        let controller = StatusItemController(appState: state)
        var intervals: [TimeInterval] = []
        var tick: (@MainActor () -> Void)?
        let scheduler = PeriodicRefreshScheduler(schedule: { interval, callback in
            intervals.append(interval)
            tick = callback
            return Timer(timeInterval: interval, repeats: false) { _ in }
        }, now: { timerTime }, calendar: state.calendar, onTick: state.events.refreshTodayAndMeetingIndicator)
        defer { scheduler.stop() }
        controller.startPeriodicRefresh(using: scheduler)
        snapshotTime = snapshotTime.addingTimeInterval(3600)
        timerTime = snapshotTime.addingTimeInterval(0.75)
        let event = context.event(start: snapshotTime.addingTimeInterval(1800.5))
        let day = CalendarDate(date: event.startDate, calendar: state.calendar)
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [day: [event]]) }
        await state.events.syncFromCalendarStore()
        XCTAssertFalse(state.events.shouldShowMeetingIndicator)
        XCTAssertEqual(intervals.last, 0, "The half-second boundary passed after visibility was sampled")

        snapshotTime = timerTime
        try XCTUnwrap(tick)()
        XCTAssertTrue(state.events.shouldShowMeetingIndicator)
        XCTAssertEqual(intervals.count, 3, "Startup, one immediate refresh, then the end of the meeting")
        XCTAssertEqual(intervals.last, event.endDate.timeIntervalSince(timerTime))
    }

    func testBackgroundTimerFollowsStoreChangesAcrossSkippedDateWithoutPolling() async throws {
        // At 23:00 on December 29, the next local midnight in Apia was December 31.
        var now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2011-12-30T09:00:00Z"))
        let zone = try XCTUnwrap(TimeZone(identifier: "Pacific/Apia"))
        let context = try CalendarTestContext(timeZone: zone, clock: { now })
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        state.preferences.showMeetingIndicator = true
        let controller = StatusItemController(appState: state)
        var nextInterval: TimeInterval?
        var tick: (@MainActor () -> Void)?
        let scheduler = PeriodicRefreshScheduler(schedule: { interval, callback in
            nextInterval = interval
            tick = callback
            return Timer(timeInterval: interval, repeats: false) { _ in }
        }, now: { now }, calendar: state.calendar, onTick: state.events.refreshTodayAndMeetingIndicator)
        defer { scheduler.stop() }
        controller.startPeriodicRefresh(using: scheduler)
        XCTAssertEqual(nextInterval, 3_600)

        let ordinary = context.event(start: now, isAllDay: true)
        let past = context.event(start: now.addingTimeInterval(-7200))
        let declined = context.event(start: now.addingTimeInterval(600), participationStatus: .declined)
        let today = state.events.todayDate
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [today: [ordinary, past, declined]]) }
        await state.events.syncFromCalendarStore()
        XCTAssertEqual(nextInterval, 3_600, "Unrelated calendar entries cannot change the menu bar glyph")

        let meeting = context.event(start: now.addingTimeInterval(70 * 60))
        let tomorrow = CalendarDate(date: meeting.startDate, calendar: state.calendar)
        XCTAssertEqual(tomorrow, state.events.todayDate.addingDays(2))
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [tomorrow: [meeting]]) }
        await state.events.syncFromCalendarStore()
        XCTAssertFalse(state.events.shouldShowMeetingIndicator)
        XCTAssertEqual(nextInterval, 40 * 60, "The glyph first becomes visible thirty minutes before the meeting")

        now = now.addingTimeInterval(40 * 60)
        try XCTUnwrap(tick)()
        XCTAssertTrue(state.events.shouldShowMeetingIndicator)
        XCTAssertEqual(nextInterval, 20 * 60, "Still refresh the date at the next local midnight")
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized) }
        await state.events.syncFromCalendarStore()
        XCTAssertFalse(state.events.shouldShowMeetingIndicator)
        XCTAssertEqual(nextInterval, 20 * 60)
    }

    func testStaticMenuBarSleepsUntilLocalMidnightAndResumesMinuteTicksForVisibleContent() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let calendar = Calendar.equinoxGregorian(timeZone: zone)
        let formatter = ISO8601DateFormatter()
        for (timestamp, hours) in [("2026-03-08T08:00:00Z", 23), ("2026-11-01T07:00:00Z", 25)] {
            let now = try XCTUnwrap(formatter.date(from: timestamp))
            var intervals: [TimeInterval] = []
            var callbacks: [@MainActor () -> Void] = []
            var ticks = 0
            let scheduler = PeriodicRefreshScheduler(schedule: { interval, callback in
                intervals.append(interval)
                callbacks.append(callback)
                return Timer(timeInterval: interval, repeats: false) { _ in }
            }, now: { now }, calendar: calendar, onTick: { ticks += 1 })
            defer { scheduler.stop() }

            scheduler.start(every: .init(panelIsVisible: false, clockFormat: nil, showsMeetingIndicator: false))
            scheduler.start(every: .init(panelIsVisible: false, clockFormat: "", showsMeetingIndicator: false))
            XCTAssertEqual(intervals, [TimeInterval(hours * 3600)])

            scheduler.start(every: .init(panelIsVisible: true, clockFormat: nil, showsMeetingIndicator: false))
            callbacks[0]()
            XCTAssertEqual(ticks, 0, "The replaced midnight callback must be ignored")
            scheduler.start(every: .init(panelIsVisible: false, clockFormat: "HH:mm", showsMeetingIndicator: false))
            XCTAssertEqual(intervals, [TimeInterval(hours * 3600), 60])
            callbacks[1]()
            XCTAssertEqual(ticks, 1)

            scheduler.start(every: .init(panelIsVisible: false, clockFormat: nil, showsMeetingIndicator: true))
            XCTAssertEqual(intervals.last, TimeInterval(hours * 3600))
            scheduler.start(every: .init(panelIsVisible: false, clockFormat: nil, showsMeetingIndicator: false))
            XCTAssertEqual(intervals.last, TimeInterval(hours * 3600))
        }
    }

    func testMinuteBoundariesAcrossClockTransitionsAndMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for timestamp in [
            "2026-11-01T08:10:00Z", "2026-11-01T09:10:00Z",
            "2026-11-01T08:59:00Z", "2026-11-01T09:59:00Z",
            "2026-03-08T09:59:00Z", "2026-09-13T06:59:00Z",
        ] {
            let minute = try XCTUnwrap(ISO8601DateFormatter().date(from: timestamp))
            for seconds in [0.0, 15.25, 59.5] {
                var intervals: [TimeInterval] = []
                let scheduler = PeriodicRefreshScheduler(schedule: { interval, _ in
                    intervals.append(interval)
                    return Timer(timeInterval: interval, repeats: false) { _ in }
                }, now: { minute.addingTimeInterval(seconds) }, calendar: calendar, onTick: {})
                scheduler.start(every: .minute)
                scheduler.stop()
                XCTAssertEqual(try XCTUnwrap(intervals.first), max(1, 60 - seconds), accuracy: 0.001, timestamp)
            }
        }
    }

    func testSchedulerRecomputesBoundaryAfterEachTick() throws {
        var now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-12T23:59:45Z"))
        var intervals: [TimeInterval] = []
        var callbacks: [@MainActor () -> Void] = []
        let scheduler = PeriodicRefreshScheduler(schedule: { interval, callback in
            intervals.append(interval)
            callbacks.append(callback)
            return Timer(timeInterval: interval, repeats: false) { _ in }
        }, now: { now }, onTick: {})
        scheduler.start(every: .minute)
        now = now.addingTimeInterval(20)
        try XCTUnwrap(callbacks.first)()
        scheduler.stop()
        XCTAssertEqual(intervals, [15, 55])
    }

    func testStoppedSchedulerIgnoresAlreadyQueuedTick() throws {
        var callbacks: [@MainActor () -> Void] = []
        var timers: [Timer] = []
        var ticks = 0
        let scheduler = PeriodicRefreshScheduler(schedule: { _, callback in
            callbacks.append(callback)
            let timer = Timer(timeInterval: 60, repeats: false) { _ in }
            timers.append(timer)
            return timer
        }, onTick: { ticks += 1 })
        defer { scheduler.stop() }
        scheduler.start(every: .minute)
        scheduler.start(every: .minute)
        XCTAssertEqual(callbacks.count, 1)
        let oldTick = try XCTUnwrap(callbacks.first)
        let oldTimer = try XCTUnwrap(timers.first)
        XCTAssertTrue(oldTimer.isValid)
        scheduler.stop()
        XCTAssertFalse(oldTimer.isValid, "Stopping must release the native timer as well as ignore its callback")
        oldTick()
        XCTAssertEqual(ticks, 0)
        XCTAssertEqual(callbacks.count, 1)
        scheduler.start(every: .minute)
        let currentTimer = try XCTUnwrap(timers.last)
        XCTAssertTrue(currentTimer.isValid)
        oldTick()
        XCTAssertEqual(ticks, 0, "A tick from the previous run must not affect the restarted timer")
        try XCTUnwrap(callbacks.dropFirst().first)()
        XCTAssertEqual(ticks, 1)
        XCTAssertEqual(callbacks.count, 3)
        XCTAssertFalse(currentTimer.isValid, "Rescheduling invalidates the previous timer")
        let nextTimer = try XCTUnwrap(timers.last)
        XCTAssertTrue(nextTimer.isValid)
        XCTAssertFalse(nextTimer === currentTimer)
        scheduler.stop()
        XCTAssertFalse(nextTimer.isValid)
    }

    func testStoppingInsideTickDoesNotScheduleAnotherTimer() throws {
        var callbacks: [@MainActor () -> Void] = []
        var scheduler: PeriodicRefreshScheduler?
        scheduler = PeriodicRefreshScheduler(schedule: { _, callback in
            callbacks.append(callback)
            return Timer(timeInterval: 60, repeats: false) { _ in }
        }, onTick: { scheduler?.stop() })
        scheduler?.start(every: .minute)
        try XCTUnwrap(callbacks.first)()
        XCTAssertEqual(callbacks.count, 1)
        scheduler = nil
    }
}
