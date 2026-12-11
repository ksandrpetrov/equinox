import SwiftUI

struct CalendarGridView: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics

    @FocusState private var isGridFocused: Bool
    @State private var showsKeyboardFocus = false
    @State private var selectionTrigger = false
    @State private var firstClick: (cell: Int, date: CalendarDate)?
    @Namespace private var daySelection

    private var isRepeatedMouseClick: Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.clickCount > 1
    }

    var body: some View {
        let calendar = appState.displayCalendar
        let selectedDate = appState.events.selectedDate
        let eventAction = appState.panel.newEventAction
        let calendarTitles = EquinoxFormatters.calendarTitlesWithSource(in: appState.events.calendarEntries)
        let showsEventDots = appState.showsCalendarEventDots
        CalendarGridContent(
            prefs: appState.preferences, metrics: metrics, gridDates: appState.events.visibleGridDates,
            month: appState.events.monthDate, selectedDate: selectedDate, showsEventDots: showsEventDots
        ) { cell, date, inMonth in
            let knownEvents = appState.events.knownEvents(for: date)
            let events = knownEvents ?? []
            let isToday = date.isSameCalendarDay(as: appState.events.todayDate)
            let today = isToday ? TodaySchedule(events: events, now: appState.events.currentTime, calendar: calendar) : nil
            let previewIndex = today?.indices.first ?? events.indices.first
            // An empty marker row reserves the same baseline as a day with events.
            let dots: [Color]? = showsEventDots
                ? DayEvent.makeSwiftUIDotColors(for: events) ?? []
                : nil
            return DayCellView(
                date: date,
                isToday: isToday,
                isSelected: date.isSameCalendarDay(as: selectedDate),
                isKeyboardFocused: isGridFocused && showsKeyboardFocus && date.isSameCalendarDay(as: selectedDate),
                selectionNamespace: daySelection,
                isInCurrentMonth: inMonth,
                showMonthBoundaries: appState.preferences.showMonthBoundaries,
                eventAction: eventAction,
                eventCount: knownEvents?.count,
                eventSummary: previewIndex.map { EquinoxFormatters.dayEventSummary(events[$0], calendar: calendar) },
                eventTiming: previewIndex.flatMap { today?.subtitles[$0] },
                dotColors: dots,
                metrics: metrics,
                calendar: calendar,
                onSelect: {
                    guard !isRepeatedMouseClick || firstClick?.cell != cell else { return }
                    selectionTrigger.toggle()
                    appState.selectDate(date)
                    isGridFocused = true
                    showsKeyboardFocus = EquinoxAccessibility.showsKeyboardFocusOnEntry
                },
                onOpenEvent: appState.presentNewEvent(on:)
            )
            // A month change can replace the date at this position between presses.
            // AppKit can also count two nearby presses on different cells as a double click.
            .simultaneousGesture(TapGesture().onEnded {
                if !isRepeatedMouseClick {
                    firstClick = (cell, date)
                } else if firstClick?.cell != cell {
                    firstClick = nil
                }
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                if let firstClick, firstClick.cell == cell, firstClick.date.isValid {
                    appState.presentNewEvent(on: firstClick.date)
                }
            })
            .contextMenu {
                if date.isValid {
                    if !events.isEmpty {
                        Section {
                            CalendarDayEventItems(events: events, calendar: calendar, calendarTitles: calendarTitles, today: today) { event in
                                appState.presentEventDetails(event, selectingDay: true)
                            }
                        } header: {
                            Text(verbatim: EquinoxFormatters.fullDate(date, locale: calendar.locale ?? .autoupdatingCurrent))
                        }
                    }
                    Button { appState.presentNewEvent(on: date) } label: {
                        Label(eventAction.title, systemImage: eventAction.symbol)
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selectionTrigger)
        .focusable()
        .focused($isGridFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
            let result = handleKeyPress(press)
            if result == .handled { showsKeyboardFocus = true }
            return result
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
        let modifiers = press.shortcutModifiers
        if modifiers == .option || modifiers == [.shift, .option] {
            let monthStep = modifiers.contains(.shift) ? 12 : 1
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
                return .ignored
            }
        }
        guard modifiers.isEmpty else { return .ignored }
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

/// Day slots arrive in calendar order. Use their positions because two calendars can share an occurrence ID.
struct TodaySchedule {
    let indices: [Int]
    let subtitles: [Int: String]

    init?(events: [DayEvent], now: Date, calendar: Calendar) {
        var indices: [Int] = []
        var subtitles: [Int: String] = [:]
        var hasUpcoming = false
        for (index, event) in events.enumerated() {
            switch AgendaFocus.temporalState(for: event, now: now) {
            case .ongoing:
                subtitles[index] = EquinoxFormatters.timeRemaining(until: event.endDate, from: now, calendar: calendar)
            case .upcoming:
                if !hasUpcoming {
                    subtitles[index] = EquinoxFormatters.relativeTime(until: event.slotStartDate, from: now, calendar: calendar)
                    hasUpcoming = true
                }
            case .past, .notApplicable:
                continue
            }
            indices.append(index)
        }
        guard !indices.isEmpty else { return nil }
        self.indices = indices
        self.subtitles = subtitles
    }
}

private struct CalendarDayEventItems: View {
    let events: [DayEvent]
    let calendar: Calendar
    let calendarTitles: [String: String]
    let today: TodaySchedule?
    let open: (DayEvent) -> Void

    var body: some View {
        let summaries = events.map { EquinoxFormatters.dayEventSummary($0, calendar: calendar) }
        let counts = summaries.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        let labels = zip(events, summaries).map { event, summary in
            let source = calendarTitles[event.calendarIdentifier] ?? event.calendarTitle
            return counts[summary, default: 0] > 1 && !source.isEmpty ? "\(summary) · \(source)" : summary
        }
        // Keep a short day chronological. On a busy day, give the first level to meetings still in reach.
        let visible = if events.count > 6, let today {
            Array(today.indices.prefix(5))
        } else {
            Array(events.indices.prefix(events.count > 6 ? 5 : events.count))
        }
        items(at: visible, labels: labels)
        if visible.count < events.count {
            let shown = Set(visible)
            let remaining = events.indices.filter { !shown.contains($0) }
            let more = today == nil ? String(localized: "More Events", bundle: .equinox, comment: "Remaining events on this day")
                : String(format: String(localized: "Other events (%lld)", bundle: .equinox, comment: "Events outside today's quick list"),
                         Int64(remaining.count))
            Menu(more) {
                items(at: remaining, labels: labels)
            }
        }
    }

    private func items(at indices: [Int], labels: [String]) -> some View {
        ForEach(indices, id: \.self) { index in
            let event = events[index]
            Button { open(event) } label: {
                Text(verbatim: labels[index])
                if let subtitle = today?.subtitles[index] { Text(verbatim: subtitle) }
            }
        }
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
    let dayCell: (Int, CalendarDate, Bool) -> Day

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
                        dayCell(index, date, inMonth)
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
