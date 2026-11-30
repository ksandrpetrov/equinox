import EventKit
import Foundation

enum EventKitCalendarMapping {
    static func rgbComponents(from cgColor: CGColor) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        guard let rgba = CalendarColorComponents(cgColor) else { return (0.5, 0.5, 0.5, 1) }
        return (rgba.red, rgba.green, rgba.blue, rgba.alpha)
    }

    static func displayableCalendars(from store: EKEventStore) -> [SelectableCalendar] {
        CalendarListing.sortCalendarsForDisplay(store.calendars(for: .event).map(SelectableCalendar.from))
    }
}
