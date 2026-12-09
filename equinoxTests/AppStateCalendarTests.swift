import AppKit
import EventKit
import Synchronization
import XCTest
@testable import EquinoxKit

@MainActor
final class AppStateCalendarTests: XCTestCase {
    func testDayCountsDistinguishLoadedEmptyDatesFromUnavailableDates() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let events = context.appState.events
        let day = CalendarDate(date: context.now, calendar: context.appState.calendar)
        let loaded = IndexSet(integer: day.julian)
        let event = context.event(start: context.now)

        for unavailable in [
            StubCalendarEventStore.snapshot(status: .notDetermined),
            StubCalendarEventStore.snapshot(status: .denied),
            StubCalendarEventStore.snapshot(status: .restricted),
            StubCalendarEventStore.snapshot(status: .authorized, hasSelectedCalendars: false, fetchedDayJulians: loaded),
            StubCalendarEventStore.snapshot(status: .authorized, hasCompletedInitialLoad: false),
            StubCalendarEventStore.snapshot(status: .authorized, lastFetchError: "Unavailable", fetchedDayJulians: loaded),
        ] {
            context.store.readSnapshot = { unavailable }
            await events.syncFromCalendarStore()
            XCTAssertNil(events.knownEvents(for: day))
        }

        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, fetchedDayJulians: loaded) }
        await events.syncFromCalendarStore()
        XCTAssertEqual(events.knownEvents(for: day), [])
        XCTAssertNil(events.knownEvents(for: day.addingDays(1)))

        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [event]],
                                            lastFetchError: "Unavailable", fetchedDayJulians: loaded)
        }
        await events.syncFromCalendarStore()
        XCTAssertEqual(events.knownEvents(for: day), [event])
    }

    func testHiddenCalendarSaveAndRevealDoNotDuplicateTheEventOrSilentlyChangeFilters() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        var work = SelectableCalendar(id: "work", title: "Work", sourceTitle: "Local", isSelected: false,
                                      colorRed: 0, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)
        let day = CalendarDate(date: context.now, calendar: state.calendar)
        let event = context.event(start: context.now)
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: work.isSelected ? [day: [event]] : [:],
                                            calendarEntries: [.calendar(work)], hasSelectedCalendars: work.isSelected)
        }
        context.store.onSelectionChange = { id, selected in
            XCTAssertEqual(id, "work")
            work.isSelected = selected
        }
        await state.waitForInitialization()
        state.preferences.showsAgenda = false
        let draft = NewEventDraft(title: event.title, location: "", isAllDay: false, startDate: event.startDate,
                                  endDate: event.endDate, calendarIdentifier: work.id)
        try await state.createEvent(from: draft)
        XCTAssertEqual(state.panel.panelFeedback, .savedToHiddenCalendar(id: "work", title: "Work", day: day))
        XCTAssertFalse(work.isSelected)
        XCTAssertFalse(state.preferences.showsAgenda)
        XCTAssertTrue(state.events.events(for: day).isEmpty)
        await state.showSavedEventInAgenda()
        XCTAssertTrue(work.isSelected)
        XCTAssertTrue(state.preferences.showsAgenda)
        XCTAssertEqual(state.events.selectedDate, day)
        XCTAssertNil(state.panel.panelFeedback)
        XCTAssertEqual(state.events.events(for: day), [event])
        XCTAssertEqual(context.store.createdDrafts, [draft])
    }

    func testPendingDeletionSharesFailureAndCanRetryWithoutClosingAnotherOccurrence() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let day = state.events.todayDate
        let original = context.event(start: day.date(in: state.calendar))
        let originalTarget = try XCTUnwrap(original.deletionTarget)
        let other = context.event(start: original.startDate.addingTimeInterval(3600), title: "Other occurrence")
        let suspended = expectation(description: "Delete suspended before commit")
        var release: CheckedContinuation<Void, Never>?
        context.store.onDelete = { _ in
            await withCheckedContinuation { release = $0; suspended.fulfill() }
            throw CalendarStoreError.readOnlyCalendar
        }
        let first = Task { await state.deleteEvent(originalTarget) }
        await fulfillment(of: [suspended], timeout: 2)
        let repeatedStarted = expectation(description: "Duplicate deletion enqueued")
        let repeated = Task {
            repeatedStarted.fulfill()
            return await state.deleteEvent(originalTarget)
        }
        await fulfillment(of: [repeatedStarted], timeout: 2)
        state.panel.selectedEvent = other
        state.panel.isEventDetailPresented = true
        release?.resume()
        let firstError = await first.value
        let repeatedError = await repeated.value
        XCTAssertEqual(firstError, CalendarStoreError.readOnlyCalendar.localizedDescription)
        XCTAssertEqual(repeatedError, firstError)
        XCTAssertEqual(context.store.deletedOccurrences.count, 1)
        XCTAssertTrue(context.store.refetchedRanges.isEmpty)
        XCTAssertEqual(state.panel.selectedEvent, other)
        XCTAssertTrue(state.panel.isEventDetailPresented)

        context.store.onDelete = nil
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [day: [other]], calendarEntries: CalendarTestContext.workCalendarEntries) }
        let retryError = await state.deleteEvent(originalTarget)
        XCTAssertNil(retryError)
        XCTAssertEqual(context.store.deletedOccurrences.count, 2)
        XCTAssertEqual(state.panel.selectedEvent, other)
        XCTAssertTrue(state.panel.isEventDetailPresented)
    }

    func testFailedDelayedCreatePreservesNewSelectionAndDraftForRetry() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let start = state.events.todayDate.date(in: state.calendar)
        let draft = NewEventDraft(title: "📅 Draft", location: "Room", notes: "Keep notes", isAllDay: false,
                                  startDate: start, endDate: start.addingTimeInterval(3600), calendarIdentifier: "work")
        let suspended = expectation(description: "Save suspended before commit")
        var release: CheckedContinuation<Void, Never>?
        context.store.onCreate = { _ in
            await withCheckedContinuation { release = $0; suspended.fulfill() }
            throw CalendarStoreError.calendarAccessRequired
        }
        let save = Task { try await state.createEvent(from: draft) }
        await fulfillment(of: [suspended], timeout: 2)
        let next = state.events.selectedDate.addingDays(1)
        state.selectDate(next)
        release?.resume()
        do {
            try await save.value
            XCTFail("The denied save must reach the form")
        } catch {
            XCTAssertEqual(error as? CalendarStoreError, .calendarAccessRequired)
        }
        XCTAssertEqual(state.events.selectedDate, next)
        XCTAssertTrue(context.store.refetchedRanges.isEmpty)
        context.store.onCreate = nil
        try await state.createEvent(from: draft)
        XCTAssertEqual(context.store.createdDrafts, [draft, draft])
        XCTAssertEqual(state.events.selectedDate, CalendarDate(date: start, calendar: state.calendar))
    }

    func testDeepLinkReceivedDuringSuccessfulSaveKeepsItsDateAndRange() async throws {
        enum Action: CaseIterable { case otherDay, sameDay, roundTrip, fetchRefocus }
        for action in Action.allCases {
            let context = try CalendarTestContext()
            defer { context.cleanUp() }
            await context.finishInitialization()
            let state = context.appState
            let original = state.events.selectedDate
            let savedDay = original.addingMonths(6)
            let start = savedDay.date(in: state.calendar)
            let draft = NewEventDraft(title: "Fixture", location: "", isAllDay: false,
                                      startDate: start, endDate: start.addingTimeInterval(3600), calendarIdentifier: "work")
            let linkedDay = CalendarDate(year: 2040, monthIndex: 6, day: 19)
            let originalLink = String(format: "%04d-%02d-%02d", original.year, original.monthIndex + 1, original.day)
            state.panel.isPanelVisible = true
            state.selectDate(original)
            let initialToken = state.events.agendaScrollToken

            // Deliver the action while the store owns the pending write.
            context.store.onCreate = { _ in
                switch action {
                case .otherDay, .roundTrip:
                    XCTAssertTrue(state.navigateToDeepLinkDateString("2040-07-19", presentPanel: false))
                    if action == .roundTrip { state.goToToday() }
                case .sameDay:
                    XCTAssertTrue(state.navigateToDeepLinkDateString(originalLink, presentPanel: false))
                case .fetchRefocus:
                    await state.events.resetCalendarSelection()
                    XCTAssertEqual(state.events.agendaScrollToken, initialToken + 1)
                }
            }
            defer { context.store.onCreate = nil }
            try await state.createEvent(from: draft)

            let expected = switch action {
            case .otherDay: linkedDay
            case .sameDay, .roundTrip: original
            case .fetchRefocus: savedDay
            }
            XCTAssertEqual(context.store.createdDrafts, [draft])
            XCTAssertEqual(state.events.selectedDate, expected, "\(action)")
            let range = try XCTUnwrap(context.store.refetchedRanges.last)
            XCTAssertLessThanOrEqual(range.first, expected)
            XCTAssertGreaterThanOrEqual(range.last, expected)
        }
    }

    func testApplicationStateAndCoordinatorsReleaseAfterFetchAndPendingNavigation() async throws {
        let suite = "equinox.lifetime.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = StubCalendarEventStore()
        let preferences = PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter())
        let delay = ManualNavigationDelay()
        defer { delay.resumeAll() }
        var state: AppState? = AppState(calendar: .equinoxGregorian(), calendarStore: store,
                                      preferences: preferences, navigationDelay: delay.wait, resetShortcuts: {}, disableLaunchAtLogin: {})
        await state?.waitForInitialization()
        await state?.events.resetCalendarSelection()
        state?.goToNextMonth()
        await fulfillment(of: [delay.suspended], timeout: 2)
        weak var weakState = state
        weak var weakEvents = state?.events
        state = nil
        XCTAssertNil(weakState)
        XCTAssertNil(weakEvents)
        let fetches = store.fetchedRanges.count
        store.externalChangeHandler?()
        preferences.showsAgenda.toggle()
        delay.resumeAll()
        await fulfillment(of: [delay.completed], timeout: 2)
        XCTAssertEqual(store.fetchedRanges.count, fetches, "Callbacks must not resurrect a released owner")
    }

    func testDeepLinksNavigateAndPresentOnlyForSupportedURLs() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let delegate = AppDelegate()
        delegate.appState = state
        var presentations = 0
        state.onRequestPresentPanel = { presentations += 1 }

        for value in ["1583-01-01", "2028-02-29", "3333-12-31"] {
            delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: "equinox://date/\(value)"))])
            XCTAssertEqual(state.events.selectedDate, CalendarDateParsing.parseDayString(value))
        }
        XCTAssertEqual(presentations, 3)
        let selected = state.events.selectedDate
        let token = state.events.agendaScrollToken
        for value in ["https://date/2026-09-29", "equinox://other/2026-09-29",
                      "equinox://date/2026-09-29/extra", "equinox://date/2026-02-29",
                      "equinox://date/1582-12-31", "equinox://date/3334-01-01",
                      "equinox://date/not-a-date", "equinox://date", "equinox://date/",
                      "equinox://date/2026-02-30", "equinox://date/2026-10-02%00",
                      "equinox://date/２０２６-10-02"] {
            delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: value))])
            XCTAssertEqual(state.events.selectedDate, selected, value)
            XCTAssertEqual(state.events.agendaScrollToken, token, value)
        }
        delegate.application(NSApplication.shared, open: [])
        XCTAssertEqual(presentations, 3)
        let beforeNowLink = CalendarDate.today(calendar: state.calendar)
        delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: "equinox://date/now"))])
        XCTAssertTrue([beforeNowLink, CalendarDate.today(calendar: state.calendar)].contains(state.events.selectedDate))
        XCTAssertEqual(presentations, 4)
        delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: "EQUINOX://date/3333-12-31"))])
        XCTAssertEqual(state.events.selectedDate, .maximumSupported)
        XCTAssertEqual(presentations, 5)
    }

    func testRepeatedDeleteWhileReloadingDoesNotDeleteOccurrenceTwice() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let event = context.event(start: context.appState.events.todayDate.date(in: context.appState.calendar))
        let target = try XCTUnwrap(event.deletionTarget)
        var resumeSnapshot: CheckedContinuation<Void, Never>?
        var isFirstSnapshot = true
        let reloadStarted = expectation(description: "Deletion succeeded and reload is pending")
        context.store.readSnapshot = {
            if isFirstSnapshot {
                isFirstSnapshot = false
                await withCheckedContinuation { resumeSnapshot = $0; reloadStarted.fulfill() }
            }
            return StubCalendarEventStore.snapshot(status: .authorized)
        }
        let first = Task {
            await context.appState.deleteEvent(target)
        }
        await fulfillment(of: [reloadStarted], timeout: 2)
        // The stale agenda row remains visible while the calendar reloads. A second
        // removal would now fail because the occurrence has already been deleted.
        context.store.deleteError = .eventNotFound
        let repeatedStarted = expectation(description: "Repeated deletion requested")
        let repeated = Task {
            repeatedStarted.fulfill()
            return await context.appState.deleteEvent(target)
        }
        await fulfillment(of: [repeatedStarted], timeout: 2)
        XCTAssertEqual(context.store.deletedOccurrences.count, 1)

        context.store.deleteError = nil
        var moved = context.event(start: event.startDate, title: "Other occurrence moved to this time")
        moved.originalOccurrenceDate = event.startDate.addingTimeInterval(86400)
        let nextTarget = try XCTUnwrap(moved.deletionTarget)
        let otherStarted = expectation(description: "Store received the independent occurrence")
        context.store.onDelete = { received in
            if received == nextTarget { otherStarted.fulfill() }
        }
        let other = Task {
            await context.appState.deleteEvent(nextTarget)
        }
        await fulfillment(of: [otherStarted], timeout: 2)
        XCTAssertEqual(context.store.deletedOccurrences, [target, nextTarget])
        resumeSnapshot?.resume()
        let firstError = await first.value
        let repeatedError = await repeated.value
        let otherError = await other.value
        XCTAssertNil(firstError)
        XCTAssertNil(repeatedError)
        XCTAssertNil(otherError)
        XCTAssertEqual(context.store.operations, ["delete", "refetch", "delete", "refetch"])
    }

    func testSuccessfulCreateWithFailedReloadDoesNotRepeatMutationOnRetry() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let day = context.appState.events.todayDate
        let start = day.date(in: context.appState.calendar)
        let draft = NewEventDraft(
            title: "Saved meeting", location: "", isAllDay: false,
            startDate: start, endDate: start.addingTimeInterval(3600), calendarIdentifier: "work"
        )
        context.store.refetchResult = false
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, lastFetchError: "Reload failed")
        }

        try await context.appState.createEvent(from: draft)
        XCTAssertEqual(context.appState.events.lastFetchError, "Reload failed")
        XCTAssertEqual(context.store.operations, ["create", "refetch"])
        XCTAssertFalse(context.appState.events.isFetchingEvents)

        let saved = context.event(start: start, title: draft.title)
        context.store.refetchResult = true
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [saved]])
        }
        let refreshed = expectation(description: "Retry applied the saved event")
        context.appState.events.onEventsSnapshotChanged = { refreshed.fulfill() }
        context.appState.events.retryFetchEvents()
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertEqual(context.appState.events.events(for: day), [saved])
        XCTAssertNil(context.appState.events.lastFetchError)
        XCTAssertEqual(context.store.operations, ["create", "refetch", "refetch"])
    }

    func testLostReplyAfterAcceptedCreateWarnsAndReadsWithoutRepeatingTheSave() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let day = state.events.todayDate
        let event = context.event(start: day.date(in: state.calendar), title: "Fixture")
        let draft = NewEventDraft(title: event.title, location: "", isAllDay: false,
                                  startDate: event.startDate, endDate: event.endDate, calendarIdentifier: "work")
        var committed: [DayEvent] = []
        context.store.onCreate = { _ in
            committed.append(event)
            throw CalendarStoreError.saveUnconfirmed
        }
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: committed])
        }
        let refreshed = expectation(description: "An uncertain save triggers a read")
        state.events.onEventsSnapshotChanged = { refreshed.fulfill() }
        do {
            try await state.createEvent(from: draft)
            XCTFail("The form must distinguish an unconfirmed save from a confirmed one")
        } catch {
            XCTAssertEqual(error as? CalendarStoreError, .saveUnconfirmed)
        }
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertEqual(context.store.operations, ["create", "refetch"])
        XCTAssertEqual(state.events.events(for: day), [event])
        XCTAssertEqual(committed, [event])
    }

    func testSuccessfulDeleteClosesDetailsEvenWhenReloadFails() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let day = context.appState.events.todayDate
        let event = context.event(start: day.date(in: context.appState.calendar))
        context.appState.panel.selectedEvent = event
        context.appState.panel.isEventDetailPresented = true
        context.store.refetchResult = false
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [event]], calendarEntries: CalendarTestContext.workCalendarEntries, lastFetchError: "Reload failed")
        }

        let target = try XCTUnwrap(event.deletionTarget)
        let error = await context.appState.deleteEvent(target)
        XCTAssertNil(error)
        XCTAssertNil(context.appState.panel.selectedEvent)
        XCTAssertFalse(context.appState.panel.isEventDetailPresented)
        XCTAssertEqual(context.appState.events.lastFetchError, "Reload failed")
        XCTAssertEqual(context.store.operations, ["delete", "refetch"])
    }

    func testOpenDetailsSurviveIncompleteFailedAndDistantFetchesUntilTheirDayIsAvailable() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let day = context.appState.events.todayDate
        let event = context.event(start: day.date(in: context.appState.calendar))
        context.appState.panel.selectedEvent = event
        context.appState.panel.isEventDetailPresented = true
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, hasCompletedInitialLoad: false)
        }

        await context.appState.refreshCalendarAccessStatus()

        XCTAssertEqual(context.appState.panel.selectedEvent, event)
        XCTAssertTrue(context.appState.panel.isEventDetailPresented)
        let updated = context.event(start: event.startDate, title: "Reloaded")
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [updated]], calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        await context.appState.refreshCalendarAccessStatus()
        XCTAssertEqual(context.appState.panel.selectedEvent, updated)
        XCTAssertTrue(context.appState.panel.isEventDetailPresented)

        for partial in [
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: CalendarTestContext.workCalendarEntries,
                                            lastFetchError: "Unavailable", fetchedDayJulians: IndexSet(integer: day.julian)),
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: CalendarTestContext.workCalendarEntries,
                                            fetchedDayJulians: IndexSet(integer: day.addingDays(90).julian)),
        ] {
            context.store.readSnapshot = { partial }
            await context.appState.refreshCalendarAccessStatus()
            XCTAssertEqual(context.appState.panel.selectedEvent, updated)
            XCTAssertTrue(context.appState.panel.isEventDetailPresented)
        }
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: CalendarTestContext.workCalendarEntries,
                                            fetchedDayJulians: IndexSet(integer: day.julian))
        }
        await context.appState.refreshCalendarAccessStatus()
        XCTAssertNil(context.appState.panel.selectedEvent)
        XCTAssertFalse(context.appState.panel.isEventDetailPresented)
    }

    func testHiddenOrUnavailableCalendarClosesItsDetailsEvenWhenOtherCalendarsRemainSelected() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let event = context.event(start: context.now)
        var work = try XCTUnwrap(CalendarTestContext.workCalendarEntries.first?.calendar)
        work.isSelected = false
        let home = SelectableCalendar(id: "home", title: "Home", sourceTitle: "Local", isSelected: true,
                                      colorRed: 0, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)
        for calendars in [[home, work], [home]] {
            state.panel.selectedEvent = event
            state.panel.isEventDetailPresented = true
            context.store.readSnapshot = {
                StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: calendars.map(CalendarListEntry.calendar))
            }
            await state.refreshCalendarAccessStatus()
            XCTAssertNil(state.panel.selectedEvent)
            XCTAssertFalse(state.panel.isEventDetailPresented)
        }
    }

    func testRepeatWithoutOriginalDateStaysOpenOnlyWhileItsExactSlotIsPresent() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        var first = context.event(start: context.now)
        first.originalOccurrenceDate = nil
        var rows = [first]
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: rows],
                                            calendarEntries: CalendarTestContext.workCalendarEntries,
                                            fetchedDayJulians: IndexSet(integer: day.julian))
        }
        await state.waitForInitialization()
        state.panel.selectedEvent = first
        state.panel.isEventDetailPresented = true
        await state.events.syncFromCalendarStore()
        XCTAssertTrue(state.panel.isEventDetailPresented)
        XCTAssertEqual(state.panel.selectedEvent, first)
        XCTAssertNil(state.panel.selectedEvent?.deletionTarget)

        var other = context.event(start: context.now, title: "Different row at the same time")
        other.originalOccurrenceDate = nil
        rows = [other]
        await state.events.syncFromCalendarStore()
        XCTAssertFalse(state.panel.isEventDetailPresented)
        XCTAssertNil(state.panel.selectedEvent)
        XCTAssertTrue(context.store.deletedOccurrences.isEmpty)
    }

    func testRefreshingMultidayDetailsPreservesTheSlotThatWasOpened() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let first = state.events.todayDate
        let second = first.addingDays(1)
        let dayStart = first.date(in: state.calendar)
        let nextMidnight = second.date(in: state.calendar)
        let source = DayEventSource(
            fields: EventKitEventFields(eventIdentifier: "overnight", calendarItemIdentifier: "overnight",
                                        title: "Overnight", location: nil, notes: nil, url: nil,
                                        startDate: nextMidnight.addingTimeInterval(-3600), endDate: nextMidnight.addingTimeInterval(3600),
                                        isAllDay: false, calendarIdentifier: "work", calendarTitle: "Work",
                                        isRecurring: false, allowsContentModifications: true, participationRawValue: nil),
            calendarColorRed: 0, calendarColorGreen: 0, calendarColorBlue: 0, calendarColorAlpha: 1
        )
        let built = await DayEventBuilder.buildDayEvents(
            from: [source], rangeStart: dayStart, rangeEnd: second.addingDays(1).date(in: state.calendar),
            calendar: state.calendar, resolveNativeJoinURL: { _ in nil }
        )
        let firstSlot = try XCTUnwrap(built[dayStart]?.first)
        let secondSlot = try XCTUnwrap(built[nextMidnight]?.first)
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [first: [firstSlot], second: [secondSlot]],
                                            calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        for opened in [firstSlot, secondSlot] {
            state.panel.selectedEvent = opened
            state.panel.isEventDetailPresented = true
            await state.refreshCalendarAccessStatus()
            XCTAssertEqual(state.panel.selectedEvent, opened)
            XCTAssertTrue(state.panel.isEventDetailPresented)
        }
    }

    func testRefreshingDetailsKeepsTheOpenedSegmentWhenTheSameDateRepeats() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay"))
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:00:00Z"))
        let context = try CalendarTestContext(now: midnight, timeZone: zone)
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let first = context.event(start: midnight.addingTimeInterval(-30))
        var later = context.event(start: midnight.addingTimeInterval(60))
        later.originalOccurrenceDate = first.originalOccurrenceDate
        let day = CalendarDate(date: first.slotStartDate, calendar: state.calendar)
        XCTAssertEqual(CalendarDate(date: later.slotStartDate, calendar: state.calendar), day)
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [first, later]],
                                            calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        state.panel.selectedEvent = later
        state.panel.isEventDetailPresented = true
        await state.refreshCalendarAccessStatus()
        XCTAssertEqual(state.panel.selectedEvent?.id, later.id)
    }

    func testOpenOccurrenceFollowsAMoveOntoAnotherRepeatAndIgnoresThatRepeatsDeletion() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let original = context.event(start: context.now)
        let day = state.events.todayDate.addingDays(7)
        let other = context.event(start: day.date(in: state.calendar), title: "Other repeat")
        var moved = context.event(start: other.startDate, title: "Rescheduled")
        moved.originalOccurrenceDate = original.startDate
        state.panel.selectedEvent = original
        state.panel.isEventDetailPresented = true
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [other, moved]],
                                            calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        await state.refreshCalendarAccessStatus()
        XCTAssertEqual(state.panel.selectedEvent, moved)

        let target = try XCTUnwrap(other.deletionTarget)
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [moved]], calendarEntries: CalendarTestContext.workCalendarEntries)
        }
        let error = await state.deleteEvent(target)
        XCTAssertNil(error)
        XCTAssertEqual(context.store.deletedOccurrences, [target])
        XCTAssertEqual(state.panel.selectedEvent, moved)
        XCTAssertTrue(state.panel.isEventDetailPresented)
    }

    func testInitializationDefersAccessUntilExplicitRequestLoadsSnapshot() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        XCTAssertEqual(context.appState.events.calendarAccessStatus, .authorized)
        XCTAssertEqual(context.appState.events.defaultCalendarIdentifierForNewEvents, "work")
        context.appState.preferences.showDaysWithNoEvents = true
        XCTAssertTrue(context.defaults.bool(forKey: kShowDaysWithNoEventsInAgenda))
        XCTAssertEqual(context.store.accessRequestCount, 0)
        XCTAssertTrue(context.store.operations.isEmpty)

        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .notDetermined) }
        await context.appState.refreshCalendarAccessStatus()
        XCTAssertEqual(context.appState.events.calendarAccessStatus, .notDetermined)
        XCTAssertEqual(context.store.accessRequestCount, 0)
        let day = context.appState.events.todayDate
        let event = context.event(start: day.date(in: context.appState.calendar))
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [day: [event]]) }
        let synchronized = expectation(description: "Explicit access request applied the new snapshot")
        context.appState.events.onEventsSnapshotChanged = { synchronized.fulfill() }
        defer { context.appState.events.onEventsSnapshotChanged = {} }

        context.appState.requestCalendarAccessIfNeeded()
        await fulfillment(of: [synchronized], timeout: 2)

        XCTAssertEqual(context.store.accessRequestCount, 1)
        XCTAssertEqual(context.store.operations, ["refetch"])
        XCTAssertEqual(context.appState.events.calendarAccessStatus, .authorized)
        XCTAssertEqual(context.appState.events.events(for: day), [event])
    }

    func testFailedCreateKeepsSelectedDayAndDoesNotReload() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let originalSelection = context.appState.events.selectedDate
        let start = originalSelection.addingDays(90).date(in: context.appState.calendar)
        let draft = NewEventDraft(
            title: "New meeting", location: "", isAllDay: false,
            startDate: start, endDate: start.addingTimeInterval(3600), calendarIdentifier: "work"
        )
        context.store.createError = .readOnlyCalendar

        do {
            try await context.appState.createEvent(from: draft)
            XCTFail("The read-only error must reach the form")
        } catch {
            XCTAssertEqual(error as? CalendarStoreError, .readOnlyCalendar)
        }
        XCTAssertEqual(context.appState.events.selectedDate, originalSelection)
        XCTAssertEqual(context.store.operations, ["create"])
        XCTAssertFalse(context.appState.events.isFetchingEvents)
    }

    func testFailedDeleteKeepsEventDetailsOpen() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let event = context.event(start: context.appState.events.todayDate.date(in: context.appState.calendar))
        context.appState.panel.selectedEvent = event
        context.appState.panel.isEventDetailPresented = true
        context.store.deleteError = .eventNotFound

        let target = try XCTUnwrap(event.deletionTarget)
        let error = await context.appState.deleteEvent(target)

        XCTAssertEqual(error, CalendarStoreError.eventNotFound.localizedDescription)
        XCTAssertEqual(context.appState.panel.selectedEvent, event)
        XCTAssertTrue(context.appState.panel.isEventDetailPresented)
        XCTAssertEqual(context.store.operations, ["delete"])
        XCTAssertFalse(context.appState.events.isFetchingEvents)
    }

    func testFailedDeletionCanBeRetriedAndOtherOccurrencesRemainIndependent() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let start = context.appState.events.todayDate.date(in: context.appState.calendar)
        let event = context.event(start: start)
        context.store.deleteError = .readOnlyCalendar
        await context.appState.deleteEventFromAgenda(event)
        XCTAssertEqual(context.appState.panel.panelFeedback, .error(CalendarStoreError.readOnlyCalendar.localizedDescription))

        context.store.deleteError = nil
        await context.appState.deleteEventFromAgenda(event)
        XCTAssertNil(context.appState.panel.panelFeedback)
        let nextOccurrence = start.addingTimeInterval(86400)
        let nextTarget = try XCTUnwrap(context.event(start: nextOccurrence).deletionTarget)
        let next = await context.appState.deleteEvent(nextTarget)
        XCTAssertNil(next)
        XCTAssertEqual(context.store.deletedOccurrences.map(\.startDate), [start, start, nextOccurrence])
        XCTAssertEqual(context.store.operations, ["delete", "delete", "refetch", "delete", "refetch"])
    }

    func testSuccessfulDeleteClosesOnlyTheSelectedOccurrence() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let day = context.appState.events.todayDate
        let selected = context.event(start: day.date(in: context.appState.calendar))
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [day: [selected]], calendarEntries: CalendarTestContext.workCalendarEntries) }
        await context.appState.refreshCalendarAccessStatus()
        context.appState.panel.selectedEvent = selected
        context.appState.panel.isEventDetailPresented = true
        let otherOccurrence = selected.startDate.addingTimeInterval(7 * 86400)

        let otherTarget = try XCTUnwrap(context.event(start: otherOccurrence).deletionTarget)
        let otherError = await context.appState.deleteEvent(otherTarget)

        XCTAssertNil(otherError)
        XCTAssertEqual(context.appState.panel.selectedEvent, selected)
        XCTAssertTrue(context.appState.panel.isEventDetailPresented)
        XCTAssertEqual(context.store.deletedOccurrences.last?.startDate, otherOccurrence)

        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized) }
        let selectedTarget = try XCTUnwrap(selected.deletionTarget)
        let selectedError = await context.appState.deleteEvent(selectedTarget)

        XCTAssertNil(selectedError)
        XCTAssertNil(context.appState.panel.selectedEvent)
        XCTAssertFalse(context.appState.panel.isEventDetailPresented)
        XCTAssertEqual(context.store.operations, ["delete", "refetch", "delete", "refetch"])
        XCTAssertEqual(context.store.deletedOccurrences.last?.identifier, "event")
        XCTAssertEqual(context.store.deletedOccurrences.last?.startDate, selected.startDate)
    }

    func testRevokedAccessClearsCachedEventsMeetingIndicatorAndDetails() async throws {
        let suite = "equinox.access.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_789_214_400)
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let day = CalendarDate(date: now, calendar: calendar)
        let fixture = InMemoryEventStore()
        let source = fixture.addCalendar(titled: "Work")
        let draft = NewEventDraft(title: "Meeting", location: "", url: URL(string: "https://zoom.us/j/123"),
                                  isAllDay: false, startDate: now.addingTimeInterval(60),
                                  endDate: now.addingTimeInterval(3600), calendarIdentifier: source.calendarIdentifier)
        let access = Mutex(CalendarAccessMapping.AccessKind.fullAccess)
        let store = CalendarStore(calendar: calendar, isNativeAppInstalled: { _ in false }, store: fixture,
                                  calendarSelection: CalendarSelectionService(defaults: UserDefaults(suiteName: suite)!),
                                  currentAccessKind: { access.withLock { $0 } })
        let state = AppState(calendar: calendar, calendarStore: store, preferences: PreferencesStore(defaults: defaults),
                             now: { now })
        await state.waitForInitialization()
        try await store.createEvent(from: draft)
        let fetched = await store.fetchEvents(first: day, last: day, refetch: false)
        XCTAssertTrue(fetched)
        await state.refreshCalendarAccessStatus()
        XCTAssertTrue(state.events.shouldShowMeetingIndicator)
        state.panel.selectedEvent = try XCTUnwrap(state.events.events(for: day).first)
        state.panel.isEventDetailPresented = true

        access.withLock { $0 = .denied }
        await state.refreshCalendarAccessStatus()
        XCTAssertEqual(state.events.calendarAccessStatus, .denied)
        XCTAssertTrue(state.events.eventsByDate.isEmpty)
        XCTAssertFalse(state.events.shouldShowMeetingIndicator)
        XCTAssertFalse(state.events.hasSelectedCalendars)
        XCTAssertFalse(state.events.hasCompletedInitialEventLoad)
        XCTAssertNil(state.panel.selectedEvent)
        XCTAssertFalse(state.panel.isEventDetailPresented)

        access.withLock { $0 = .fullAccess }
        await state.refreshCalendarAccessStatus()
        XCTAssertEqual(state.events.calendarAccessStatus, .authorized)
        XCTAssertTrue(state.events.eventsByDate.isEmpty, "Regranting access must wait for a fresh read")
        XCTAssertFalse(state.events.shouldShowMeetingIndicator)
    }

    func testLateSnapshotCannotRestoreEventsFromDeselectedCalendar() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let day = context.appState.events.todayDate
        let event = context.event(start: day.date(in: context.appState.calendar))
        let oldSnapshot = StubCalendarEventStore.snapshot(status: .authorized, events: [day: [event]])
        context.store.readSnapshot = { oldSnapshot }
        await context.appState.refreshCalendarAccessStatus()
        context.appState.panel.selectedEvent = event
        context.appState.panel.isEventDetailPresented = true
        let suspended = expectation(description: "Old selected-calendar snapshot suspended")
        var resume: CheckedContinuation<CalendarStoreSnapshot, Never>?
        context.store.readSnapshot = {
            await withCheckedContinuation { continuation in
                resume = continuation
                suspended.fulfill()
            }
        }
        let oldSync = Task { await context.appState.refreshCalendarAccessStatus() }
        await fulfillment(of: [suspended], timeout: 2)
        context.store.onSelectionChange = { identifier, selected in
            XCTAssertEqual(identifier, "work")
            XCTAssertFalse(selected)
        }
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, hasSelectedCalendars: false) }

        await context.appState.updateSelectedCalendar(identifier: "work", selected: false)
        resume?.resume(returning: oldSnapshot)
        await oldSync.value

        XCTAssertTrue(context.appState.events.eventsByDate.isEmpty)
        XCTAssertFalse(context.appState.events.hasSelectedCalendars)
        XCTAssertNil(context.appState.panel.selectedEvent)
        XCTAssertFalse(context.appState.panel.isEventDetailPresented)
        XCTAssertEqual(context.store.operations, ["select", "refetch"])
    }

    func testExternalChangeRefreshesSelectedEventDetails() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let day = context.appState.events.todayDate
        let event = context.event(start: day.date(in: context.appState.calendar))
        context.appState.panel.selectedEvent = event
        context.appState.panel.isEventDetailPresented = true
        let updated = context.event(start: event.startDate, title: "Updated meeting")
        context.store.readSnapshot = { StubCalendarEventStore.snapshot(status: .authorized, events: [day: [updated]], calendarEntries: CalendarTestContext.workCalendarEntries) }
        let refreshed = expectation(description: "External change synchronized")
        var refreshCount = 0
        context.appState.events.onMeetingIndicatorChanged = {
            refreshCount += 1
            if refreshCount == 1 {
                refreshed.fulfill()
            } else {
                XCTFail("One external change must synchronize presentation only once")
            }
        }
        defer { context.appState.events.onMeetingIndicatorChanged = {} }

        context.store.externalChangeHandler?()
        await fulfillment(of: [refreshed], timeout: 2)

        XCTAssertEqual(refreshCount, 1)
        XCTAssertEqual(context.appState.panel.selectedEvent, updated)
        XCTAssertTrue(context.appState.panel.isEventDetailPresented)
        XCTAssertEqual(context.store.operations, ["refetch"])
        XCTAssertEqual(context.store.accessRequestCount, 1, "The first fetch prepares access through the stub")
    }
}

