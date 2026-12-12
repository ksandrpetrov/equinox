import SwiftUI

struct NewEventSheet: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics
    @FocusState private var focusedField: Field?

    enum Field: Hashable {
        case title, link, notes
    }

    @State private var draft: NewEventFormState
    @State private var isSaving = false
    @State private var isDatePickerPresented = false
    @State private var didSubmitInvalidLink = false
    @State private var saveError: CalendarErrorMessage?

    init(appState: AppState, metrics: SizeMetrics) {
        self.appState = appState
        self.metrics = metrics

        _draft = State(initialValue: appState.panel.collapsedNewEvent
            ?? NewEventFormState(dates: appState.smartDefaultEventDates(), calendar: appState.calendar))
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
        let repeatEndIsSkipped = dates != nil && hasSkippedRecurrenceEnd
        let saveDisabled = needsTitle
            || selectedCalendarIdentifier == nil || dates == nil || repeatEndIsSkipped || isSaving
        EventDrawerScaffold(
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
            onConfirm: draft.requiresSaveVerification ? nil : { save(afterCheckingCalendar: false) },
            header: {
                Text(String(localized: "New Event", bundle: .equinox, comment: ""))
                    .accessibilityAddTraits(.isHeader)
            }
        ) {
            VStack(spacing: EquinoxDesign.spacingSM) {
                if let saveError {
                    ModalErrorBanner(message: saveError.text)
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
                ScrollViewReader { scroll in
                    formContent(dates: dates, repeatEndIsSkipped: repeatEndIsSkipped)
                        .disabled(isSaving)
                        .onChange(of: draft.isDetailsExpanded) { _, expanded in
                            // Reveal the last group with the form's own bottom inset above the action bar.
                            if expanded { scroll.scrollTo(Field.notes, anchor: .top) }
                        }
                }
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

    private var needsTitle: Bool {
        draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func formContent(dates: (start: Date, end: Date)?, repeatEndIsSkipped: Bool) -> some View {
        let offsets = draft.isAllDay ? nil : dates.flatMap {
            EquinoxFormatters.clockChangeOffsets(from: $0.start, to: $0.end, timeZone: appState.calendar.timeZone)
        }
        return Form {
            Section {
                let title = String(localized: "Event title", bundle: .equinox, comment: "Title field in the new event form")
                let titleHint = String(localized: "Enter a title to add this event.", bundle: .equinox,
                                       comment: "The event title is required")
                TextField(title, text: $draft.title, prompt: Text(title).foregroundColor(EquinoxDesign.ColorToken.textSecondary))
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .font(.title3.weight(.medium))
                    .focused($focusedField, equals: .title)
                    .accessibilityHint(needsTitle ? titleHint : "")
                    .help(needsTitle ? titleHint : draft.title)

                calendarDestination
            }

            Section {
                Toggle(String(localized: "All-day", bundle: .equinox, comment: ""), isOn: Binding(
                    get: { draft.isAllDay }, set: { draft.setAllDay($0, calendar: appState.calendar) }))

                eventDatePicker(
                    String(localized: "Starts", bundle: .equinox, comment: ""),
                    selection: Binding(get: { draft.startDate }, set: {
                        draft.moveStart(to: $0, calendar: appState.calendar, latestEnd: supportedEndDates.upperBound)
                    }),
                    range: supportedDates, showsTime: !draft.isAllDay, timeZoneOffset: offsets?.start
                )

                VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
                    eventDatePicker(String(localized: "Ends", bundle: .equinox, comment: ""), selection: $draft.endDate,
                                    range: endPickerRange, showsTime: !draft.isAllDay,
                                    timeZoneOffset: offsets?.end, showsAllDayRange: draft.isAllDay)
                    if dates == nil {
                        fieldError(dateValidationMessage)
                    }
                }
                durationControl(dates: dates)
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
                        VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
                            eventDatePicker(
                                String(localized: "End date", bundle: .equinox, comment: ""),
                                selection: Binding(get: { draft.effectiveRecurrenceEndDay(in: appState.calendar).date(in: recurrenceCalendar) },
                                                   set: { draft.recurrenceEndDay = CalendarDate(date: $0, calendar: recurrenceCalendar) }),
                                range: recurrenceRange, showsTime: false, calendar: recurrenceCalendar
                            )
                            if repeatEndIsSkipped { fieldError(CalendarStoreError.skippedDate.localizedDescription) }
                        }
                    }
                }
                Picker(String(localized: "Alert", bundle: .equinox, comment: ""), selection: $draft.alertIndex) {
                    ForEach(regularAlerts.indices, id: \.self) { i in
                        Text(regularAlerts[i]).tag(i)
                    }
                }
            }

            optionalDetails.id(Field.notes)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func durationControl(dates: (start: Date, end: Date)?) -> some View {
        let label = String(localized: "Duration", bundle: .equinox, comment: "Length of an event")
        let calendar = appState.displayCalendar
        let duration = dates.flatMap {
            EquinoxFormatters.eventDuration(from: $0.start, to: $0.end, isAllDay: draft.isAllDay, calendar: calendar)
        }
        let limits = supportedEndDates
        let ends = draft.isAllDay ? [] : [15, 30, 45, 60, 90, 120]
            .map { draft.startDate.addingTimeInterval(TimeInterval($0 * 60)) }
            .filter(limits.contains)
        if ends.isEmpty {
            if let duration {
                LabeledContent(label) {
                    Text(verbatim: duration)
                        .monospacedDigit()
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                }
            }
        } else {
            // Read the selection that belongs to these menu items. Switching to
            // all-day replaces the timed field while SwiftUI removes this picker.
            let selectedEnd = draft.endDate
            Picker(label, selection: Binding(get: { selectedEnd }, set: { end in
                if !draft.isAllDay { draft.endDate = end }
            })) {
                if !ends.contains(selectedEnd) {
                    // Keep a manually entered duration selected, including when restoring a draft.
                    Text(verbatim: duration ?? String(localized: "Choose…", bundle: .equinox,
                                                      comment: "Duration picker when the end is at or before the start"))
                        .tag(selectedEnd)
                        .selectionDisabled(duration == nil)
                    Divider()
                }
                ForEach(ends, id: \.self) { end in
                    if let value = EquinoxFormatters.eventDuration(from: draft.startDate, to: end, isAllDay: false, calendar: calendar) {
                        Text(verbatim: value).tag(end)
                    }
                }
            }
        }
    }

    private var optionalDetails: some View {
        let title = String(localized: "Location, Link & Notes", bundle: .equinox, comment: "Optional event details")
        let location = String(localized: "Location", bundle: .equinox, comment: "")
        let link = String(localized: "Link", bundle: .equinox, comment: "Event link field")
        let room = String(localized: "Room or address", bundle: .equinox, comment: "Event location prompt")
        return DisclosureGroup(isExpanded: $draft.isDetailsExpanded) {
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
                Grid(alignment: .leading, horizontalSpacing: EquinoxDesign.spacingSM, verticalSpacing: EquinoxDesign.spacingSM) {
                    GridRow(alignment: .firstTextBaseline) {
                        Text(location).accessibilityHidden(true)
                        TextField(location, text: $draft.location, prompt: Text(room))
                            .help(draft.location.isEmpty ? room : draft.location)
                    }
                    GridRow(alignment: .firstTextBaseline) {
                        Text(link).accessibilityHidden(true)
                        TextField(link, text: $draft.urlString, prompt: Text(verbatim: "https://…"))
                            .textContentType(.URL)
                            .autocorrectionDisabled()
                            .focused($focusedField, equals: .link)
                            .help(draft.urlString.isEmpty ? "https://…" : draft.urlString)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                if didSubmitInvalidLink || focusedField != .link, case let .failure(error) = validatedLink {
                    fieldError(error.localizedDescription)
                }
                notesEditor
            }
            .padding(.top, EquinoxDesign.spacingXS)
            .multilineTextAlignment(.leading)
        } label: {
            let summary = draft.isDetailsExpanded ? "" : detailsSummary(compact: false)
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
                Text(title)
                if !summary.isEmpty {
                    Text(verbatim: detailsSummary(compact: true))
                        .font(.callout)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { draft.isDetailsExpanded.toggle() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary.isEmpty ? title : [title, summary].joined(separator: ", "))
            .accessibilityAction { draft.isDetailsExpanded.toggle() }
        }
    }

    private func detailsSummary(compact: Bool) -> String {
        var link = draft.urlString
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if compact, case let .success(url?) = validatedLink {
            link = MeetingProviderRegistry.match(for: url)?.displayName ?? url.host() ?? link
        }
        let venue = [draft.location, link]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " · ")
        // The visible preview gets one line per subject. Keep the full values for accessibility.
        let note = compact ? String(notes.prefix { !$0.isNewline }) : notes
        return [venue, note].filter { !$0.isEmpty }.joined(separator: compact ? "\n" : " · ")
    }

    private var notesEditor: some View {
        let label = String(localized: "Notes", bundle: .equinox, comment: "")
        let prompt = String(localized: "Add notes", bundle: .equinox, comment: "Event notes prompt")
        let shape = RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM, style: .continuous)
        return VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
            Text(label).accessibilityHidden(true)
            // Measure the text with the same leading inset as the native editor.
            Text(verbatim: draft.notes.isEmpty ? prompt : draft.notes)
                .lineLimit(3...6)
                .padding(.horizontal, EquinoxDesign.spacingXS)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(draft.notes.isEmpty && focusedField != .notes ? EquinoxDesign.ColorToken.textSecondary : .clear)
                .accessibilityHidden(true)
                .overlay {
                    TextEditor(text: $draft.notes)
                        .scrollContentBackground(.hidden)
                        .accessibilityLabel(label)
                        .focused($focusedField, equals: .notes)
                }
                .font(.body)
                .padding(.vertical, EquinoxDesign.spacingXS)
                .background {
                    shape.fill(EquinoxDesign.ColorToken.textFieldBackground)
                        .strokeBorder(EquinoxDesign.ColorToken.hairlineBorder, lineWidth: EquinoxDesign.selectionStrokeWidth)
                    if focusedField == .notes {
                        shape.stroke(EquinoxDesign.ColorToken.focusRing, lineWidth: EquinoxDesign.focusStrokeWidth)
                    }
                }
        }
    }

    @ViewBuilder
    private var calendarDestination: some View {
        let status = appState.events.calendarAccessStatus
        let calendars = modifiableCalendars
        if !status.isAuthorized {
            CalendarAccessNotice(appState: appState, layout: .draft)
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
        VStack(alignment: .trailing, spacing: EquinoxDesign.spacingXS) {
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
                    calendarOptions(calendars, titlesWithSource: titlesWithSource)
                }
                .help(selectedTitleWithSource ?? selectedCalendar?.title ?? prompt)
            }
            if let selectedCalendar, !selectedCalendar.isSelected {
                Label(String(localized: "Hidden from the schedule", bundle: .equinox,
                             comment: "Visibility of the selected destination before saving an event"), systemImage: "eye.slash")
                    .font(.callout)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func calendarOptions(_ calendars: [SelectableCalendar], titlesWithSource: [String: String]) -> some View {
        let choices = { (items: [SelectableCalendar]) in
            ForEach(items) { calendar in
                calendarLabel(calendar, titleWithSource: titlesWithSource[calendar.id]).tag(Optional(calendar.id))
            }
        }
        let hidden = calendars.filter { !$0.isSelected }
        if hidden.isEmpty {
            choices(calendars)
        } else {
            let visible = calendars.filter(\.isSelected)
            if !visible.isEmpty {
                Section(String(localized: "Visible", bundle: .equinox, comment: "Calendars shown in the schedule")) {
                    choices(visible)
                }
            }
            Section(String(localized: "Hidden", bundle: .equinox, comment: "Calendars hidden from the schedule")) {
                choices(hidden)
            }
        }
    }

    private func calendarLabel(_ calendar: SelectableCalendar, titleWithSource: String?) -> some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            CalendarColorDot(color: calendar.swiftUIColor)
            Text(verbatim: titleWithSource ?? calendar.title)
        }
    }

    private func fieldError(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.callout)
            .foregroundStyle(EquinoxDesign.ColorToken.errorText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var validatedLink: Result<URL?, CalendarStoreError> {
        let value = draft.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return .success(nil) }
        guard let link = EventDraftDefaults.absoluteURL(from: value) else { return .failure(.invalidURL) }
        return .success(link)
    }

    private func eventDatePicker(_ title: String, selection: Binding<Date>, range: ClosedRange<Date>,
                                 showsTime: Bool, timeZoneOffset: String? = nil, showsAllDayRange: Bool = false,
                                 calendar: Calendar? = nil) -> some View {
        VStack(alignment: .trailing, spacing: EquinoxDesign.spacingMicro) {
            EventDatePicker(title: title, selection: selection, range: range, showsTime: showsTime,
                            calendar: calendar ?? dateFieldCalendar, localCalendar: appState.displayCalendar, today: appState.events.todayDate,
                            weekStartWeekday: appState.preferences.weekStartWeekday,
                            metrics: metrics,
                            guides: CalendarGridGuides(preferences: appState.preferences, weekStartWeekday: appState.preferences.weekStartWeekday),
                            showsAllDayRange: showsAllDayRange,
                            onPresentationChange: { isDatePickerPresented = $0 })
            if let timeZoneOffset {
                Text(verbatim: timeZoneOffset)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
    }

    private var modifiableCalendars: [SelectableCalendar] {
        guard appState.events.calendarAccessStatus.isAuthorized else { return [] }
        return appState.events.calendarEntries.compactMap(\.calendar).filter(\.allowsContentModifications)
    }

    private var modifiableCalendarIdentifiers: [String] {
        modifiableCalendars.map(\.id)
    }

    private var recurrenceCalendar: Calendar {
        .equinoxGregorian(locale: appState.displayCalendar.locale ?? .autoupdatingCurrent, timeZone: .gmt)
    }

    private var recurrenceRange: ClosedRange<Date> {
        let first = CalendarDate(date: draft.startDate, calendar: dateFieldCalendar)
        return EventDraftDefaults.supportedDateRange(calendar: recurrenceCalendar, startingOn: first)
    }

    private var hasSkippedRecurrenceEnd: Bool {
        draft.recurrenceIndex > 0 && draft.recurrenceEndIndex == 1
            && !draft.effectiveRecurrenceEndDay(in: appState.calendar).exists(in: appState.calendar)
    }

    private var dateFieldCalendar: Calendar {
        draft.dateFieldCalendar(appState.displayCalendar)
    }

    private var supportedDates: ClosedRange<Date> {
        EventDraftDefaults.supportedDateRange(calendar: dateFieldCalendar)
    }

    private var supportedEndDates: ClosedRange<Date> {
        let days = supportedDates
        return days.lowerBound...days.upperBound.addingTimeInterval(draft.isAllDay ? 0 : 1)
    }

    private var endPickerRange: ClosedRange<Date> {
        guard draft.isAllDay else { return supportedEndDates }
        let first = CalendarDate(date: draft.startDate, calendar: dateFieldCalendar)
        return EventDraftDefaults.supportedDateRange(calendar: dateFieldCalendar, startingOn: first)
    }

    private var datesWithinSupportedRange: Bool {
        let limits = supportedEndDates
        return limits.contains(draft.startDate) && limits.contains(draft.endDate)
    }

    private var dateValidationMessage: String {
        guard datesWithinSupportedRange else { return CalendarStoreError.dateOutsideSupportedRange.localizedDescription }
        guard draft.isAllDay else {
            return String(localized: "Choose an end after the start.", bundle: .equinox,
                          comment: "A timed event must have a positive duration")
        }
        guard draft.endDate >= dateFieldCalendar.startOfDay(for: draft.startDate) else {
            return String(localized: "Choose an end day on or after the start day.", bundle: .equinox,
                          comment: "An all-day event includes both selected days")
        }
        return CalendarStoreError.skippedDate.localizedDescription
    }

    private var selectedCalendarIdentifier: String? {
        draft.calendarSelection.selectedIdentifier(in: modifiableCalendarIdentifiers)
    }

    private var normalizedDates: (start: Date, end: Date)? {
        guard datesWithinSupportedRange else { return nil }
        return EventDraftDefaults.normalizedDates(calendar: appState.calendar, start: draft.startDate,
                                                  end: draft.endDate, isAllDay: draft.isAllDay, dateFieldCalendar: dateFieldCalendar)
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
            saveError = .calendar(.emptyTitle)
            return
        }
        guard let normalizedDates else { return }
        let trimmedNotes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let eventURL: URL?
        switch validatedLink {
        case .success(let link):
            eventURL = link
        case .failure:
            saveError = nil
            didSubmitInvalidLink = true
            draft.isDetailsExpanded = true
            focusedField = .link
            return
        }

        var recurrence: RecurrenceDraft?
        if draft.recurrenceIndex > 0 {
            let recurrenceEnd: Date
            if draft.recurrenceEndIndex == 1 {
                guard !hasSkippedRecurrenceEnd else { return }
                let lastDay = draft.effectiveRecurrenceEndDay(in: appState.calendar)
                guard let normalizedEnd = EventDraftDefaults.normalizedRecurrenceEnd(
                    calendar: appState.calendar,
                    eventStart: normalizedDates.start,
                    selectedEnd: lastDay.date(in: appState.calendar)
                ) else {
                    saveError = .calendar(.invalidRecurrenceEnd)
                    return
                }
                recurrenceEnd = normalizedEnd
            } else {
                recurrenceEnd = normalizedDates.start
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
                draft.requiresSaveVerification = false
                saveError = CalendarErrorMessage(error)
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
    var localCalendar: Calendar? = nil
    let today: CalendarDate
    let weekStartWeekday: Int
    let metrics: SizeMetrics
    var guides = CalendarGridGuides()
    var showsAllDayRange = false
    let onPresentationChange: (Bool) -> Void
    @State private var isCalendarPresented = false

    var body: some View {
        let day = CalendarDate(date: selection, calendar: calendar)
        let locale = calendar.locale ?? .autoupdatingCurrent
        let fullDate = EquinoxFormatters.fullDate(day, locale: locale)
        let dateLabel = Text(verbatim: EquinoxFormatters.compactWeekdayDate(day, locale: locale))
        let dateWidth = metrics.sheetWidth / 3 + EquinoxDesign.spacingSM
        HStack(spacing: EquinoxDesign.spacingSM) {
            Text(title)
                .layoutPriority(1)
            HStack(spacing: EquinoxDesign.spacingSM) {
                Button {
                    isCalendarPresented = true
                } label: {
                    ViewThatFits(in: .horizontal) {
                        dateLabel.fixedSize()
                        dateLabel.fontWidth(.condensed).fixedSize()
                        Text(selection, format: .dateTime.weekday(.abbreviated).day(.twoDigits).month(.twoDigits).year()).fixedSize()
                        Text(selection, format: .dateTime.day(.twoDigits).month(.twoDigits).year())
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    // Keep the time fields aligned as the month name changes.
                    .frame(minWidth: 0, idealWidth: dateWidth, maxWidth: dateWidth)
                }
                .buttonStyle(EquinoxButtonStyle())
                .help(fullDate)
                .accessibilityLabel(title)
                .accessibilityValue(fullDate)
                .popover(isPresented: $isCalendarPresented, arrowEdge: .trailing) {
                    EventDateCalendar(selection: $selection, range: range, calendar: calendar, localCalendar: localCalendar, today: today,
                                      weekStartWeekday: weekStartWeekday, metrics: metrics, guides: guides,
                                      showsAllDayRange: showsAllDayRange,
                                      onClose: { isCalendarPresented = false })
                }
                if showsTime {
                    DatePicker(title, selection: $selection, in: range, displayedComponents: [.hourAndMinute])
                        .datePickerStyle(.field)
                        .labelsHidden()
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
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
    let localCalendar: Calendar
    let today: CalendarDate
    let weekStartWeekday: Int
    let metrics: SizeMetrics
    let guides: CalendarGridGuides
    /// The lower bound is the start of the all-day event when editing its inclusive end.
    let showsAllDayRange: Bool
    let onClose: () -> Void
    @State private var month: CalendarDate
    @State private var pendingYear: Int?
    @State private var browsedDay: CalendarDate?
    @FocusState private var isGridFocused: Bool
    @FocusState private var isEditingYear: Bool
    @State private var showsKeyboardFocus = false

    init(selection: Binding<Date>, range: ClosedRange<Date>, calendar: Calendar, localCalendar: Calendar? = nil, today: CalendarDate,
         weekStartWeekday: Int, metrics: SizeMetrics, guides: CalendarGridGuides = CalendarGridGuides(),
         showsAllDayRange: Bool = false, onClose: @escaping () -> Void) {
        _selection = selection
        self.range = range
        self.calendar = calendar
        self.localCalendar = localCalendar ?? calendar
        self.today = today
        self.weekStartWeekday = weekStartWeekday
        self.metrics = metrics
        self.guides = guides
        self.showsAllDayRange = showsAllDayRange
        self.onClose = onClose
        let initial = min(max(selection.wrappedValue, range.lowerBound), range.upperBound)
        _month = State(initialValue: CalendarDate(date: initial, calendar: calendar))
    }

    private var selectedDay: CalendarDate { CalendarDate(date: selection, calendar: calendar) }
    private var firstDay: CalendarDate { CalendarDate(date: range.lowerBound, calendar: calendar) }
    private var lastDay: CalendarDate { CalendarDate(date: range.upperBound, calendar: calendar) }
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
        let gridDates = dates
        let keyboardDay = keyboardDay(in: gridDates)
        let displayedDay = keyboardDay ?? selectedDay
        let eventDays = showsAllDayRange && displayedDay >= firstDay ? firstDay...displayedDay : nil
        VStack(spacing: EquinoxDesign.spacingSM) {
            monthHeader
            CalendarPickerGrid(dates: gridDates, calendar: calendar, weekStartWeekday: weekStartWeekday,
                               highlightedDate: keyboardDay, today: today, metrics: metrics, guides: guides) { day in
                dayButton(day, keyboardDay: keyboardDay, eventDays: eventDays)
            }
            .focusable()
            .focused($isGridFocused)
            .focusEffectDisabled()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "Calendar grid", bundle: .equinox, comment: ""))
            .accessibilityHint(String(localized: "Browse with the arrow keys. Press Return to choose or Escape to cancel.",
                                      bundle: .equinox, comment: "Keyboard controls for choosing an event date"))
            .onChange(of: isGridFocused) { _, focused in
                showsKeyboardFocus = focused && EquinoxAccessibility.showsKeyboardFocusOnEntry
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
                guard press.shortcutModifiers.isEmpty, let keyboardDay else { return .ignored }
                showsKeyboardFocus = true
                let offset: Int
                switch press.key {
                case .leftArrow: offset = -1
                case .rightArrow: offset = 1
                case .upArrow: offset = -7
                case .downArrow: offset = 7
                case .return:
                    choose(keyboardDay)
                    return .handled
                default: return .ignored
                }
                var next = keyboardDay.addingDays(offset)
                while next >= firstDay, next <= lastDay, !isSelectable(next) {
                    next = next.addingDays(offset)
                }
                if isSelectable(next) {
                    browsedDay = next
                    month = next
                }
                return .handled
            }
            Divider()
            footer(for: displayedDay, eventDays: eventDays)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(EquinoxDesign.spacingMD)
        .onAppear { isGridFocused = true }
        .onExitCommand(perform: onClose)
    }

    @ViewBuilder
    private func dayButton(_ day: CalendarDate, keyboardDay: CalendarDate?,
                           eventDays: ClosedRange<CalendarDate>?) -> some View {
        let selectable = isSelectable(day)
        let selected = day == selectedDay
        let isToday = day == today
        let startsEvent = showsAllDayRange && day == firstDay
        let inSpan = selectable && eventDays?.contains(day) == true
        // The highlight follows the date Return would apply. Only choose(_:) changes the draft.
        let highlighted = day == keyboardDay
        let isCandidate = highlighted && !selected
        let hasKeyboardFocus = highlighted && isGridFocused && showsKeyboardFocus
        let button = Button {
            choose(day)
        } label: {
            Text("\(day.day)")
                .font(EquinoxDesign.dayNumeralFont(size: metrics.fontSize, emphasized: highlighted || isToday || startsEvent))
                .foregroundStyle(highlighted ? EquinoxDesign.onAccentForeground : dayColor(day, isToday: isToday, inSpan: inSpan))
                .frame(width: metrics.cellSize, height: metrics.cellSize)
                .background {
                    if inSpan, let eventDays, eventDays.lowerBound != eventDays.upperBound {
                        let leading = startsEvent ? metrics.cellRadius : 0
                        let trailing = day == eventDays.upperBound ? metrics.cellRadius : 0
                        UnevenRoundedRectangle(topLeadingRadius: leading, bottomLeadingRadius: leading,
                                               bottomTrailingRadius: trailing, topTrailingRadius: trailing)
                            .fill(EquinoxDesign.ColorToken.accentSoft)
                            .frame(height: metrics.cellSize - EquinoxDesign.spacingXS)
                    }
                    CalendarDayHighlight(isToday: isToday, isSelected: highlighted, metrics: metrics)
                    if startsEvent && !highlighted && !isToday {
                        RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
                            .strokeBorder(EquinoxDesign.ColorToken.actionText, lineWidth: EquinoxDesign.selectionStrokeWidth)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PanelButtonStyle())
        .calendarPickerDayFocus(hasKeyboardFocus, metrics: metrics)
        .disabled(!selectable)
        .focusable(false)
        .accessibilityLabel(EquinoxFormatters.fullDate(day, locale: calendar.locale ?? .autoupdatingCurrent))
        .accessibilityValue([isToday ? String(localized: "Today", bundle: .equinox, comment: "") : nil,
                             startsEvent ? String(localized: "Event start", bundle: .equinox, comment: "First day in the all-day end date picker") : nil,
                             isCandidate ? String(localized: "Date to choose", bundle: .equinox, comment: "Unconfirmed date in the picker") : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
        if showsAllDayRange, selectable, let duration = allDayDuration(through: day) {
            button.help(String(format: String(localized: "The event would last %@.", bundle: .equinox,
                                              comment: "Duration if this day is chosen as the inclusive end"), duration))
        } else {
            button
        }
    }

    private func allDayDuration(through day: CalendarDate) -> String? {
        guard let interval = EventDraftDefaults.normalizedDates(calendar: localCalendar, start: range.lowerBound,
                                                                end: day.date(in: calendar), isAllDay: true, dateFieldCalendar: calendar) else { return nil }
        return EquinoxFormatters.eventDuration(from: interval.start, to: interval.end, isAllDay: true,
                                               calendar: localCalendar, locale: calendar.locale ?? EquinoxFormatters.appLocale)
    }

    private func footer(for day: CalendarDate, eventDays: ClosedRange<CalendarDate>?) -> some View {
        let locale = calendar.locale ?? .autoupdatingCurrent
        let previewing = day != selectedDay
        let fullDate = EquinoxFormatters.fullDate(day, locale: locale)
        return VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
            HStack(spacing: EquinoxDesign.spacingXS) {
                if let eventDays, let duration = allDayDuration(through: eventDays.upperBound) {
                    Text(verbatim: duration)
                        .font(.body.weight(.medium).monospacedDigit())
                        .accessibilityLabel(String(localized: "Duration", bundle: .equinox, comment: "Length of an event"))
                        .accessibilityValue(duration)
                } else {
                    let label = previewing
                        ? String(localized: "Date to choose", bundle: .equinox, comment: "Unconfirmed date in the picker")
                        : String(localized: "Selected date", bundle: .equinox, comment: "Date currently set in the event form")
                    let compact = EquinoxFormatters.compactWeekdayDate(day, locale: locale)
                    let short = Text(day.date(in: calendar), format: Date.FormatStyle(
                        locale: locale, calendar: calendar, timeZone: calendar.timeZone, capitalizationContext: .beginningOfSentence
                    ).weekday(.abbreviated).day().month(.abbreviated))
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: fullDate).fixedSize()
                        Text(verbatim: compact).fixedSize()
                        short.fixedSize()
                        short.fontWidth(.condensed)
                    }
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .accessibilityLabel(label)
                    .accessibilityValue(fullDate)
                    .help(fullDate)
                }
                Spacer(minLength: 0)
                if isSelectable(today) {
                    Button {
                        choose(today)
                    } label: {
                        Text(String(localized: "Today", bundle: .equinox, comment: ""))
                            .foregroundStyle(EquinoxDesign.ColorToken.actionText)
                    }
                    .buttonStyle(EquinoxButtonStyle(variant: .plain, size: .small))
                    .fixedSize()
                }
                if previewing {
                    Button {
                        choose(day)
                    } label: {
                        HStack(spacing: EquinoxDesign.spacingXS) {
                            Text(String(localized: "Choose", bundle: .equinox, comment: "Apply the proposed event date"))
                            Image(systemName: "return")
                                .imageScale(.small)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(EquinoxButtonStyle(variant: .prominent, size: .small))
                    .accessibilityValue(fullDate)
                    .fixedSize()
                }
            }
            .frame(minHeight: metrics.toolbarButtonSize)
            if let eventDays {
                let first = eventDays.lowerBound
                let last = eventDays.upperBound
                let dates = first == last ? EquinoxFormatters.compactWeekdayDate(first, locale: locale)
                    : EquinoxFormatters.dateRange(from: first, through: last, locale: locale)
                Text(verbatim: dates)
                    .font(.subheadline)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(previewing
                        ? String(localized: "Proposed event dates", bundle: .equinox, comment: "All-day range before confirming a new end")
                        : String(localized: "Event dates", bundle: .equinox, comment: "Inclusive date range in the all-day end picker"))
                    .accessibilityValue(dates)
            }
        }
        .frame(width: metrics.cellSize * 7, alignment: .leading)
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
                get: { pendingYear ?? month.year },
                set: { year in
                    if (firstDay.year...lastDay.year).contains(year) {
                        pendingYear = nil
                        month = boundedMonth(year: year, monthIndex: month.monthIndex)
                    } else {
                        // The first digits of a four-digit year are outside the picker range.
                        pendingYear = year
                    }
                }
            ), format: .number.grouping(.never))
            .focused($isEditingYear)
            .onSubmit(commitPendingYear)
            .onChange(of: isEditingYear) { _, editing in
                if !editing { commitPendingYear() }
            }
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(width: metrics.toolbarButtonSize + EquinoxDesign.spacingXL)
            .accessibilityLabel(yearTitle)
            Spacer(minLength: 0)
            CalendarMonthButtons(metrics: metrics, canGoBack: monthRange.contains(month.addingMonths(-1)),
                                 canGoForward: monthRange.contains(month.addingMonths(1))) { offset in
                month = month.addingMonths(offset)
            }
        }
    }

    private func commitPendingYear() {
        guard let year = pendingYear else { return }
        pendingYear = nil
        month = boundedMonth(year: year, monthIndex: month.monthIndex)
    }

    private func keyboardDay(in gridDates: [CalendarDate]) -> CalendarDate? {
        let anchor = min(max(browsedDay ?? selectedDay, firstDay), lastDay)
        if month.addingMonths(0) == anchor.addingMonths(0), isSelectable(anchor) { return anchor }
        let days = gridDates.filter { $0.monthIndex == month.monthIndex }
        return days.first { $0.day >= anchor.day && isSelectable($0) } ?? days.last(where: isSelectable)
    }

    private func dayColor(_ day: CalendarDate, isToday: Bool, inSpan: Bool) -> Color {
        if isToday { return EquinoxDesign.ColorToken.presentText }
        return inSpan || day.monthIndex == month.monthIndex ? .primary : EquinoxDesign.ColorToken.textSecondary
    }

    private func boundedMonth(year: Int, monthIndex: Int) -> CalendarDate {
        let proposed = CalendarDate(year: min(max(year, firstDay.year), lastDay.year), monthIndex: monthIndex, day: 1)
        return min(max(proposed, monthRange.lowerBound), monthRange.upperBound)
    }

    private func isSelectable(_ day: CalendarDate) -> Bool {
        // The range's actual endpoint can be the exclusive midnight after the last supported date.
        guard day >= firstDay, day <= lastDay else { return false }
        if day == lastDay, !day.isValid { return true }
        return day.exists(in: calendar) && (calendar.timeZone == localCalendar.timeZone || day.exists(in: localCalendar))
    }

    private func choose(_ day: CalendarDate) {
        guard isSelectable(day) else { return }
        if day == lastDay, range.upperBound == calendar.startOfDay(for: range.upperBound) {
            selection = range.upperBound
        } else {
            // Confirming the displayed day can commit a suggested repeat end. Keep the exact time on that day.
            let chosen = day == selectedDay ? selection : EventDraftDefaults.replacingDay(of: selection, with: day, calendar: calendar)
            selection = min(max(chosen, range.lowerBound), range.upperBound)
        }
        onClose()
    }
}
