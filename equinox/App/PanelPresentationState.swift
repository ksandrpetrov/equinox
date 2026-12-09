import Foundation

struct NewEventFormState {
    var title = ""
    var location = ""
    var urlString = ""
    var notes = ""
    var isAllDay = false
    private var originalTimedDates: (start: Date, end: Date)?
    var startDate: Date
    var endDate: Date
    var recurrenceIndex = 0
    var recurrenceEndIndex = 0
    var recurrenceEndDate: Date
    var alertIndex = 0
    var calendarSelection = DraftCalendarSelection.initial
    var requiresSaveVerification = false
    var showLocationSection = false
    var showRepeatSection = false
    var showAlertSection = false
    var showNotesSection = false

    init(dates: (start: Date, end: Date)) {
        startDate = dates.start
        endDate = dates.end
        recurrenceEndDate = dates.start
    }

    mutating func updateEndForAllDay(calendar: Calendar) {
        if isAllDay {
            originalTimedDates = (startDate, endDate)
        } else if let original = originalTimedDates {
            originalTimedDates = nil
            let inclusiveEnd = EventDraftDefaults.endDateAfterChangingAllDay(
                start: original.start, end: original.end, isAllDay: true, calendar: calendar
            )
            if startDate == original.start, endDate == inclusiveEnd, original.end > startDate {
                endDate = original.end
                return
            }
        }
        endDate = EventDraftDefaults.endDateAfterChangingAllDay(
            start: startDate, end: endDate, isAllDay: isAllDay, calendar: calendar
        )
    }
}

enum PanelFeedback: Equatable {
    case error(String)
    case savedToHiddenCalendar(id: String, title: String, day: CalendarDate)
}

@Observable
@MainActor
final class PanelPresentationState {
    var isPanelVisible = false
    var isNewEventSheetPresented = false
    var newEventInitialDate: CalendarDate?
    var collapsedNewEvent: NewEventFormState?
    var selectedEvent: DayEvent?
    var isEventDetailPresented = false
    var panelFeedback: PanelFeedback?
    var settingsInitialTab: SettingsTab = .general

    var onPinStateChanged: (() -> Void)?
    var onModalSheetDismissed: (() -> Void)?

    var isModalSheetPresented: Bool {
        isNewEventSheetPresented || isEventDetailPresented
    }

    var eventInDetailDrawer: DayEvent? {
        isEventDetailPresented && !isNewEventSheetPresented ? selectedEvent : nil
    }

    enum EventAction {
        case create, resumeDraft
    }

    var newEventAction: EventAction {
        collapsedNewEvent == nil ? .create : .resumeDraft
    }
}
