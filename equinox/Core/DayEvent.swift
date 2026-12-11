import Foundation

/// Only the final civil day of a finite, unmodified recurrence can be a truncation candidate.
func isFinalRecurrenceDay(
    occurrenceDate: Date,
    ruleEndDate: Date?,
    isDetached: Bool,
    calendar: Calendar
) -> Bool {
    guard !isDetached, let end = ruleEndDate,
          occurrenceDate.timeIntervalSinceReferenceDate.isFinite,
          end.timeIntervalSinceReferenceDate.isFinite, end >= occurrenceDate else { return false }
    return calendar.isSameCivilDay(occurrenceDate, end)
}

/// Captured when deletion is confirmed. The displayed start scopes the EventKit lookup,
/// while the original occurrence distinguishes repeats moved onto the same date and time.
struct EventDeletionTarget: Hashable, Sendable {
    let identifier: String
    let calendarIdentifier: String
    let startDate: Date
    let occurrenceDate: Date?

    init(identifier: String, calendarIdentifier: String, startDate: Date, occurrenceDate: Date? = nil) {
        self.identifier = identifier
        self.calendarIdentifier = calendarIdentifier
        self.startDate = startDate
        self.occurrenceDate = occurrenceDate
    }
}

struct DayEvent: Identifiable, Sendable, Equatable {
    let id: String
    let eventIdentifier: String?
    let calendarItemIdentifier: String
    let title: String
    let location: String?
    let notes: String?
    let url: URL?
    let startDate: Date
    let endDate: Date
    let slotStartDate: Date
    let slotEndDate: Date
    let isEventAllDay: Bool
    let isSlotAllDay: Bool
    let joinURL: URL?
    let calendarIdentifier: String
    let calendarTitle: String
    let calendarColorRed: CGFloat
    let calendarColorGreen: CGFloat
    let calendarColorBlue: CGFloat
    let calendarColorAlpha: CGFloat
    let isRecurring: Bool
    private(set) var allowsContentModifications: Bool
    let participationStatus: EventParticipationStatus?
    var originalOccurrenceDate: Date? = nil
    var sourceJoinURL: URL? = nil

    var deletionTarget: EventDeletionTarget? {
        guard let eventIdentifier, allowsContentModifications, participationStatus != .declined,
              !isRecurring || originalOccurrenceDate != nil else { return nil }
        return EventDeletionTarget(identifier: eventIdentifier, calendarIdentifier: calendarIdentifier,
                                   startDate: startDate, occurrenceDate: originalOccurrenceDate)
    }

    var allowsDeletion: Bool {
        deletionTarget != nil
    }

    /// Calendar rights can refresh before a cached event does.
    func withCalendarWriteAccess(_ allowed: Bool) -> Self {
        var result = self
        result.allowsContentModifications = allowsContentModifications && allowed
        return result
    }

    var displaysAsAllDay: Bool {
        isEventAllDay || isSlotAllDay
    }

    func representsSameOccurrence(as other: DayEvent) -> Bool {
        guard calendarIdentifier == other.calendarIdentifier, isRecurring == other.isRecurring else { return false }
        if let eventIdentifier, let otherIdentifier = other.eventIdentifier {
            guard eventIdentifier == otherIdentifier else { return false }
        } else if calendarItemIdentifier.isEmpty || calendarItemIdentifier != other.calendarItemIdentifier {
            return false
        }
        // A standalone calendar item keeps its identity when its start time changes.
        guard isRecurring else { return true }
        guard let originalOccurrenceDate else { return false }
        return originalOccurrenceDate == other.originalOccurrenceDate
    }

}
