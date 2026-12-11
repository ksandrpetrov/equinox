import SwiftUI

struct CalendarsSettingsTab: View {
    var searchText: String = ""
    @Bindable var appState: AppState
    @State private var visibility = CalendarVisibilityFilter.all
    @State private var collapsedSources: Set<CalendarsSettingsSection.SourceID> = []

    var body: some View {
        let events = appState.events
        if events.calendarAccessStatus.isAuthorized && events.hasCalendars {
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let filteredEntries = CalendarListEntryFiltering.filter(events.calendarEntries, query: query)
            SettingsDetailScaffold(tab: .calendars, showsNoResults: filteredEntries.isEmpty) {
                CalendarsSettingsSection(appState: appState, filteredEntries: filteredEntries, searchQuery: query,
                                         visibility: $visibility, collapsedSources: $collapsedSources)
            }
        } else {
            ScrollView {
                Group {
                    if events.calendarAccessStatus.isAuthorized {
                        CalendarListPlaceholder(appState: appState) {
                            ContentUnavailableView {
                                Label(String(localized: "No calendars available", bundle: .equinox, comment: "Calendar settings empty state"),
                                      systemImage: "calendar")
                            } description: {
                                Text(String(localized: "Add a calendar in the Calendar app to see it here.",
                                            bundle: .equinox, comment: "Calendar settings empty state"))
                            } actions: {
                                OpenCalendarLink()
                            }
                        }
                    } else {
                        CalendarAccessNotice(appState: appState, layout: .unavailable)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(SettingsDesign.detailPadding)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .settingsToolbarScrollWorkaround()
            .navigationTitle(SettingsTab.calendars.title)
        }
    }
}
