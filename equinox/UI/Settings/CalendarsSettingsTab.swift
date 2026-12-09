import SwiftUI

struct CalendarsSettingsTab: View {
    var searchText: String = ""
    @Bindable var appState: AppState

    var body: some View {
        let events = appState.events
        let filteredEntries = CalendarListEntryFiltering.filter(events.calendarEntries, query: searchText)
        let showsNoResults = events.calendarAccessStatus.isAuthorized && events.hasCalendars && filteredEntries.isEmpty
        SettingsDetailScaffold(tab: .calendars, showsNoResults: showsNoResults) {
            SettingsSection(
                String(localized: "Visible Calendars", bundle: .equinox, comment: "Settings calendars section title"),
                subtitle: events.hasCalendars
                    ? String(localized: "Choose which calendars appear in Equinox", bundle: .equinox, comment: "Calendars section subtitle")
                    : nil
            ) {
                CalendarsSettingsSection(appState: appState, filteredEntries: filteredEntries)
            }
        }
    }
}
