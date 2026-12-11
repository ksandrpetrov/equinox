import Foundation

struct NewEventFormState {
    var title = ""
    var location = ""
    var urlString = ""
    var notes = ""
    private var originalTimedDates: (start: Date, end: Date, firstDay: CalendarDate, lastDay: CalendarDate)?
    var isAllDay: Bool { originalTimedDates != nil }
    var startDate: Date
    var endDate: Date
    var recurrenceIndex = 0
    var recurrenceEndIndex = 0
    var recurrenceEndDay: CalendarDate
    var alertIndex = 0
    var calendarSelection = DraftCalendarSelection.initial
    var requiresSaveVerification = false
    var isDetailsExpanded = false

    init(dates: (start: Date, end: Date), calendar: Calendar = .equinoxGregorian()) {
        startDate = dates.start
        endDate = dates.end
        recurrenceEndDay = CalendarDate(date: dates.start, calendar: calendar)
    }

    /// Date-only pickers use UTC as a carrier for civil labels, including locally skipped dates.
    func dateFieldCalendar(_ calendar: Calendar) -> Calendar {
        isAllDay ? .equinoxGregorian(locale: calendar.locale ?? .autoupdatingCurrent, timeZone: .gmt) : calendar
    }

    func effectiveRecurrenceEndDay(in calendar: Calendar) -> CalendarDate {
        // Moving the start or resuming in another zone can temporarily put it past the chosen limit.
        max(recurrenceEndDay, CalendarDate(date: startDate, calendar: dateFieldCalendar(calendar)))
    }

    mutating func moveStart(to selected: Date, calendar: Calendar, latestEnd: Date) {
        guard selected != startDate else { return }
        if isAllDay {
            let fields = dateFieldCalendar(calendar)
            let newDay = CalendarDate(date: selected, calendar: fields)
            let first = CalendarDate(date: startDate, calendar: fields).date(in: calendar)
            let last = CalendarDate(date: endDate, calendar: fields).date(in: calendar)
            let end = EventDraftDefaults.endDatePreservingDuration(previousStart: first, previousEnd: last,
                                                                   newStart: newDay.date(in: calendar), calendar: calendar, isAllDay: true)
            endDate = min(CalendarDate(date: end, calendar: calendar).date(in: fields), latestEnd)
        } else {
            let end = EventDraftDefaults.endDatePreservingDuration(previousStart: startDate, previousEnd: endDate,
                                                                   newStart: selected, calendar: calendar)
            endDate = min(end, latestEnd)
        }
        startDate = selected
    }

    mutating func setAllDay(_ enabled: Bool, calendar: Calendar) {
        guard enabled != isAllDay else { return }
        if let original = originalTimedDates {
            let fields = dateFieldCalendar(calendar)
            let first = CalendarDate(date: startDate, calendar: fields)
            let last = CalendarDate(date: endDate, calendar: fields)
            originalTimedDates = nil
            if first == original.firstDay, last == original.lastDay, original.end > original.start {
                startDate = original.start
                endDate = original.end
                return
            }
            startDate = first.exists(in: calendar)
                ? EventDraftDefaults.replacingDay(of: original.start, with: first, calendar: calendar)
                : first.date(in: calendar)
            endDate = EventDraftDefaults.endDateAfterChangingAllDay(start: startDate, end: last.date(in: calendar),
                                                                   isAllDay: false, calendar: calendar, originalTimedDates: (original.start, original.end))
        } else {
            let last = EventDraftDefaults.endDateAfterChangingAllDay(start: startDate, end: endDate, isAllDay: true, calendar: calendar)
            let firstDay = CalendarDate(date: startDate, calendar: calendar)
            let lastDay = CalendarDate(date: last, calendar: calendar)
            originalTimedDates = (startDate, endDate, firstDay, lastDay)
            let fields = dateFieldCalendar(calendar)
            startDate = firstDay.date(in: fields)
            endDate = lastDay.date(in: fields)
        }
    }
}

enum PanelFeedback: Equatable {
    case error(CalendarErrorMessage)
    case deletionFailed(EventDeletionTarget, CalendarErrorMessage)
    case savedToHiddenCalendar(id: String, title: String, start: NewEventDraft.Start)
}

@Observable
@MainActor
final class PanelPresentationState {
    var isPanelVisible = false
    var showsDateNavigator = false
    var isNewEventSheetPresented = false
    var newEventInitialDate: CalendarDate?
    var collapsedNewEvent: NewEventFormState?
    var selectedEvent: DayEvent?
    var isEventDetailPresented = false
    private var feedbackItems: [PanelFeedback] = []
    var panelFeedback: PanelFeedback? { feedbackItems.last }
    var settingsTab: SettingsTab? = .general
    var settingsSearchText = ""
    var calendarListPresentationID = UUID()

    var onPinStateChanged: (() -> Void)?
    var onModalSheetDismissed: (() -> Void)?

    var isModalSheetPresented: Bool {
        isNewEventSheetPresented || isEventDetailPresented
    }

    var eventInDetailDrawer: DayEvent? {
        isEventDetailPresented && !isNewEventSheetPresented ? selectedEvent : nil
    }

    var detailDeletionError: String? {
        guard let target = eventInDetailDrawer?.deletionTarget else { return nil }
        for case let .deletionFailed(other, message) in feedbackItems.reversed() where other == target {
            return message.text
        }
        return nil
    }

    func presentFeedback(_ feedback: PanelFeedback?) {
        guard feedback != panelFeedback else { return }
        if case let .deletionFailed(target, _) = feedback { clearDeletionFeedback(for: target) }
        // An unrelated action cannot establish whether a previous deletion committed.
        feedbackItems.removeAll {
            if case .deletionFailed(_, .calendar(.deletionUnconfirmed)) = $0 { return false }
            return true
        }
        if let feedback { feedbackItems.append(feedback) }
    }

    func dismissFeedback() {
        _ = feedbackItems.popLast()
    }

    func clearDeletionFeedback(for target: EventDeletionTarget) {
        feedbackItems.removeAll {
            if case let .deletionFailed(other, _) = $0 { return other == target }
            return false
        }
    }

    enum EventAction {
        case create, resumeDraft
    }

    var newEventAction: EventAction {
        collapsedNewEvent == nil ? .create : .resumeDraft
    }
}
