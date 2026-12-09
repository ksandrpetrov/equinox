import SwiftUI

struct NewEventSheet: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics
    @FocusState private var focusedField: Field?

    enum Field: Hashable {
        case title
    }

    @State private var draft: NewEventFormState
    @State private var isSaving = false
    @State private var isDatePickerPresented = false
    @State private var saveError: String?

    init(appState: AppState, metrics: SizeMetrics) {
        self.appState = appState
        self.metrics = metrics

        _draft = State(initialValue: appState.panel.collapsedNewEvent
            ?? NewEventFormState(dates: appState.smartDefaultEventDates()))
    }

    private let recurrenceOptions = [
        String(localized: "None", bundle: .equinox, comment: "Recurrence"),
        String(localized: "Every Day", bundle: .equinox, comment: ""),
        String(localized: "Every Week", bundle: .equinox, comment: ""),
        String(localized: "Every 2 Weeks", bundle: .equinox, comment: ""),
        String(localized: "Every Month", bundle: .equinox, comment: ""),
        String(localized: "Every Year", bundle: .equinox, comment: "")
    ]

    private let recurrenceEndOptions = [
        String(localized: "Never", bundle: .equinox, comment: ""),
        String(localized: "On date", bundle: .equinox, comment: "")
    ]

    private let regularAlerts = [
        String(localized: "None", bundle: .equinox, comment: "Alert"),
        String(localized: "At time of event", bundle: .equinox, comment: ""),
        String(localized: "5 minutes before", bundle: .equinox, comment: ""),
        String(localized: "10 minutes before", bundle: .equinox, comment: ""),
        String(localized: "15 minutes before", bundle: .equinox, comment: ""),
        String(localized: "30 minutes before", bundle: .equinox, comment: ""),
        String(localized: "1 hour before", bundle: .equinox, comment: ""),
        String(localized: "2 hours before", bundle: .equinox, comment: ""),
        String(localized: "1 day before", bundle: .equinox, comment: ""),
        String(localized: "2 days before", bundle: .equinox, comment: "")
    ]

    var body: some View {
        let dates = normalizedDates
        let saveDisabled = draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || selectedCalendarIdentifier == nil || dates == nil || isSaving
        EventDrawerScaffold(
            title: String(localized: "New Event", bundle: .equinox, comment: ""),
            metrics: metrics,
            confirmTitle: String(localized: "Add", bundle: .equinox, comment: ""),
            confirmDisabled: saveDisabled,
            isConfirming: isSaving,
            isCancelShortcutEnabled: !isDatePickerPresented,
            cancelLabel: String(localized: "Discard draft", bundle: .equinox, comment: "Close the new event without saving"),
            // A second input can arrive before SwiftUI disables the buttons.
            onCancel: {
                guard !isSaving else { return }
                appState.dismissEventDrawer()
            },
            onCollapse: {
                guard !isSaving else { return }
                appState.collapseNewEvent(draft)
            },
            onConfirm: draft.requiresSaveVerification ? nil : { save(afterCheckingCalendar: false) }
        ) {
            VStack(spacing: EquinoxDesign.spacingSM) {
                if let saveError {
                    ModalErrorBanner(message: saveError)
                        .padding(.horizontal, EquinoxDesign.spacingMD)
                        .padding(.top, EquinoxDesign.spacingSM)
                }
                if draft.requiresSaveVerification {
                    VStack(spacing: EquinoxDesign.spacingXS) {
                        ModalErrorBanner(message: CalendarStoreError.saveUnconfirmed.localizedDescription, style: .warning)
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(String(localized: "Event is missing in Calendar. Try again", bundle: .equinox,
                                          comment: "Explicit retry after checking an unconfirmed save")) {
                                save(afterCheckingCalendar: true)
                            }
                            .buttonStyle(EquinoxButtonStyle(size: .small))
                            .disabled(saveDisabled)
                        }
                    }
                    .padding(.horizontal, EquinoxDesign.spacingMD)
                    .padding(.top, EquinoxDesign.spacingSM)
                }
                formContent(dates: dates)
                    .disabled(isSaving)
            }
        }
        .onAppear {
            reconcileSelectedCalendar()
        }
        .task {
            await Task.yield()
            focusedField = .title
        }
        .onChange(of: modifiableCalendarIdentifiers) { _, _ in
            reconcileSelectedCalendar()
        }
        .onChange(of: appState.events.defaultCalendarIdentifierForNewEvents) { _, _ in
            reconcileSelectedCalendar()
        }
    }

    private func formContent(dates: (start: Date, end: Date)?) -> some View {
        Form {
            Section {
                let title = String(localized: "Event title", bundle: .equinox, comment: "Title field in the new event form")
                TextField(title, text: $draft.title, prompt: Text(title).foregroundColor(EquinoxDesign.ColorToken.textSecondary))
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .font(.title3.weight(.medium))
                    .focused($focusedField, equals: .title)
                    .help(draft.title.isEmpty ? title : draft.title)

                calendarDestination
            }

            Section {
                Toggle(String(localized: "All-day", bundle: .equinox, comment: ""), isOn: $draft.isAllDay)
                    .onChange(of: draft.isAllDay) { _, _ in
                        draft.updateEndForAllDay(calendar: appState.calendar)
                    }

                eventDatePicker(String(localized: "Starts", bundle: .equinox, comment: ""), selection: $draft.startDate,
                                range: supportedDates, showsTime: !draft.isAllDay)
                    .onChange(of: draft.startDate) { old, new in
                        draft.endDate = EventDraftDefaults.endDatePreservingDuration(
                            previousStart: old,
                            previousEnd: draft.endDate,
                            newStart: new,
                            calendar: appState.calendar,
                            isAllDay: draft.isAllDay
                        )
                        draft.endDate = min(draft.endDate, latestEndDate)
                        let earliestRecurrenceEnd = appState.calendar.startOfDay(for: new)
                        if draft.recurrenceEndDate < earliestRecurrenceEnd {
                            draft.recurrenceEndDate = earliestRecurrenceEnd
                        }
                    }

                VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
                    eventDatePicker(String(localized: "Ends", bundle: .equinox, comment: ""), selection: $draft.endDate,
                                    range: supportedDates.lowerBound...latestEndDate, showsTime: !draft.isAllDay)
                    if dates == nil {
                        let error = draft.isAllDay
                            ? String(localized: "Choose an end day on or after the start day.", bundle: .equinox,
                                     comment: "An all-day event includes both selected days")
                            : String(localized: "Choose an end after the start.", bundle: .equinox,
                                     comment: "A timed event must have a positive duration")
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(EquinoxDesign.ColorToken.errorText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: {
                HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                    Text(String(localized: "Date & Time", bundle: .equinox, comment: ""))
                    Spacer(minLength: 0)
                    if let dates, let duration = EquinoxFormatters.eventDuration(
                        from: dates.start, to: dates.end, isAllDay: draft.isAllDay, calendar: appState.calendar
                    ) {
                        Text(verbatim: duration)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                            .accessibilityLabel(String(localized: "Duration", bundle: .equinox, comment: "Length of an event"))
                            .accessibilityValue(duration)
                    }
                }
            }

            DisclosureGroup(isExpanded: $draft.showLocationSection) {
                TextField(String(localized: "Location", bundle: .equinox, comment: ""), text: $draft.location)
                TextField(String(localized: "URL", bundle: .equinox, comment: ""), text: $draft.urlString)
            } label: {
                optionLabel(String(localized: "Location & URL", bundle: .equinox, comment: "New event section"),
                            value: draft.location.isEmpty ? draft.urlString : draft.location, expanded: draft.showLocationSection)
            }

            DisclosureGroup(isExpanded: $draft.showRepeatSection) {
                Picker(String(localized: "Repeat", bundle: .equinox, comment: ""), selection: $draft.recurrenceIndex) {
                    ForEach(recurrenceOptions.indices, id: \.self) { i in
                        Text(recurrenceOptions[i]).tag(i)
                    }
                }

                if draft.recurrenceIndex > 0 {
                    Picker(String(localized: "End repeat", bundle: .equinox, comment: ""), selection: $draft.recurrenceEndIndex) {
                        ForEach(recurrenceEndOptions.indices, id: \.self) { i in
                            Text(recurrenceEndOptions[i]).tag(i)
                        }
                    }
                    if draft.recurrenceEndIndex == 1 {
                        eventDatePicker(
                            String(localized: "End date", bundle: .equinox, comment: ""),
                            selection: $draft.recurrenceEndDate,
                            range: earliestRecurrenceEndDate...supportedDates.upperBound,
                            showsTime: false
                        )
                    }
                }
            } label: {
                optionLabel(String(localized: "Repeat", bundle: .equinox, comment: ""),
                            value: selectedOption(recurrenceOptions, at: draft.recurrenceIndex),
                            expanded: draft.showRepeatSection)
            }

            DisclosureGroup(isExpanded: $draft.showAlertSection) {
                Picker(String(localized: "Alert", bundle: .equinox, comment: ""), selection: $draft.alertIndex) {
                    ForEach(regularAlerts.indices, id: \.self) { i in
                        Text(regularAlerts[i]).tag(i)
                    }
                }
            } label: {
                optionLabel(String(localized: "Alert", bundle: .equinox, comment: ""),
                            value: selectedOption(regularAlerts, at: draft.alertIndex),
                            expanded: draft.showAlertSection)
            }

            DisclosureGroup(isExpanded: $draft.showNotesSection) {
                TextField(String(localized: "Notes", bundle: .equinox, comment: ""), text: $draft.notes, axis: .vertical)
                    .lineLimit(3...6)
            } label: {
                optionLabel(String(localized: "Notes", bundle: .equinox, comment: ""),
                            value: draft.notes, expanded: draft.showNotesSection)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var calendarDestination: some View {
        let status = appState.events.calendarAccessStatus
        let calendars = modifiableCalendars
        if !status.isAuthorized {
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
                LabeledContent(String(localized: "Calendar", bundle: .equinox, comment: "")) {
                    if status == .restricted {
                        Text(status.localizedLabel)
                            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    } else {
                        CalendarAccessButton(appState: appState)
                    }
                }
                Text(status == .notDetermined
                     ? String(localized: "macOS will ask for Full Access so Equinox can save this event.",
                              bundle: .equinox, comment: "Calendar permission in the new event form")
                     : CalendarAccessNotice.message(for: status))
                    .font(.callout)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if calendars.isEmpty {
            CalendarListPlaceholder(appState: appState) {
                ModalErrorBanner(
                    message: String(localized: "Add a calendar you can edit in the Calendar app, then return here.",
                                    bundle: .equinox, comment: "Full system access but no writable calendar"),
                    style: .warning
                )
            }
        } else {
            calendarField(calendars)
            if draft.calendarSelection == .needsSelection {
                ModalErrorBanner(
                    message: String(localized: "The previous calendar is no longer writable. Choose a calendar to save this event.",
                                    bundle: .equinox, comment: "Calendar access changed while editing"),
                    style: .warning
                )
            }
        }
    }

    @ViewBuilder
    private func calendarField(_ calendars: [SelectableCalendar]) -> some View {
        let label = String(localized: "Calendar", bundle: .equinox, comment: "")
        let identifiers = calendars.map(\.id)
        let selectedID = draft.calendarSelection.selectedIdentifier(in: identifiers)
        let selectedCalendar = calendars.first { $0.id == selectedID }
        let titlesWithSource = EquinoxFormatters.calendarTitlesWithSource(in: appState.events.calendarEntries)
        let selectedTitleWithSource = selectedID.flatMap { titlesWithSource[$0] }
        if calendars.count == 1, let selectedCalendar {
            LabeledContent(label) {
                calendarLabel(selectedCalendar, titleWithSource: selectedTitleWithSource)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            let prompt = String(localized: "Choose a calendar", bundle: .equinox, comment: "Choose a writable destination")
            Picker(label, selection: Binding(
                get: { draft.calendarSelection.selectedIdentifier(in: identifiers) },
                set: { id in
                    guard let id, modifiableCalendarIdentifiers.contains(id) else { return }
                    draft.calendarSelection = .selected(id)
                    saveError = nil
                }
            )) {
                if selectedID == nil {
                    Text(prompt).tag(nil as String?)
                }
                ForEach(calendars) { calendar in
                    calendarLabel(calendar, titleWithSource: titlesWithSource[calendar.id]).tag(Optional(calendar.id))
                }
            }
            .help(selectedTitleWithSource ?? selectedCalendar?.title ?? prompt)
        }
    }

    private func calendarLabel(_ calendar: SelectableCalendar, titleWithSource: String?) -> some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            CalendarColorDot(color: calendar.swiftUIColor)
            Text(verbatim: titleWithSource ?? calendar.title)
        }
    }

    private func selectedOption(_ options: [String], at index: Int) -> String {
        guard index > 0, options.indices.contains(index) else { return "" }
        return options[index]
    }

    private func optionLabel(_ title: String, value: String, expanded: Bool) -> some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            Text(title)
                .layoutPriority(1)
            if !expanded && !value.isEmpty {
                Spacer(minLength: 0)
                Text(value)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private func eventDatePicker(_ title: String, selection: Binding<Date>, range: ClosedRange<Date>, showsTime: Bool) -> some View {
        EventDatePicker(title: title, selection: selection, range: range, showsTime: showsTime,
                        calendar: appState.displayCalendar, weekStartWeekday: appState.preferences.weekStartWeekday,
                        metrics: metrics, onPresentationChange: { isDatePickerPresented = $0 })
    }

    private var modifiableCalendars: [SelectableCalendar] {
        guard appState.events.calendarAccessStatus.isAuthorized else { return [] }
        return appState.events.calendarEntries.compactMap(\.calendar).filter(\.allowsContentModifications)
    }

    private var modifiableCalendarIdentifiers: [String] {
        modifiableCalendars.map(\.id)
    }

    private var earliestRecurrenceEndDate: Date {
        appState.calendar.startOfDay(for: draft.startDate)
    }

    private var supportedDates: ClosedRange<Date> {
        EventDraftDefaults.supportedDateRange(calendar: appState.calendar)
    }

    private var latestEndDate: Date {
        supportedDates.upperBound.addingTimeInterval(draft.isAllDay ? 0 : 1)
    }

    private var selectedCalendarIdentifier: String? {
        draft.calendarSelection.selectedIdentifier(in: modifiableCalendarIdentifiers)
    }

    private var normalizedDates: (start: Date, end: Date)? {
        EventDraftDefaults.normalizedDates(calendar: appState.calendar, start: draft.startDate,
                                           end: draft.endDate, isAllDay: draft.isAllDay)
    }

    private func reconcileSelectedCalendar() {
        draft.calendarSelection.reconcile(available: modifiableCalendarIdentifiers,
                                          defaultIdentifier: appState.events.defaultCalendarIdentifierForNewEvents)
    }

    private func save(afterCheckingCalendar: Bool) {
        guard !isSaving, !draft.requiresSaveVerification || afterCheckingCalendar,
              let calendarIdentifier = selectedCalendarIdentifier else { return }
        let trimmedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            saveError = String(localized: "Enter an event title.", bundle: .equinox, comment: "Create event title validation error")
            return
        }
        guard let normalizedDates else { return }
        let trimmedNotes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = draft.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let eventURL: URL?
        if trimmedURL.isEmpty {
            eventURL = nil
        } else if let validURL = EventDraftDefaults.absoluteURL(from: trimmedURL) {
            eventURL = validURL
        } else {
            saveError = String(localized: "Enter a valid URL including its scheme.", bundle: .equinox, comment: "Create event URL validation error")
            return
        }

        var recurrence: RecurrenceDraft?
        if draft.recurrenceIndex > 0 {
            let recurrenceEnd: Date
            if draft.recurrenceEndIndex == 1 {
                guard let normalizedEnd = EventDraftDefaults.normalizedRecurrenceEnd(
                    calendar: appState.calendar,
                    eventStart: normalizedDates.start,
                    selectedEnd: draft.recurrenceEndDate
                ) else {
                    saveError = String(localized: "Repeat end date cannot be before event start.", bundle: .equinox, comment: "Create event recurrence validation error")
                    return
                }
                recurrenceEnd = normalizedEnd
            } else {
                recurrenceEnd = draft.recurrenceEndDate
            }
            recurrence = EventDraftDefaults.recurrenceDraft(
                fromIndex: draft.recurrenceIndex,
                endDateIndex: draft.recurrenceEndIndex,
                endDate: recurrenceEnd
            )
        }

        let alertOffset = EventDraftDefaults.alertOffset(forPickerIndex: draft.alertIndex)

        let event = NewEventDraft(
            title: trimmedTitle,
            location: draft.location.trimmingCharacters(in: .whitespacesAndNewlines),
            url: eventURL,
            notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
            isAllDay: draft.isAllDay,
            startDate: normalizedDates.start,
            endDate: normalizedDates.end,
            calendarIdentifier: calendarIdentifier,
            recurrence: recurrence,
            alertOffset: alertOffset
        )

        saveError = nil
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await appState.createEvent(from: event)
                appState.dismissEventDrawer()
            } catch CalendarStoreError.saveUnconfirmed {
                draft.requiresSaveVerification = true
            } catch {
                saveError = error.localizedDescription
            }
        }
    }
}

struct EventDatePicker: View {
    let title: String
    @Binding var selection: Date
    let range: ClosedRange<Date>
    let showsTime: Bool
    let calendar: Calendar
    let weekStartWeekday: Int
    let metrics: SizeMetrics
    let onPresentationChange: (Bool) -> Void
    @State private var isCalendarPresented = false

    var body: some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            Text(title)
            Spacer(minLength: 0)
            HStack(spacing: EquinoxDesign.spacingSM) {
                Button {
                    isCalendarPresented = true
                } label: {
                    HStack(spacing: EquinoxDesign.spacingXS) {
                        Image(systemName: "calendar")
                        Text(selection, format: .dateTime.day(.twoDigits).month(.twoDigits).year())
                            .monospacedDigit()
                    }
                }
                .buttonStyle(EquinoxButtonStyle())
                .fixedSize()
                .accessibilityLabel(title)
                .accessibilityValue(EquinoxFormatters.fullDate(CalendarDate(date: selection, calendar: calendar),
                                                              locale: calendar.locale ?? .autoupdatingCurrent))
                .popover(isPresented: $isCalendarPresented, arrowEdge: .trailing) {
                    EventDateCalendar(selection: $selection, range: range, calendar: calendar,
                                      weekStartWeekday: weekStartWeekday, metrics: metrics,
                                      onClose: { isCalendarPresented = false })
                }
                if showsTime {
                    DatePicker(title, selection: $selection, in: range, displayedComponents: [.hourAndMinute])
                        .datePickerStyle(.field)
                        .labelsHidden()
                        .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .contain)
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .onChange(of: isCalendarPresented) { _, isPresented in
            onPresentationChange(isPresented)
        }
    }
}

struct EventDateCalendar: View {
    @Binding var selection: Date
    let range: ClosedRange<Date>
    let calendar: Calendar
    let weekStartWeekday: Int
    let metrics: SizeMetrics
    let onClose: () -> Void
    @State private var month: CalendarDate
    @FocusState private var isGridFocused: Bool
    @State private var showsKeyboardFocus = false

    init(selection: Binding<Date>, range: ClosedRange<Date>, calendar: Calendar,
         weekStartWeekday: Int, metrics: SizeMetrics, onClose: @escaping () -> Void) {
        _selection = selection
        self.range = range
        self.calendar = calendar
        self.weekStartWeekday = weekStartWeekday
        self.metrics = metrics
        self.onClose = onClose
        let initial = CalendarDate(date: selection.wrappedValue, calendar: calendar)
        _month = State(initialValue: CalendarDate(julian: min(max(initial.julian, CalendarDate.minimumSupported.julian), CalendarDate.maximumSupported.julian)))
    }

    private var selectedDay: CalendarDate { CalendarDate(date: selection, calendar: calendar) }
    private var firstDay: CalendarDate { CalendarDate(date: range.lowerBound, calendar: calendar) }
    private var lastDay: CalendarDate {
        CalendarDate(julian: min(CalendarDate(date: range.upperBound, calendar: calendar).julian, CalendarDate.maximumSupported.julian))
    }
    private var monthRange: ClosedRange<CalendarDate> { firstDay.addingMonths(0)...lastDay.addingMonths(0) }
    private var selectableMonthIndices: ClosedRange<Int> {
        let first = boundedMonth(year: month.year, monthIndex: 0)
        let last = boundedMonth(year: month.year, monthIndex: 11)
        return first.monthIndex...last.monthIndex
    }
    private var dates: [CalendarDate] {
        monthGridDates(monthDate: month, weekStartWeekday: weekStartWeekday, numRows: 6)
    }

    var body: some View {
        let today = CalendarDate.today(calendar: calendar)
        let todayTitle = String(localized: "Today", bundle: .equinox, comment: "")
        let gridDates = dates
        let keyboardDay = keyboardDay(in: gridDates)
        VStack(spacing: EquinoxDesign.spacingSM) {
            monthHeader
            VStack(spacing: EquinoxDesign.spacingMicro) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        Text(calendar.shortStandaloneWeekdaySymbols[weekdayForColumn(startDOW: weekStartWeekday, col: column)].uppercased())
                            .font(EquinoxDesign.weekdayHeaderFont(size: metrics.fontSize))
                            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                            .frame(width: metrics.cellSize)
                    }
                }
                ForEach(0..<6, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(Array(gridDates[(row * 7)..<(row * 7 + 7)]), id: \.julian) { day in
                            let selected = day == selectedDay
                            let isToday = day == today
                            Button {
                                select(day)
                                onClose()
                            } label: {
                                Text("\(day.day)")
                                    .font(EquinoxDesign.dayNumeralFont(size: metrics.fontSize, emphasized: selected || isToday))
                                    .foregroundStyle(selected ? EquinoxDesign.onAccentForeground : dayColor(day, isToday: isToday))
                                    .frame(width: metrics.cellSize, height: metrics.cellSize)
                                    .background {
                                        CalendarDayHighlight(isToday: isToday, isSelected: selected, metrics: metrics)
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PanelButtonStyle())
                            .overlay {
                                if day == keyboardDay && isGridFocused && showsKeyboardFocus {
                                    RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
                                        .stroke(EquinoxDesign.ColorToken.focusRing, lineWidth: EquinoxDesign.focusStrokeWidth)
                                }
                            }
                            .disabled(!isSelectable(day))
                            .focusable(false)
                            .accessibilityLabel(EquinoxFormatters.fullDate(day, locale: calendar.locale ?? .autoupdatingCurrent))
                            .accessibilityValue(isToday ? todayTitle : "")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
            .focusable()
            .focused($isGridFocused)
            .focusEffectDisabled()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "Calendar grid", bundle: .equinox, comment: ""))
            .onChange(of: isGridFocused) { _, focused in
                showsKeyboardFocus = focused && EquinoxAccessibility.showsKeyboardFocusOnEntry
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
                guard let keyboardDay else { return .ignored }
                showsKeyboardFocus = true
                let offset: Int
                switch press.key {
                case .leftArrow: offset = -1
                case .rightArrow: offset = 1
                case .upArrow: offset = -7
                case .downArrow: offset = 7
                case .return:
                    if keyboardDay != selectedDay { select(keyboardDay) }
                    onClose()
                    return .handled
                default: return .ignored
                }
                var next = keyboardDay.addingDays(offset)
                while next >= firstDay, next <= lastDay, !next.exists(in: calendar) {
                    next = next.addingDays(offset)
                }
                if isSelectable(next) { select(next); month = next }
                return .handled
            }
            Divider()
            HStack(spacing: EquinoxDesign.spacingSM) {
                let locale = calendar.locale ?? .autoupdatingCurrent
                let selectedDateTitle = String(localized: "Selected date", bundle: .equinox, comment: "Date currently set in the event form")
                Label(EquinoxFormatters.compactWeekdayDate(selectedDay, locale: locale), systemImage: "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .accessibilityLabel(selectedDateTitle)
                    .accessibilityValue(EquinoxFormatters.fullDate(selectedDay, locale: locale))
                    .help(selectedDateTitle)
                Spacer(minLength: 0)
                Button(todayTitle) {
                    select(CalendarDate.today(calendar: calendar))
                    onClose()
                }
                .buttonStyle(EquinoxButtonStyle())
                .disabled(!isSelectable(today))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(EquinoxDesign.spacingMD)
        .onAppear { isGridFocused = true }
        .onExitCommand(perform: onClose)
    }

    private var monthHeader: some View {
        let yearTitle = String(localized: "Year", bundle: .equinox, comment: "Date picker year")
        return HStack(spacing: EquinoxDesign.spacingXS) {
            Picker(String(localized: "Month", bundle: .equinox, comment: "Month in the event date picker"), selection: Binding(
                get: { month.monthIndex },
                set: { month = boundedMonth(year: month.year, monthIndex: $0) }
            )) {
                ForEach(selectableMonthIndices, id: \.self) { index in
                    Text(calendar.standaloneMonthSymbols[index].capitalized(with: calendar.locale))
                        .tag(index)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            TextField(yearTitle, value: Binding(
                get: { month.year },
                set: { month = boundedMonth(year: $0, monthIndex: month.monthIndex) }
            ), format: .number.grouping(.never))
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(width: metrics.toolbarButtonSize + EquinoxDesign.spacingXL)
            .accessibilityLabel(yearTitle)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                PanelIconButton(symbol: "chevron.left",
                                help: String(localized: "Previous month", bundle: .equinox, comment: ""),
                                buttonSize: metrics.toolbarButtonSize) { month = month.addingMonths(-1) }
                    .disabled(!monthRange.contains(month.addingMonths(-1)))
                PanelIconButton(symbol: "chevron.right",
                                help: String(localized: "Next month", bundle: .equinox, comment: ""),
                                buttonSize: metrics.toolbarButtonSize) { month = month.addingMonths(1) }
                    .disabled(!monthRange.contains(month.addingMonths(1)))
            }
            .background(EquinoxDesign.ColorToken.interactionRest, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
        }
    }

    private func keyboardDay(in gridDates: [CalendarDate]) -> CalendarDate? {
        let selected = selectedDay
        let selectionMonth = min(max(selected, firstDay), lastDay).addingMonths(0)
        // A timed event can end at the midnight immediately after the last displayable day.
        if month.addingMonths(0) == selectionMonth { return selected }
        let days = gridDates.filter { $0.monthIndex == month.monthIndex }
        return days.first { $0.day >= selected.day && isSelectable($0) } ?? days.last(where: isSelectable)
    }

    private func dayColor(_ day: CalendarDate, isToday: Bool) -> Color {
        if isToday { return EquinoxDesign.ColorToken.presentText }
        return day.monthIndex == month.monthIndex ? .primary : EquinoxDesign.ColorToken.textSecondary
    }

    private func boundedMonth(year: Int, monthIndex: Int) -> CalendarDate {
        let proposed = CalendarDate(year: min(max(year, firstDay.year), lastDay.year), monthIndex: monthIndex, day: 1)
        return min(max(proposed, monthRange.lowerBound), monthRange.upperBound)
    }

    private func isSelectable(_ day: CalendarDate) -> Bool {
        day >= firstDay && day <= lastDay && day.exists(in: calendar)
    }

    private func select(_ day: CalendarDate) {
        guard isSelectable(day) else { return }
        selection = min(max(EventDraftDefaults.replacingDay(of: selection, with: day, calendar: calendar), range.lowerBound), range.upperBound)
    }
}
