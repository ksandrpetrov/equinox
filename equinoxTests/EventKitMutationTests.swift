import EventKit
import Synchronization
import XCTest
@testable import EquinoxKit

@MainActor
final class EventKitMutationTests: XCTestCase {
    func testDeletingARepeatInTheReturnedEveningUsesTheRuleEndCivilDate() throws {
        let calendar = Calendar.equinoxGregorian(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay")))
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "1987-10-25T03:00:00Z"))
        let store = EKEventStore()
        let event = try XCTUnwrap(FixtureRepeat.perform(#selector(EKEvent.init(eventStore:)), with: store)?
            .takeUnretainedValue() as? FixtureRepeat)
        event.calendar = EKCalendar(for: .event, eventStore: store)
        event.timeZone = calendar.timeZone
        event.startDate = midnight.addingTimeInterval(900) // October 24, second evening.
        event.endDate = midnight.addingTimeInterval(1200)
        for (offset, expectedSpan) in [(3000.0, EKSpan.futureEvents), (3660.0, EKSpan.thisEvent)] {
            let end = EKRecurrenceEnd(end: midnight.addingTimeInterval(offset))
            event.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: end)]
            var windows: [DateInterval] = []
            let deletion = try EventKitMutation.deletion(of: event, calendar: calendar, matching: { $0 === event }) { window in
                windows.append(window)
                return [event]
            }
            XCTAssertEqual(deletion.span, expectedSpan)
            XCTAssertEqual(windows.map(\.end), expectedSpan == .thisEvent ? [] : [midnight.addingTimeInterval(3600)])
        }
    }

    func testImmediateSaveDistinguishesLostTransportReplyFromOrdinaryFailure() async throws {
        let civil = Calendar.equinoxGregorian(timeZone: .gmt)
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func save(receiving failure: NSError) async throws {
            let fixture = InMemoryEventStore()
            let source = fixture.addCalendar(titled: "Destination")
            let draft = NewEventDraft(title: "Meeting", location: "", isAllDay: false, startDate: start,
                                      endDate: start.addingTimeInterval(600), calendarIdentifier: source.calendarIdentifier)
            fixture.saveReplyError = failure
            let store = CalendarStore(calendar: civil, store: fixture, currentAccessKind: { .fullAccess })
            try await store.createEvent(from: draft)
        }
        for code: CocoaError.Code in [.xpcConnectionInvalid, .xpcConnectionInterrupted, .xpcConnectionReplyInvalid] {
            let transport = NSError(domain: NSCocoaErrorDomain, code: code.rawValue)
            let wrapped = NSError(domain: "Fixture", code: 1, userInfo: [NSUnderlyingErrorKey: transport])
            for failure in [transport, wrapped] {
                do {
                    try await save(receiving: failure)
                    XCTFail("An interrupted calendar save cannot report success")
                } catch {
                    XCTAssertEqual(error as? CalendarStoreError, .saveUnconfirmed)
                }
            }
        }
        for failure in [NSError(domain: "Fixture", code: CocoaError.Code.xpcConnectionInvalid.rawValue),
                        NSError(domain: NSCocoaErrorDomain, code: CocoaError.Code.fileWriteNoPermission.rawValue)] {
            do {
                try await save(receiving: failure)
                XCTFail("A failed calendar save cannot report success")
            } catch {
                XCTAssertEqual(error as NSError, failure)
            }
        }
    }

    func testDraftMapsToUnsavedEventIncludingRecurrenceAndAlarm() throws {
        // Allocate objects only: no access request, fetch, save, or remove.
        let store = EKEventStore()
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "Test calendar"
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for (frequency, expected, interval): (RecurrenceFrequency, EKRecurrenceFrequency, Int) in [
            (.daily, .daily, 1), (.weekly, .weekly, 1), (.biweekly, .weekly, 2),
            (.monthly, .monthly, 1), (.yearly, .yearly, 1)
        ] {
            let event = EKEvent(eventStore: store)
            event.addAlarm(EKAlarm(relativeOffset: -60))
            event.addAlarm(EKAlarm(relativeOffset: -300))
            let repeatEnd = start.addingTimeInterval(86400 * 365)
            let draft = NewEventDraft(title: "Meeting", location: "Room", url: URL(string: "https://example.com"),
                                      notes: "Notes", isAllDay: false, startDate: start, endDate: start.addingTimeInterval(3600),
                                      calendarIdentifier: calendar.calendarIdentifier,
                                      recurrence: RecurrenceDraft(frequency: frequency, endDate: repeatEnd), alertOffset: -900)
            EventKitMutation.applyCreate(from: draft, to: event, calendar: calendar)
            XCTAssertEqual(event.title, draft.title)
            XCTAssertEqual(event.location, draft.location)
            XCTAssertEqual(event.url, draft.url)
            XCTAssertEqual(event.notes, draft.notes)
            XCTAssertEqual(event.startDate, draft.startDate)
            XCTAssertEqual(event.endDate, draft.endDate)
            XCTAssertEqual(event.calendar, calendar)
            XCTAssertFalse(event.isAllDay)
            XCTAssertEqual(event.timeZone, .current)
            let rule = try XCTUnwrap(event.recurrenceRules?.first)
            XCTAssertEqual(rule.frequency, expected)
            XCTAssertEqual(rule.interval, interval)
            XCTAssertEqual(rule.recurrenceEnd?.endDate, repeatEnd)
            XCTAssertEqual(event.alarms?.map(\.relativeOffset), [-900])
            XCTAssertEqual(DayEventSource.extract(from: [event]).first?.fields.isRecurring, true)
        }
    }

    func testOnlyOneSimpleFiniteDailyRuleQualifiesForLastOccurrenceWorkaround() {
        let end = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let limit = EKRecurrenceEnd(end: end)
        let daily = EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: limit)
        let unbounded = EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        let counted = EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 5))
        let alternate = EKRecurrenceRule(recurrenceWith: .daily, interval: 2, end: limit)
        let weekly = EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: limit)
        XCTAssertEqual(EventKitMutation.simpleDailyRecurrenceEnd([daily]), end)
        for rules in [[], [daily, daily], [daily, unbounded], [unbounded], [counted], [alternate], [weekly]] {
            XCTAssertNil(EventKitMutation.simpleDailyRecurrenceEnd(rules))
        }
    }

    func testLastRepeatDeletionUsesRefetchedOccurrenceAndRechecksItsRule() throws {
        let civil = Calendar.equinoxGregorian(timeZone: .gmt)
        let store = EKEventStore()
        let source = EKCalendar(for: .event, eventStore: store)
        let day = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let start = day.date(in: civil).addingTimeInterval(3600)
        let tomorrow = day.addingDays(1).date(in: civil)
        func occurrence(until end: Date, at instant: Date? = nil, zone: TimeZone = .gmt) -> EKEvent {
            dailyOccurrence(in: store, source: source, start: instant ?? start, until: end, zone: zone)
        }
        let original = occurrence(until: start)
        let current = occurrence(until: start)
        let extended = occurrence(until: tomorrow)
        let earlier = occurrence(until: start, at: start.addingTimeInterval(-60))
        let later = occurrence(until: tomorrow, at: start.addingTimeInterval(60))
        for (rows, target, expected): ([EKEvent], EKEvent, EKSpan) in [
            ([current], current, .futureEvents), ([extended], extended, .thisEvent),
            ([current, extended], current, .thisEvent), ([current, earlier], current, .thisEvent),
            ([extended, later], extended, .thisEvent)
        ] {
            let deletion = try EventKitMutation.deletion(of: original, calendar: civil, matching: { $0 === target }) { window in
                XCTAssertTrue(window.contains(start))
                XCTAssertEqual(window.end, tomorrow)
                return rows
            }
            XCTAssertTrue(deletion.event === target)
            XCTAssertEqual(deletion.span, expected)
        }
        for rows in [[], [extended], [current, current]] {
            XCTAssertThrowsError(try EventKitMutation.deletion(of: original, calendar: civil,
                                                               matching: { $0 === current }, refetchSeries: { _ in rows })) {
                XCTAssertEqual($0 as? CalendarStoreError, .eventNotFound)
            }
        }
        let otherZone = try XCTUnwrap(TimeZone(secondsFromGMT: 3 * 3600))
        let changedWindow = occurrence(until: start, zone: otherZone)
        for (rows, target) in [([current, later], current), ([changedWindow], changedWindow)] {
            XCTAssertThrowsError(try EventKitMutation.deletion(of: original, calendar: civil,
                                                               matching: { $0 === target }, refetchSeries: { _ in rows })) {
                XCTAssertEqual($0 as? CalendarStoreError, .cannotDeleteSingleOccurrence)
            }
        }
        let middle = try EventKitMutation.deletion(of: extended, calendar: civil, matching: { _ in true }) { _ in
            XCTFail("An ordinary occurrence needs no last-day lookup")
            return []
        }
        XCTAssertTrue(middle.event === extended)
        XCTAssertEqual(middle.span, .thisEvent)
    }

    func testLastRepeatLookupCoversTheEveningThatReturnsAfterMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Goose_Bay"))
        let civil = Calendar.equinoxGregorian(timeZone: zone)
        let iso = ISO8601DateFormatter()
        let start = try XCTUnwrap(iso.date(from: "1987-10-25T02:45:00Z"))
        let laterStart = try XCTUnwrap(iso.date(from: "1987-10-25T03:15:00Z"))
        let ruleEnd = try XCTUnwrap(iso.date(from: "1987-10-25T03:50:00Z"))
        let finalMidnight = try XCTUnwrap(iso.date(from: "1987-10-25T04:00:00Z"))
        let lastDay = CalendarDate(year: 1987, monthIndex: 9, day: 24)
        XCTAssertTrue([start, laterStart, ruleEnd].allSatisfy { CalendarDate(date: $0, calendar: civil) == lastDay })
        let store = EKEventStore()
        let source = EKCalendar(for: .event, eventStore: store)
        let selected = dailyOccurrence(in: store, source: source, start: start, until: ruleEnd, zone: zone)
        let later = dailyOccurrence(in: store, source: source, start: laterStart, until: ruleEnd, zone: zone)
        func deletion(with rows: [EKEvent]) throws -> EKSpan {
            // The store predicate selects by the displayed interval. The event's time zone owns its final day.
            try EventKitMutation.deletion(of: selected, calendar: .equinoxGregorian(timeZone: .gmt),
                                          matching: { $0 === selected }) { window in
                XCTAssertEqual(window.end, finalMidnight)
                return rows.filter { $0.startDate < window.end && $0.endDate > window.start }
            }.span
        }
        XCTAssertEqual(try deletion(with: [selected]), .futureEvents)
        XCTAssertThrowsError(try deletion(with: [selected, later])) {
            XCTAssertEqual($0 as? CalendarStoreError, .cannotDeleteSingleOccurrence)
        }
    }

    func testLastRepeatLookupChecksTheSupportedDayBeforeBuildingItsWindow() throws {
        let store = EKEventStore()
        let source = EKCalendar(for: .event, eventStore: store)
        let civil = Calendar.equinoxGregorian(timeZone: .gmt)
        let last = CalendarDate.maximumSupported
        let finalStart = last.date(in: civil)
        let supported = dailyOccurrence(in: store, source: source, start: finalStart, until: finalStart, zone: .gmt)
        let deletion = try EventKitMutation.deletion(of: supported, calendar: civil, matching: { $0 === supported }) { window in
            XCTAssertEqual(window.end, last.addingDays(1).date(in: civil))
            return [supported]
        }
        XCTAssertEqual(deletion.span, .futureEvents)
        let earlier = CalendarDate.minimumSupported.addingDays(-1).date(in: civil)
        let unsupported = dailyOccurrence(in: store, source: source, start: earlier, until: earlier, zone: .gmt)
        XCTAssertThrowsError(try EventKitMutation.deletion(of: unsupported, calendar: civil, matching: { _ in true }) { _ in
            XCTFail("An unsupported date cannot authorize truncating a series")
            return []
        }) {
            XCTAssertEqual($0 as? CalendarStoreError, .cannotDeleteSingleOccurrence)
        }
    }

    private func dailyOccurrence(in store: EKEventStore, source: EKCalendar,
                                 start: Date, until end: Date, zone: TimeZone) -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.calendar = source
        event.startDate = start
        event.endDate = start.addingTimeInterval(300)
        event.timeZone = zone
        event.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(end: end))]
        return event
    }

    func testAllDayDraftEndsBeforeAMissingMidnightOrSkippedCivilDate() throws {
        // Unsaved EKEvent interprets floating dates in the process's default zone.
        let originalZone = NSTimeZone.default
        defer { NSTimeZone.default = originalZone }
        for (name, first, exclusiveEndDay) in [
            ("America/Havana", CalendarDate(year: 2026, monthIndex: 2, day: 7), CalendarDate(year: 2026, monthIndex: 2, day: 8)),
            ("Pacific/Apia", CalendarDate(year: 2011, monthIndex: 11, day: 29), CalendarDate(year: 2011, monthIndex: 11, day: 31))
        ] {
            let zone = try XCTUnwrap(TimeZone(identifier: name))
            NSTimeZone.default = zone
            let civil = Calendar.equinoxGregorian(timeZone: zone)
            let store = EKEventStore()
            let calendar = EKCalendar(for: .event, eventStore: store)
            let event = EKEvent(eventStore: store)
            let start = first.date(in: civil)
            let draft = NewEventDraft(title: "One day", location: "", isAllDay: true,
                                      startDate: start, endDate: exclusiveEndDay.date(in: civil),
                                      calendarIdentifier: calendar.calendarIdentifier)
            EventKitMutation.applyCreate(from: draft, to: event, calendar: calendar)
            let slots = layoutEventDaySlots(
                event: EventLayoutInput(startDate: event.startDate, endDate: event.endDate, isAllDay: event.isAllDay),
                rangeStart: start, rangeEnd: exclusiveEndDay.addingDays(1).date(in: civil), calendar: civil
            )
            XCTAssertEqual(slots.map(\.dayStart), [start], name)
        }
    }

    func testAllDayDraftPreservesExclusiveEndAndOmitsOptionalFields() {
        let store = EKEventStore()
        let calendar = EKCalendar(for: .event, eventStore: store)
        let event = EKEvent(eventStore: store)
        event.addAlarm(EKAlarm(relativeOffset: -300))
        // EventKit normalizes all-day objects in the system time zone. Use the same
        // zone explicitly, but a fixed civil date rather than the wall clock.
        let civilCalendar = Calendar.equinoxGregorian(timeZone: .current)
        let start = CalendarDate(year: 2026, monthIndex: 8, day: 12).date(in: civilCalendar)
        let end = civilCalendar.date(byAdding: .day, value: 2, to: start)!
        let draft = NewEventDraft(title: "Two days", location: "", url: nil, notes: nil, isAllDay: true,
                                  startDate: start, endDate: end, calendarIdentifier: calendar.calendarIdentifier,
                                  recurrence: nil, alertOffset: nil)
        EventKitMutation.applyCreate(from: draft, to: event, calendar: calendar)
        XCTAssertTrue(event.isAllDay)
        XCTAssertEqual(event.startDate, start)
        let slots = layoutEventDaySlots(
            event: EventLayoutInput(startDate: event.startDate, endDate: event.endDate, isAllDay: true),
            rangeStart: start, rangeEnd: end.addingTimeInterval(86400), calendar: civilCalendar
        )
        XCTAssertEqual(slots.count, 2, "EventKit must not include the exclusive end date as a third day")
        XCTAssertEqual(slots.last?.dayStart, civilCalendar.date(byAdding: .day, value: 1, to: start))
        XCTAssertEqual(inclusiveAllDayEnd(start: event.startDate, end: event.endDate, calendar: civilCalendar),
                       civilCalendar.date(byAdding: .day, value: 1, to: start))
        XCTAssertNil(event.timeZone)
        XCTAssertNil(event.location)
        XCTAssertNil(event.url)
        XCTAssertNil(event.notes)
        XCTAssertTrue(event.recurrenceRules?.isEmpty ?? true)
        XCTAssertEqual(DayEventSource.extract(from: [event]).first?.fields.isRecurring, false,
                       "A standalone event must not use occurrence-only deletion wording")
        XCTAssertTrue(event.alarms?.isEmpty ?? true)
    }
}

