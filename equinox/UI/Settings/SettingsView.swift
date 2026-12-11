import SwiftUI

private struct AppStateEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppState? = nil
}

extension EnvironmentValues {
    var appState: AppState? {
        get { self[AppStateEnvironmentKey.self] }
        set { self[AppStateEnvironmentKey.self] = newValue }
    }
}

struct SettingsView: View {
    let appState: AppState
    @State private var appearancePane = AppearancePane.panel

    var body: some View {
        @Bindable var panel = appState.panel
        NavigationSplitView {
            List(selection: $panel.settingsTab) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    Label(tab.title, systemImage: tab.symbol)
                        .tag(tab)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .navigationSplitViewColumnWidth(
                min: SettingsDesign.sidebarWidth,
                ideal: SettingsDesign.sidebarWidth
            )
            .settingsToolbarScrollWorkaround()
        } detail: {
            NavigationStack {
                detailTab
            }
        }
        .navigationSplitViewStyle(.balanced)
        .background {
            EquinoxSurface(
                style: BackgroundStyle(rawValue: appState.preferences.backgroundStyle) ?? .glass,
                cornerRadius: 0,
                showsBorder: false
            )
        }
        .searchable(text: $panel.settingsSearchText, prompt: searchPrompt)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .frame(minWidth: SettingsDesign.windowMinWidth, minHeight: SettingsDesign.windowMinHeight)
        .environment(\.appState, appState)
        .environment(\.locale, EquinoxFormatters.appLocale)
        .onChange(of: panel.settingsTab) { panel.settingsSearchText = "" }
    }

    @ViewBuilder
    private var detailTab: some View {
        let searchText = appState.panel.settingsSearchText
        switch appState.panel.settingsTab ?? .general {
        case .general:
            GeneralSettingsTab(searchText: searchText, appState: appState, prefs: appState.preferences)
        case .calendars:
            CalendarsSettingsTab(searchText: searchText, appState: appState)
                // “Choose Calendars” opens the full list even if this pane was already filtered.
                .id(appState.panel.calendarListPresentationID)
        case .appearance:
            AppearanceSettingsTab(searchText: searchText, prefs: appState.preferences, selectedPane: $appearancePane)
        case .privacy:
            PrivacySettingsTab(searchText: searchText)
        case .shortcuts:
            ShortcutsSettingsTab(searchText: searchText)
        case .about:
            AboutSettingsTab(searchText: searchText)
        }
    }

    private var searchPrompt: String {
        String(
            format: String(localized: "Search %@", bundle: .equinox, comment: "Settings search placeholder for current section"),
            (appState.panel.settingsTab ?? .general).title
        )
    }
}

extension SettingsTab {
    var title: String {
        switch self {
        case .general: String(localized: "General", bundle: .equinox, comment: "General prefs tab label")
        case .calendars: String(localized: "Calendars", bundle: .equinox, comment: "")
        case .appearance: String(localized: "Appearance", bundle: .equinox, comment: "Appearance prefs tab label")
        case .privacy: String(localized: "Privacy", bundle: .equinox, comment: "Privacy prefs tab label")
        case .shortcuts: String(localized: "Shortcuts", bundle: .equinox, comment: "Settings section: shortcuts")
        case .about: String(localized: "About", bundle: .equinox, comment: "About prefs tab label")
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .general: "gearshape"
        case .calendars: "calendar"
        case .appearance: "paintpalette"
        case .privacy: "hand.raised"
        case .shortcuts: "command"
        case .about: "info.circle"
        }
    }
}
