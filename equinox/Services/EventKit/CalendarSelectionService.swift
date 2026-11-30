import EventKit
import Foundation

/// Calendar list, selection persistence, and valid-calendar resolution for `CalendarStore`.
struct CalendarSelectionService {
    private(set) var calendarEntries: [CalendarListEntry] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    mutating func clearEntries() {
        calendarEntries = []
    }

    func hasSelectedCalendars() -> Bool {
        calendarEntries.contains { entry in
            if case .calendar(let cal) = entry { return cal.isSelected }
            return false
        }
    }

    mutating func refresh(from store: EKEventStore) {
        refresh(calendars: EventKitCalendarMapping.displayableCalendars(from: store))
    }

    /// Discovery reads saved preferences. Only first discovery or a user action writes them.
    mutating func refresh(calendars: [SelectableCalendar]) {
        let ids: [String]
        if let stored = CalendarSelectionStorage.loadSelectedIDs(from: defaults) {
            ids = stored
        } else {
            ids = calendars.map(\.id)
            if !ids.isEmpty { CalendarSelectionStorage.saveSelectedIDs(ids, to: defaults) }
        }
        rebuildEntries(calendars: calendars, selectedIDs: Set(ids))
    }

    mutating func updateSelectedCalendar(identifier: String, selected: Bool) {
        let calendars = calendarEntries.compactMap(\.calendar)
        guard calendars.contains(where: { $0.id == identifier }) else { return }
        var ids = CalendarSelectionStorage.loadSelectedIDs(from: defaults) ?? calendars.map(\.id)
        if ids.contains(identifier) != selected {
            if selected {
                ids.append(identifier)
            } else {
                ids.removeAll { $0 == identifier }
            }
            CalendarSelectionStorage.saveSelectedIDs(ids, to: defaults)
        }
        rebuildEntries(calendars: calendars, selectedIDs: Set(ids))
    }

    private mutating func rebuildEntries(calendars: [SelectableCalendar], selectedIDs: Set<String>) {
        var result: [CalendarListEntry] = []
        var currentSource: (id: String, title: String)?

        for item in calendars {
            if item.sourceIdentifier != currentSource?.id || item.sourceTitle != currentSource?.title {
                result.append(.source(item.sourceTitle))
                currentSource = (item.sourceIdentifier, item.sourceTitle)
            }
            var selectable = item
            selectable.isSelected = selectedIDs.contains(item.id)
            result.append(.calendar(selectable))
        }

        calendarEntries = result
    }

    func validCalendars(resolve: (String) -> EKCalendar?) -> [EKCalendar]? {
        var calendars: [EKCalendar] = []
        for entry in calendarEntries {
            guard let item = entry.calendar, item.isSelected else { continue }
            // A source disappeared after discovery. Do not publish a partial read as complete.
            guard let calendar = resolve(item.id) else { return nil }
            calendars.append(calendar)
        }
        return calendars
    }

    func selectedCalendarIDs() -> Set<String> {
        Set(calendarEntries.compactMap { entry -> String? in
            guard case .calendar(let cal) = entry, cal.isSelected else { return nil }
            return cal.id
        })
    }
}
