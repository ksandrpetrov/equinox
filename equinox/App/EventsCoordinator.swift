import Foundation

@Observable
@MainActor
final class EventsCoordinator {
    let calendar: Calendar
    private let calendarStore: any CalendarEventStore
    private let preferences: PreferencesStore
    private let now: () -> Date
    private let fetchCoordinator: EventFetchCoordinator
    private let navigation: CalendarNavigationCoordinator

    var onMeetingIndicatorChanged: () -> Void = {}
    var onEventsSnapshotChanged: () -> Void = {}
    var isPanelVisible: () -> Bool = { false } {
        didSet { navigation.isPanelVisible = isPanelVisible }
    }

    var monthDate: CalendarDate { navigation.monthDate }
    var selectedDate: CalendarDate { navigation.selectedDate }

    var todayDate: CalendarDate {
        get { navigation.todayDate }
        set { navigation.todayDate = newValue }
    }

    var eventsByDate: [CalendarDate: [DayEvent]] = [:]
    var calendarEntries: [CalendarListEntry] = []
    var defaultCalendarIdentifierForNewEvents: String?
    var currentTime: Date

    private(set) var nextUrgentMeetingID: String?
    var shouldShowMeetingIndicator: Bool { nextUrgentMeetingID != nil }
    var isFetchingEvents = false
    var shouldShowLoadingIndicator = false
    var hasSelectedCalendars = false
    var calendarAccessStatus: CalendarAccessStatus = .notDetermined
    var lastFetchError: CalendarErrorMessage?
    var hasCompletedInitialEventLoad = false
    private(set) var fetchedDayJulians = IndexSet()

    var agendaScrollToken: Int { navigation.agendaScrollToken }
    var agendaFocusesDayStart: Bool { navigation.agendaFocusesDayStart }
    var canGoToPreviousMonth: Bool { navigation.canGoToPreviousMonth }
    var canGoToNextMonth: Bool { navigation.canGoToNextMonth }
    var hasCalendars: Bool {
        calendarEntries.contains { entry in
            if case .calendar = entry { return true }
            return false
        }
    }

    var visibleGridDates: [CalendarDate] {
        navigation.visibleGridDates
    }

    private var snapshotGeneration = 0

    private var pendingDeletions: [EventDeletionTarget: Task<Void, Error>] = [:]

    private var agendaVisibleFirst: CalendarDate?
    private var agendaVisibleLast: CalendarDate?
    private var visibleGridRange: (first: CalendarDate, last: CalendarDate)?
    private var currentFetchRange: (first: CalendarDate, last: CalendarDate)?

    init(
        calendar: Calendar,
        calendarStore: any CalendarEventStore,
        preferences: PreferencesStore,
        now: @escaping () -> Date = Date.init,
        navigationDelay: @escaping @MainActor () async throws -> Void = {
            try await Task.sleep(for: AgendaFocus.navigationCoalescingDelay)
        }
    ) {
        self.calendar = calendar
        self.calendarStore = calendarStore
        self.preferences = preferences
        self.now = now
        let initialTime = now()
        self.currentTime = initialTime
        self.fetchCoordinator = EventFetchCoordinator(calendarStore: calendarStore, navigationDelay: navigationDelay)
        self.navigation = CalendarNavigationCoordinator(calendar: calendar, preferences: preferences, now: initialTime)

        navigation.onVisibleGridRangeChanged = { [weak self] first, last in
            self?.reanchorAgendaRangeForCurrentSelectionIfNeeded()
            self?.updateVisibleRange(first: first, last: last)
        }

        fetchCoordinator.onPresentationUpdate = { [weak self] shouldShow, isFetching in
            guard let self else { return }
            self.shouldShowLoadingIndicator = shouldShow
            self.isFetchingEvents = isFetching
        }
        fetchCoordinator.onSyncComplete = { [weak self] successfulFetch in
            guard let self else { return }
            await self.syncFromCalendarStore()
            if successfulFetch, self.calendarAccessStatus.isAuthorized,
               self.hasCompletedInitialEventLoad, self.lastFetchError == nil {
                self.navigation.refocusAgendaAfterFetch()
            }
        }

        preferences.onVisibleGridPreferencesChanged = { [weak self] in
            self?.refreshVisibleGridRange()
        }
    }

    func requestCalendarAccessIfNeeded() {
        fetchCoordinator.scheduleFetch(
            range: updateCurrentFetchRange(),
            refetch: true,
            requestsCalendarAccess: true
        )
    }

