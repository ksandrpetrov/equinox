import SwiftUI

struct AppearanceSettingsTab: View {
    var searchText: String = ""
    @Bindable var prefs: PreferencesStore

    private let clockFormatOptions = [
        (nil as String?, String(localized: "None", bundle: .equinox, comment: "Clock format option")),
        ("h:mm", String(localized: "12-hour", bundle: .equinox, comment: "Clock format")),
        ("HH:mm", String(localized: "24-hour", bundle: .equinox, comment: "Clock format")),
    ]

    var body: some View {
        SettingsDetailScaffold(tab: .appearance, showsNoResults: !hasVisibleSections) {
            if showsPanel { panelSection }
            if showsMenuBar { menuBarSection }
            if showsCalendar { calendarSection }
            if showsAgenda { agendaSection }
        }
    }

    private var panelSection: some View {
        SettingsSection(String(localized: "Panel", bundle: .equinox, comment: "Calendar panel settings")) {
            segments(String(localized: "Theme", bundle: .equinox, comment: "Panel theme"),
                     selection: $prefs.themePreference, options: [
                String(localized: "System", bundle: .equinox, comment: "Appearance option"),
                String(localized: "Light", bundle: .equinox, comment: "Appearance option"),
                String(localized: "Dark", bundle: .equinox, comment: "Appearance option")
            ])
            SettingsDivider()
            segments(String(localized: "Background", bundle: .equinox, comment: "Panel background"),
                     selection: $prefs.backgroundStyle, options: [
                String(localized: "Glass", bundle: .equinox, comment: "Appearance option"),
                String(localized: "Solid", bundle: .equinox, comment: "Appearance option")
            ])
            SettingsDivider()
            segments(String(localized: "Size", bundle: .equinox, comment: "Panel size"),
                     selection: $prefs.sizePreference, options: [
                String(localized: "Small", bundle: .equinox, comment: "Appearance option"),
                String(localized: "Medium", bundle: .equinox, comment: "Appearance option"),
                String(localized: "Large", bundle: .equinox, comment: "Appearance option")
            ])
            SettingsDivider()
            AppearancePreview(prefs: prefs)
                .frame(maxWidth: .infinity)
                .padding(.vertical, SettingsDesign.rowVerticalPadding)
                .help(String(localized: "Panel Preview", bundle: .equinox, comment: "Sample calendar panel"))
        }
    }

    private func segments(_ title: String, selection: Binding<Int>, options: [String]) -> some View {
        SettingsRow(title: title) {
            SettingsSegmentedPicker(label: title, options: options, selection: selection)
                .fixedSize()
        }
    }

