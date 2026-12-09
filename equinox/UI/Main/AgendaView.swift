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

    /// Keep a refresh failure above the grid if it also affects cached events,
    /// or if the empty agenda isn't on screen to offer a retry.
    @MainActor
    static func inlineFetchError(for appState: AppState) -> String? {
        guard let error = appState.events.lastFetchError,
              appState.preferences.showsAgenda, appState.layout.panelAgendaMaxHeight > 0,
              appState.events.eventsByDate.isEmpty,
              resolve(for: appState, hasVisibleEvents: false) == .empty else { return nil }
        return error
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
        let nextMeetingID = contentState == .content ? self.nextMeetingID(from: today) : nil
        VStack(spacing: 0) {
            if contentState != .hidden {
                AgendaHorizonControl(
                    heightRatio: agendaHeightBinding,
                    metrics: metrics,
                    onHide: { prefs.showsAgenda = false }
                )
            }

            Group {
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
                                    if section.events.isEmpty
                                        && (prefs.showDaysWithNoEvents || section.date == appState.events.selectedDate) {
                                        emptyDayRow(for: section.date)
                                    } else {
                                        ForEach(section.events) { event in
                                            AgendaEventCard(
                                                event: event,
                                                metrics: metrics,
                                                showLocation: prefs.showLocation,
                                                now: appState.events.currentTime,
                                                calendar: calendar,
                                                showsCalendarName: showsCalendarNames,
                                                calendarTitleWithSource: calendarTitles[event.calendarIdentifier],
                                                isFocusedEvent: event.id == focusedEventID,
                                                isNextMeeting: event.id == nextMeetingID,
                                                showsDetails: detail?.id == event.id && detail?.calendarIdentifier == event.calendarIdentifier,
                                                onTap: { appState.presentEventDetails(event) }
                                            )
                                            .id(AgendaScrollTarget.event(id: event.id, julian: section.date.julian))
                                            .contextMenu {
                                                Button(String(localized: "Show Details", bundle: .equinox, comment: "Agenda context menu")) {
                                                    appState.presentEventDetails(event)
                                                }
                                                if event.allowsDeletion {
                                                    Button(String(localized: "Delete…", bundle: .equinox, comment: ""), role: .destructive) {
                                                        pendingDelete = event
                                                    }
                                                }
                                            }
                                        }
                                    }
                                } header: {
                                    AgendaSectionHeader(
                                        date: section.date,
                                        calendar: calendar,
                                        now: appState.events.currentTime,
                                        metrics: metrics,
                                        eventCount: section.events.count,
                                        isSelected: section.date == appState.events.selectedDate
                                    )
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
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        LinearGradient(
                            colors: [.clear, EquinoxDesign.ColorToken.surfaceRaised],
                            startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: EquinoxDesign.spacingLG)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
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
        }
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
        .sheet(item: $pendingDelete) { pending in
            EventDeletionConfirmation(
                event: pending, calendar: appState.calendar,
                calendarTitleWithSource: calendarTitles[pending.calendarIdentifier],
                onConfirm: {
                    pendingDelete = nil
                    Task { await appState.deleteEventFromAgenda(pending) }
                },
                onCancel: {
                    pendingDelete = nil
                }
            )
            .equinoxSheetPresentation(style: backgroundStyle)
        }
    }

    private func nextMeetingID(from today: CalendarDate) -> String? {
        // A meeting within the join window can start just after midnight.
        for date in [today, today.addingDays(1)] {
            let calls = appState.events.events(for: date).filter { $0.joinURL != nil }
            if let id = AgendaFocus.focusEventID(in: calls, now: appState.events.currentTime) { return id }
        }
        return nil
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

    private var estimatedSectionHeaderHeight: CGFloat {
        metrics.fontSize
            + 1
            + EquinoxDesign.spacingSM
            + EquinoxDesign.spacingSM * 2
            + EquinoxDesign.spacingXS
    }

    private var emptyEventMessage: String {
        if appState.events.lastFetchError != nil {
            return String(localized: "Events unavailable", bundle: .equinox, comment: "The last refresh failed and no events are cached")
        }
        return String(localized: "No events", bundle: .equinox, comment: "Agenda empty day")
    }

    private func emptyDayRow(for date: CalendarDate) -> some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            Text(emptyEventMessage)
                .font(.callout)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            Spacer(minLength: 0)
            if date == appState.events.selectedDate {
                newEventButton(for: date)
            }
        }
        .padding(.horizontal, EquinoxDesign.spacingSM)
        .frame(minHeight: metrics.agendaRowMinHeight)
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

    private var loadingAgenda: some View {
        let label = String(localized: "Loading events", bundle: .equinox, comment: "Agenda initial loading state")
        return HStack(spacing: EquinoxDesign.spacingSM) {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(label)
            Text(label)
                .font(.callout)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyAgenda(range: (first: CalendarDate, last: CalendarDate)) -> some View {
        let error = AgendaContentState.inlineFetchError(for: appState)
        let hasFailure = appState.events.lastFetchError != nil
        let title = Text(emptyEventMessage)
            .font(.headline)
            .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
        let detail = Text(error ?? EquinoxFormatters.dateRange(
            from: range.first, through: range.last, locale: appState.displayCalendar.locale ?? .autoupdatingCurrent
        ))
        .font(.callout)
        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        let action = emptyAgendaAction(last: range.last, offersRetry: error != nil)
        let message = VStack(spacing: EquinoxDesign.spacingXS) {
            title
            detail
        }
        .accessibilityElement(children: .combine)

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                AgendaSectionHeader(
                    date: appState.events.selectedDate,
                    calendar: appState.displayCalendar,
                    now: appState.events.currentTime,
                    metrics: metrics,
                    eventCount: 0,
                    isSelected: true
                )
                newEventButton(for: appState.events.selectedDate)
                    .padding(.trailing, EquinoxDesign.spacingXS)
            }

            ViewThatFits(in: .vertical) {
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

    private var agendaHeightBinding: Binding<Double> {
        Binding(
            get: { prefs.agendaHeightRatio },
            set: { prefs.agendaHeightRatio = $0 }
        )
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
