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

    func resetPreferencesToDefaults() async -> String? {
        let wasPinned = isPinned
        preferences.resetToDefaults()
        resetShortcuts()
        if wasPinned != isPinned {
            panel.onPinStateChanged?()
        }
        await events.resetCalendarSelection()
        do {
            try disableLaunchAtLogin()
            return nil
        } catch {
            return String(
                format: String(localized: "Could not update Launch at Login: %@", bundle: .equinox, comment: "Launch at login error"),
                error.localizedDescription
            )
        }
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
        try await events.createEvent(from: draft)
        if let destination = listedCalendar(withID: draft.calendarIdentifier), !destination.isSelected {
            panel.panelFeedback = .savedToHiddenCalendar(
                id: destination.id, title: destination.title, day: CalendarDate(date: draft.startDate, calendar: calendar)
            )
        } else {
            panel.panelFeedback = nil
        }
    }

    func showSavedEventInAgenda() async {
        guard case let .savedToHiddenCalendar(id, _, day) = panel.panelFeedback else { return }
        panel.panelFeedback = nil
        preferences.showsAgenda = true
        selectDate(day)
        await updateSelectedCalendar(identifier: id, selected: true)
    }

    private func listedCalendar(withID id: String) -> SelectableCalendar? {
        events.calendarEntries.lazy.compactMap(\.calendar).first { $0.id == id }
    }

    func dismissPanelFeedback() {
        panel.panelFeedback = nil
    }

    func presentEventDetails(_ event: DayEvent) {
        panel.selectedEvent = event
        panel.isEventDetailPresented = true
    }

    func presentNewEvent(on day: CalendarDate) {
        let initialDay = panel.collapsedNewEvent.map { CalendarDate(date: $0.startDate, calendar: calendar) } ?? day
        guard initialDay.exists(in: calendar) else {
            panel.panelFeedback = .error(String(localized: "This date was skipped in this time zone. Choose another day.",
                                               bundle: .equinox, comment: "Cannot create an event on a skipped civil date"))
            return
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

    func deleteEvent(_ target: EventDeletionTarget) async -> String? {
        let wasShowingTarget = panel.isEventDetailPresented && panel.selectedEvent?.deletionTarget == target
        do {
            try await events.deleteEvent(target)
            if panel.selectedEvent?.deletionTarget == target { dismissEventDetails() }
            return nil
        } catch {
            let message = error.localizedDescription
            if error as? CalendarStoreError == .deletionUnconfirmed, wasShowingTarget,
               !panel.isModalSheetPresented, panel.panelFeedback == nil {
                // The refreshed snapshot closed the detail that would have shown the warning.
                panel.panelFeedback = .error(message)
            }
            return message
        }
    }

    func deleteEventFromAgenda(_ occurrence: DayEvent) async {
        guard let target = occurrence.deletionTarget else { return }
        dismissPanelFeedback()
        if let error = await deleteEvent(target) {
            panel.panelFeedback = .error(error)
        }
    }

    private func dismissEventDetails() {
        panel.isEventDetailPresented = false
        panel.selectedEvent = nil
    }

    /// Presents the menu bar panel when set by `StatusItemController` during setup.
    var onRequestPresentPanel: (() -> Void)?

    /// Navigates the calendar to `date` and optionally presents the panel.
    func navigateToDate(_ date: Date, presentPanel: Bool = true) {
        let calendarDate = CalendarDate(date: date, calendar: calendar)
        events.selectDate(calendarDate)
        if presentPanel {
            onRequestPresentPanel?()
        }
    }

    /// Parses `yyyy-MM-dd` deep-link paths and navigates to that day.
    func navigateToDeepLinkDateString(_ dateString: String, presentPanel: Bool = true) -> Bool {
        guard let calendarDate = CalendarDateParsing.parseDayString(dateString) else {
            return false
        }
        events.selectDate(calendarDate)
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
            if case let .savedToHiddenCalendar(id, _, _) = panel.panelFeedback,
               listedCalendar(withID: id)?.isSelected != false {
                panel.panelFeedback = nil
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
        guard listedCalendar(withID: selectedEvent.calendarIdentifier)?.isSelected == true else {
            dismissEventDetails()
            return
        }
        let slotDay = CalendarDate(date: selectedEvent.slotStartDate, calendar: calendar)
        let slots = events.events(for: slotDay)
        // A provider can omit the original recurrence date. An unchanged read-only
        // row can stay open, but a different row cannot identify that occurrence.
        if selectedEvent.isRecurring, selectedEvent.originalOccurrenceDate == nil,
           slots.contains(selectedEvent) { return }
        let matches = { (row: DayEvent) in row.representsSameOccurrence(as: selectedEvent) }
        func closerToSelection(_ lhs: DayEvent, _ rhs: DayEvent) -> Bool {
            abs(lhs.slotStartDate.timeIntervalSince(selectedEvent.slotStartDate)) <
                abs(rhs.slotStartDate.timeIntervalSince(selectedEvent.slotStartDate))
        }
        // A date can have two segments. Prefer the opened segment, even after its data is reread.
        let sameDay = slots.lazy.filter(matches).min(by: closerToSelection)
        if let nearest = sameDay ?? events.eventsByDate.values.lazy.joined().filter(matches).min(by: closerToSelection) {
            panel.selectedEvent = nearest
        } else if events.hasCompletedInitialEventLoad, events.lastFetchError == nil,
                  events.fetchedDayJulians.contains(slotDay.julian) {
            // This slot is no longer available to display. Range eviction or a
            // failed fetch alone provides no new information about the occurrence.
            dismissEventDetails()
        }
    }

}