@MainActor
final class PreferencesResetTests: XCTestCase {
    func testResetUsesInjectedDependenciesAndPersistsPanelState() async throws {
        let suite = "equinox.reset.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter())
        prefs.isPanelPinned = true
        prefs.isPinnedPanelVisible = true
        prefs.clockFormat = "HH:mm"
        var shortcutResets = 0
        var launchResets = 0
        let store = StubCalendarEventStore()
        let state = AppState(calendar: .equinoxGregorian(), calendarStore: store, preferences: prefs,
                             resetShortcuts: { shortcutResets += 1 },
                             disableLaunchAtLogin: { launchResets += 1 })
        await state.waitForInitialization()
        var pinChanges = 0
        state.panel.onPinStateChanged = { pinChanges += 1 }
        let error = await state.resetPreferencesToDefaults()
        XCTAssertNil(error)
        XCTAssertEqual(shortcutResets, 1)
        XCTAssertEqual(launchResets, 1)
        XCTAssertEqual(pinChanges, 1)
        XCTAssertTrue(store.operations.contains("reset"))
        let restored = PreferencesStore(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertFalse(restored.isPanelPinned)
        XCTAssertFalse(restored.isPinnedPanelVisible)
        XCTAssertNil(restored.clockFormat)
    }

    func testLaunchAtLoginResetFailureIsReportedAfterOtherSettingsReset() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let prefs = context.appState.preferences
        prefs.isPinnedPanelVisible = true
        let state = AppState(calendar: .equinoxGregorian(), calendarStore: context.store, preferences: prefs,
                             resetShortcuts: {}, disableLaunchAtLogin: { throw CalendarStoreError.calendarAccessRequired })
        await state.waitForInitialization()
        let error = await state.resetPreferencesToDefaults()
        XCTAssertNotNil(error)
        XCTAssertFalse(prefs.isPinnedPanelVisible)
        XCTAssertTrue(context.store.operations.contains("reset"))
    }
}
