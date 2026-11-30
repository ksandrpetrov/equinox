import EventKit
import Foundation

actor CalendarStore: CalendarEventStore {
    private let store: EKEventStore
    private let currentAccessKind: @Sendable () -> CalendarAccessMapping.AccessKind
    private let calendar: Calendar
    private let isNativeAppInstalled: NativeAppInstalledChecker
    private var externalChangeHandler: (@Sendable () -> Void)?
    private var hasPendingExternalChange = false
    private nonisolated(unsafe) var storeObserver: NSObjectProtocol?

    private var fetchCache = EventFetchCache()
    private var calendarSelection: CalendarSelectionService
    private var previousAccessStatus: CalendarAccessStatus?
    private var needsPreparation = true
    private var hasCompletedInitialLoad = false

    private var hasCalendarAccess: Bool {
        accessStatus() == .authorized
    }

    private func accessStatus(for kind: CalendarAccessMapping.AccessKind? = nil) -> CalendarAccessStatus {
        let status = CalendarAccessMapping.guiStatus(for: kind ?? currentAccessKind())
        guard status != previousAccessStatus else { return status }
        previousAccessStatus = status
        if status.isAuthorized {
            invalidateEvents()
        } else {
            fetchCache.clearEvents()
            calendarSelection.clearEntries()
            needsPreparation = true
            hasCompletedInitialLoad = false
        }
        return status
    }

    init(
        calendar: Calendar,
        isNativeAppInstalled: @escaping NativeAppInstalledChecker = NativeJoinURLResolver.defaultInstalledChecker,
        store: sending EKEventStore = EKEventStore(),
        calendarSelection: sending CalendarSelectionService = CalendarSelectionService(),
        currentAccessKind: @escaping @Sendable () -> CalendarAccessMapping.AccessKind = CalendarAccessMapping.currentKind
    ) {
        self.calendar = calendar
        self.isNativeAppInstalled = isNativeAppInstalled
        self.store = store
        self.calendarSelection = calendarSelection
        self.currentAccessKind = currentAccessKind

        storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { [weak self] _ in
            Task { await self?.handleExternalChange() }
        }
    }

    func setExternalChangeHandler(_ handler: @escaping @Sendable () -> Void) {
        externalChangeHandler = handler
        if hasPendingExternalChange {
            hasPendingExternalChange = false
            handler()
        }
    }

    deinit {
        if let storeObserver {
            NotificationCenter.default.removeObserver(storeObserver)
        }
    }

    func snapshot() -> CalendarStoreSnapshot {
        let status = accessStatus()
        return CalendarStoreSnapshot(
            accessStatus: status,
            eventsByDate: status.isAuthorized ? fetchCache.selectedCalendarEvents : [:],
            calendarEntries: status.isAuthorized ? calendarSelection.calendarEntries : [],
            defaultCalendarIdentifier: status.isAuthorized ? defaultCalendarIdentifierForNewEvents() : nil,
            hasSelectedCalendars: status.isAuthorized && calendarSelection.hasSelectedCalendars(),
            lastFetchError: fetchCache.lastFetchError,
            hasCompletedInitialLoad: hasCompletedInitialLoad,
            fetchedDayJulians: fetchCache.fetchedDayJulians
        )
    }

    private func defaultCalendarIdentifierForNewEvents() -> String? {
        guard let calendar = store.defaultCalendarForNewEvents,
              calendar.allowsContentModifications else { return nil }
        return calendar.calendarIdentifier
    }

    func requestCalendarAccessIfNeeded() async -> Bool {
        // Write-only permission still allows a full-access request for this read/write UI.
        let kind = currentAccessKind()
        let status = accessStatus(for: kind)
        guard kind.canRequestFullAccess else { return status.isAuthorized }

        return await withCheckedContinuation { continuation in
            store.requestFullAccessToEvents { @Sendable granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    func fetchEvents(first: CalendarDate, last: CalendarDate, refetch: Bool) async -> Bool {
        guard first.isValid, last.isValid, first <= last else { return false }
        guard hasCalendarAccess else { return false }
        if needsPreparation || refetch { prepareStore() }
        let revision = fetchCache.revision
        let primarySucceeded = await fetchEventsWithStartDate(
            first,
            endDate: last,
            refetch: refetch
        )
        guard primarySucceeded, fetchCache.revision == revision else { return false }

        let meetingDays = EventFetchRange.meetingMonitorDays(now: Date(), calendar: calendar)
        var retainedRanges = [(first: first, last: last)]
        if meetingDays.first < first || meetingDays.last > last {
            let todaySucceeded = await fetchEventsWithStartDate(
                meetingDays.first,
                endDate: meetingDays.last,
                refetch: false
            )
            guard todaySucceeded, fetchCache.revision == revision else { return false }
            retainedRanges.append(meetingDays)
        }
        guard fetchCache.publishFetchedEvents(inside: retainedRanges) else { return false }
        hasCompletedInitialLoad = true
        return true
    }

    func createEvent(from draft: NewEventDraft) throws {
        try draft.validate(calendar: calendar)
        guard hasCalendarAccess else { throw CalendarStoreError.calendarAccessRequired }
        guard let ekCalendar = store.calendar(withIdentifier: draft.calendarIdentifier) else {
            throw CalendarStoreError.calendarNotFound
        }
        guard ekCalendar.allowsContentModifications else {
            throw CalendarStoreError.readOnlyCalendar
        }
        let event = EKEvent(eventStore: store)
        EventKitMutation.applyCreate(from: draft, to: event, calendar: ekCalendar)

        try commit(reportingLostReplyAs: .saveUnconfirmed) {
            try store.save(event, span: .thisEvent, commit: true)
        }
    }

    func deleteEvent(_ target: EventDeletionTarget) throws {
        guard hasCalendarAccess else { throw CalendarStoreError.calendarAccessRequired }
        guard target.startDate.timeIntervalSinceReferenceDate.isFinite,
              target.occurrenceDate?.timeIntervalSinceReferenceDate.isFinite != false else {
            throw CalendarStoreError.eventNotFound
        }
        guard let initial = eventOccurrence(matching: target) else {
            throw CalendarStoreError.eventNotFound
        }
        let deletion = try EventKitMutation.deletion(of: initial, calendar: calendar,
                                                    matching: { $0.matchesDeletionTarget(target) }) { window in
            let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: [initial.calendar])
            let itemID = initial.calendarItemIdentifier
            let externalID = initial.calendarItemExternalIdentifier
            return store.events(matching: predicate).filter { candidate in
                candidate.eventIdentifier == target.identifier ||
                    candidate.calendarItemIdentifier == itemID ||
                    (externalID != nil && candidate.calendarItemExternalIdentifier == externalID)
            }
        }
        let event = deletion.event
        if EventParticipationMapping.isDeclinedParticipation(
            eventKitRawValue: event.equinoxParticipationRawValue
        ) {
            throw CalendarStoreError.eventNotFound
        }
        guard event.calendar.allowsContentModifications else {
            throw CalendarStoreError.readOnlyCalendar
        }
        try commit(reportingLostReplyAs: .deletionUnconfirmed) {
            try store.remove(event, span: deletion.span, commit: true)
        }
    }

    func updateSelectedCalendar(identifier: String, selected: Bool) async {
        calendarSelection.updateSelectedCalendar(identifier: identifier, selected: selected)
        invalidateEvents()
        applyCalendarFilter()
    }

    func resetCalendarSelection() {
        calendarSelection.clearEntries()
        invalidateEvents()
        guard hasCalendarAccess else {
            applyCalendarFilter()
            return
        }
        prepareStore()
        applyCalendarFilter()
    }

    func invalidateTimeContext() {
        fetchCache.clearEvents()
        needsPreparation = true
        hasCompletedInitialLoad = false
    }

    // MARK: - Private

    private func commit(reportingLostReplyAs unconfirmed: CalendarStoreError, _ write: () throws -> Void) throws {
        do {
            try write()
        } catch {
            guard EventKitMutation.lostReply(error as NSError) else { throw error }
            invalidateEvents()
            throw unconfirmed
        }
        invalidateEvents()
    }

    private func invalidateEvents() {
        fetchCache.invalidate()
        needsPreparation = true
    }

    private func handleExternalChange() {
        invalidateEvents()
        if let externalChangeHandler {
            externalChangeHandler()
        } else {
            hasPendingExternalChange = true
        }
    }

    private func prepareStore() {
        fetchCache.invalidate()
        refreshEventKitStore()
        let previousSelection = calendarSelection.selectedCalendarIDs()
        calendarSelection.refresh(from: store)
        if calendarSelection.selectedCalendarIDs() != previousSelection {
            applyCalendarFilter()
        }
        needsPreparation = false
    }

    private func refreshEventKitStore() {
        store.reset()
        store.refreshSourcesIfNecessary()
    }

    private func eventOccurrence(matching target: EventDeletionTarget) -> EKEvent? {
        if let directMatch = store.event(withIdentifier: target.identifier),
           directMatch.refresh(),
           directMatch.matchesDeletionTarget(target) {
            return directMatch
        }

        // Identifier lookup returns the first repeat. A detached occurrence can share
        // its displayed start with another repeat, so also verify the original date.
        guard let sourceCalendar = store.calendar(withIdentifier: target.calendarIdentifier) else { return nil }
        let predicate = store.predicateForEvents(
            withStart: target.startDate.addingTimeInterval(-1),
            end: target.startDate.addingTimeInterval(1),
            calendars: [sourceCalendar]
        )
        return store.events(matching: predicate).first { $0.matchesDeletionTarget(target) }
    }

    private func fetchEventsWithStartDate(
        _ startDate: CalendarDate,
        endDate: CalendarDate,
        refetch: Bool
    ) async -> Bool {
        guard hasCalendarAccess else {
            fetchCache.clearEvents()
            fetchCache.lastFetchError = String(localized: "Calendar access is required to load events.", bundle: .equinox, comment: "Fetch error")
            return false
        }

        guard let fetchRange = fetchCache.prepareFetchRange(first: startDate, last: endDate, refetch: refetch) else {
            fetchCache.lastFetchError = nil
            return true
        }

        let revision = fetchCache.revision
        guard let cals = calendarSelection.validCalendars(resolve: store.calendar(withIdentifier:)) else {
            fetchCache.lastFetchError = CalendarStoreError.calendarNotFound.localizedDescription
            return false
        }
        if cals.isEmpty {
            return fetchCache.commitFetch(chunks: [], plan: fetchRange, calendar: calendar)
        }
        var results: [EventFetchCache.QueryResult] = []
        for chunk in fetchRange.queryChunks {
            let rangeStart = chunk.first.date(in: calendar)
            let rangeEnd = EventFetchRange.queryEnd(after: chunk.last, calendar: calendar)
            guard rangeStart < rangeEnd else { continue } // A time-zone change can skip a whole civil day.
            let predicate = store.predicateForEvents(withStart: rangeStart, end: rangeEnd, calendars: cals)
            let sources = DayEventSource.extract(from: store.events(matching: predicate))
            let chunkEvents = await DayEventBuilder.buildDayEvents(
                from: sources,
                rangeStart: rangeStart,
                rangeEnd: rangeEnd,
                calendar: calendar,
                resolveNativeJoinURL: { [isNativeAppInstalled] url in
                    await NativeJoinURLResolver.resolveNativeJoinURL(from: url, isAppInstalled: isNativeAppInstalled)
                }
            )
            guard hasCalendarAccess, fetchCache.revision == revision else { return false }
            results.append(.init(days: IndexSet(integersIn: chunk.first.julian...chunk.last.julian), events: chunkEvents))
        }
        return fetchCache.commitFetch(chunks: results, plan: fetchRange, calendar: calendar)
    }

    private func applyCalendarFilter() {
        fetchCache.hideUnselectedCalendars(selectedIDs: calendarSelection.selectedCalendarIDs())
    }

}
