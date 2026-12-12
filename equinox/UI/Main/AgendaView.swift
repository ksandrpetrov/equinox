import SwiftUI

enum AgendaContentState: Equatable {
    case hidden
    case loading
    case empty
    case content

    @MainActor
    static func resolve(for appState: AppState, hasVisibleEvents: Bool) -> Self {
        resolve(
            accessStatus: appState.events.calendarAccessStatus,
            hasCompletedInitialLoad: appState.events.hasCompletedInitialEventLoad,
            hasFetchError: appState.events.lastFetchError != nil,
            hasVisibleEvents: hasVisibleEvents,
            hasSelectedCalendars: appState.events.hasSelectedCalendars,
            showEmptyDays: appState.preferences.showDaysWithNoEvents
        )
    }

    /// Show a separate refresh notice if the failure also affects cached events,
    /// or if the empty agenda isn't on screen to offer a retry.
    @MainActor
    static func inlineFetchError(for appState: AppState) -> String? {
        guard let error = appState.events.lastFetchError,
              appState.preferences.showsAgenda, appState.layout.panelAgendaMaxHeight > 0,
              appState.events.eventsByDate.isEmpty,
              resolve(for: appState, hasVisibleEvents: false) == .empty else { return nil }
        return error.text
    }

    static func resolve(
        accessStatus: CalendarAccessStatus,
        hasCompletedInitialLoad: Bool,
        hasFetchError: Bool,
        hasVisibleEvents: Bool,
        hasSelectedCalendars: Bool = true,
        showEmptyDays: Bool = false
    ) -> AgendaContentState {
        guard accessStatus == .authorized, hasSelectedCalendars else {
            return .hidden
        }
        if hasCompletedInitialLoad {
            return hasVisibleEvents || showEmptyDays ? .content : .empty
        }
        return hasFetchError ? .hidden : .loading
    }
}

struct AgendaView: View {
    @Bindable var appState: AppState
    let metrics: SizeMetrics
    let height: CGFloat

    @State private var pendingDelete: DayEvent?
    @State private var scrollCoordinator = AgendaScrollCoordinator()
    @State private var sectionHeaderHeight: CGFloat = 0
    @Namespace private var scrollViewport

    private var prefs: PreferencesStore { appState.preferences }
    private var backgroundStyle: BackgroundStyle {
        BackgroundStyle(rawValue: prefs.backgroundStyle) ?? .glass
    }

    private var pendingDeletionIsUnavailable: Bool {
        guard let pendingDelete else { return false }
        return appState.deletableAgendaEvent(matching: pendingDelete) == nil
    }

