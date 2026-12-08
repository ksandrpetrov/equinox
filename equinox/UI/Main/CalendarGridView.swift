import SwiftUI

struct CalendarGridView: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isGridFocused: Bool
    @Namespace private var daySelection

    private var prefs: PreferencesStore { appState.preferences }
    private var numRows: Int { prefs.calendarRowCount }

    private var gridDates: [CalendarDate] {
        appState.events.visibleGridDates
    }

    private var dowSymbols: [String] {
        let base = EquinoxFormatters.weekdaySymbols()
        return (0..<7).map { col in
            base[weekdayForColumn(startDOW: prefs.weekStartWeekday, col: col)]
        }
    }

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingXS) {
            weekdayHeaderRow
                .opacity(isEnabled ? 1 : EquinoxDesign.StateOpacity.disabled)

            gridBody
                .background { highlightedColumns }
                .animation(
                    EquinoxDesign.animation(EquinoxDesign.expandAnimation, reduceMotion: reduceMotion),
                    value: appState.events.selectedDate.julian
                )
                .transaction(value: appState.events.monthDate.julian) { transaction in
                    transaction.disablesAnimations = true
                }
        }
        .overlay(alignment: .leading) {
            if prefs.showWeeks {
                Rectangle()
                    .fill(EquinoxDesign.ColorToken.separator)
                    .frame(width: EquinoxDesign.hairlineWidth)
                    .frame(width: metrics.weekColumnWidth, alignment: .trailing)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .padding(EquinoxDesign.spacingXS)
        .focusable()
        .focused($isGridFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
            handleKeyPress(press)
        }
        .onAppear {
            appState.events.refreshVisibleGridRange()
            isGridFocused = true
        }
        .onChange(of: appState.panel.isModalSheetPresented) { _, isPresented in
            isGridFocused = !isPresented
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Calendar grid", bundle: .equinox, comment: ""))
        .accessibilityHint(
            String(
                localized: "Use arrow keys to move between days. Hold Option for months and Shift-Option for years. Press Return to create an event.",
                bundle: .equinox, comment: "Calendar grid keyboard hint"
            )
        )
    }

    private var weekdayHeaderRow: some View {
        HStack(spacing: 0) {
            if prefs.showWeeks {
                weekNumberHeader
            }
            ForEach(Array(dowSymbols.enumerated()), id: \.offset) { index, symbol in
                Text(symbol.uppercased())
                    .font(EquinoxDesign.weekdayHeaderFont(size: metrics.fontSize))
                    .foregroundStyle(isHighlighted(index) ? EquinoxDesign.ColorToken.textPrimary : EquinoxDesign.ColorToken.textSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func isHighlighted(_ column: Int) -> Bool {
        prefs.isWeekdayHighlighted(column, weekStartWeekday: prefs.weekStartWeekday)
    }

    private var highlightedColumns: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { column in
                let leading = column == 0 || !isHighlighted(column - 1) ? metrics.cellRadius : 0
                let trailing = column == 6 || !isHighlighted(column + 1) ? metrics.cellRadius : 0
                UnevenRoundedRectangle(
                    topLeadingRadius: leading, bottomLeadingRadius: leading,
                    bottomTrailingRadius: trailing, topTrailingRadius: trailing
                )
                .fill(isHighlighted(column) ? EquinoxDesign.ColorToken.weekendTint : .clear)
            }
        }
        .padding(.leading, prefs.showWeeks ? metrics.weekColumnWidth : 0)
        .opacity(EquinoxDesign.StateOpacity.weekendHighlight)
        .accessibilityHidden(true)
    }

    private var gridBody: some View {
        let gridDates = gridDates
        let calendar = appState.displayCalendar
        return VStack(spacing: EquinoxDesign.spacingXS) {
            ForEach(0..<numRows, id: \.self) { row in
                HStack(spacing: 0) {
                    if prefs.showWeeks {
                        weekNumberCell(row: row, gridDates: gridDates)
                            .opacity(isEnabled ? 1 : EquinoxDesign.StateOpacity.disabled)
                    }
                    ForEach(0..<7, id: \.self) { col in
                        let index = row * 7 + col
                        let date = gridDates[index]
                        let events = appState.events.events(for: date)
                        // An empty row reserves the same baseline as a day with events.
                        let dots: [Color]? = prefs.showEventDots
                            ? DayEvent.makeSwiftUIDotColors(for: events) ?? []
                            : nil
                        let (boundaryStart, boundaryEnd) = monthBoundaryFlags(for: date, col: col, row: row, gridDates: gridDates)
                        DayCellView(
                            date: date,
                            isToday: date.isSameCalendarDay(as: appState.events.todayDate),
                            isSelected: date.isSameCalendarDay(as: appState.events.selectedDate),
                            isKeyboardFocused: isGridFocused
                                && date.isSameCalendarDay(as: appState.events.selectedDate),
                            selectionNamespace: daySelection,
                            isInCurrentMonth: date.monthIndex == appState.events.monthDate.monthIndex
                                && date.year == appState.events.monthDate.year,
                            isMonthBoundaryStart: boundaryStart && !(prefs.showWeeks && col == 0),
                            isMonthBoundaryEnd: boundaryEnd,
                            eventCount: events.count,
                            dotColors: dots,
                            metrics: metrics,
                            calendar: calendar,
                            onSelect: {
                                appState.selectDate(date)
                                isGridFocused = true
                            },
                            onDoubleClick: {
                                appState.presentNewEvent(on: date)
                            }
                        )
                    }
                }
            }
        }
    }

    private var weekNumberHeader: some View {
        Text("#")
            .font(EquinoxDesign.weekdayHeaderFont(size: metrics.fontSize))
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .frame(width: metrics.weekColumnWidth)
            .accessibilityLabel(String(localized: "Week number", bundle: .equinox, comment: "Calendar week column header"))
    }

    private func weekNumberCell(row: Int, gridDates: [CalendarDate]) -> some View {
        let mondayColumn = columnForWeekday(startDOW: prefs.weekStartWeekday, dow: 1)
        let weekDate = gridDates[row * 7 + mondayColumn]
        let weekNumber = CalendarDate.weekOfYear(
            year: weekDate.year,
            monthIndex: weekDate.monthIndex,
            day: weekDate.day
        )
        let rowDates = gridDates[(row * 7)..<(row * 7 + 7)]
        let isSelectedWeek = rowDates.contains(appState.events.selectedDate)

        return Text("\(weekNumber)")
            .font(EquinoxDesign.weekNumberFont(size: metrics.fontSize))
            .foregroundStyle(
                isSelectedWeek
                    ? EquinoxDesign.ColorToken.actionText
                    : EquinoxDesign.ColorToken.textSecondary
            )
            .contentTransition(.numericText())
            .padding(.bottom, prefs.showEventDots ? metrics.dayMarkerInset : 0)
            .frame(width: metrics.weekColumnWidth, height: metrics.cellSize)
            .background {
                if isSelectedWeek {
                    RoundedRectangle(cornerRadius: EquinoxDesign.chipRadius, style: .continuous)
                        .fill(EquinoxDesign.ColorToken.accentSoft)
                        .padding(EquinoxDesign.spacingMicro)
                }
            }
            .accessibilityLabel(
                String(
                    format: String(localized: "Week %lld", bundle: .equinox, comment: "Calendar week number"),
                    Int64(weekNumber)
                )
            )
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        let current = appState.events.selectedDate
        if press.modifiers.contains(.option) {
            let monthStep = press.modifiers.contains(.shift) ? 12 : 1
            switch press.key {
            case .leftArrow:
                appState.selectDate(
                    current.addingMonthsPreservingDay(-monthStep)
                )
                return .handled
            case .rightArrow:
                appState.selectDate(
                    current.addingMonthsPreservingDay(monthStep)
                )
                return .handled
            default:
                break
            }
        }
        let next: CalendarDate?
        switch press.key {
        case .leftArrow:
            next = current.addingDays(-1)
        case .rightArrow:
            next = current.addingDays(1)
        case .upArrow:
            next = current.addingDays(-7)
        case .downArrow:
            next = current.addingDays(7)
        case .return:
            appState.presentNewEvent(on: current)
            return .handled
        default:
            return .ignored
        }
        if let next, next.isValid {
            appState.selectDate(next)
            return .handled
        }
        return .ignored
    }

    private func monthBoundaryFlags(for date: CalendarDate, col: Int, row: Int, gridDates: [CalendarDate]) -> (Bool, Bool) {
        let flags = monthGridBoundaryFlags(
            for: date,
            monthIndex: appState.events.monthDate.monthIndex,
            col: col,
            row: row,
            gridDates: gridDates,
            showMonthBoundaries: prefs.showMonthBoundaries
        )
        return (flags.start, flags.end)
    }
}
