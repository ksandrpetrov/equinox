import SwiftUI

struct WeekendHighlightPicker: View {
    @Bindable var preferences: PreferencesStore

    private var dowLabels: [String] {
        EquinoxFormatters.formatter(key: "weekday.short.symbols") { _ in }.shortWeekdaySymbols
    }

    var body: some View {
        let dowLabels = dowLabels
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
                    Text(String(dowLabels[dow].prefix(2)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isOn ? EquinoxDesign.onAccentForeground : Color.primary)
                        .frame(width: EquinoxDesign.ControlWidth.weekdayCell, height: EquinoxDesign.ControlWidth.weekdayCellHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PanelButtonStyle(isProminent: isOn))
                .background(EquinoxDesign.ColorToken.interactionSubtle, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
                .accessibilityLabel(dowLabels[dow])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.vertical, EquinoxDesign.spacingSM)
    }
}