    var body: some View {
        let displayRange = scrollCoordinator.displayRange(anchor: appState.events.todayDate)
        let sections = AgendaSections.sections(
            from: displayRange.first, through: displayRange.last, pinnedDate: appState.events.selectedDate,
            showEmptyDays: prefs.showDaysWithNoEvents, eventsFor: appState.events.events(for:)
        )
        let contentState = AgendaContentState.resolve(for: appState, hasVisibleEvents: sections.contains { !$0.events.isEmpty })
        let showsCalendarNames = appState.events.calendarEntries.lazy.compactMap(\.calendar)
            .filter(\.isSelected).prefix(2).count > 1
        let calendarTitles = EquinoxFormatters.calendarTitlesWithSource(in: appState.events.calendarEntries)
        let calendar = appState.displayCalendar
        let today = appState.events.todayDate
        let detail = appState.panel.eventInDetailDrawer
        let focusedEventID = contentState == .content && appState.events.selectedDate == today
            ? AgendaFocus.focusEventID(from: today, in: sections, now: appState.events.currentTime)
            : nil
        VStack(spacing: 0) {
            switch contentState {
            case .hidden:
                Color.clear
            case .loading:
                loadingAgenda
            case .empty:
                emptyAgenda(range: displayRange)
            case .content:
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: EquinoxDesign.spacingXS, pinnedViews: [.sectionHeaders]) {
                        agendaBoundaryMarker(displayRange.first)
                        ForEach(sections, id: \.date) { section in
                            Section {
                                dayRows(for: section.events) { event, showsTimeColumn in
                                    AgendaEventCard(
                                        event: event,
                                        metrics: metrics,
                                        showLocation: prefs.showLocation,
                                        now: appState.events.currentTime,
                                        calendar: calendar,
                                        showsTimeColumn: showsTimeColumn,
                                        showsCalendarName: showsCalendarNames,
                                        calendarTitleWithSource: calendarTitles[event.calendarIdentifier],
                                        isFocusedEvent: event.id == focusedEventID,
                                        isNextMeeting: event.id == appState.events.nextUrgentMeetingID,
                                        showsDetails: detail?.id == event.id && detail?.calendarIdentifier == event.calendarIdentifier,
                                        onTap: { appState.presentEventDetails(event) }
                                    )
                                    .id(AgendaScrollTarget.event(id: event.id, julian: section.date.julian))
                                    .contextMenu {
                                        Button(String(localized: "Show Details", bundle: .equinox, comment: "Agenda context menu")) {
                                            appState.presentEventDetails(event)
                                        }
                                        if appState.visibleDeletionTarget(for: event) != nil {
                                            Button(String(localized: "Delete…", bundle: .equinox, comment: ""), role: .destructive) {
                                                pendingDelete = appState.deletableAgendaEvent(matching: event)
                                            }
                                        }
                                    }
                                }
                            } header: {
                                dayHeader(for: section.date, events: section.events,
                                          emptyStatus: section.events.isEmpty ? emptyDayStatus(for: section.date) : nil)
                                    .id(AgendaScrollTarget.day(julian: section.date.julian))
                                    .background {
                                        GeometryReader { geometry in
                                            Color.clear.preference(
                                                key: AgendaSectionFramesKey.self,
                                                value: [section.date: geometry.frame(in: .named(scrollViewport))]
                                            )
                                        }
                                    }
                            } footer: {
                                if section.date != sections.last?.date {
                                    SettingsDivider()
                                        .padding(.horizontal, EquinoxDesign.spacingSM)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        agendaBoundaryMarker(displayRange.last)
                    }
                    .scrollTargetLayout()
                }
                .accessibilityLabel(String(localized: "Agenda", bundle: .equinox, comment: "Scrollable schedule"))
                .coordinateSpace(name: scrollViewport)
                .scrollPosition(id: $scrollCoordinator.scrolledTarget, anchor: agendaScrollAnchor)
                .overlayPreferenceValue(AgendaSectionFramesKey.self) { frames in
                    let observation = AgendaViewportObservation(
                        visibleDate: AgendaSections.topVisibleDate(headerOffsets: frames.mapValues { Double($0.minY) }),
                        headerHeight: frames.values.map(\.height).max() ?? 0
                    )
                    Color.clear
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .task(id: observation) { @MainActor in
                            // Applying geometry can change the scroll anchor and selection.
                            // Leave the layout pass first; newer frames cancel stale work.
                            await Task.yield()
                            guard !Task.isCancelled else { return }
                            let measuredHeight = observation.headerHeight
                            if measuredHeight > 0, sectionHeaderHeight != measuredHeight {
                                sectionHeaderHeight = measuredHeight
                            }
                            scrollCoordinator.updateVisibleDate(
                                observation.visibleDate,
                                events: appState.events
                            )
                        }
                }
                .onChange(of: scrollCoordinator.scrolledTarget) { _, target in
                    scrollCoordinator.handleAgendaScroll(to: target, anchor: appState.events.todayDate, events: appState.events)
                }
                .onScrollPhaseChange { _, newPhase in
                    if newPhase == .interacting {
                        scrollCoordinator.beginUserScroll(events: appState.events)
                    } else if newPhase == .idle {
                        scrollCoordinator.commitScrollSettle(events: appState.events)
                    }
                }
            }
        }
        .frame(height: contentState == .hidden ? 0 : height)
        .background(EquinoxDesign.ColorToken.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous))
        .padding(.top, contentState == .hidden ? 0 : EquinoxDesign.sectionSpacing)
        .onAppear {
            scrollCoordinator.bootstrapRangeIfNeeded(anchor: appState.events.todayDate)
            scrollCoordinator.ensureDateInRange(appState.events.selectedDate, anchor: appState.events.todayDate)
            scrollCoordinator.commitAgendaToCoordinator(appState.events, anchor: appState.events.todayDate)
            if contentState == .content {
                scrollCoordinator.scrollToFocus(events: appState.events)
            }
        }
        .onChange(of: contentState) { _, state in
            if state == .content {
                scrollCoordinator.scrollToFocus(events: appState.events)
            }
        }
        .onChange(of: appState.events.agendaScrollToken) { _, _ in
            scrollCoordinator.scheduleScrollToFocus(events: appState.events)
        }
        .onChange(of: pendingDeletionIsUnavailable) { _, unavailable in
            if unavailable { pendingDelete = nil }
        }
        .sheet(item: $pendingDelete) { pending in
            if let current = appState.deletableAgendaEvent(matching: pending) {
                EventDeletionConfirmation(
                    event: current, calendar: appState.calendar,
                    calendarTitleWithSource: calendarTitles[current.calendarIdentifier],
                    onConfirm: {
                        pendingDelete = nil
                        Task { await appState.deleteEventFromAgenda(current) }
                    },
                    onCancel: { pendingDelete = nil }
                )
                .equinoxSheetPresentation(style: backgroundStyle)
            }
        }
    }

