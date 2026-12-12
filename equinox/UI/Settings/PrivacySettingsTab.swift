import SwiftUI

struct PrivacySettingsTab: View {
    var searchText: String = ""
    @Environment(\.appState) private var appState

    var body: some View {
        if let appState {
            privacyContent(appState: appState)
        } else {
            SettingsDetailScaffold(tab: .privacy) {
                SettingsFooter(text: String(localized: "App state unavailable.", bundle: .equinox, comment: ""))
            }
        }
    }

    @ViewBuilder
    private func privacyContent(appState: AppState) -> some View {
        let matches = SettingsSearchFilter.matches(
            searchText: searchText,
            keywords: "Privacy", "Privacy Policy", "Calendar Access", "Request Access", "Open System Settings",
            "Full Access", "Request Full Access", "Continue", "Calendar Events Unavailable", "Calendar Access Is Restricted",
            appState.events.calendarAccessStatus.localizedLabel
        )
        SettingsDetailScaffold(tab: .privacy, showsNoResults: !matches) {
            SettingsSection {
                CalendarAccessNotice(appState: appState)
                    .padding(.vertical, SettingsDesign.rowVerticalPadding)
            }

            Link(destination: EquinoxDocumentation.privacyPolicy) {
                ExternalLinkLabel(title: String(localized: "Privacy Policy", bundle: .equinox, comment: "Privacy policy link"))
            }
            .buttonStyle(.plain)
        }
        .onAppear {
            Task { await appState.refreshCalendarAccessStatus() }
        }
    }
}
