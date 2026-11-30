import EventKit
import Foundation

enum EventKitMutation {
    /// A transport failure can arrive after EventKit committed the write.
    static func lostReply(_ failure: NSError) -> Bool {
        var pending = [failure]
        var visited = Set<ObjectIdentifier>()
        while let error = pending.popLast() {
            guard visited.insert(ObjectIdentifier(error)).inserted else { continue }
            if error.domain == NSCocoaErrorDomain {
                switch CocoaError.Code(rawValue: error.code) {
                case .xpcConnectionInterrupted, .xpcConnectionInvalid, .xpcConnectionReplyInvalid: return true
                default: break
                }
            }
            pending.append(contentsOf: error.underlyingErrors.map { $0 as NSError })
        }
        return false
    }

    static func applyCreate(from draft: NewEventDraft, to event: EKEvent, calendar: EKCalendar) {
        event.title = draft.title
        event.location = draft.location.isEmpty ? nil : draft.location
        event.url = draft.url
        event.startDate = draft.startDate
        // EventKit rounds an all-day interval to whole local dates. Its exclusive
        // boundary can be 01:00 or follow a skipped date. Pass the last included
        // second so rounding cannot add the following day.
        event.endDate = draft.isAllDay ? max(draft.startDate, draft.endDate.addingTimeInterval(-1)) : draft.endDate
        event.isAllDay = draft.isAllDay
        event.calendar = calendar
        event.notes = draft.notes
        event.timeZone = draft.isAllDay ? nil : TimeZone.current

        if let recurrence = draft.recurrence {
            event.recurrenceRules = [recurrenceRule(from: recurrence)]
        }

        event.alarms = draft.alertOffset.map { [EKAlarm(relativeOffset: $0)] } ?? []
    }

    /// Removing the last simple daily repeat with .thisEvent can restore earlier exclusions on macOS.
    /// Use the event and rule returned by the final lookup; the series may have changed while it ran.
    static func deletion(
        of event: EKEvent,
        calendar: Calendar,
        matching confirmedTarget: (EKEvent) -> Bool,
        refetchSeries: (DateInterval) -> [EKEvent]
    ) throws -> (event: EKEvent, span: EKSpan) {
        guard let window = try finalDailyOccurrenceWindow(for: event, calendar: calendar) else {
            return (event, .thisEvent)
        }
        let occurrences = refetchSeries(window)
        let targets = occurrences.filter(confirmedTarget)
        guard targets.count == 1, let current = targets.first else { throw CalendarStoreError.eventNotFound }
        guard let currentWindow = try finalDailyOccurrenceWindow(for: current, calendar: calendar) else {
            return (current, .thisEvent)
        }
        guard currentWindow == window else { throw CalendarStoreError.cannotDeleteSingleOccurrence }
        for other in occurrences where EventKitEventFields.isActive(status: other.status) {
            if let start = other.startDate, start > current.startDate {
                throw CalendarStoreError.cannotDeleteSingleOccurrence
            }
        }
        return (current, occurrences.count == 1 ? .futureEvents : .thisEvent)
    }

    private static func finalDailyOccurrenceWindow(for event: EKEvent, calendar: Calendar) throws -> DateInterval? {
        guard let original = event.occurrenceDate, original == event.startDate,
              let end = simpleDailyRecurrenceEnd(event.recurrenceRules) else { return nil }
        var eventCalendar = calendar
        if let timeZone = event.timeZone { eventCalendar.timeZone = timeZone }
        guard isFinalRecurrenceDay(occurrenceDate: original, ruleEndDate: end, isDetached: event.isDetached, calendar: eventCalendar) else { return nil }
        let day = CalendarDate(date: original, calendar: eventCalendar)
        guard day.isValid else { throw CalendarStoreError.cannotDeleteSingleOccurrence }
        // A rollback just after midnight may bring back part of the final civil day.
        let upper = EventFetchRange.queryEnd(after: day, calendar: eventCalendar)
        guard upper > end else { throw CalendarStoreError.cannotDeleteSingleOccurrence }
        return DateInterval(start: original.addingTimeInterval(-1), end: upper)
    }

    /// Limit the final-occurrence workaround to the simple daily pattern reproduced on macOS.
    static func simpleDailyRecurrenceEnd(_ rules: [EKRecurrenceRule]?) -> Date? {
        guard let rules, rules.count == 1, let rule = rules.first,
              rule.frequency == .daily, rule.interval == 1,
              rule.daysOfTheWeek?.isEmpty != false, rule.daysOfTheMonth?.isEmpty != false,
              rule.daysOfTheYear?.isEmpty != false, rule.weeksOfTheYear?.isEmpty != false,
              rule.monthsOfTheYear?.isEmpty != false, rule.setPositions?.isEmpty != false else { return nil }
        return rule.recurrenceEnd?.endDate
    }

    private static func recurrenceRule(from draft: RecurrenceDraft) -> EKRecurrenceRule {
        let frequency: EKRecurrenceFrequency
        var interval = 1
        switch draft.frequency {
        case .daily: frequency = .daily
        case .weekly: frequency = .weekly
        case .biweekly: frequency = .weekly; interval = 2
        case .monthly: frequency = .monthly
        case .yearly: frequency = .yearly
        }
        let end = draft.endDate.map { EKRecurrenceEnd(end: $0) }
        return EKRecurrenceRule(recurrenceWith: frequency, interval: interval, end: end)
    }
}