final class CalendarStoreBoundaryTests: XCTestCase {
    @MainActor
    func testRestoringAccessAfterRevocationDuringFetchReloadsWithoutManualRetry() async throws {
        let suite = "equinox.regrant.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let civil = Calendar.equinoxGregorian(timeZone: .gmt)
        let day = CalendarDate.today(calendar: civil)
        let start = day.date(in: civil).addingTimeInterval(3600)
        let fixture = InMemoryEventStore()
        let source = fixture.addCalendar(titled: "Work")
        let id = source.calendarIdentifier
        try fixture.addWeeklyRepeat("Review", at: start, in: source)
        let access = Mutex<[CalendarAccessMapping.AccessKind]>([.fullAccess])
        let store = CalendarStore(calendar: civil, store: fixture, calendarSelection: CalendarSelectionService(defaults: UserDefaults(suiteName: suite)!),
                                  currentAccessKind: { access.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] } })
        let loaded = await store.fetchEvents(first: day, last: day, refetch: true)
        XCTAssertTrue(loaded)
        let state = AppState(calendar: civil, calendarStore: store, preferences: PreferencesStore(defaults: defaults), now: { start })
        await state.waitForInitialization()
        XCTAssertEqual(state.events.events(for: day).map(\.title), ["Review"])

        access.withLock { $0 = [.fullAccess, .denied] }
        let fetched = await store.fetchEvents(first: day, last: day, refetch: true)
        XCTAssertFalse(fetched)
        await state.refreshCalendarAccessStatus()
        XCTAssertEqual(state.events.calendarAccessStatus, .denied)
        XCTAssertFalse(state.events.hasCompletedInitialEventLoad)
        XCTAssertTrue(state.events.events(for: day).isEmpty)
        let restored = expectation(description: "Grant reloads the calendar list without a user retry")
        state.events.onEventsSnapshotChanged = {
            if state.events.hasCompletedInitialEventLoad { restored.fulfill() }
        }
        defer { state.events.onEventsSnapshotChanged = {} }
        access.withLock { $0 = [.fullAccess] }
        await state.refreshCalendarAccessStatus()
        await fulfillment(of: [restored], timeout: 3)
        XCTAssertNil(state.events.lastFetchError)
        XCTAssertEqual(state.events.calendarEntries.compactMap(\.calendar).map(\.id), [id])
        XCTAssertEqual(state.events.events(for: day).map(\.title), ["Review"])
    }

    @MainActor
    func testPendingCalendarReadErrorFollowsTheAppLanguageWithoutAnotherFetch() async throws {
        let originalLanguage = EquinoxLocalization.shared.language
        defer { EquinoxLocalization.shared.select(originalLanguage) }
        let suite = "equinox.fetch-language.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = PreferencesStore(defaults: defaults, localization: .shared)
        prefs.language = .english
        let fixture = InMemoryEventStore()
        fixture.unavailableCalendarID = fixture.addCalendar(titled: "Work").calendarIdentifier
        let civil = Calendar.equinoxGregorian(timeZone: .gmt)
        let store = CalendarStore(calendar: civil, store: fixture, calendarSelection: CalendarSelectionService(defaults: UserDefaults(suiteName: suite)!),
                                  currentAccessKind: { .fullAccess })
        let today = CalendarDate.today(calendar: civil)
        let fetched = await store.fetchEvents(first: today, last: today, refetch: true)
        XCTAssertFalse(fetched)
        let state = AppState(calendar: civil, calendarStore: store, preferences: prefs)
        await state.waitForInitialization()
        state.preferences.showsAgenda = false
        let english = try XCTUnwrap(state.events.lastFetchError?.text)
        XCTAssertEqual(english, CalendarStoreError.calendarNotFound.localizedDescription)
        prefs.language = .russian
        let russian = CalendarStoreError.calendarNotFound.localizedDescription
        XCTAssertNotEqual(russian, english)
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .fetchError(russian))
        prefs.language = .english
        XCTAssertEqual(PanelStateOverlayContent.resolve(for: state), .fetchError(english))
    }

    func testCalendarStoreCommitsCreatesFiltersReadsAndDeletesOnlyTheConfirmedRepeat() async throws {
        let civil = Calendar.equinoxGregorian(timeZone: .gmt)
        let day = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let first = day.date(in: civil).addingTimeInterval(3600)
        let following = day.addingDays(7)
        let fixture = InMemoryEventStore()
        let hidden = fixture.addCalendar(titled: "System default")
        let selected = fixture.addCalendar(titled: "Chosen destination")
        let selectedID = selected.calendarIdentifier
        let nextStart = following.date(in: civil).addingTimeInterval(3600)
        try fixture.addWeeklyRepeat("Moved here", at: first, in: selected, type: FixtureMovedRepeat.self)
        try fixture.addWeeklyRepeat("Weekly", at: first, in: selected)
        try fixture.addWeeklyRepeat("Weekly", at: nextStart, in: selected)
        let hiddenEvent = EKEvent(eventStore: fixture)
        hiddenEvent.calendar = hidden
        hiddenEvent.title = "Hidden appointment"
        hiddenEvent.startDate = first
        hiddenEvent.endDate = first.addingTimeInterval(900)
        fixture.rows.append(hiddenEvent)

        let suite = "equinox.store-contract.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set([selectedID], forKey: "SelectedCalendars")
        let store = CalendarStore(calendar: civil, store: fixture, calendarSelection: CalendarSelectionService(defaults: defaults),
                                  currentAccessKind: { .fullAccess })
        try await store.createEvent(from: NewEventDraft(title: "Created", location: "", isAllDay: false,
                                                        startDate: first, endDate: first.addingTimeInterval(600), calendarIdentifier: selectedID))
        let fetched = await store.fetchEvents(first: day, last: following, refetch: true)
        XCTAssertTrue(fetched)
        let before = await store.snapshot().eventsByDate
        XCTAssertEqual(before[day]?.map(\.title), ["Created", "Moved here", "Weekly"])
        XCTAssertEqual(before[following]?.map(\.title), ["Weekly"])
        let target = try XCTUnwrap(before[day]?.first(where: { $0.title == "Weekly" })?.deletionTarget)
        try await store.deleteEvent(target)
        let refetched = await store.fetchEvents(first: day, last: following, refetch: true)
        XCTAssertTrue(refetched)
        let after = await store.snapshot().eventsByDate
        XCTAssertEqual(after[day]?.map(\.title), ["Created", "Moved here"])
        XCTAssertEqual(after[following], before[following])
    }

    @MainActor
    func testLostDeletionReplyRefreshesAgendaAndDetailsWithoutDeletingAgain() async throws {
        for fromDetails in [false, true] {
            for committed in [false, true] {
                try await checkLostDeletionReply(fromDetails: fromDetails, committed: committed)
            }
        }
    }

    @MainActor
    private func checkLostDeletionReply(fromDetails: Bool, committed: Bool) async throws {
        let suite = "equinox.delete-reply.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let civil = Calendar.equinoxGregorian(timeZone: .gmt)
        let day = CalendarDate(year: 2026, monthIndex: 5, day: 10)
        let start = day.date(in: civil).addingTimeInterval(3600)
        let fixture = InMemoryEventStore()
        let calendar = fixture.addCalendar(titled: "Work")
        try fixture.addWeeklyRepeat("Confirmed", at: start, in: calendar)
        try fixture.addWeeklyRepeat("Neighbor", at: start.addingTimeInterval(3600), in: calendar)
        let attempts = Mutex(0)
        fixture.appliesRemoval = committed
        fixture.afterRemove = {
            attempts.withLock { $0 += 1 }
            throw CocoaError(.xpcConnectionInterrupted)
        }
        let store = CalendarStore(calendar: civil, store: fixture,
                                  calendarSelection: CalendarSelectionService(defaults: UserDefaults(suiteName: suite)!),
                                  currentAccessKind: { .fullAccess })
        let state = AppState(calendar: civil, calendarStore: store, preferences: PreferencesStore(defaults: defaults),
                             now: { start })
        await state.waitForInitialization()
        let fetched = await store.fetchEvents(first: day, last: day, refetch: false)
        XCTAssertTrue(fetched)
        await state.refreshCalendarAccessStatus()
        let target = try XCTUnwrap(state.events.events(for: day).first { $0.title == "Confirmed" })
        let deletionTarget = try XCTUnwrap(target.deletionTarget)
        let warning = String(localized: "Calendar did not confirm the deletion. Check whether the event is still in Calendar before trying again.",
                             bundle: .equinox, comment: "A calendar deletion lost its reply")
        if fromDetails {
            state.panel.selectedEvent = target
            state.panel.isEventDetailPresented = true
            let feedback = await state.deleteEvent(deletionTarget)
            XCTAssertEqual(feedback, warning)
            XCTAssertEqual(state.panel.isEventDetailPresented, !committed)
        } else {
            await state.deleteEventFromAgenda(target)
        }

        let expected = committed ? ["Neighbor"] : ["Confirmed", "Neighbor"]
        XCTAssertEqual(state.events.events(for: day).map(\.title), expected)
        XCTAssertEqual(attempts.withLock { $0 }, 1)
        XCTAssertEqual(state.panel.panelFeedback, .deletionFailed(deletionTarget, .calendar(.deletionUnconfirmed)))
        XCTAssertEqual(state.panel.detailDeletionError, fromDetails && !committed ? warning : nil)

        let refreshed = await store.fetchEvents(first: day, last: day, refetch: true)
        XCTAssertTrue(refreshed)
        let stored = await store.snapshot().eventsByDate[day]
        XCTAssertEqual(stored?.map(\.title), expected)
    }
}

