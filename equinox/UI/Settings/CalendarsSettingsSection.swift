import SwiftUI

struct CalendarsSettingsSection: View {
    @Bindable var appState: AppState
    let filteredEntries: [CalendarListEntry]
    @State private var selectedCalendarIDs: Set<String> = []

    private var entries: [CalendarListEntry] {
        appState.events.calendarEntries
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !appState.events.calendarAccessStatus.isAuthorized {
                CalendarAccessNotice(appState: appState)
                    .padding(.vertical, SettingsDesign.rowVerticalPadding)
            } else if entries.isEmpty {
                calendarListEmptyState
            } else {
                ForEach(Array(filteredEntries.enumerated()), id: \.offset) { index, item in
                    switch item {
                    case .source(let source):
                        HStack(spacing: EquinoxDesign.spacingSM) {
                            Text(source)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                                .accessibilityAddTraits(.isHeader)
                            SettingsDivider()
                        }
                        .padding(.top, index == 0 ? EquinoxDesign.spacingSM : EquinoxDesign.spacingMD)
                        .padding(.bottom, EquinoxDesign.spacingXS)
                    case .calendar(let calendar):
                        calendarRow(calendar)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            reloadCalendars()
        }
        .onChange(of: appState.events.calendarEntries) { _, _ in
            reloadCalendars()
        }
    }

    @ViewBuilder
    private var calendarListEmptyState: some View {
        if let error = appState.events.lastFetchError {
            EquinoxBanner(
                message: error,
                style: .warning,
                actionTitle: String(localized: "Retry", bundle: .equinox, comment: ""),
                action: { appState.events.retryFetchEvents() }
            )
        } else if appState.events.isFetchingEvents || !appState.events.hasCompletedInitialEventLoad {
            HStack(spacing: EquinoxDesign.spacingSM) {
                ProgressView()
                    .controlSize(.small)
                Text(String(localized: "Loading calendars", bundle: .equinox, comment: "Calendar settings loading state"))
                    .font(.callout)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, EquinoxDesign.spacingXL)
        } else {
            ContentUnavailableView(
                String(localized: "No calendars available", bundle: .equinox, comment: "Calendar settings empty state"),
                systemImage: "calendar.badge.minus",
                description: Text(String(localized: "Add a calendar in the Calendar app to see it here.",
                                         bundle: .equinox, comment: "Calendar settings empty state"))
                    .font(.body)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, EquinoxDesign.spacingXL)
        }
    }

    private func reloadCalendars() {
        selectedCalendarIDs = Set(
            entries.compactMap { entry -> String? in
                guard case .calendar(let cal) = entry, cal.isSelected else { return nil }
                return cal.id
            }
        )
    }

    private func calendarRow(_ calendar: SelectableCalendar) -> some View {
        Toggle(isOn: Binding(
            get: { selectedCalendarIDs.contains(calendar.id) },
            set: { newVal in
                if newVal {
                    selectedCalendarIDs.insert(calendar.id)
                } else {
                    selectedCalendarIDs.remove(calendar.id)
                }
                Task {
                    await appState.updateSelectedCalendar(
                        identifier: calendar.id,
                        selected: newVal
                    )
                }
            }
        )) {
            HStack(spacing: EquinoxDesign.spacingSM) {
                CalendarColorDot(color: calendar.swiftUIColor, background: EquinoxDesign.ColorToken.surfaceRaised)
                Text(calendar.title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !calendar.allowsContentModifications {
                    Text(String(localized: "Read Only", bundle: .equinox, comment: "Events in this calendar cannot be edited"))
                        .font(.subheadline)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .fixedSize()
                }
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .padding(.vertical, SettingsDesign.rowVerticalPadding)
    }
}
