import Foundation

enum CalendarStoreError: Error, LocalizedError, Equatable {
    case eventNotFound
    case cannotDeleteSingleOccurrence
    case calendarNotFound
    case readOnlyCalendar
    case endDateBeforeStart
    case dateOutsideSupportedRange
    case skippedDate
    case emptyTitle
    case invalidURL
    case invalidRecurrenceEnd
    case invalidAlert
    case calendarAccessRequired
    case saveUnconfirmed
    case deletionUnconfirmed

    var errorDescription: String? {
        switch self {
        case .emptyTitle:
            return String(localized: "Enter an event title.", bundle: .equinox, comment: "Create event title validation error")
        case .invalidURL:
            return String(localized: "Enter a valid URL including its scheme.", bundle: .equinox, comment: "Create event URL validation error")
        case .invalidRecurrenceEnd:
            return String(localized: "Repeat end date cannot be before event start.", bundle: .equinox, comment: "Create event recurrence validation error")
        case .invalidAlert:
            return String(localized: "Enter a valid event alert.", bundle: .equinox, comment: "Create event alert validation error")
        case .calendarAccessRequired:
            return String(localized: "Calendar access required", bundle: .equinox, comment: "Permission banner title")
        case .eventNotFound:
            return String(localized: "The event could not be found.", bundle: .equinox, comment: "Delete event error")
        case .cannotDeleteSingleOccurrence:
            return String(localized: "Deleting this occurrence could affect other events in the series. Review the series in Calendar.", bundle: .equinox, comment: "Cannot safely remove just the confirmed repeating occurrence")
        case .calendarNotFound:
            return String(localized: "The calendar could not be found.", bundle: .equinox, comment: "Create event error")
        case .readOnlyCalendar:
            return String(localized: "This calendar is read-only.", bundle: .equinox, comment: "Create event error")
        case .saveUnconfirmed:
            return String(localized: "Calendar did not confirm the save. Before trying again, check whether the event appears in Calendar.", bundle: .equinox, comment: "A calendar save lost its reply and may already have completed")
        case .deletionUnconfirmed:
            return String(localized: "Calendar did not confirm the deletion. Check whether the event is still in Calendar before trying again.", bundle: .equinox, comment: "A calendar deletion lost its reply")
        case .endDateBeforeStart:
            return String(localized: "End date must be after start date.", bundle: .equinox, comment: "Create event validation error")
        case .dateOutsideSupportedRange:
            return String(localized: "Event dates must be between 1583 and 3333.", bundle: .equinox, comment: "Supported event date range validation error")
        case .skippedDate:
            return String(localized: "This date was skipped in this time zone. Choose another day.",
                          bundle: .equinox, comment: "Cannot create an event on a skipped civil date")
        }
    }
}

enum CalendarErrorMessage: Equatable, Sendable {
    case calendar(CalendarStoreError)
    case reported(String)

    init(_ error: any Error) {
        if let calendarError = error as? CalendarStoreError {
            self = .calendar(calendarError)
        } else {
            self = .reported(error.localizedDescription)
        }
    }

    var text: String {
        switch self {
        case .calendar(let error): error.localizedDescription
        case .reported(let message): message
        }
    }
}
