import Foundation

@Observable
@MainActor
final class CalendarNavigationCoordinator {
    let calendar: Calendar
    private let preferences: PreferencesStore
    private let now: () -> Date

    var monthDate: CalendarDate
    var selectedDate: CalendarDate
    var todayDate: CalendarDate

    /// User navigation, including reselecting a day. A fetch may refocus the agenda independently.
    @ObservationIgnored private(set) var selectionRevision = 0

    /// Bumped after explicit navigation that should scroll the agenda to `selectedDate`.
    private(set) var agendaScrollToken = 0
    /// The Today command keeps the day header as its target, including after a fetch.
    private(set) var agendaFocusesDayStart = false

    var isPanelVisible: () -> Bool = { false }
    var onVisibleGridRangeChanged: (CalendarDate, CalendarDate) -> Void = { _, _ in }

    private var awaitingAgendaFocusAfterFetch = false

    var canGoToPreviousMonth: Bool {
        monthDate.year > CalendarDate.minYear || monthDate.monthIndex > 0
    }

    var canGoToNextMonth: Bool {
        monthDate.year < CalendarDate.maxYear || monthDate.monthIndex < 11
    }

    init(calendar: Calendar, preferences: PreferencesStore, now: @escaping () -> Date = Date.init) {
        self.calendar = calendar
        self.preferences = preferences
        self.now = now
        let today = CalendarDate(date: now(), calendar: calendar)
        monthDate = today
        selectedDate = today
        todayDate = today
    }

    func requestAgendaScroll() {
        agendaScrollToken &+= 1
        if isPanelVisible() {
            awaitingAgendaFocusAfterFetch = true
        }
    }

    func refocusAgendaAfterFetch() {
        guard awaitingAgendaFocusAfterFetch else { return }
        awaitingAgendaFocusAfterFetch = false
        guard isPanelVisible(), selectedDate == todayDate else { return }
        // Consume the request without arming another focus on the next refresh.
        agendaScrollToken &+= 1
    }

    func goToToday(isInitialVisibleRange: Bool) {
        selectionRevision &+= 1
        let newToday = CalendarDate(date: now(), calendar: calendar)
        let monthChanged = newToday.monthIndex != monthDate.monthIndex || newToday.year != monthDate.year

        todayDate = newToday
        monthDate = newToday
        selectedDate = newToday
        agendaFocusesDayStart = true
        if monthChanged || isInitialVisibleRange {
            refreshVisibleGridRange()
        }
        requestAgendaScroll()
    }

    func goToPreviousMonth() {
        guard canGoToPreviousMonth else { return }
        selectDate(selectedDate.addingMonthsPreservingDay(-1))
    }

    func goToNextMonth() {
        guard canGoToNextMonth else { return }
        selectDate(selectedDate.addingMonthsPreservingDay(1))
    }

    func selectDate(_ date: CalendarDate) {
        applySelection(date, scrollAgenda: true)
    }

    /// Updates calendar selection from agenda scroll without re-scrolling the agenda.
    func syncSelectionFromAgendaScroll(_ date: CalendarDate) {
        awaitingAgendaFocusAfterFetch = false
        applySelection(date, scrollAgenda: false)
    }

    func refreshTodayIfNeeded(at instant: Date) {
        let today = CalendarDate(date: instant, calendar: calendar)
        if today != todayDate {
            todayDate = today
        }
    }

    /// Recomputes the visible grid range from `monthDate` + preferences and notifies the owner.
    func refreshVisibleGridRange() {
        if let range = visibleGridRange {
            onVisibleGridRangeChanged(range.first, range.last)
        }
    }

    var visibleGridRange: (first: CalendarDate, last: CalendarDate)? {
        let gridDates = visibleGridDates
        guard let rawFirst = gridDates.first, let rawLast = gridDates.last else { return nil }
        let first = max(rawFirst, CalendarDate.minimumSupported)
        let last = min(rawLast, CalendarDate.maximumSupported)
        return first <= last ? (first, last) : nil
    }

    /// Calendar dates shown in the month grid (single source for UI and fetch range).
    var visibleGridDates: [CalendarDate] {
        monthGridDates(
            monthDate: monthDate,
            weekStartWeekday: preferences.weekStartWeekday,
            numRows: preferences.calendarRowCount
        )
    }

    private func applySelection(_ date: CalendarDate, scrollAgenda: Bool) {
        guard date.isValid else { return }
        selectionRevision &+= 1
        if scrollAgenda {
            agendaFocusesDayStart = false
        }
        let newMonthDate = CalendarDate(year: date.year, monthIndex: date.monthIndex, day: 1)
        let monthChanged = date.monthIndex != monthDate.monthIndex || date.year != monthDate.year
        let selectionChanged = selectedDate != date
        let monthDateChanged = monthChanged && monthDate != newMonthDate

        guard selectionChanged || monthDateChanged else {
            if scrollAgenda {
                requestAgendaScroll()
            }
            return
        }

        if selectionChanged {
            selectedDate = date
        }
        if monthDateChanged {
            monthDate = newMonthDate
            refreshVisibleGridRange()
        }
        if scrollAgenda {
            requestAgendaScroll()
        }
    }

}