    func refreshCalendarAccessStatus() async {
        await syncFromCalendarStore()
    }

    func retryFetchEvents() {
        let range = updateCurrentFetchRange()
        fetchCoordinator.scheduleFetch(
            range: range,
            refetch: true
        )
    }

    func calendarStoreDidChange() {
        fetchCoordinator.scheduleStoreChangeRefresh { [weak self] in self?.retryFetchEvents() }
    }

    func syncFromCalendarStore() async {
        snapshotGeneration &+= 1
        let generation = snapshotGeneration
        let snapshot = await calendarStore.snapshot()
        guard generation == snapshotGeneration else { return }
        // Launch, activation and the Privacy tab can each observe a grant first.
        let needsInitialFetch = !calendarAccessStatus.isAuthorized && snapshot.accessStatus.isAuthorized
            && !snapshot.hasCompletedInitialLoad && snapshot.lastFetchError == nil
        calendarAccessStatus = snapshot.accessStatus
        eventsByDate = snapshot.eventsByDate
        calendarEntries = snapshot.calendarEntries
        defaultCalendarIdentifierForNewEvents = snapshot.defaultCalendarIdentifier
        hasSelectedCalendars = snapshot.hasSelectedCalendars
        hasCompletedInitialEventLoad = snapshot.hasCompletedInitialLoad
        lastFetchError = snapshot.lastFetchError
        fetchedDayJulians = snapshot.fetchedDayJulians
        updateMeetingIndicator(at: now())
        onEventsSnapshotChanged()
        if needsInitialFetch { retryFetchEvents() }
    }

    private func updateVisibleRange(first: CalendarDate, last: CalendarDate) {
        visibleGridRange = (first, last)
        let range = fetchRange(coveringGridFrom: first, through: last)
        currentFetchRange = range
        fetchCoordinator.scheduleNavigationFetch(range: range)
    }

    func updateAgendaVisibleRange(first: CalendarDate, last: CalendarDate) {
        // A settling scroll can still report the old agenda after a deep link.
        // Its dates must not be joined to the newly selected month's fetch.
        guard first <= selectedDate, selectedDate <= last else { return }
        let changed = agendaVisibleFirst != first || agendaVisibleLast != last
        agendaVisibleFirst = first
        agendaVisibleLast = last
        if changed {
            applyAgendaFetchExtensionIfNeeded()
        }
    }

    func fetchRange(coveringGridFrom gridFirst: CalendarDate, through gridLast: CalendarDate) -> (first: CalendarDate, last: CalendarDate) {
        EventFetchRange.range(
            coveringGridFrom: gridFirst,
            through: gridLast,
            agendaFirst: preferences.showsAgenda ? agendaVisibleFirst : nil,
            agendaLast: preferences.showsAgenda ? agendaVisibleLast : nil
        )
    }

    func refreshVisibleGridRange() {
        navigation.refreshVisibleGridRange()
    }

    func refreshForPanelPresentation() {
        fetchCoordinator.scheduleFetch(
            range: updateCurrentFetchRange(),
            refetch: true
        )
    }

    func goToToday() {
        let instant = now()
        let previousToday = navigation.todayDate
        navigation.goToToday(at: instant, isInitialVisibleRange: visibleGridRange == nil)
        finishClockRefresh(at: instant, previousToday: previousToday)
    }

    func goToPreviousMonth() {
        navigation.goToPreviousMonth()
    }

    func goToNextMonth() {
        navigation.goToNextMonth()
    }

    func selectDate(_ date: CalendarDate) {
        navigation.selectDate(date)
    }

    func syncSelectionFromAgendaScroll(_ date: CalendarDate) {
        navigation.syncSelectionFromAgendaScroll(date)
    }

    func events(for date: CalendarDate) -> [DayEvent] {
        eventsByDate[date] ?? []
    }

    /// An empty array confirms a loaded day. A missing result can't establish that the day is free.
    func knownEvents(for date: CalendarDate) -> [DayEvent]? {
        guard calendarAccessStatus.isAuthorized, hasSelectedCalendars else { return nil }
        let cached = events(for: date)
        if !cached.isEmpty { return cached }
        guard hasCompletedInitialEventLoad, lastFetchError == nil, fetchedDayJulians.contains(date.julian) else { return nil }
        return []
    }

    private func updateMeetingIndicator(at instant: Date) {
        currentTime = instant
        nextUrgentMeetingID = MeetingIndicator.nextUrgentMeetingID(
            eventsByDate: eventsByDate,
            now: instant,
            calendar: calendar
        )
        onMeetingIndicatorChanged()
    }

