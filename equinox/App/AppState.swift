import AppKit
import KeyboardShortcuts
import SwiftUI

/// Composition root for the menu bar panel.
/// - Mutations (create/delete/calendar access) → call facade methods on `AppState`.
/// - Reads and SwiftUI bindings (`monthDate`, `eventsByDate`, loading flags) → `appState.events`,
///   or `appState.panel` coordinators directly (`@Observable` pattern).
@Observable
@MainActor
final class AppState {
    private let resetShortcuts: () -> Void
    private let disableLaunchAtLogin: () throws -> Void
    let preferences: PreferencesStore
    let panel = PanelPresentationState()
    let layout = PanelLayoutMetrics()
    private var initialization: Task<Void, Never>?
    let events: EventsCoordinator

    var calendar: Calendar { events.calendar }

    var showsCalendarEventDots: Bool {
        preferences.showEventDots && events.calendarAccessStatus.isAuthorized
            && (events.hasSelectedCalendars || !events.hasCompletedInitialEventLoad)
    }

    /// Only presentation needs translated month and weekday names. Event calculations keep the original calendar.
    var displayCalendar: Calendar {
        var calendar = events.calendar
        calendar.locale = preferences.language.locale(matching: calendar.locale ?? .autoupdatingCurrent)
        return calendar
    }

    var isPinned: Bool {
        get { preferences.isPanelPinned }
        set { preferences.isPanelPinned = newValue }
    }

    func togglePinnedState() {
        isPinned.toggle()
        panel.onPinStateChanged?()
    }

    func setPinned(_ pinned: Bool) {
        guard isPinned != pinned else { return }
        isPinned = pinned
        panel.onPinStateChanged?()
    }

    func goToPreviousMonth() {
        events.goToPreviousMonth()
    }

    func goToNextMonth() {
        events.goToNextMonth()
    }

    func requestCalendarAccessIfNeeded() {
        events.requestCalendarAccessIfNeeded()
    }

    func refreshCalendarAccessStatus() async {
        await events.refreshCalendarAccessStatus()
    }

    func retryFetchEvents() {
        events.retryFetchEvents()
    }

    func updateSelectedCalendar(identifier: String, selected: Bool) async {
        await events.updateSelectedCalendar(identifier: identifier, selected: selected)
    }

    func resetPreferencesToDefaults() async throws {
        let wasPinned = isPinned
        preferences.resetToDefaults()
        resetShortcuts()
        if wasPinned != isPinned {
            panel.onPinStateChanged?()
        }
        await events.resetCalendarSelection()
        try disableLaunchAtLogin()
    }

    func selectDate(_ date: CalendarDate) {
        events.selectDate(date)
    }

    func goToToday() {
        events.goToToday()
    }

    func panelDidOpen() {
        events.refreshForPanelPresentation()
    }

    func createEvent(from draft: NewEventDraft) async throws {
        let start = try await events.createEvent(from: draft)
        panel.presentFeedback(hiddenCalendarFeedback(id: draft.calendarIdentifier, start: start))
    }

    func showSavedEventInAgenda() async {
        guard case let .savedToHiddenCalendar(id, _, start) = panel.panelFeedback else { return }
        dismissPanelFeedback()
        preferences.showsAgenda = true
        selectDate(start.day(in: calendar))
        await updateSelectedCalendar(identifier: id, selected: true)
    }

    private func hiddenCalendarFeedback(id: String, start: NewEventDraft.Start) -> PanelFeedback? {
        guard let destination = listedCalendar(withID: id), !destination.isSelected else { return nil }
        let title = EquinoxFormatters.calendarTitlesWithSource(in: events.calendarEntries)[id] ?? destination.title
        return .savedToHiddenCalendar(id: id, title: title, start: start)
    }

    private func listedCalendar(withID id: String) -> SelectableCalendar? {
        events.calendarEntries.lazy.compactMap(\.calendar).first { $0.id == id }
    }

    private func visibleCalendar(withID id: String) -> SelectableCalendar? {
        guard events.calendarAccessStatus.isAuthorized, events.hasSelectedCalendars,
              let source = listedCalendar(withID: id), source.isSelected else { return nil }
        return source
    }

    func dismissPanelFeedback() {
        panel.dismissFeedback()
    }

