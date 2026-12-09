import SwiftUI

struct CalendarGridView: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics

    @FocusState private var isGridFocused: Bool
    @State private var showsKeyboardFocus = false
    @Namespace private var daySelection

    var body: some View {
        let calendar = appState.displayCalendar
        let selectedDate = appState.events.selectedDate
        let eventAction = appState.panel.newEventAction
        let showsEventDots = appState.preferences.showEventDots && appState.events.calendarAccessStatus.isAuthorized
            && (appState.events.hasSelectedCalendars || !appState.events.hasCompletedInitialEventLoad)
        CalendarGridContent(
            prefs: appState.preferences, metrics: metrics, gridDates: appState.events.visibleGridDates,
            month: appState.events.monthDate, selectedDate: selectedDate, showsEventDots: showsEventDots
        ) { date, inMonth in
            let events = appState.events.knownEvents(for: date)
            // An empty marker row reserves the same baseline as a day with events.
            let dots: [Color]? = showsEventDots
                ? DayEvent.makeSwiftUIDotColors(for: events ?? []) ?? []
                : nil
            return DayCellView(
                date: date,
                isToday: date.isSameCalendarDay(as: appState.events.todayDate),
                isSelected: date.isSameCalendarDay(as: selectedDate),
                isKeyboardFocused: isGridFocused && showsKeyboardFocus && date.isSameCalendarDay(as: selectedDate),
                selectionNamespace: daySelection,
                isInCurrentMonth: inMonth,
                showMonthBoundaries: appState.preferences.showMonthBoundaries,
                eventAction: eventAction,
                eventCount: events?.count,
                dotColors: dots,
                metrics: metrics,
                calendar: calendar,
                onSelect: {
                    appState.selectDate(date)
                    isGridFocused = true
                    showsKeyboardFocus = EquinoxAccessibility.showsKeyboardFocusOnEntry
                },
                onDoubleClick: { appState.presentNewEvent(on: date) }
            )
        }
        .focusable()
        .focused($isGridFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
            showsKeyboardFocus = true
            return handleKeyPress(press)
        }
        .onChange(of: isGridFocused) { _, focused in
            showsKeyboardFocus = focused && EquinoxAccessibility.showsKeyboardFocusOnEntry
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
            eventAction == .create
                ? String(localized: "Use arrow keys to move between days. Hold Option for months and Shift-Option for years. Press Return to create an event.",
                         bundle: .equinox, comment: "Calendar grid keyboard hint")
                : String(localized: "Use arrow keys to move between days. Hold Option for months and Shift-Option for years. Press Return to resume the draft.",
                         bundle: .equinox, comment: "Calendar grid keyboard hint with a collapsed draft")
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
}

/// The settings sample uses the same columns and day geometry without taking keyboard focus.
struct CalendarGridContent<Day: View>: View {
    let prefs: PreferencesStore
    let metrics: SizeMetrics
    let gridDates: [CalendarDate]
    let month: CalendarDate
    let selectedDate: CalendarDate
    let showsEventDots: Bool
    let dayCell: (CalendarDate, Bool) -> Day

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    private var dowSymbols: [String] {
        let base = EquinoxFormatters.weekdaySymbols()
        return (0..<7).map { col in
            base[weekdayForColumn(startDOW: prefs.weekStartWeekday, col: col)]
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            weekdayHeaderRow
                .padding(.vertical, EquinoxDesign.spacingXS)
                .opacity(isEnabled ? 1 : EquinoxDesign.StateOpacity.disabled)

            gridBody
                .animation(
                    EquinoxDesign.animation(EquinoxDesign.expandAnimation, reduceMotion: reduceMotion),
                    value: selectedDate.julian
                )
                .transaction(value: month.julian) { transaction in
                    transaction.disablesAnimations = true
                }
        }
        .background { highlightedColumns }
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
        .padding([.horizontal, .bottom], EquinoxDesign.spacingXS)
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
        VStack(spacing: EquinoxDesign.spacingXS) {
            ForEach(0..<(gridDates.count / 7), id: \.self) { row in
                HStack(spacing: 0) {
                    if prefs.showWeeks {
                        weekNumberCell(row: row)
                            .opacity(isEnabled ? 1 : EquinoxDesign.StateOpacity.disabled)
                    }
                    ForEach(0..<7, id: \.self) { col in
                        let index = row * 7 + col
                        let date = gridDates[index]
                        let inMonth = date.monthIndex == month.monthIndex && date.year == month.year
                        dayCell(date, inMonth)
                            .background {
                                if prefs.showMonthBoundaries {
                                    monthBoundary(at: index, row: row, column: col)
                                }
                            }
                    }
                }
            }
        }
    }

    // Both sides contribute half the divider, including when a ten-week grid spans three months.
    private func monthBoundary(at index: Int, row: Int, column: Int) -> some View {
        let date = gridDates[index]
        let flags = monthGridBoundaryFlags(
            for: date, monthIndex: date.monthIndex, col: column, row: row,
            gridDates: gridDates, showMonthBoundaries: prefs.showMonthBoundaries
        )
        let line = Rectangle().fill(contrast == .increased
            ? EquinoxDesign.ColorToken.textSecondary : EquinoxDesign.ColorToken.monthBoundary)
        let width = EquinoxDesign.monthBoundaryWidth
        let halfGap = EquinoxDesign.spacingXS / 2
        return ZStack {
            if flags.start && column > 0 {
                line.frame(width: width).frame(maxWidth: .infinity, alignment: .leading)
            }
            if flags.end && column < 6 {
                line.frame(width: width).frame(maxWidth: .infinity, alignment: .trailing)
            }
            if index >= 7 && gridDates[index - 7].monthIndex != date.monthIndex {
                line.frame(height: width).frame(maxHeight: .infinity, alignment: .top)
            }
            if index + 7 < gridDates.count && gridDates[index + 7].monthIndex != date.monthIndex {
                line.frame(height: width).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .opacity(contrast == .increased ? 1 : EquinoxDesign.StateOpacity.monthBoundary)
        .padding(.top, row == 0 ? 0 : -halfGap)
        .padding(.bottom, index + 7 < gridDates.count ? -halfGap : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var weekNumberHeader: some View {
        Text("#")
            .font(EquinoxDesign.weekdayHeaderFont(size: metrics.fontSize))
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .frame(width: metrics.weekColumnWidth)
            .accessibilityLabel(String(localized: "Week number", bundle: .equinox, comment: "Calendar week column header"))
    }

    private func weekNumberCell(row: Int) -> some View {
        let mondayColumn = columnForWeekday(startDOW: prefs.weekStartWeekday, dow: 1)
        let weekDate = gridDates[row * 7 + mondayColumn]
        let weekNumber = CalendarDate.weekOfYear(
            year: weekDate.year,
            monthIndex: weekDate.monthIndex,
            day: weekDate.day
        )
        let rowDates = gridDates[(row * 7)..<(row * 7 + 7)]
        let isSelectedWeek = rowDates.contains(selectedDate)

        return Text("\(weekNumber)")
            .font(EquinoxDesign.weekNumberFont(size: metrics.fontSize))
            .bold(isSelectedWeek)
            .foregroundStyle(isSelectedWeek ? EquinoxDesign.ColorToken.textPrimary : EquinoxDesign.ColorToken.textSecondary)
            .contentTransition(.numericText())
            .frame(width: metrics.weekColumnWidth)
            .padding(.bottom, showsEventDots ? EquinoxDesign.eventMarkerRowHeight : 0)
            .frame(height: metrics.cellSize)
            .accessibilityLabel(
                String(
                    format: String(localized: "Week %lld", bundle: .equinox, comment: "Calendar week number"),
                    Int64(weekNumber)
                )
            )
    }
}
