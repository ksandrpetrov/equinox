import EventKit
import Foundation

extension SelectableCalendar {
    static func from(_ calendar: EKCalendar) -> SelectableCalendar {
        let components = EventKitCalendarMapping.rgbComponents(
            from: calendar.cgColor ?? CGColor(gray: 0.5, alpha: 1)
        )
        return SelectableCalendar(
            id: calendar.calendarIdentifier,
            title: calendar.title,
            sourceTitle: calendar.source?.title ?? "",
            isSelected: false,
            colorRed: components.red,
            colorGreen: components.green,
            colorBlue: components.blue,
            colorAlpha: components.alpha,
            allowsContentModifications: calendar.allowsContentModifications,
            sourceIdentifier: calendar.source?.sourceIdentifier ?? ""
        )
    }
}
