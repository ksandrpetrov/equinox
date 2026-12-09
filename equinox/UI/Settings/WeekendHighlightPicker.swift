import SwiftUI

struct WeekendHighlightPicker: View {
    @Bindable var preferences: PreferencesStore

    var body: some View {
        let title = String(localized: "Highlight days", bundle: .equinox, comment: "Weekend highlight picker label")
        let shortNames = EquinoxFormatters.weekdaySymbols()
        let fullNames = Calendar.equinoxGregorian(locale: EquinoxFormatters.appLocale).standaloneWeekdaySymbols
        let days = (0..<7).map { weekdayForColumn(startDOW: preferences.weekStartWeekday, col: $0) }
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
            Text(title)
            ViewThatFits(in: .horizontal) {
                weekdayRow(days[...], shortNames: shortNames, fullNames: fullNames)
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
                    weekdayRow(days.prefix(4), shortNames: shortNames, fullNames: fullNames)
                    weekdayRow(days.suffix(3), shortNames: shortNames, fullNames: fullNames)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func weekdayRow(_ days: ArraySlice<Int>, shortNames: [String], fullNames: [String]) -> some View {
        HStack(spacing: EquinoxDesign.spacingMD) {
            ForEach(days, id: \.self) { day in
                let bit = 1 << day
                Toggle(isOn: Binding(
                    get: { preferences.highlightedWeekdays & bit != 0 },
                    set: { isOn in
                        if isOn {
                            preferences.highlightedWeekdays |= bit
                        } else {
                            preferences.highlightedWeekdays &= ~bit
                        }
                    }
                )) {
                    Text(shortNames[day].capitalized(with: EquinoxFormatters.appLocale))
                        .frame(minHeight: EquinoxDesign.toolbarButtonSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(fullNames[day])
                .help(fullNames[day])
            }
        }
        .toggleStyle(.checkbox)
        .fixedSize()
    }
}
