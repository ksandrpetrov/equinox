import AppKit
import EventKit
import Synchronization
import XCTest
@testable import EquinoxKit

@MainActor
final class AppStateCalendarTests: XCTestCase {
    func testSavingAnUnrelatedEventPreservesAnUnconfirmedDeletion() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let event = context.event(start: context.now)
        let target = try XCTUnwrap(event.deletionTarget)
        context.showWorkEvents([event], on: state.events.todayDate)
        await context.finishInitialization()
        context.store.deleteError = .deletionUnconfirmed
        await state.deleteEventFromAgenda(event)
        let warning = PanelFeedback.deletionFailed(target, .calendar(.deletionUnconfirmed))
        XCTAssertEqual(state.panel.panelFeedback, warning)
        let draft = NewEventDraft(title: "Separate appointment", location: "", isAllDay: false,
                                  startDate: event.endDate, endDate: event.endDate.addingTimeInterval(3600), calendarIdentifier: "work")
        try await state.createEvent(from: draft)
        XCTAssertEqual(state.panel.panelFeedback, warning)
        state.presentEventDetails(event)
        XCTAssertEqual(state.panel.detailDeletionError, CalendarStoreError.deletionUnconfirmed.localizedDescription)
        XCTAssertEqual(context.store.deletedOccurrences, [target])
        XCTAssertEqual(context.store.createdDrafts, [draft])
    }

    func testHiddenCalendarConfirmationAndTwoUnconfirmedOccurrencesRemainIndependent() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let first = context.event(start: context.now)
        let second = context.event(start: first.endDate)
        let targets = try [first, second].map { try XCTUnwrap($0.deletionTarget) }
        var hidden = SelectableCalendar(id: "other", title: "Other", sourceTitle: "Local", isSelected: false,
                                        colorRed: 0, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true)
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [first, second]],
                                            calendarEntries: CalendarTestContext.workCalendarEntries + [.calendar(hidden)])
        }
        context.store.onSelectionChange = { _, selected in hidden.isSelected = selected }
        await context.finishInitialization()
        context.store.deleteError = .deletionUnconfirmed
        await state.deleteEventFromAgenda(first)
        await state.deleteEventFromAgenda(second)
        let secondWarning = PanelFeedback.deletionFailed(targets[1], .calendar(.deletionUnconfirmed))
        XCTAssertEqual(state.panel.panelFeedback, secondWarning)
        state.presentEventDetails(first)
        XCTAssertEqual(state.panel.detailDeletionError, CalendarStoreError.deletionUnconfirmed.localizedDescription)

        let draft = NewEventDraft(title: "Separate appointment", location: "", isAllDay: false, startDate: second.startDate,
                                  endDate: second.endDate, calendarIdentifier: hidden.id)
        try await state.createEvent(from: draft)
        XCTAssertEqual(state.panel.panelFeedback, .savedToHiddenCalendar(id: hidden.id, title: hidden.title, start: .timed(second.startDate)))
        await state.showSavedEventInAgenda()
        XCTAssertTrue(hidden.isSelected)
        XCTAssertEqual(state.panel.panelFeedback, secondWarning)

        context.store.deleteError = nil
        await state.deleteEvent(targets[0])
        XCTAssertEqual(state.panel.panelFeedback, secondWarning)
        state.dismissPanelFeedback()
        XCTAssertNil(state.panel.panelFeedback)
        XCTAssertEqual(context.store.deletedOccurrences, targets + [targets[0]])
        XCTAssertEqual(context.store.createdDrafts, [draft])
    }

    func testCalendarFailureFollowsTheAppLanguageWithoutRepeatingDeletion() async throws {
        let language = EquinoxLocalization.shared.language
        defer { EquinoxLocalization.shared.select(language) }
        let context = try CalendarTestContext(localization: .shared)
        defer { context.cleanUp() }
        let state = context.appState
        let event = context.event(start: context.now)
        let target = try XCTUnwrap(event.deletionTarget)
        context.showWorkEvents([event], on: state.events.todayDate)
        await context.finishInitialization()
        state.preferences.language = .english
        state.presentEventDetails(event)
        context.store.deleteError = .deletionUnconfirmed
        let english = await state.deleteEvent(target)
        XCTAssertEqual(state.panel.detailDeletionError, english)
        state.preferences.language = .russian
        let russian = CalendarStoreError.deletionUnconfirmed.localizedDescription
        XCTAssertNotEqual(english, russian)
        XCTAssertEqual(state.panel.detailDeletionError, russian)
        XCTAssertEqual(context.store.deletedOccurrences, [target])
        let providerMessage = "Provider unavailable"
        context.store.deleteError = nil
        context.store.onDelete = { _ in
            throw NSError(domain: "QA", code: 1, userInfo: [NSLocalizedDescriptionKey: providerMessage])
        }
        await state.deleteEvent(target)
        state.preferences.language = .english
        XCTAssertEqual(state.panel.detailDeletionError, providerMessage)
        XCTAssertEqual(context.store.deletedOccurrences, [target, target])
    }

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
        XCTAssertEqual(state.panel.panelFeedback, .savedToHiddenCalendar(id: "work", title: "Work", start: .timed(event.startDate)))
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

    func testHiddenCalendarConfirmationFollowsCalendarRenamesAndTheCurrentTimeZone() async throws {
        let east = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "Europe/Moscow")))
        defer { east.cleanUp() }
        let west = try CalendarTestContext(timeZone: XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        defer { west.cleanUp() }
        let day = CalendarDate(year: 2028, monthIndex: 5, day: 14)
        func entry(_ id: String, _ title: String, _ source: String) -> CalendarListEntry {
            .calendar(SelectableCalendar(id: id, title: title, sourceTitle: source, isSelected: false,
                      colorRed: 0, colorGreen: 0, colorBlue: 0, colorAlpha: 1, allowsContentModifications: true))
        }
        var title = "Work"
        east.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, calendarEntries: [
                entry("work", title, "Local"), entry("other", "Team", "iCloud")
            ], hasSelectedCalendars: false)
        }
        west.store.readSnapshot = east.store.readSnapshot
        await east.finishInitialization()
        await west.finishInitialization()
        for allDay in [false, true] {
            let midnight = day.date(in: east.appState.calendar)
            let start = allDay ? midnight : midnight.addingTimeInterval(3600)
            let end = allDay ? day.addingDays(1).date(in: east.appState.calendar) : start.addingTimeInterval(3600)
            let draft = NewEventDraft(title: "Trip", location: "", isAllDay: allDay,
                                      startDate: start, endDate: end, calendarIdentifier: "work")
            title = "Work"
            try await east.appState.createEvent(from: draft)
            title = "Team"
            await east.appState.events.syncFromCalendarStore()
            let confirmation = east.appState.panel.panelFeedback
            guard case let .savedToHiddenCalendar(id, displayTitle, _) = confirmation else {
                return XCTFail("The saved event is still hidden")
            }
            XCTAssertEqual(id, "work")
            XCTAssertEqual(displayTitle, "Team (Local)")
            // Present the same pending confirmation in the destination time zone.
            west.appState.panel.presentFeedback(confirmation)
            await west.appState.showSavedEventInAgenda()
            XCTAssertEqual(west.appState.events.selectedDate, allDay ? day : day.addingDays(-1))
            XCTAssertEqual(east.store.createdDrafts.last, draft)
            XCTAssertTrue(west.store.createdDrafts.isEmpty)
        }
    }

    func testRetryingAnAgendaDeletionInTheInspectorClearsTheEarlierWarning() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let meeting = context.event(start: context.now)
        let target = try XCTUnwrap(meeting.deletionTarget)
        context.showWorkEvents([meeting], on: day)
        await context.finishInitialization()
        context.store.deleteError = .deletionUnconfirmed
        await state.deleteEventFromAgenda(meeting)
        XCTAssertNotNil(state.panel.panelFeedback)
        XCTAssertEqual(context.store.deletedOccurrences, [target])

        state.presentEventDetails(meeting)
        context.store.deleteError = nil
        context.showWorkEvents([], on: day)
        let error = await state.deleteEvent(target)
        XCTAssertNil(error)
        XCTAssertNil(state.panel.eventInDetailDrawer)
        XCTAssertNil(state.panel.panelFeedback, "The confirmed retry resolves the previous deletion warning")
        XCTAssertEqual(context.store.deletedOccurrences, [target, target])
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

    func testUnconfirmedDeletionStillWarnsWhenAnotherDetailIsOpen() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let day = state.events.todayDate
        let original = context.event(start: context.now, title: "Original")
        let other = context.event(start: context.now.addingTimeInterval(3600), title: "Next meeting")
        context.showWorkEvents([original, other], on: day)
        await context.finishInitialization()
        state.panel.presentFeedback(.error(.calendar(.calendarNotFound)))
        state.presentEventDetails(original)
        let target = try XCTUnwrap(original.deletionTarget)
        let started = expectation(description: "Deletion pending")
        var reply: CheckedContinuation<Void, Never>?
        context.store.onDelete = { _ in
            await withCheckedContinuation { reply = $0; started.fulfill() }
            throw CalendarStoreError.deletionUnconfirmed
        }
        let deletion = Task { await state.deleteEvent(target) }
        await fulfillment(of: [started], timeout: 2)

        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: [day: [other]],
                calendarEntries: CalendarTestContext.workCalendarEntries, fetchedDayJulians: IndexSet(integer: day.julian))
        }
        await state.refreshCalendarAccessStatus()
        XCTAssertNil(state.panel.eventInDetailDrawer)
        state.presentEventDetails(other)
        reply?.resume()
        let message = await deletion.value

        XCTAssertEqual(message, CalendarStoreError.deletionUnconfirmed.localizedDescription)
        XCTAssertEqual(state.panel.eventInDetailDrawer, other)
        XCTAssertEqual(state.panel.panelFeedback, .deletionFailed(target, .calendar(.deletionUnconfirmed)))
        XCTAssertNil(state.panel.detailDeletionError, "A different occurrence must not show the warning inside its inspector")
        XCTAssertEqual(context.store.deletedOccurrences, [target])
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
        delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: "equinox://date/now"))])
        XCTAssertEqual(state.events.selectedDate, CalendarDate(date: context.now, calendar: state.calendar))
        XCTAssertEqual(presentations, 4)
        delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: "EQUINOX://date/3333-12-31"))])
        XCTAssertEqual(state.events.selectedDate, .maximumSupported)
        XCTAssertEqual(presentations, 5)
    }

    func testNowLinkImmediatelyRefreshesTodayAndFocusesItsHeaderAfterMidnight() async throws {
        let calendar = Calendar.equinoxGregorian(timeZone: .gmt)
        let today = CalendarDate(year: 2028, monthIndex: 1, day: 29)
        var clock = today.addingDays(-1).date(in: calendar)
        let context = try CalendarTestContext(clock: { clock })
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let delegate = AppDelegate()
        delegate.appState = state
        var presentations = 0
        state.onRequestPresentPanel = { presentations += 1 }
        XCTAssertEqual(state.events.todayDate, today.addingDays(-1))
        state.panel.isPanelVisible = true
        clock = today.date(in: calendar)
        let freshDay = expectation(description: "Fetch the new day's schedule")
        context.store.onFetch = { first, last, refetch in
            if refetch, first <= today, today <= last { freshDay.fulfill() }
            return true
        }
        delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: "equinox://date/now"))])
        XCTAssertEqual(state.events.todayDate, today)
        XCTAssertEqual(state.events.selectedDate, today)
        XCTAssertEqual(state.events.currentTime, clock)
        XCTAssertTrue(state.events.agendaFocusesDayStart)
        XCTAssertEqual(presentations, 1)
        await fulfillment(of: [freshDay], timeout: 2)
    }

    func testOpeningMultipleDateLinksPresentsTheLastValidDestinationOnce() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let delegate = AppDelegate()
        delegate.appState = state
        var presentations = 0
        state.onRequestPresentPanel = { presentations += 1 }
        let links = try ["equinox://other/2026-03-01", "equinox://date/now",
                         "EQUINOX://DATE/2028-02-29", "equinox://date/2028-02-30"].map {
            try XCTUnwrap(URL(string: $0))
        }
        delegate.application(NSApplication.shared, open: links)
        XCTAssertEqual(state.events.selectedDate, CalendarDate(year: 2028, monthIndex: 1, day: 29))
        XCTAssertEqual(presentations, 1)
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
        XCTAssertEqual(context.appState.events.lastFetchError, .reported("Reload failed"))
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
        XCTAssertEqual(context.appState.events.lastFetchError, .reported("Reload failed"))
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
        let start = context.appState.events.todayDate.date(in: context.appState.calendar)
        let event = context.event(start: start)
        context.showWorkEvents([event], on: context.appState.events.todayDate)
        await context.finishInitialization()
        context.store.deleteError = .readOnlyCalendar
        await context.appState.deleteEventFromAgenda(event)
        XCTAssertEqual(context.appState.panel.panelFeedback,
                       .deletionFailed(try XCTUnwrap(event.deletionTarget), .calendar(.readOnlyCalendar)))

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

    func testOpenStandaloneItemWithoutEventIdentifierFollowsItsReschedule() async throws {
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        await context.finishInitialization()
        let state = context.appState
        let first = state.events.todayDate
        let next = first.addingDays(1)
        func row(on day: CalendarDate, itemID: String, title: String) throws -> DayEvent {
            let midnight = day.date(in: state.calendar)
            let start = midnight.addingTimeInterval(3600)
            let end = start.addingTimeInterval(1800)
            let fields = EventKitEventFields(eventIdentifier: nil, calendarItemIdentifier: itemID,
                title: title, location: nil, notes: nil, url: nil, startDate: start, endDate: end,
                isAllDay: false, calendarIdentifier: "work", calendarTitle: "Work", isRecurring: false,
                allowsContentModifications: false, participationRawValue: nil)
            let slot = try XCTUnwrap(layoutEventDaySlots(event: .init(startDate: start, endDate: end, isAllDay: false),
                rangeStart: start, rangeEnd: end, calendar: state.calendar).first)
            return DayEventMapping.dayEvent(from: fields, calendarColorComponents: (0, 0, 0, 1), slot: slot, joinURL: nil)
        }
        let original = try row(on: first, itemID: "shared-item", title: "Review")
        let other = try row(on: first, itemID: "different-item", title: "Review")
        let moved = try row(on: next, itemID: "shared-item", title: "Rescheduled")
        context.showWorkEvents([original, other], on: first)
        await state.events.syncFromCalendarStore()
        state.presentEventDetails(original)
        var days = [first: [other], next: [moved]]
        context.store.readSnapshot = {
            StubCalendarEventStore.snapshot(status: .authorized, events: days, calendarEntries: CalendarTestContext.workCalendarEntries,
                                            fetchedDayJulians: IndexSet(integersIn: first.julian...next.julian))
        }
        await state.events.syncFromCalendarStore()
        XCTAssertEqual(state.panel.eventInDetailDrawer, moved)
        XCTAssertNil(state.panel.eventInDetailDrawer?.deletionTarget)
        days = [first: [other]]
        await state.events.syncFromCalendarStore()
        XCTAssertNil(state.panel.eventInDetailDrawer)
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
        XCTAssertEqual(context.store.accessRequestCount, 0, "A refresh must not prompt for calendar access")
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
        try await state.resetPreferencesToDefaults()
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
        do {
            try await state.resetPreferencesToDefaults()
            XCTFail("Reset must report the login-item failure")
        } catch {
            XCTAssertEqual(error as? CalendarStoreError, .calendarAccessRequired)
        }
        XCTAssertFalse(prefs.isPinnedPanelVisible)
        XCTAssertTrue(context.store.operations.contains("reset"))
    }
}
