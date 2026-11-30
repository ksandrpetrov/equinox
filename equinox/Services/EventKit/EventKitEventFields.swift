import EventKit
import Foundation

/// Raw EKEvent field extraction shared by the app's event mapping and layout paths.
struct EventKitEventFields: Sendable {
    let eventIdentifier: String?
    let calendarItemIdentifier: String
    let title: String
    let location: String?
    let notes: String?
    let url: URL?
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let calendarIdentifier: String
    let calendarTitle: String
    let isRecurring: Bool
    let allowsContentModifications: Bool
    let participationRawValue: Int?
    var originalOccurrenceDate: Date? = nil

    static func extract(from event: EKEvent, calendar: SelectableCalendar) -> EventKitEventFields? {
        guard let startDate = event.startDate, let endDate = event.endDate else { return nil }
        let isRecurring = event.equinoxIsRecurring
        return EventKitEventFields(
            eventIdentifier: event.eventIdentifier,
            calendarItemIdentifier: event.calendarItemIdentifier,
            title: event.title ?? "",
            location: event.location,
            notes: event.notes,
            url: event.url,
            startDate: startDate,
            endDate: endDate,
            isAllDay: event.isAllDay,
            calendarIdentifier: calendar.id,
            calendarTitle: calendar.title,
            isRecurring: isRecurring,
            allowsContentModifications: calendar.allowsContentModifications,
            participationRawValue: event.equinoxParticipationRawValue,
            originalOccurrenceDate: isRecurring ? event.occurrenceDate : nil
        )
    }

    static func isActive(status: EKEventStatus) -> Bool {
        status != .canceled
    }

    static func isRecurring(hasRecurrenceRules: Bool, isDetached: Bool) -> Bool {
        // macOS can populate occurrenceDate for standalone events too.
        hasRecurrenceRules || isDetached
    }
}