    @ViewBuilder
    private func dayRows<Row: View>(
        for events: [DayEvent], @ViewBuilder row: @escaping (DayEvent, Bool) -> Row
    ) -> some View {
        // CalendarStore puts all-day events and full-day slots before timed entries.
        let allDay = events.prefix(while: \.displaysAsAllDay)
        let groupsAllDay = allDay.count > 1
        if groupsAllDay {
            AgendaAllDayGroup(events: allDay, metrics: metrics) { row($0, false) }
        }
        ForEach(events.dropFirst(groupsAllDay ? allDay.count : 0)) { row($0, true) }
    }

    private var agendaScrollAnchor: UnitPoint {
        if case .event = scrollCoordinator.requestedTarget {
            guard height > 0 else { return .top }
            return UnitPoint(x: 0.5, y: min(0.5, agendaHeaderClearance / height))
        }
        return .top
    }

    private func agendaBoundaryMarker(_ date: CalendarDate) -> some View {
        Color.clear
            .frame(height: EquinoxDesign.spacingMicro)
            .id(AgendaScrollTarget.boundary(julian: date.julian))
            .accessibilityHidden(true)
    }

    private var agendaHeaderClearance: CGFloat {
        max(sectionHeaderHeight, estimatedSectionHeaderHeight) + EquinoxDesign.spacingXS
    }

    private var headerVerticalPadding: CGFloat {
        // Share the height above the minimum between the top and bottom insets.
        min(EquinoxDesign.spacingSM, EquinoxDesign.spacingXS + max(0, height - AgendaLayout.minHeight) / 2)
    }

    private var estimatedSectionHeaderHeight: CGFloat {
        metrics.fontSize
            + 1
            + EquinoxDesign.spacingSM
            + headerVerticalPadding * 2
            + EquinoxDesign.spacingXS
    }

    private var emptyEventMessage: String {
        if appState.events.lastFetchError != nil {
            return String(localized: "Events unavailable", bundle: .equinox, comment: "The last refresh failed and no events are cached")
        }
        return String(localized: "No events", bundle: .equinox, comment: "Agenda empty day")
    }

    private func emptyDayStatus(for date: CalendarDate) -> String? {
        if appState.events.lastFetchError != nil {
            // The panel already offers a retry. Only the selected day needs a local explanation.
            return date == appState.events.selectedDate ? emptyEventMessage : nil
        }
        return appState.events.knownEvents(for: date) != nil ? emptyEventMessage : nil
    }

    private func dayHeader(for date: CalendarDate, events: [DayEvent], emptyStatus: String? = nil) -> some View {
        let isSelected = date == appState.events.selectedDate
        let repeatsEmptyStatus = !isSelected && emptyStatus != nil && prefs.showDaysWithNoEvents
            && appState.events.knownEvents(for: date.addingDays(-1))?.isEmpty == true
        return HStack(spacing: 0) {
            AgendaSectionHeader(
                date: date, calendar: appState.displayCalendar, now: appState.events.currentTime,
                metrics: metrics, eventCount: events.count, isSelected: isSelected, emptyStatus: emptyStatus,
                repeatsEmptyStatus: repeatsEmptyStatus,
                showsCurrentTime: date == appState.events.todayDate && events.last?.displaysAsAllDay == false,
                verticalPadding: headerVerticalPadding
            )
            if events.isEmpty && isSelected {
                newEventButton(for: date)
                    .padding(.trailing, EquinoxDesign.spacingSM)
            }
        }
        // Moving the selection between empty days must not move the rows below the action.
        .frame(minHeight: events.isEmpty ? metrics.toolbarButtonSize : nil)
        .background(EquinoxDesign.ColorToken.surfaceRaised)
    }

