import SwiftUI

enum PanelStateOverlayContent: Equatable {
    case none
    case permission
    case fetchError(String)
    case noCalendarsSelected
    case noCalendarsAvailable

    @MainActor
    static func resolve(for appState: AppState) -> Self {
        let events = appState.events
        let content = resolve(
            accessStatus: events.calendarAccessStatus,
            hasCompletedInitialLoad: events.hasCompletedInitialEventLoad,
            fetchError: events.lastFetchError?.text,
            hasCalendars: events.hasCalendars,
            hasSelectedCalendars: events.hasSelectedCalendars
        )
        switch content {
        case .fetchError where AgendaContentState.inlineFetchError(for: appState) != nil:
            return .none
        case .noCalendarsSelected:
            // The save confirmation already offers to reveal the hidden calendar.
            if case .savedToHiddenCalendar = appState.panel.panelFeedback { return .none }
            return content
        default:
            return content
        }
    }

    static func resolve(
        accessStatus: CalendarAccessStatus,
        hasCompletedInitialLoad: Bool,
        fetchError: String?,
        hasCalendars: Bool,
        hasSelectedCalendars: Bool
    ) -> PanelStateOverlayContent {
        guard accessStatus.isAuthorized else { return .permission }
        if let fetchError { return .fetchError(fetchError) }
        guard hasCompletedInitialLoad else { return .none }
        guard hasSelectedCalendars else {
            return hasCalendars ? .noCalendarsSelected : .noCalendarsAvailable
        }
        return .none
    }
}

struct PanelStateOverlay: View {
    @Bindable var appState: AppState

    var body: some View {
        Group {
            switch PanelStateOverlayContent.resolve(for: appState) {
            case .none:
                EmptyView()
            case .permission:
                CalendarAccessNotice(appState: appState)
                    .padding(EquinoxDesign.spacingMD)
                    .background(EquinoxDesign.ColorToken.surfaceRaised,
                                in: RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous))
            case .fetchError(let error):
                errorBanner(error)
            case .noCalendarsSelected:
                noCalendarsBanner(hasCalendars: true)
            case .noCalendarsAvailable:
                noCalendarsBanner(hasCalendars: false)
            }
        }
        .padding(.top, EquinoxDesign.sectionSpacing)
    }

    private func errorBanner(_ message: String) -> some View {
        EquinoxBanner(
            message: message,
            style: .warning,
            actionTitle: String(localized: "Retry", bundle: .equinox, comment: ""),
            action: appState.retryFetchEvents
        )
        .disabled(appState.events.isFetchingEvents)
    }

    private func noCalendarsBanner(hasCalendars: Bool) -> some View {
        let title = hasCalendars
            ? String(localized: "All calendars are hidden", bundle: .equinox, comment: "The Equinox visibility filter hides every calendar")
            : String(localized: "No calendars available", bundle: .equinox, comment: "Calendar settings empty state")
        let heading = Label {
            Text(title)
        } icon: {
            Image(systemName: hasCalendars ? "eye.slash" : "calendar")
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .accessibilityHidden(true)
        }
        .font(.headline)
        .accessibilityAddTraits(.isHeader)

        return VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
            if hasCalendars {
                CalendarNoticeActionRow {
                    heading
                } action: {
                    Button(String(localized: "Choose Calendars…", bundle: .equinox, comment: "Open Equinox calendar visibility settings")) {
                        SettingsActivationHandler.openSettings(appState: appState, initialTab: .calendars)
                    }
                    .buttonStyle(EquinoxButtonStyle())
                }
            } else {
                heading
                CalendarNoticeActionRow {
                    Text(String(localized: "Add a calendar in the Calendar app to see it here.",
                                bundle: .equinox, comment: "Calendar settings empty state"))
                        .font(.callout)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                } action: {
                    OpenCalendarLink()
                }
            }
        }
        .padding(EquinoxDesign.spacingMD)
        .background(EquinoxDesign.ColorToken.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}
