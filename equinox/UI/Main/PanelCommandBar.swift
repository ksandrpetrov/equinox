import SwiftUI

struct PanelCommandBar: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics
    @Binding var showsDateNavigator: Bool

    private var showsMonthProgress: Bool {
        guard appState.events.calendarAccessStatus.isAuthorized,
              appState.events.shouldShowLoadingIndicator else { return false }
        guard appState.preferences.showsAgenda, appState.layout.panelAgendaMaxHeight > 0,
              !appState.events.hasCompletedInitialEventLoad else { return true }
        return AgendaContentState.resolve(for: appState, hasVisibleEvents: false) != .loading
    }

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingSM) {
            HStack(spacing: EquinoxDesign.spacingXS) {
                HStack(spacing: EquinoxDesign.spacingMicro) {
                    monthMenu
                        .accessibilityAddTraits(.isHeader)
                    yearMenu
                        .fixedSize()
                }
                .padding(.trailing, EquinoxDesign.spacingLG)
                .overlay(alignment: .trailing) {
                    if showsMonthProgress {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(String(localized: "Loading events", bundle: .equinox, comment: ""))
                    }
                }
                .layoutPriority(1)

                if appState.isPinned {
                    dragHandle
                } else {
                    Spacer(minLength: EquinoxDesign.spacingSM)
                }

                PanelIconButton(
                    symbol: appState.isPinned ? "pin.fill" : "pin",
                    help: appState.isPinned
                        ? String(localized: "Unpin Equinox   P", bundle: .equinox, comment: "Pin button help when pinned")
                        : String(localized: "Pin Equinox   P", bundle: .equinox, comment: ""),
                    accessibilityLabel: appState.isPinned
                        ? String(localized: "Unpin Equinox", bundle: .equinox, comment: "")
                        : String(localized: "Pin Equinox", bundle: .equinox, comment: ""),
                    isSelected: appState.isPinned,
                    buttonSize: metrics.toolbarButtonSize
                ) {
                    appState.togglePinnedState()
                }
                .sensoryFeedback(.selection, trigger: appState.isPinned)
                .keyboardShortcut("p", modifiers: [])

                PanelIconMenuButton(
                    symbol: "ellipsis",
                    help: String(localized: "More actions", bundle: .equinox, comment: ""),
                    accessibilityLabel: String(localized: "More actions", bundle: .equinox, comment: ""),
                    buttonSize: metrics.toolbarButtonSize
                ) {
                    Button(String(localized: "Go to Today", bundle: .equinox, comment: "")) {
                        appState.goToToday()
                    }
                    .keyboardShortcut("t", modifiers: [])
                    goToDateCommand
                    Divider()
                    agendaOptions
                    Button(String(localized: "Choose Calendars…", bundle: .equinox, comment: "Open Equinox calendar visibility settings")) {
                        SettingsActivationHandler.openSettings(appState: appState, initialTab: .calendars)
                    }
                    Divider()
                    Button(String(localized: "Keyboard Shortcuts…", bundle: .equinox, comment: "Open the keyboard shortcut reference and recorder")) {
                        SettingsActivationHandler.openSettings(appState: appState, initialTab: .shortcuts)
                    }
                    Button(String(localized: "Settings…", bundle: .equinox, comment: "Open the settings window")) {
                        SettingsActivationHandler.openSettings(appState: appState)
                    }
                    .keyboardShortcut(",", modifiers: .command)
                    Divider()
                    Button(String(localized: "Quit Equinox", bundle: .equinox, comment: "")) {
                        NSApp.terminate(nil)
                    }
                    .keyboardShortcut("q", modifiers: .command)
                }
            }

            HStack(spacing: EquinoxDesign.spacingSM) {
                monthNavigation
                dateNavigatorButton
                Spacer(minLength: 0)
                newEventButton
            }
        }
        .frame(height: metrics.commandBarHeight)
    }

    private var dragHandle: some View {
        // The entire gap remains draggable. Keep its grip anchored beside the pin as the month changes.
        PanelDragHandle()
            .frame(minWidth: metrics.toolbarButtonSize, maxWidth: .infinity, minHeight: metrics.toolbarButtonSize)
            .overlay(alignment: .trailing) {
                VStack(spacing: EquinoxDesign.spacingMicro) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: EquinoxDesign.spacingMicro) {
                            ForEach(0..<5, id: \.self) { _ in
                                Circle().frame(width: EquinoxDesign.spacingMicro, height: EquinoxDesign.spacingMicro)
                            }
                        }
                    }
                }
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .padding(.trailing, EquinoxDesign.spacingSM)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .help(String(localized: "Drag to move the pinned panel", bundle: .equinox, comment: "Pinned calendar drag handle"))
    }

    private var monthNavigation: some View {
        let day = appState.events.selectedDate
        let previous = String(localized: "Previous month", bundle: .equinox, comment: "")
        let next = String(localized: "Next month", bundle: .equinox, comment: "")
        return HStack(spacing: 0) {
            PanelIconButton(
                symbol: "chevron.left",
                help: navigationHelp(previous, destination: appState.events.canGoToPreviousMonth ? day.addingMonthsPreservingDay(-1) : nil),
                accessibilityLabel: previous,
                buttonSize: metrics.toolbarButtonSize
            ) {
                appState.goToPreviousMonth()
            }
            .disabled(!appState.events.canGoToPreviousMonth)

            Button {
                appState.goToToday()
            } label: {
                Text(String(localized: "Today", bundle: .equinox, comment: "Return to today's date"))
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, EquinoxDesign.spacingXS)
                    .frame(minHeight: metrics.toolbarButtonSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PanelButtonStyle())
            .keyboardShortcut("t", modifiers: [])
            .help(navigationHelp(String(localized: "Go to Today   T", bundle: .equinox, comment: ""), destination: appState.events.todayDate))

            PanelIconButton(
                symbol: "chevron.right",
                help: navigationHelp(next, destination: appState.events.canGoToNextMonth ? day.addingMonthsPreservingDay(1) : nil),
                accessibilityLabel: next,
                buttonSize: metrics.toolbarButtonSize
            ) {
                appState.goToNextMonth()
            }
            .disabled(!appState.events.canGoToNextMonth)
        }
        .fixedSize()
        .background(EquinoxDesign.ColorToken.interactionRest, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
    }

    private func navigationHelp(_ title: String, destination: CalendarDate?) -> String {
        guard let destination else { return title }
        let date = EquinoxFormatters.fullDate(destination, locale: appState.displayCalendar.locale ?? EquinoxFormatters.appLocale)
        return "\(title)\n\(date)"
    }

    private var dateNavigatorButton: some View {
        let title = String(localized: "Go to Date", bundle: .equinox, comment: "Calendar date navigator title")
        return PanelIconButton(symbol: "calendar", help: "\(title)   ⇧⌘T", accessibilityLabel: title,
                               isSelected: showsDateNavigator, buttonSize: metrics.toolbarButtonSize) {
            showsDateNavigator.toggle()
        }
        .popover(isPresented: $showsDateNavigator, arrowEdge: .bottom) {
            PanelDateNavigator(appState: appState, metrics: metrics) { day in
                showsDateNavigator = false
                appState.selectDate(day)
            }
        }
    }

    private var newEventButton: some View {
        Button {
            appState.presentNewEvent(on: appState.events.selectedDate)
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(appState.panel.newEventAction.title, systemImage: appState.panel.newEventAction.symbol)
                Text(appState.panel.newEventAction.title)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(EquinoxDesign.ColorToken.actionText)
            .lineLimit(1)
            .padding(.horizontal, EquinoxDesign.spacingMD)
            .frame(minHeight: metrics.toolbarButtonSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelButtonStyle())
        .background(EquinoxDesign.ColorToken.actionTint, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
        .keyboardShortcut("n", modifiers: .command)
        .help(appState.panel.newEventAction == .create
            ? String(localized: "New Event   ⌘N", bundle: .equinox, comment: "")
            : String(localized: "Resume draft   ⌘N", bundle: .equinox, comment: "Resume the collapsed event form"))
    }

    private var monthMenu: some View {
        let calendar = appState.displayCalendar
        let names = calendar.standaloneMonthSymbols.map { $0.capitalized(with: calendar.locale) }
        let month = appState.events.monthDate.monthIndex
        return dateMenu(
            String(localized: "Choose month", bundle: .equinox, comment: "Month navigator help"),
            selection: Binding(get: { appState.events.monthDate.monthIndex }, set: { month in
                navigateByMonths(month - appState.events.selectedDate.monthIndex)
            }),
            choices: names.indices, title: { names[$0] }
        ) {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: names[month])
                Text(verbatim: calendar.shortStandaloneMonthSymbols[month].capitalized(with: calendar.locale))
            }
            .font(EquinoxDesign.calendarTitleFont(size: metrics.calendarTitleFontSize))
        }
    }

    private var yearMenu: some View {
        let year = appState.events.monthDate.year
        let count = 9
        let first = min(max(year - count / 2, CalendarDate.minYear), CalendarDate.maxYear - count + 1)
        let format = IntegerFormatStyle<Int>.number.grouping(.never).locale(appState.displayCalendar.locale ?? EquinoxFormatters.appLocale)
        return dateMenu(
            String(localized: "Choose year", bundle: .equinox, comment: "Calendar year navigator help"),
            selection: Binding(get: { appState.events.monthDate.year }, set: { year in
                navigateByMonths((year - appState.events.selectedDate.year) * 12)
            }),
            choices: first..<(first + count), title: { $0.formatted(format) },
            additionalItems: {
                Divider()
                goToDateCommand
            }
        ) {
            Text(year, format: format)
                .font(EquinoxDesign.calendarYearFont(size: metrics.calendarTitleFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        }
    }

    private var goToDateCommand: some View {
        Button(String(localized: "Go to Date…", bundle: .equinox, comment: "Open the calendar date navigator")) {
            showsDateNavigator = true
        }
        .keyboardShortcut("t", modifiers: [.shift, .command])
    }

    private func dateMenu(_ help: String, selection: Binding<Int>, choices: Range<Int>, title: @escaping (Int) -> String,
                          @ViewBuilder additionalItems: () -> some View = { EmptyView() },
                          @ViewBuilder label: () -> some View) -> some View {
        let selectedTitle = title(selection.wrappedValue)
        return Menu {
            Picker(help, selection: selection) {
                ForEach(choices, id: \.self) { value in
                    Text(verbatim: title(value)).tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.inline)
            additionalItems()
        } label: {
            HStack(spacing: EquinoxDesign.spacingXS) {
                label()
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .lineLimit(1)
            .padding(.horizontal, EquinoxDesign.spacingXS)
            .frame(minHeight: metrics.toolbarButtonSize)
            .contentShape(Rectangle())
            .accessibilityRepresentation { Text(verbatim: selectedTitle) }
        }
        .menuIndicator(.hidden)
        .buttonStyle(PanelButtonStyle())
        .help(help)
        .accessibilityLabel(Text(verbatim: selectedTitle))
        .accessibilityHint(Text(verbatim: help))
    }

    private func navigateByMonths(_ delta: Int) {
        let target = appState.events.selectedDate.addingMonthsPreservingDay(delta)
        appState.selectDate(target)
    }

    @ViewBuilder
    private var agendaOptions: some View {
        @Bindable var prefs = appState.preferences
        Toggle(String(localized: "Show agenda", bundle: .equinox, comment: "Agenda visibility setting"), isOn: $prefs.showsAgenda)
        if prefs.showsAgenda, appState.layout.panelAgendaMaxHeight > 0,
           AgendaContentState.resolve(for: appState, hasVisibleEvents: false) != .hidden {
            Menu(String(localized: "Agenda height", bundle: .equinox, comment: "Agenda height presets")) {
                agendaHeightOption(String(localized: "Standard height", bundle: .equinox, comment: "Standard agenda height"),
                                   ratio: AgendaLayout.defaultHeightRatio)
                agendaHeightOption(String(localized: "Expanded height", bundle: .equinox, comment: "Expanded agenda height"),
                                   ratio: AgendaLayout.maximumHeightRatio)
            }
        }
    }

    private func agendaHeightOption(_ title: String, ratio: Double) -> some View {
        // A custom slider value can fall between the two menu presets.
        Toggle(title, isOn: Binding(
            get: { abs(appState.preferences.agendaHeightRatio - ratio) < 0.001 },
            set: { _ in appState.preferences.agendaHeightRatio = ratio }
        ))
    }
}

private struct PanelDateNavigator: View {
    let appState: AppState
    let calendar: Calendar
    let metrics: SizeMetrics
    let onSelect: (CalendarDate) -> Void
    @State private var date: Date
    @Environment(\.dismiss) private var dismiss
    private enum Focus { case field, grid }
    @FocusState private var focus: Focus?
    @State private var showsKeyboardFocus = false

    init(appState: AppState, metrics: SizeMetrics, onSelect: @escaping (CalendarDate) -> Void) {
        // The grid navigates civil dates, including days skipped by a local time zone.
        var civilCalendar = appState.displayCalendar
        civilCalendar.timeZone = .gmt
        civilCalendar.firstWeekday = appState.preferences.weekStartWeekday + 1
        self.appState = appState
        self.calendar = civilCalendar
        self.metrics = metrics
        self.onSelect = onSelect
        _date = State(initialValue: appState.events.selectedDate.date(in: civilCalendar))
    }

    private var day: CalendarDate { CalendarDate(date: date, calendar: calendar) }
    private var today: CalendarDate { appState.events.todayDate }
    private var locale: Locale { calendar.locale ?? EquinoxFormatters.appLocale }

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingSM) {
            calendarContent
                .frame(width: metrics.cellSize * 7)
            HStack(spacing: EquinoxDesign.spacingSM) {
                Button { stageDay(today) } label: {
                    let title = Text(String(localized: "Today", bundle: .equinox, comment: ""))
                    if day == today { title } else { title.foregroundStyle(EquinoxDesign.ColorToken.actionText) }
                }
                .buttonStyle(EquinoxButtonStyle(variant: .plain))
                .disabled(day == today)
                .help(EquinoxFormatters.fullDate(today, locale: locale))
                Spacer(minLength: 0)
                Button(String(localized: "Cancel", bundle: .equinox, comment: "")) { dismiss() }
                    .buttonStyle(EquinoxButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Show", bundle: .equinox, comment: "Show the chosen date in the calendar")) { onSelect(day) }
                    .buttonStyle(EquinoxButtonStyle(variant: .prominent))
                    .keyboardShortcut(.defaultAction)
            }
        }
        // The localized actions can need more space than seven small day cells.
        .fixedSize(horizontal: true, vertical: false)
        .padding(EquinoxDesign.panelPadding)
        .presentationBackground(EquinoxDesign.ColorToken.surfaceRaised)
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .environment(\.locale, locale)
        .onAppear { focus = .field }
    }

    private var calendarContent: some View {
        let dateLabel = String(localized: "Selected date", bundle: .equinox, comment: "Date to show in the calendar")
        let range = EventDraftDefaults.supportedDateRange(calendar: calendar)
        return VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
            HStack(spacing: EquinoxDesign.spacingXS) {
                Text(date, format: Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt,
                                                    capitalizationContext: .beginningOfSentence).month(.wide).year())
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                CalendarMonthButtons(metrics: metrics, canGoBack: day.addingMonths(-1).isValid,
                                     canGoForward: day.addingMonths(1).isValid) { offset in
                    date = day.addingMonthsPreservingDay(offset).date(in: calendar)
                }
            }
            dayGrid
            Divider()
            HStack(spacing: EquinoxDesign.spacingSM) {
                selectedDayLabel
                Spacer(minLength: 0)
                DatePicker(dateLabel, selection: $date, in: range, displayedComponents: .date)
                    .datePickerStyle(.field)
                    .labelsHidden()
                    .fixedSize()
                    .focused($focus, equals: .field)
                    .onKeyPress(keys: [.return], action: confirmDate)
            }
            if appState.preferences.showsAgenda && appState.events.calendarAccessStatus.isAuthorized && appState.events.hasSelectedCalendars {
                DateNavigatorSchedulePreview(appState: appState, day: day)
            }
        }
    }

    private var selectedDayLabel: some View {
        let fullDate = EquinoxFormatters.fullDate(day, locale: locale)
        let relative = EquinoxFormatters.relativeDayLabel(day, now: appState.events.currentTime, calendar: appState.displayCalendar)
        return AgendaDayTitle(date: day, locale: locale, relative: relative)
            .font(.callout)
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .lineLimit(1)
            .help(fullDate)
            .accessibilityRepresentation {
                Text(verbatim: [relative, fullDate].compactMap { $0 }.joined(separator: ". "))
            }
    }

    private func stageDay(_ choice: CalendarDate) {
        date = choice.date(in: calendar)
        focus = .grid
        showsKeyboardFocus = EquinoxAccessibility.showsKeyboardFocusOnEntry
    }

    private func confirmDate(_ press: KeyPress) -> KeyPress.Result {
        guard press.shortcutModifiers.isEmpty else { return .ignored }
        onSelect(day)
        return .handled
    }

    private var dayGrid: some View {
        let start = calendar.firstWeekday - 1
        let selectedDay = day
        let showsDots = appState.showsCalendarEventDots
        let dates = monthGridDates(monthDate: selectedDay, weekStartWeekday: start, numRows: 6)
        return CalendarPickerGrid(dates: dates, calendar: calendar, weekStartWeekday: start,
                                  highlightedDate: selectedDay, today: today, metrics: metrics,
                                  guides: CalendarGridGuides(preferences: appState.preferences, weekStartWeekday: start)) { choice in
            let selected = choice == selectedDay
            let events = appState.events.knownEvents(for: choice)
            let dots: [Color]? = showsDots ? DayEvent.makeSwiftUIDotColors(for: events ?? []) ?? [] : nil
            Button { stageDay(choice) } label: {
                CalendarDayLabel(
                    date: choice, isToday: choice == today, isSelected: selected,
                    isInCurrentMonth: choice.monthIndex == selectedDay.monthIndex,
                    eventCount: events?.count, dotColors: dots, metrics: metrics, calendar: calendar,
                    markerBackground: EquinoxDesign.ColorToken.surfaceRaised
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelButtonStyle())
            .calendarPickerDayFocus(selected && focus == .grid && showsKeyboardFocus, metrics: metrics)
            .disabled(!choice.isValid)
            .focusable(false)
            .accessibilityLabel(EquinoxFormatters.fullDate(choice, locale: locale))
            .accessibilityValue([choice == today ? String(localized: "Today", bundle: .equinox, comment: "") : nil,
                                 events.map { EquinoxFormatters.eventCount($0.count) }].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .focusable()
        .focused($focus, equals: .grid)
        .focusEffectDisabled()
        .onChange(of: focus) { _, target in
            showsKeyboardFocus = target == .grid && EquinoxAccessibility.showsKeyboardFocusOnEntry
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Calendar grid", bundle: .equinox, comment: ""))
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard press.shortcutModifiers.isEmpty else { return .ignored }
            showsKeyboardFocus = true
            let offset: Int
            switch press.key {
            case .leftArrow: offset = -1
            case .rightArrow: offset = 1
            case .upArrow: offset = -7
            case .downArrow: offset = 7
            default: return .ignored
            }
            let next = day.addingDays(offset)
            if next.isValid { date = next.date(in: calendar) }
            return .handled
        }
        .onKeyPress(keys: [.return], action: confirmDate)
    }
}

struct DateNavigatorSchedulePreview: View {
    let appState: AppState
    let day: CalendarDate

    var body: some View {
        let events = appState.events.knownEvents(for: day)
        let entries = events ?? []
        let calendar = appState.displayCalendar
        let now = appState.events.currentTime
        let schedule = day == appState.events.todayDate ? TodaySchedule(events: entries, now: now, calendar: calendar) : nil
        let index = schedule?.indices.first ?? entries.indices.first
        let event = index.map { entries[$0] }
        let timing = index.flatMap { schedule?.subtitles[$0] }
        let count = entries.count > 1 ? EquinoxFormatters.eventCount(entries.count) : nil
        let preview = event.map { EquinoxFormatters.dayEventPreview($0, calendar: calendar) }
        let time = if let event, timing == nil, !event.displaysAsAllDay, calendar.isSameCivilDay(event.startDate, event.endDate) {
            EquinoxFormatters.timeRange(from: event.startDate, to: event.endDate, timeZone: calendar.timeZone)
        } else {
            preview?.time
        }
        let source = event.flatMap { item in
            EquinoxFormatters.calendarTitlesWithSource(in: appState.events.calendarEntries)[item.calendarIdentifier]
                ?? item.calendarTitle
        }
        let title = preview?.title ?? emptyMessage(loaded: events != nil)
        let description = [count, time, title, timing, source].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")

        // Reserve two lines of title and one of timing so keyboard navigation never moves the buttons.
        return ZStack(alignment: .leading) {
            VStack(spacing: EquinoxDesign.spacingMicro) {
                Text(verbatim: " ").font(.callout.weight(.semibold)).lineLimit(2, reservesSpace: true)
                Text(verbatim: " ").font(.subheadline)
            }.hidden()
            if let event, let time {
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                    Text(verbatim: title)
                        .font(.callout.weight(.semibold))
                        .strikethrough(event.participationStatus == .declined)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    let metadata = HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
                        Text(verbatim: time).monospacedDigit()
                        if let timing {
                            EventRelativeTimeLabel(text: timing, isCurrent: event.slotStartDate <= now)
                        }
                        Spacer(minLength: 0)
                        if let count { Text(verbatim: count) }
                    }
                    ViewThatFits(in: .horizontal) {
                        metadata
                        metadata.fontWidth(.condensed)
                    }
                    .font(.subheadline)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .lineLimit(1)
                }
                .padding(.leading, EquinoxDesign.EventStripe.width + EquinoxDesign.spacingSM)
                .overlay(alignment: .leading) {
                    EventStripeView(color: event.swiftUIColor, verticalPadding: EquinoxDesign.spacingMicro)
                }
            } else {
                Text(verbatim: title)
                    .font(.callout)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(description)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(String(localized: "Agenda", bundle: .equinox, comment: "Schedule for the previewed day"))
        .accessibilityValue(description)
    }

    private func emptyMessage(loaded: Bool) -> String {
        if loaded {
            return String(localized: "No events", bundle: .equinox, comment: "A loaded day with no events")
        }
        if appState.events.lastFetchError != nil {
            return String(localized: "Events unavailable", bundle: .equinox, comment: "The last calendar refresh failed")
        }
        return String(localized: "Schedule not loaded", bundle: .equinox, comment: "Previewing a date outside the loaded schedule")
    }
}

struct PanelDragHandle: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}
