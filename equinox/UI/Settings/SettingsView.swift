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
    @Environment(\.appState) private var appState
    @State private var selectedTab: SettingsTab?
    @State private var searchText = ""

    init(initialTab: SettingsTab = .general) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedTab) {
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
                style: BackgroundStyle(rawValue: preferencesStore.backgroundStyle) ?? .glass,
                cornerRadius: 0,
                showsBorder: false
            )
        }
        .searchable(text: $searchText, prompt: searchPrompt)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .frame(minWidth: SettingsDesign.windowMinWidth, minHeight: SettingsDesign.windowMinHeight)
        .environment(\.appState, appState)
        .environment(\.locale, EquinoxFormatters.appLocale)
        .onAppear {
            if let appState {
                selectedTab = appState.panel.settingsInitialTab
            }
        }
        .onChange(of: appState?.panel.settingsInitialTab) { _, newTab in
            if let newTab { selectedTab = newTab }
        }
        .onChange(of: selectedTab) { _, newTab in
            guard let newTab else { return }
            searchText = ""
            appState?.panel.settingsInitialTab = newTab
        }
    }

    @ViewBuilder
    private var detailTab: some View {
        switch selectedTab ?? .general {
        case .general:
            if let appState {
                GeneralSettingsTab(searchText: searchText, appState: appState, prefs: preferencesStore)
            }
        case .calendars:
            if let appState {
                CalendarsSettingsTab(searchText: searchText, appState: appState)
            }
        case .appearance:
            AppearanceSettingsTab(searchText: searchText, prefs: preferencesStore)
        case .privacy:
            PrivacySettingsTab(searchText: searchText)
        case .shortcuts:
            ShortcutsSettingsTab(searchText: searchText)
        case .about:
            AboutSettingsTab(searchText: searchText)
        }
    }

    private var preferencesStore: PreferencesStore {
        appState?.preferences ?? PreferencesStore.shared
    }

    private var searchPrompt: String {
        String(
            format: String(localized: "Search %@", bundle: .equinox, comment: "Settings search placeholder for current section"),
            (selectedTab ?? .general).title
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