    private var menuBarSection: some View {
        SettingsSection(String(localized: "Menu Bar", bundle: .equinox, comment: "Menu bar settings")) {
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
                    .padding(.bottom, SettingsDesign.rowVerticalPadding)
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
                Picker(String(localized: "Clock format", bundle: .equinox, comment: ""), selection: clockFormatBinding) {
                    ForEach(clockFormatOptions.indices, id: \.self) { i in
                        Text(clockFormatOptions[i].1).tag(i)
                    }
                }
                .labelsHidden()
                .frame(width: EquinoxDesign.ControlWidth.settingsPicker, alignment: .trailing)
            }
        }
    }

    private var dateHint: String? {
        guard prefs.isIconHidden, prefs.clockFormat?.isEmpty ?? true else { return nil }
        return String(localized: "The calendar icon still opens Equinox.",
                      bundle: .equinox, comment: "Fallback menu bar item")
    }

    private var calendarSection: some View {
        SettingsSection(String(localized: "Calendar Display", bundle: .equinox, comment: "Settings calendar display section")) {
            SettingsRow(title: String(localized: "First day of week", bundle: .equinox, comment: "Calendar setting")) {
                Picker(String(localized: "First day of week", bundle: .equinox, comment: ""), selection: $prefs.weekStartWeekday) {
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
            SettingsLabeledToggle(
                title: String(localized: "Show event dots", bundle: .equinox, comment: "Appearance setting"),
                isOn: $prefs.showEventDots
            )
            SettingsDivider()
            SettingsLabeledToggle(
                title: String(localized: "Show calendar weeks", bundle: .equinox, comment: "Appearance setting"),
                isOn: $prefs.showWeeks
            )
            SettingsDivider()
            SettingsLabeledToggle(
                title: String(localized: "Show month boundaries", bundle: .equinox, comment: "Appearance setting"),
                isOn: $prefs.showMonthBoundaries
            )
            SettingsDivider()
            SettingsRow(title: String(localized: "Calendar rows", bundle: .equinox, comment: "Number of rows in month grid")) {
                Stepper(value: $prefs.calendarRowCount, in: 6...10) {
                    Text("\(prefs.calendarRowCount)")
                        .monospacedDigit()
                        .frame(width: EquinoxDesign.ControlWidth.trailingLabel, alignment: .trailing)
                }
            }
            SettingsDivider()
            HStack(spacing: EquinoxDesign.spacingMD) {
                Text(String(localized: "Highlight days", bundle: .equinox, comment: "Weekend highlight picker label"))
                Spacer(minLength: 0)
                WeekendHighlightPicker(preferences: prefs)
            }
            .padding(.vertical, SettingsDesign.rowVerticalPadding)
        }
    }

    private var agendaSection: some View {
        SettingsSection(String(localized: "Agenda", bundle: .equinox, comment: "Agenda section label")) {
            SettingsLabeledToggle(
                title: String(localized: "Show agenda", bundle: .equinox, comment: "Agenda visibility setting"),
                isOn: $prefs.showsAgenda
            )
            Group {
                SettingsDivider()
                SettingsLabeledToggle(
                    title: String(localized: "Show event location", bundle: .equinox, comment: "Appearance setting"),
                    isOn: $prefs.showLocation
                )
                SettingsDivider()
                SettingsLabeledToggle(
                    title: String(localized: "Show days with no events", bundle: .equinox, comment: "Appearance setting"),
                    isOn: $prefs.showDaysWithNoEvents
                )
                SettingsDivider()
                SettingsRow(title: String(localized: "Agenda height", bundle: .equinox, comment: "")) {
                    VStack(spacing: EquinoxDesign.spacingMicro) {
                        Slider(value: $prefs.agendaHeightRatio, in: AgendaLayout.defaultHeightRatio...AgendaLayout.maximumHeightRatio)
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
    }

    private var showsPanel: Bool {
        SettingsSearchFilter.matches(searchText: searchText, keywords: "Panel Preview", "Panel", "Preview", "Theme", "Appearance",
                                     "Background", "Size", "Glass", "Solid", "System", "Light", "Dark", "Small", "Medium", "Large")
    }
    private var showsMenuBar: Bool {
        SettingsSearchFilter.matches(searchText: searchText, keywords: "Menu Bar", "Menu Bar Icon", "Show date", "Hide date icon",
                                     "Date format", "Show month in icon", "Show day of week in icon", "Minimal", "Classic", "Compact",
                                     "Show meeting indicator", "Clock format", "12-hour", "24-hour")
    }
    private var showsCalendar: Bool {
        SettingsSearchFilter.matches(searchText: searchText, keywords: "Calendar Display", "First day of week", "Show event dots",
                                     "Show calendar weeks", "Show month boundaries", "Calendar rows", "Highlight days")
    }
    private var showsAgenda: Bool {
        SettingsSearchFilter.matches(searchText: searchText, keywords: "Agenda", "Show agenda", "Agenda height", "Standard height",
                                     "Expanded height", "Show event location", "Show days with no events")
    }
    private var hasVisibleSections: Bool {
        showsPanel || showsMenuBar || showsCalendar || showsAgenda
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
