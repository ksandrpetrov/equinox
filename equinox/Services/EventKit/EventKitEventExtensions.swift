import EventKit
import Foundation

extension EKEvent {
    var equinoxIsRecurring: Bool {
        EventKitEventFields.isRecurring(hasRecurrenceRules: hasRecurrenceRules, isDetached: isDetached)
    }

    func matchesDeletionTarget(_ target: EventDeletionTarget) -> Bool {
        guard EventKitEventFields.isActive(status: status), eventIdentifier == target.identifier,
              calendar?.calendarIdentifier == target.calendarIdentifier, startDate == target.startDate else { return false }
        guard equinoxIsRecurring else { return target.occurrenceDate == nil }
        guard let occurrenceDate else { return false }
        return occurrenceDate == target.occurrenceDate
    }

    var equinoxParticipationRawValue: Int? {
        attendees?.first(where: \.isCurrentUser)?.participantStatus.rawValue
    }
}