    func presentEventDetails(_ event: DayEvent, selectingDay: Bool = false) {
        guard let source = visibleCalendar(withID: event.calendarIdentifier),
              let current = currentOccurrence(matching: event) else { return }
        if selectingDay {
            selectDate(CalendarDate(date: current.slotStartDate, calendar: calendar))
        }
        panel.selectedEvent = current.withCalendarWriteAccess(source.allowsContentModifications)
        panel.isEventDetailPresented = true
    }

    func presentNewEvent(on day: CalendarDate) {
        let initialDay = panel.collapsedNewEvent.map { CalendarDate(date: $0.startDate, calendar: $0.dateFieldCalendar(calendar)) } ?? day
        guard panel.collapsedNewEvent != nil || initialDay.exists(in: calendar) else {
            panel.presentFeedback(.error(.calendar(.skippedDate)))
            return
        }
        dismissEventDetails()
        if panel.collapsedNewEvent == nil, events.selectedDate != initialDay {
            selectDate(initialDay)
        }
        panel.newEventInitialDate = initialDay
        panel.isNewEventSheetPresented = true
    }

    func collapseNewEvent(_ form: NewEventFormState) {
        dismissEventDrawer()
        panel.collapsedNewEvent = form
    }

    func dismissEventDrawer() {
        if panel.isNewEventSheetPresented { panel.collapsedNewEvent = nil }
        panel.isNewEventSheetPresented = false
        panel.isEventDetailPresented = false
        panel.newEventInitialDate = nil
        panel.selectedEvent = nil
    }

    @discardableResult
    func deleteEvent(_ target: EventDeletionTarget) async -> String? {
        panel.clearDeletionFeedback(for: target)
        do {
            try await events.deleteEvent(target)
            if panel.selectedEvent?.deletionTarget == target { dismissEventDetails() }
            return nil
        } catch {
            let message = CalendarErrorMessage(error)
            panel.presentFeedback(.deletionFailed(target, message))
            return message.text
        }
    }

    func visibleDeletionTarget(for event: DayEvent) -> EventDeletionTarget? {
        guard visibleCalendar(withID: event.calendarIdentifier)?.allowsContentModifications == true else { return nil }
        return event.deletionTarget
    }

    func deletableAgendaEvent(matching event: DayEvent) -> DayEvent? {
        guard let target = visibleDeletionTarget(for: event) else { return nil }
        let matches = { (row: DayEvent) in row.deletionTarget == target }
        let day = CalendarDate(date: event.slotStartDate, calendar: calendar)
        return events.events(for: day).first(where: matches) ?? events.eventsByDate.values.lazy.joined().first(where: matches)
    }

    func deleteEventFromAgenda(_ occurrence: DayEvent) async {
        guard let target = deletableAgendaEvent(matching: occurrence)?.deletionTarget else { return }
        await deleteEvent(target)
    }

    private func dismissEventDetails() {
        panel.isEventDetailPresented = false
        panel.selectedEvent = nil
    }

    /// Presents the menu bar panel when set by `StatusItemController` during setup.
    var onRequestPresentPanel: (() -> Void)?

    /// Accepts the Today command or an explicit civil date, including skipped local dates.
    func navigateToDeepLinkDateString(_ dateString: String, presentPanel: Bool = true) -> Bool {
        if dateString == "now" {
            goToToday()
        } else if let day = CalendarDateParsing.parseDayString(dateString) {
            selectDate(day)
        } else {
            return false
        }
        panel.showsDateNavigator = false
        if presentPanel {
            onRequestPresentPanel?()
        }
        return true
    }

    convenience init() {
        let calendar = Calendar.equinoxGregorian()
        self.init(calendar: calendar, calendarStore: CalendarStore(calendar: calendar), preferences: .shared)
    }