private class FixtureRepeat: EKEvent {
    override var eventIdentifier: String! { "weekly-fixture" }
    override var occurrenceDate: Date! { startDate }
}

private final class FixtureMovedRepeat: FixtureRepeat {
    override var occurrenceDate: Date! { startDate.addingTimeInterval(-7 * 86_400) }
    override var isDetached: Bool { true }
}

/// Implements EventKit's read/write boundary in memory so a wrong commit, calendar list
/// or recurrence span is observable in the next CalendarStore snapshot.
final class InMemoryEventStore: EKEventStore {
    private var fixtureCalendars: [EKCalendar] = []
    var unavailableCalendarID: String?
    var rows: [EKEvent] = []
    var saveReplyError: NSError?
    var appliesRemoval = true
    var afterRemove: (@Sendable () throws -> Void)?

    func addCalendar(titled title: String) -> EKCalendar {
        let calendar = EKCalendar(for: .event, eventStore: self)
        calendar.title = title
        fixtureCalendars.append(calendar)
        return calendar
    }

    fileprivate func addWeeklyRepeat(_ title: String, at start: Date, in calendar: EKCalendar,
                                     type: FixtureRepeat.Type = FixtureRepeat.self) throws {
        let event = try XCTUnwrap(type.perform(#selector(EKEvent.init(eventStore:)), with: self)?
            .takeUnretainedValue() as? FixtureRepeat)
        event.calendar = calendar
        event.title = title
        event.startDate = start
        event.endDate = start.addingTimeInterval(900)
        event.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)]
        rows.append(event)
    }

    override func reset() {}
    override func refreshSourcesIfNecessary() {}
    override func requestFullAccessToEvents(completion: @escaping EKEventStoreRequestAccessCompletionHandler) {
        XCTFail("A fixture with known access must never prompt for system calendar access")
        completion(false, nil)
    }
    override var defaultCalendarForNewEvents: EKCalendar? { fixtureCalendars.first }
    override func calendars(for entityType: EKEntityType) -> [EKCalendar] { fixtureCalendars }
    override func calendar(withIdentifier identifier: String) -> EKCalendar? {
        guard identifier != unavailableCalendarID else { return nil }
        return fixtureCalendars.first { $0.calendarIdentifier == identifier }
    }
    override func event(withIdentifier identifier: String) -> EKEvent? { nil }

    override func predicateForEvents(withStart startDate: Date, end endDate: Date, calendars: [EKCalendar]?) -> NSPredicate {
        let ids = calendars.map { Set($0.map(\.calendarIdentifier)) }
        return NSPredicate { value, _ in
            guard let event = value as? EKEvent else { return false }
            return event.startDate < endDate && event.endDate > startDate && (ids?.contains(event.calendar.calendarIdentifier) ?? true)
        }
    }

    override func events(matching predicate: NSPredicate) -> [EKEvent] {
        rows.filter { predicate.evaluate(with: $0) }
    }

    override func save(_ event: EKEvent, span: EKSpan, commit: Bool) throws {
        if commit { rows.append(event) }
        if let saveReplyError { throw saveReplyError }
    }

    override func remove(_ event: EKEvent, span: EKSpan, commit: Bool) throws {
        guard commit else { return }
        if appliesRemoval {
            rows.removeAll { row in
                row === event || (span == .futureEvents && row.eventIdentifier == event.eventIdentifier && row.startDate >= event.startDate)
            }
        }
        try afterRemove?()
    }
}
