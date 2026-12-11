import Foundation

enum DraftCalendarSelection: Equatable {
    case initial
    case selected(String)
    case needsSelection

    func selectedIdentifier(in available: [String]) -> String? {
        guard case let .selected(id) = self, available.contains(id) else { return nil }
        return id
    }

    mutating func reconcile(available: [String], defaultIdentifier: String?) {
        switch self {
        case .initial:
            if let id = defaultIdentifier, available.contains(id) {
                self = .selected(id)
            } else if let first = available.first {
                self = .selected(first)
            }
        case .selected(let id) where !available.contains(id):
            self = .needsSelection
        default:
            break
        }
    }
}

enum RecurrenceFrequency: Sendable, Equatable {
    case daily
    case weekly
    case biweekly
    case monthly
    case yearly
}

struct RecurrenceDraft: Sendable, Equatable {
    let frequency: RecurrenceFrequency
    let endDate: Date?
}

struct NewEventDraft: Sendable, Equatable {
    enum Start: Sendable, Equatable {
        case allDay(CalendarDate)
        case timed(Date)

        func day(in calendar: Calendar) -> CalendarDate {
            switch self {
            case .allDay(let day): day
            case .timed(let instant): CalendarDate(date: instant, calendar: calendar)
            }
        }
    }

    var title: String
    var location: String
    var url: URL?
    var notes: String?
    var isAllDay: Bool
    var startDate: Date
    var endDate: Date
    var calendarIdentifier: String
    var recurrence: RecurrenceDraft?
    /// Relative alarm offset in seconds (negative = before start). `nil` = no alert.
    var alertOffset: TimeInterval?

    func start(in calendar: Calendar) -> Start {
        isAllDay ? .allDay(CalendarDate(date: startDate, calendar: calendar)) : .timed(startDate)
    }

    func validate(calendar: Calendar = .equinoxGregorian()) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CalendarStoreError.emptyTitle
        }
        guard startDate.timeIntervalSinceReferenceDate.isFinite,
              endDate.timeIntervalSinceReferenceDate.isFinite,
              endDate > startDate else {
            throw CalendarStoreError.endDateBeforeStart
        }
        let supported = EventDraftDefaults.supportedDateRange(calendar: calendar)
        let exclusiveEnd = supported.upperBound.addingTimeInterval(1)
        guard startDate >= supported.lowerBound, startDate < exclusiveEnd,
              endDate <= exclusiveEnd else {
            throw CalendarStoreError.dateOutsideSupportedRange
        }
        if let url, EventDraftDefaults.absoluteURL(from: url.absoluteString) == nil {
            throw CalendarStoreError.invalidURL
        }
        if let end = recurrence?.endDate,
           !end.timeIntervalSinceReferenceDate.isFinite || end < startDate {
            throw CalendarStoreError.invalidRecurrenceEnd
        }
        if let end = recurrence?.endDate, end >= exclusiveEnd {
            throw CalendarStoreError.dateOutsideSupportedRange
        }
        if let alertOffset, !alertOffset.isFinite {
            throw CalendarStoreError.invalidAlert
        }
    }
}