    init(
        calendar: Calendar,
        calendarStore: any CalendarEventStore,
        preferences: PreferencesStore,
        now: @escaping () -> Date = Date.init,
        navigationDelay: @escaping @MainActor () async throws -> Void = {
            try await Task.sleep(for: AgendaFocus.navigationCoalescingDelay)
        },
        resetShortcuts: @escaping () -> Void = { KeyboardShortcuts.reset(.togglePanel) },
        disableLaunchAtLogin: @escaping () throws -> Void = { try LaunchAtLogin.setEnabled(false) }
    ) {
        self.resetShortcuts = resetShortcuts
        self.disableLaunchAtLogin = disableLaunchAtLogin
        self.preferences = preferences

        events = EventsCoordinator(
            calendar: calendar,
            calendarStore: calendarStore,
            preferences: preferences,
            now: now,
            navigationDelay: navigationDelay
        )

        events.isPanelVisible = { [weak self] in
            self?.panel.isPanelVisible == true
        }

        events.onEventsSnapshotChanged = { [weak self] in
            guard let self else { return }
            refreshSelectedEventFromSnapshot()
            if case let .savedToHiddenCalendar(id, _, start) = panel.panelFeedback {
                panel.presentFeedback(hiddenCalendarFeedback(id: id, start: start))
            }
            if !panel.isNewEventSheetPresented, case let .selected(id) = panel.collapsedNewEvent?.calendarSelection,
               listedCalendar(withID: id)?.allowsContentModifications != true {
                panel.collapsedNewEvent?.calendarSelection = .needsSelection
            }
        }

        initialization = Task { [weak self, events] in
            await calendarStore.setExternalChangeHandler { [weak self] in
                Task { @MainActor in self?.events.calendarStoreDidChange() }
            }
            await events.refreshCalendarAccessStatus()
        }
    }

    func waitForInitialization() async {
        await initialization?.value
    }

    func openCalendarPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func smartDefaultEventDates(for initialDate: CalendarDate? = nil) -> (start: Date, end: Date) {
        EventDraftDefaults.defaultStartAndEnd(
            calendar: calendar,
            initialDate: initialDate ?? panel.newEventInitialDate
        )
    }

    private func refreshSelectedEventFromSnapshot() {
        guard let selectedEvent = panel.selectedEvent else { return }
        guard events.calendarAccessStatus.isAuthorized, events.hasSelectedCalendars else {
            dismissEventDetails()
            return
        }
        if events.calendarEntries.isEmpty, !events.hasCompletedInitialEventLoad { return }
        guard let source = visibleCalendar(withID: selectedEvent.calendarIdentifier) else {
            dismissEventDetails()
            return
        }
        let slotDay = CalendarDate(date: selectedEvent.slotStartDate, calendar: calendar)
        if let current = currentOccurrence(matching: selectedEvent) {
            panel.selectedEvent = current.withCalendarWriteAccess(source.allowsContentModifications)
        } else if events.hasCompletedInitialEventLoad, events.lastFetchError == nil,
                  events.fetchedDayJulians.contains(slotDay.julian) {
            // Only a complete fetch can establish that the occurrence disappeared.
            dismissEventDetails()
        } else {
            panel.selectedEvent = selectedEvent.withCalendarWriteAccess(source.allowsContentModifications)
        }
    }

    // A native menu can outlive the snapshot, or even the inspector, that supplied its items.
    func eventInDetailDrawer(matching original: DayEvent) -> DayEvent? {
        guard let current = panel.eventInDetailDrawer,
              current.representsSameOccurrence(as: original) || sameDisplayedSlot(current, original) else { return nil }
        return current
    }

    private func sameDisplayedSlot(_ first: DayEvent, _ second: DayEvent) -> Bool {
        first.withCalendarWriteAccess(false) == second.withCalendarWriteAccess(false)
    }

    private func currentOccurrence(matching selectedEvent: DayEvent) -> DayEvent? {
        let day = CalendarDate(date: selectedEvent.slotStartDate, calendar: calendar)
        let slots = events.events(for: day)
        // A provider can omit the original recurrence date. An unchanged read-only
        // row can stay open, but a different row cannot identify that occurrence.
        if selectedEvent.isRecurring, selectedEvent.originalOccurrenceDate == nil {
            return slots.first { sameDisplayedSlot($0, selectedEvent) }
        }
        let matches = { (row: DayEvent) in row.representsSameOccurrence(as: selectedEvent) }
        func closerToSelection(_ lhs: DayEvent, _ rhs: DayEvent) -> Bool {
            abs(lhs.slotStartDate.timeIntervalSince(selectedEvent.slotStartDate)) <
                abs(rhs.slotStartDate.timeIntervalSince(selectedEvent.slotStartDate))
        }
        // A date can have two segments. Prefer the opened segment, even after its data is reread.
        return slots.lazy.filter(matches).min(by: closerToSelection)
            ?? events.eventsByDate.values.lazy.joined().filter(matches).min(by: closerToSelection)
    }

}
