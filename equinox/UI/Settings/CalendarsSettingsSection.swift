import SwiftUI

enum CalendarVisibilityFilter: CaseIterable {
    case all, visible, hidden

    var title: String {
        switch self {
        case .all: String(localized: "All", bundle: .equinox, comment: "Calendar list filter")
        case .visible: String(localized: "Visible", bundle: .equinox, comment: "Calendars shown in the schedule")
        case .hidden: String(localized: "Hidden", bundle: .equinox, comment: "Calendars hidden from the schedule")
        }
    }
}

struct CalendarsSettingsSection: View {
    @Bindable var appState: AppState
    let filteredEntries: [CalendarListEntry]
    let searchQuery: String
    @Binding var visibility: CalendarVisibilityFilter
    @Binding var collapsedSources: Set<SourceID>
    @State private var pendingSelections: [String: Bool] = [:]

    enum SourceID: Hashable {
        case identifier(String)
        case heading(String?)
    }

    private struct SourceGroup: Identifiable {
        let id: SourceID
        let title: String?
        var calendars: [SelectableCalendar]
    }

    private var sourceGroups: [SourceGroup] {
        var groups: [SourceGroup] = []
        var heading: String?
        for entry in filteredEntries {
            switch entry {
            case .source(let title):
                heading = title
            case .calendar(let calendar):
                guard visibility == .all || isSelected(calendar) == (visibility == .visible) else { continue }
                let id: SourceID = calendar.sourceIdentifier.isEmpty ? .heading(heading) : .identifier(calendar.sourceIdentifier)
                if groups.last?.id == id {
                    groups[groups.count - 1].calendars.append(calendar)
                } else {
                    groups.append(SourceGroup(id: id, title: heading, calendars: [calendar]))
                }
            }
        }
        return groups
    }

    private func selectionSummary(visible: Int, total: Int) -> String {
        String(format: String(localized: "Showing %1$lld of %2$lld in the schedule", bundle: .equinox,
                              comment: "Number of calendars shown in the schedule out of the available calendars"), visible, total)
    }

    var body: some View {
        let groups = sourceGroups
        let browsingAccounts = searchQuery.isEmpty && visibility == .all && groups.count > 1
        let heading = searchQuery.isEmpty || groups.isEmpty ? nil : String(
            format: String(localized: "%lld calendars found", bundle: .equinox, comment: "Number of calendars matching the filters"),
            locale: EquinoxFormatters.appLocale, arguments: [Int64(groups.reduce(0) { $0 + $1.calendars.count })])
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingMD) {
            filterHeader

            SettingsSection(heading) {
                if groups.isEmpty {
                    VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
                        SettingsFooter(text: emptyFilterMessage)
                        if !searchQuery.isEmpty {
                            Button(String(localized: "Show All Matches", bundle: .equinox,
                                          comment: "Show matching calendars across both visibility filters")) {
                                visibility = .all
                            }
                        }
                    }
                    .padding(.vertical, SettingsDesign.rowVerticalPadding)
                }
                ForEach(groups) { group in
                    if group.id != groups.first?.id {
                        SettingsDivider().padding(.top, EquinoxDesign.spacingXS)
                    }
                    sourceSection(group, allowsCollapse: browsingAccounts)
                }
            }
        }
        .frame(idealWidth: SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth - 2 * SettingsDesign.detailPadding)
    }

    @ViewBuilder
    private func sourceSection(_ group: SourceGroup, allowsCollapse: Bool) -> some View {
        let rows = ForEach(group.calendars) { calendarRow($0) }
        if let title = group.title, !title.isEmpty {
            let heading = highlightedTitle(title)
                .fixedSize(horizontal: false, vertical: true)
            if allowsCollapse {
                let expanded = Binding(get: { !collapsedSources.contains(group.id) }, set: { isExpanded in
                    if isExpanded { collapsedSources.remove(group.id) } else { collapsedSources.insert(group.id) }
                })
                let selected = group.calendars.filter(isSelected).count
                let total = group.calendars.count
                let summary = selectionSummary(visible: selected, total: total)
                DisclosureGroup(isExpanded: expanded) {
                    VStack(alignment: .leading, spacing: 0) { rows }
                } label: {
                    HStack(spacing: EquinoxDesign.spacingSM) {
                        heading.font(EquinoxDesign.sectionHeaderFont())
                        Spacer(minLength: 0)
                        Text(String(format: String(localized: "%1$lld of %2$lld", bundle: .equinox,
                                                   comment: "Calendars shown in the schedule within this account"), selected, total))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                            .fixedSize()
                    }
                    .frame(maxWidth: .infinity, minHeight: EquinoxDesign.toolbarButtonSize, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { expanded.wrappedValue.toggle() }
                    .help(summary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([title, summary].joined(separator: ", "))
                }
            } else {
                heading
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, EquinoxDesign.spacingSM)
                rows
            }
        } else {
            rows
        }
    }

    private var filterHeader: some View {
        let picker = Picker(String(localized: "Filter calendar list", bundle: .equinox, comment: "Choose which calendars to list in Settings"),
                            selection: $visibility) {
            ForEach(CalendarVisibilityFilter.allCases, id: \.self) { filter in
                Text(filter.title).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        let calendars = appState.events.calendarEntries.compactMap(\.calendar)
        let summary = Text(selectionSummary(visible: calendars.filter(isSelected).count, total: calendars.count))
            .font(.callout.monospacedDigit())
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: EquinoxDesign.spacingMD) {
                picker.fixedSize()
                Spacer(minLength: 0)
                summary.fixedSize()
            }
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
                picker
                summary
            }
        }
    }

    private var emptyFilterMessage: String {
        if !searchQuery.isEmpty {
            return String(format: String(localized: "No matches in “%@”.", bundle: .equinox,
                                         comment: "Search found calendars outside the named list filter"), visibility.title)
        }
        if visibility == .visible {
            return String(localized: "Choose calendars in All to show their events in the schedule.", bundle: .equinox,
                          comment: "No calendars are selected")
        }
        return String(localized: "All calendars are visible in the schedule.", bundle: .equinox,
                      comment: "The hidden calendars list is empty")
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
                highlightedTitle(calendar.title)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                if !calendar.allowsContentModifications {
                    Text(String(localized: "Read Only", bundle: .equinox, comment: "Events in this calendar cannot be edited"))
                        .font(.subheadline)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, minHeight: EquinoxDesign.toolbarButtonSize, alignment: .leading)
            .padding(.vertical, EquinoxDesign.spacingXS)
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
    }
}
