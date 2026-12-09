import SwiftUI

struct CalendarsSettingsSection: View {
    @Bindable var appState: AppState
    let filteredEntries: [CalendarListEntry]
    let searchQuery: String
    @State private var pendingSelections: [String: Bool] = [:]

    private var sectionTitle: String {
        guard !searchQuery.isEmpty else {
            return String(localized: "Visible Calendars", bundle: .equinox, comment: "Settings calendars section title")
        }
        let count = filteredEntries.compactMap(\.calendar).count
        return String(format: String(localized: "%lld calendars found", bundle: .equinox, comment: "Number of calendars matching the search"),
                      locale: EquinoxFormatters.appLocale, arguments: [Int64(count)])
    }

    private var selectionSummary: String {
        let calendars = appState.events.calendarEntries.compactMap(\.calendar)
        let selected = calendars.filter { isSelected($0) }.count
        return String(format: String(localized: "%1$lld of %2$lld selected overall", bundle: .equinox,
                                     comment: "Visibility across all calendars, including those outside the search"), selected, calendars.count)
    }

    var body: some View {
        SettingsSection(sectionTitle, subtitle: selectionSummary) {
            ForEach(Array(filteredEntries.enumerated()), id: \.offset) { index, item in
                switch item {
                case .source(let source):
                    if index > 0 {
                        SettingsDivider().padding(.top, EquinoxDesign.spacingXS)
                    }
                    highlightedTitle(source)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, EquinoxDesign.spacingSM)
                case .calendar(let calendar):
                    calendarRow(calendar)
                }
            }
        }
    }

    private func isSelected(_ calendar: SelectableCalendar) -> Bool {
        pendingSelections[calendar.id] ?? calendar.isSelected
    }

    private func highlightedTitle(_ title: String) -> Text {
        guard !searchQuery.isEmpty else { return Text(verbatim: title) }
        var text = AttributedString(title)
        var start = text.startIndex
        while let match = text[start...].range(of: searchQuery, options: .caseInsensitive, locale: .current), !match.isEmpty {
            text[match].inlinePresentationIntent = .stronglyEmphasized
            start = match.upperBound
        }
        return Text(text)
    }

    private func calendarRow(_ calendar: SelectableCalendar) -> some View {
        Toggle(isOn: Binding(
            get: { isSelected(calendar) },
            set: { selected in
                pendingSelections[calendar.id] = selected
                Task {
                    await appState.updateSelectedCalendar(identifier: calendar.id, selected: selected)
                    if pendingSelections[calendar.id] == selected {
                        pendingSelections.removeValue(forKey: calendar.id)
                    }
                }
            }
        )) {
            HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                CalendarColorDot(color: calendar.swiftUIColor, background: EquinoxDesign.ColorToken.surfaceRaised)
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                    highlightedTitle(calendar.title)
                    if !calendar.allowsContentModifications {
                        Text(String(localized: "Read Only", bundle: .equinox, comment: "Events in this calendar cannot be edited"))
                            .font(.subheadline)
                            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: EquinoxDesign.toolbarButtonSize, alignment: .leading)
            .padding(.vertical, EquinoxDesign.spacingXS)
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
    }
}
