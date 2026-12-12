import SwiftUI

struct AppearanceSettingsTab: View {
    var searchText: String = ""
    @Bindable var prefs: PreferencesStore
    @Binding var selectedPane: AppearancePane

    private let clockFormatOptions = [
        (nil as String?, String(localized: "None", bundle: .equinox, comment: "Clock format option")),
        ("h:mm", String(localized: "12-hour", bundle: .equinox, comment: "Clock format")),
        ("HH:mm", String(localized: "24-hour", bundle: .equinox, comment: "Clock format")),
    ]

    var body: some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let panes = isSearching ? AppearancePane.allCases.filter { $0.matches(searchText) } : [selectedPane]
        SettingsDetailScaffold(tab: .appearance, showsNoResults: panes.isEmpty) {
            ForEach(panes, id: \.self) { pane in
                SettingsSection(isSearching ? pane.searchTitle : nil) {
                    controls(for: pane)
                    if pane == .calendar && !isSearching {
                        SettingsDivider()
                        preview(.calendar)
                    } else if pane == .agenda && prefs.showsAgenda && !isSearching {
                        SettingsDivider()
                        preview(.agenda)
                    }
                }
            }
        }
        .settingsFilterBar(isPresented: !isSearching) { panePicker }
    }

    private var panePicker: some View {
        Picker(String(localized: "Appearance section", bundle: .equinox, comment: "Group of appearance settings to display"),
               selection: $selectedPane) {
            ForEach(AppearancePane.allCases, id: \.self) { pane in
                Text(pane.title).tag(pane)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityValue(selectedPane.title)
    }

    @ViewBuilder
    private func controls(for pane: AppearancePane) -> some View {
        switch pane {
        case .panel: panelControls
        case .menuBar: menuBarControls
        case .calendar: calendarControls
        case .agenda: agendaControls
        }
    }

    private func preview(_ content: AppearancePreview.Content) -> some View {
        AppearancePreview(prefs: prefs, content: content)
            .frame(maxWidth: .infinity)
            .padding(.vertical, SettingsDesign.rowVerticalPadding)
    }

    @ViewBuilder
    private var panelControls: some View {
        SettingsSegmentedPicker(title: String(localized: "Theme", bundle: .equinox, comment: "Panel theme"),
                                selection: $prefs.themePreference, options: [
            String(localized: "System", bundle: .equinox, comment: "Appearance option"),
            String(localized: "Light", bundle: .equinox, comment: "Appearance option"),
            String(localized: "Dark", bundle: .equinox, comment: "Appearance option")
        ])
        SettingsDivider()
        SettingsSegmentedPicker(title: String(localized: "Background", bundle: .equinox, comment: "Panel background"),
                                selection: $prefs.backgroundStyle, options: [
            String(localized: "Glass", bundle: .equinox, comment: "Appearance option"),
            String(localized: "Solid", bundle: .equinox, comment: "Appearance option")
        ])
        SettingsDivider()
        SettingsSegmentedPicker(title: String(localized: "Size", bundle: .equinox, comment: "Panel size"),
                                selection: $prefs.sizePreference, options: [
            String(localized: "Small", bundle: .equinox, comment: "Appearance option"),
            String(localized: "Medium", bundle: .equinox, comment: "Appearance option"),
            String(localized: "Large", bundle: .equinox, comment: "Appearance option")
        ])
        SettingsDivider()
        preview(.panel)
    }

    @ViewBuilder
    private var menuBarControls: some View {
        MenuBarPreview(prefs: prefs)
            .padding(.vertical, SettingsDesign.rowVerticalPadding)
            .accessibilityHidden(true)
        SettingsDivider()
        SettingsLabeledToggle(
            title: String(localized: "Show date", bundle: .equinox, comment: "Show the date in the menu bar"),
            subtitle: dateHint,
            isOn: Binding(get: { !prefs.isIconHidden }, set: { prefs.isIconHidden = !$0 })
        )

        if !prefs.isIconHidden {
            MenuBarIconPicker(prefs: prefs)
            HStack(spacing: EquinoxDesign.spacingLG) {
                Text(String(localized: "Date format", bundle: .equinox, comment: "Optional parts of the menu bar date"))
                Spacer(minLength: 0)
                Toggle(String(localized: "Day of week", bundle: .equinox, comment: "Include weekday in date"),
                       isOn: $prefs.showDayOfWeekInIcon)
                Toggle(String(localized: "Month", bundle: .equinox, comment: "Include month in date"),
                       isOn: $prefs.showMonthInIcon)
            }
            .toggleStyle(.checkbox)
            .padding(.bottom, SettingsDesign.rowVerticalPadding)
        }

        SettingsDivider()
        SettingsLabeledToggle(
            title: String(localized: "Show meeting indicator", bundle: .equinox, comment: "Appearance setting"),
            subtitle: String(localized: "A camera icon appears before and during online meetings.", bundle: .equinox, comment: "Meeting indicator toggle subtitle"),
            isOn: $prefs.showMeetingIndicator
        )
        SettingsDivider()
        SettingsRow(title: String(localized: "Clock format", bundle: .equinox, comment: "")) {
            Picker("", selection: clockFormatBinding) {
                ForEach(clockFormatOptions.indices, id: \.self) { i in
                    Text(clockFormatOptions[i].1).tag(i)
                }
            }
            .labelsHidden()
            .frame(width: EquinoxDesign.ControlWidth.settingsPicker, alignment: .trailing)
        }
    }

    private var dateHint: String? {
        guard prefs.isIconHidden, prefs.clockFormat?.isEmpty ?? true else { return nil }
        return String(localized: "The calendar icon still opens Equinox.",
                      bundle: .equinox, comment: "Fallback menu bar item")
    }

    @ViewBuilder
    private var calendarControls: some View {
        SettingsRow(title: String(localized: "First day of week", bundle: .equinox, comment: "Calendar setting")) {
            Picker("", selection: $prefs.weekStartWeekday) {
                Text(String(localized: "Sunday", bundle: .equinox, comment: "")).tag(0)
                Text(String(localized: "Monday", bundle: .equinox, comment: "")).tag(1)
                Text(String(localized: "Tuesday", bundle: .equinox, comment: "")).tag(2)
                Text(String(localized: "Wednesday", bundle: .equinox, comment: "")).tag(3)
                Text(String(localized: "Thursday", bundle: .equinox, comment: "")).tag(4)
                Text(String(localized: "Friday", bundle: .equinox, comment: "")).tag(5)
                Text(String(localized: "Saturday", bundle: .equinox, comment: "")).tag(6)
            }
            .labelsHidden()
            .frame(width: EquinoxDesign.ControlWidth.settingsPicker, alignment: .trailing)
        }
        SettingsDivider()
        SettingsRow(title: String(localized: "Calendar rows", bundle: .equinox, comment: "Number of rows in month grid")) {
            Stepper(value: $prefs.calendarRowCount, in: 6...10) {
                Text("\(prefs.calendarRowCount)")
                    .monospacedDigit()
                    .frame(width: EquinoxDesign.ControlWidth.trailingLabel, alignment: .trailing)
            }
        }
        SettingsDivider()
        checkboxGroup {
            Toggle(String(localized: "Show event dots", bundle: .equinox, comment: "Appearance setting"), isOn: $prefs.showEventDots)
            Toggle(String(localized: "Show calendar weeks", bundle: .equinox, comment: "Appearance setting"), isOn: $prefs.showWeeks)
            Toggle(String(localized: "Show month boundaries", bundle: .equinox, comment: "Appearance setting"), isOn: $prefs.showMonthBoundaries)
        }
        SettingsDivider()
        WeekendHighlightPicker(preferences: prefs)
            .padding(.vertical, SettingsDesign.rowVerticalPadding)
    }

    @ViewBuilder
    private var agendaControls: some View {
        SettingsLabeledToggle(
            title: String(localized: "Show agenda", bundle: .equinox, comment: "Agenda visibility setting"),
            isOn: $prefs.showsAgenda
        )
        Group {
            SettingsDivider()
            checkboxGroup {
                Toggle(String(localized: "Show event location", bundle: .equinox, comment: "Appearance setting"), isOn: $prefs.showLocation)
                Toggle(String(localized: "Show days with no events", bundle: .equinox, comment: "Appearance setting"), isOn: $prefs.showDaysWithNoEvents)
            }
            SettingsDivider()
            SettingsRow(title: String(localized: "Agenda height", bundle: .equinox, comment: "")) {
                VStack(spacing: EquinoxDesign.spacingMicro) {
                    Slider(value: $prefs.agendaHeightRatio, in: AgendaLayout.defaultHeightRatio...AgendaLayout.maximumHeightRatio)
                        .accessibilityLabel(String(localized: "Agenda height", bundle: .equinox, comment: ""))
                    HStack(spacing: EquinoxDesign.spacingSM) {
                        Text(String(localized: "Standard height", bundle: .equinox, comment: "Minimum agenda height"))
                        Spacer(minLength: 0)
                        Text(String(localized: "Expanded height", bundle: .equinox, comment: "Maximum agenda height"))
                    }
                    .font(.subheadline)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .accessibilityHidden(true)
                }
                .frame(minWidth: EquinoxDesign.ControlWidth.settingsPicker)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .disabled(!prefs.showsAgenda)
    }

    private func checkboxGroup(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM, content: content)
            .toggleStyle(.checkbox)
            .padding(.vertical, SettingsDesign.rowVerticalPadding)
    }

    private var clockFormatBinding: Binding<Int> {
        Binding(
            get: {
                let current = prefs.clockFormat
                return clockFormatOptions.firstIndex { $0.0 == current } ?? 0
            },
            set: { index in
                prefs.clockFormat = clockFormatOptions[index].0
            }
        )
    }
}

enum AppearancePane: CaseIterable {
    case panel, menuBar, calendar, agenda

    var title: String {
        switch self {
        case .panel: String(localized: "Panel", bundle: .equinox, comment: "Calendar panel settings")
        case .menuBar: String(localized: "Menu Bar", bundle: .equinox, comment: "Menu bar settings")
        case .calendar: String(localized: "Calendar", bundle: .equinox, comment: "Calendar grid settings")
        case .agenda: String(localized: "Agenda", bundle: .equinox, comment: "Agenda settings")
        }
    }

    var searchTitle: String {
        self == .calendar
            ? String(localized: "Calendar Display", bundle: .equinox, comment: "Calendar display search result")
            : title
    }

    func matches(_ searchText: String) -> Bool {
        switch self {
        case .panel:
            SettingsSearchFilter.matches(searchText: searchText, keywords: "Panel Preview", "Panel", "Preview", "Theme", "Appearance",
                                         "Background", "Size", "Glass", "Solid", "System", "Light", "Dark", "Small", "Medium", "Large")
        case .menuBar:
            SettingsSearchFilter.matches(searchText: searchText, keywords: "Menu Bar", "Menu Bar Icon", "Show date", "Hide date icon",
                                         "Date style", "Date format", "Show month in icon", "Show day of week in icon", "Minimal", "Classic", "Compact",
                                         "Show meeting indicator", "Clock format", "12-hour", "24-hour")
        case .calendar:
            SettingsSearchFilter.matches(searchText: searchText, keywords: "Calendar", "Calendar Display", "First day of week", "Show event dots",
                                         "Show calendar weeks", "Show month boundaries", "Calendar rows", "Highlight days",
                                         "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")
        case .agenda:
            SettingsSearchFilter.matches(searchText: searchText, keywords: "Agenda", "Show agenda", "Agenda height", "Standard height",
                                         "Expanded height", "Show event location", "Show days with no events")
        }
    }
}
