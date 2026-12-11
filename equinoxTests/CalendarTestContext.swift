import XCTest
@testable import EquinoxKit

@MainActor
final class CalendarTestContext {
    static let workCalendarEntries: [CalendarListEntry] = [
        .calendar(SelectableCalendar(id: "work", title: "Work", sourceTitle: "Local", isSelected: true,
                                     colorRed: 0, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true))
    ]

    let suite = "equinox.app-state.tests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let store = StubCalendarEventStore()
    let appState: AppState
    let now: Date

    init(now: Date = Date(timeIntervalSince1970: 1_789_214_400), timeZone: TimeZone = .gmt,
         localization: EquinoxLocalization = EquinoxLocalization(), clock: (() -> Date)? = nil) throws {
        let readTime = clock ?? { now }
        self.now = readTime() // Default: 2026-09-12 12:00 UTC
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let calendar = Calendar.equinoxGregorian(timeZone: timeZone)
        appState = AppState(
            calendar: calendar, calendarStore: store,
            preferences: PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter(), localization: localization),
            now: readTime,
            resetShortcuts: {}, disableLaunchAtLogin: {}
        )
    }

    func finishInitialization() async {
        await appState.waitForInitialization()
        XCTAssertEqual(appState.events.calendarAccessStatus, .authorized)
        XCTAssertNotNil(store.externalChangeHandler)
    }

    func cleanUp() { defaults.removePersistentDomain(forName: suite) }

    func showWorkEvents(_ events: [DayEvent], on day: CalendarDate) {
        store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: events],
                                            calendarEntries: CalendarTestContext.workCalendarEntries)
        }
    }

    func event(
        start: Date,
        end: Date? = nil,
        title: String = "Test meeting",
        isAllDay: Bool = false,
        isRecurring: Bool = true,
        location: String? = nil,
        notes: String? = nil,
        url: URL? = nil,
        participationStatus: EventParticipationStatus? = nil,
        joinURL: URL? = URL(string: "https://zoom.us/j/123"),
        calendarIdentifier: String = "work",
        calendarTitle: String = "Work",
        allowsContentModifications: Bool = true
    ) -> DayEvent {
        let end = end ?? (isAllDay ? appState.calendar.date(byAdding: .day, value: 1, to: start)! : start.addingTimeInterval(3600))
        return DayEvent(
            id: "event-\(start.timeIntervalSinceReferenceDate)", eventIdentifier: "event",
            calendarItemIdentifier: "series", title: title, location: location, notes: notes, url: url,
            startDate: start, endDate: end,
            slotStartDate: start, slotEndDate: end,
            isEventAllDay: isAllDay, isSlotAllDay: isAllDay, joinURL: isAllDay ? nil : joinURL,
            calendarIdentifier: calendarIdentifier, calendarTitle: calendarTitle,
            calendarColorRed: 0.2, calendarColorGreen: 0.5, calendarColorBlue: 0.8, calendarColorAlpha: 1,
            isRecurring: isRecurring, allowsContentModifications: allowsContentModifications, participationStatus: participationStatus,
            originalOccurrenceDate: isRecurring ? start : nil
        )
    }
}

/// Suspends navigation until the test releases it, including cancelled callers.
/// Returning normally after cancellation exercises the caller's cancellation guard.
@MainActor
final class ManualNavigationDelay {
    let suspended: XCTestExpectation
    let completed: XCTestExpectation
    private var continuations: [CheckedContinuation<Void, Never>] = []

    init(requests: Int = 1) {
        suspended = XCTestExpectation(description: "Navigation delays suspended")
        completed = XCTestExpectation(description: "Navigation delays resumed")
        suspended.expectedFulfillmentCount = requests
        completed.expectedFulfillmentCount = requests
    }

    func wait() async throws {
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
            suspended.fulfill()
        }
        completed.fulfill()
    }

    func resumeAll() {
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }
}
