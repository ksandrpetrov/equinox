import SwiftUI

struct WeekendHighlightPicker: View {
    @Bindable var preferences: PreferencesStore

    var body: some View {
        let dowLabels = EquinoxFormatters.weekdaySymbols()
        let fullNames = Calendar.equinoxGregorian(locale: EquinoxFormatters.appLocale).standaloneWeekdaySymbols
        return HStack(spacing: EquinoxDesign.spacingSM - 2) {
            ForEach(0..<7, id: \.self) { col in
                let dow = weekdayForColumn(startDOW: preferences.weekStartWeekday, col: col)
                let isOn = (preferences.highlightedWeekdays & (1 << dow)) != 0
                Button {
                    if isOn {
                        preferences.highlightedWeekdays = preferences.highlightedWeekdays & ~(1 << dow)
                    } else {
                        preferences.highlightedWeekdays = preferences.highlightedWeekdays | (1 << dow)
                    }
                } label: {
                    Text(dowLabels[dow].uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isOn ? EquinoxDesign.onAccentForeground : Color.primary)
                        .frame(width: EquinoxDesign.ControlWidth.weekdayCell, height: EquinoxDesign.ControlWidth.weekdayCellHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PanelButtonStyle(isProminent: isOn))
                .background(EquinoxDesign.ColorToken.interactionSubtle, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
                .help(fullNames[dow])
                .accessibilityLabel(fullNames[dow])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