    private func newEventButton(for date: CalendarDate) -> some View {
        PanelIconButton(
            symbol: appState.panel.newEventAction.symbol,
            help: appState.panel.newEventAction.title,
            buttonSize: metrics.toolbarButtonSize
        ) {
            appState.presentNewEvent(on: date)
        }
    }

    private var loadingMessage: String {
        String(localized: "Loading events", bundle: .equinox, comment: "Agenda loading state")
    }

    private var loadingAgenda: some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(loadingMessage)
            Text(loadingMessage)
                .font(.callout)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyAgenda(range: (first: CalendarDate, last: CalendarDate)) -> some View {
        let error = AgendaContentState.inlineFetchError(for: appState)
        let hasFailure = appState.events.lastFetchError != nil
        let days = range.first.julian..<(range.last.julian + 1)
        let isLoadingRange = !hasFailure && !appState.events.fetchedDayJulians.contains(integersIn: days)
        let title = Text(isLoadingRange ? loadingMessage : emptyEventMessage)
            .font(.headline)
            .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
        let detail = Text(error ?? EquinoxFormatters.dateRange(
            from: range.first, through: range.last, locale: appState.displayCalendar.locale ?? .autoupdatingCurrent
        ))
        .font(.callout)
        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        let message = VStack(spacing: EquinoxDesign.spacingXS) {
            title
            detail
        }
        .accessibilityElement(children: .combine)

        return VStack(spacing: 0) {
            dayHeader(for: appState.events.selectedDate, events: [])

            ViewThatFits(in: .vertical) {
                if isLoadingRange {
                    // A slow refresh already shows progress beside the month.
                    message
                } else {
                    let action = emptyAgendaAction(last: range.last, offersRetry: error != nil)
                    VStack(spacing: EquinoxDesign.spacingSM) {
                        Image(systemName: hasFailure ? "calendar.badge.exclamationmark" : "calendar")
                            .font(.title)
                            .foregroundStyle(hasFailure ? EquinoxDesign.ColorToken.warningText : EquinoxDesign.ColorToken.textSecondary)
                            .accessibilityHidden(true)
                        message
                        action
                    }
                    VStack(spacing: EquinoxDesign.spacingSM) {
                        message
                        action
                    }
                    // At the minimum height, keep the heading and retry action in sight.
                    VStack(spacing: EquinoxDesign.spacingXS) {
                        HStack(spacing: EquinoxDesign.spacingSM) {
                            title
                            action
                        }
                        ViewThatFits(in: .vertical) {
                            detail
                            ScrollView { detail }
                        }
                    }
                }
            }
            .multilineTextAlignment(.center)
            .buttonStyle(EquinoxButtonStyle())
            .padding(.horizontal, EquinoxDesign.spacingMD)
            .padding(.bottom, EquinoxDesign.spacingSM)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func emptyAgendaAction(last: CalendarDate, offersRetry: Bool) -> some View {
        if offersRetry {
            Button(String(localized: "Retry", bundle: .equinox, comment: "Retry loading events")) {
                appState.retryFetchEvents()
            }
            .disabled(appState.events.isFetchingEvents)
        } else if appState.events.lastFetchError == nil {
            Button(String(localized: "Show next 30 days", bundle: .equinox, comment: "Extend empty agenda range")) {
                scrollCoordinator.extendRangeIfNeeded(for: last, anchor: appState.events.todayDate)
                scrollCoordinator.commitAgendaToCoordinator(appState.events, anchor: appState.events.todayDate)
            }
            .disabled(appState.events.isFetchingEvents || last == CalendarDate.maximumSupported)
        }
    }
}

private struct AgendaViewportObservation: Equatable {
    let visibleDate: CalendarDate?
    let headerHeight: CGFloat
}

struct AgendaSectionFramesKey: PreferenceKey {
    static let defaultValue: [CalendarDate: CGRect] = [:]

    static func reduce(value: inout [CalendarDate: CGRect], nextValue: () -> [CalendarDate: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