    func refreshTodayAndMeetingIndicator() {
        let instant = now()
        let previousToday = navigation.todayDate
        navigation.refreshTodayIfNeeded(at: instant)
        finishClockRefresh(at: instant, previousToday: previousToday)
    }

    private func finishClockRefresh(at instant: Date, previousToday: CalendarDate) {
        if navigation.todayDate != previousToday {
            retryFetchEvents()
        }
        updateMeetingIndicator(at: instant)
    }

    func refreshAfterSignificantTimeChange() {
        let instant = now()
        navigation.refreshTodayIfNeeded(at: instant)
        Task {
            await calendarStore.invalidateTimeContext()
            await syncFromCalendarStore()
            retryFetchEvents()
        }
        updateMeetingIndicator(at: instant)
    }

    func createEvent(from draft: NewEventDraft) async throws -> NewEventDraft.Start {
        let selectionRevision = navigation.selectionRevision
        let start = draft.start(in: calendar)
        do {
            try await calendarStore.createEvent(from: draft)
        } catch CalendarStoreError.saveUnconfirmed {
            retryFetchEvents()
            throw CalendarStoreError.saveUnconfirmed
        }
        if navigation.selectionRevision == selectionRevision {
            selectDate(start.day(in: calendar))
        }
        _ = await reloadCurrentEvents()
        return start
    }

    func isDeleting(_ event: DayEvent) -> Bool {
        guard let target = event.deletionTarget else { return false }
        return pendingDeletions[target] != nil
    }

    func deleteEvent(_ target: EventDeletionTarget) async throws {
        if let pending = pendingDeletions[target] {
            return try await pending.value
        }
        // Agenda context-menu actions can repeat while the deleted row is still
        // visible during reload. Share the complete operation, including its result.
        let task = Task {
            do {
                try await calendarStore.deleteEvent(target)
            } catch CalendarStoreError.deletionUnconfirmed {
                _ = await reloadCurrentEvents()
                throw CalendarStoreError.deletionUnconfirmed
            }
            _ = await reloadCurrentEvents()
        }
        pendingDeletions[target] = task
        defer { pendingDeletions.removeValue(forKey: target) }
        try await task.value
    }

    func updateSelectedCalendar(identifier: String, selected: Bool) async {
        await calendarStore.updateSelectedCalendar(identifier: identifier, selected: selected)
        await syncFromCalendarStore()
        _ = await reloadCurrentEvents()
    }

    func resetCalendarSelection() async {
        await calendarStore.resetCalendarSelection()
        _ = await reloadCurrentEvents()
    }

    private func applyAgendaFetchExtensionIfNeeded() {
        guard let visibleGridRange else { return }
        let range = fetchRange(
            coveringGridFrom: visibleGridRange.first,
            through: visibleGridRange.last
        )
        guard !sameRange(range, currentFetchRange) else { return }
        currentFetchRange = range
        fetchCoordinator.scheduleFetch(range: range)
    }

    private func reloadCurrentEvents() async -> Bool {
        await fetchCoordinator.fetch(
            range: updateCurrentFetchRange(),
            refetch: true
        )
    }

    private func updateCurrentFetchRange() -> (first: CalendarDate, last: CalendarDate) {
        reanchorAgendaRangeForCurrentSelectionIfNeeded()
        guard let gridRange = navigation.visibleGridRange else {
            return currentFetchRange ?? (
                CalendarDate.minimumSupported,
                CalendarDate.minimumSupported
            )
        }
        visibleGridRange = gridRange
        let range = fetchRange(coveringGridFrom: gridRange.first, through: gridRange.last)
        currentFetchRange = range
        return range
    }

    private func reanchorAgendaRangeForCurrentSelectionIfNeeded() {
        guard let agendaVisibleFirst, let agendaVisibleLast else { return }
        let adjusted = AgendaDisplayRange.rangeCovering(
            date: navigation.selectedDate,
            first: agendaVisibleFirst,
            last: agendaVisibleLast
        )
        self.agendaVisibleFirst = adjusted.first
        self.agendaVisibleLast = adjusted.last
    }

    private func sameRange(
        _ lhs: (first: CalendarDate, last: CalendarDate),
        _ rhs: (first: CalendarDate, last: CalendarDate)?
    ) -> Bool {
        lhs.first == rhs?.first && lhs.last == rhs?.last
    }

}
