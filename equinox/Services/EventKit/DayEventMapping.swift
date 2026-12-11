import Foundation

enum DayEventMapping {
    static func dayEvent(
        from fields: EventKitEventFields,
        calendarColorComponents: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat),
        slot: EventDaySlot,
        joinURL: URL?,
        sourceJoinURL: URL? = nil
    ) -> DayEvent {
        let components = calendarColorComponents
        let calendarID = fields.calendarIdentifier
        let eventID = fields.eventIdentifier ?? fields.calendarItemIdentifier
        let occurrence = fields.originalOccurrenceDate ?? fields.startDate
        // Copies of an invitation can share its identifier and occurrence time across calendars.
        // The length keeps the calendar namespace unambiguous when identifiers contain hyphens.
        var syntheticID = "\(calendarID.utf8.count):\(calendarID)-\(slot.segmentStart.timeIntervalSince1970)-\(eventID)-\(occurrence.timeIntervalSince1970)"
        if fields.isRecurring && fields.originalOccurrenceDate == nil {
            syntheticID += "-unresolved-\(fields.calendarItemIdentifier)"
        }
        return DayEvent(
            id: syntheticID,
            eventIdentifier: fields.eventIdentifier,
            calendarItemIdentifier: fields.calendarItemIdentifier,
            title: fields.title,
            location: fields.location,
            notes: fields.notes,
            url: fields.url,
            startDate: fields.startDate,
            endDate: fields.endDate,
            slotStartDate: slot.startDate,
            slotEndDate: slot.endDate,
            isEventAllDay: fields.isAllDay,
            isSlotAllDay: slot.displaysAsAllDay,
            joinURL: joinURL,
            calendarIdentifier: fields.calendarIdentifier,
            calendarTitle: fields.calendarTitle,
            calendarColorRed: components.red,
            calendarColorGreen: components.green,
            calendarColorBlue: components.blue,
            calendarColorAlpha: components.alpha,
            isRecurring: fields.isRecurring,
            allowsContentModifications: fields.allowsContentModifications,
            participationStatus: EventParticipationMapping.status(eventKitRawValue: fields.participationRawValue),
            originalOccurrenceDate: fields.originalOccurrenceDate,
            sourceJoinURL: sourceJoinURL
        )
    }
}
