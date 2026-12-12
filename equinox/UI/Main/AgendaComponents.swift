import SwiftUI

/// Keep the relative day when the clock or the event count leaves little space.
struct AgendaDayTitle: View {
    let date: CalendarDate
    let locale: Locale
    let relative: String?

    var body: some View {
        let weekday = EquinoxFormatters.agendaWeekday(date, locale: locale,
                                                      capitalization: relative == nil ? .beginningOfSentence : .middleOfSentence)
        ViewThatFits(in: .horizontal) {
            if let relative { Text(verbatim: "\(relative), \(weekday)").fixedSize() }
            Text(verbatim: relative ?? weekday)
        }
    }
}

struct AgendaSectionHeader: View {
    let date: CalendarDate
    let calendar: Calendar
    let now: Date
    let metrics: SizeMetrics
    let eventCount: Int
    let isSelected: Bool
    var emptyStatus: String?
    var repeatsEmptyStatus = false
    var showsCurrentTime = false
    var verticalPadding = EquinoxDesign.spacingSM
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let locale = calendar.locale ?? .autoupdatingCurrent
        let isEmphasized = eventCount > 0 || isSelected
        let isToday = date == CalendarDate(date: now, calendar: calendar)
        let dateColor = isToday ? EquinoxDesign.ColorToken.presentText : EquinoxDesign.ColorToken.textSecondary

        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(EquinoxFormatters.agendaHeader(date, locale: locale))
                .font(EquinoxDesign.agendaSectionSubtitleFont(size: metrics.fontSize))
                .foregroundStyle(isSelected ? EquinoxDesign.onAccentForeground : dateColor)
                .background {
                    if isSelected {
                        CalendarDayHighlight(isToday: isToday, isSelected: true, metrics: metrics)
                            .padding(.horizontal, -(EquinoxDesign.spacingXS + EquinoxDesign.spacingMicro))
                            .padding(.vertical, -EquinoxDesign.spacingMicro)
                    }
                }
                .frame(width: metrics.agendaTimeColumnWidth, alignment: .trailing)
            AgendaDayTitle(date: date, locale: locale,
                           relative: EquinoxFormatters.relativeDayLabel(date, now: now, calendar: calendar))
                .font(EquinoxDesign.agendaSectionTitleFont(size: metrics.fontSize, emphasized: isEmphasized))
                .foregroundStyle(isEmphasized ? EquinoxDesign.ColorToken.textPrimary : EquinoxDesign.ColorToken.textSecondary)
                .padding(.leading, metrics.agendaTimelineColumnWidth + EquinoxDesign.spacingXS)
            if showsCurrentTime {
                let time = EquinoxFormatters.shortTime(now, timeZone: calendar.timeZone)
                let description = String(format: String(localized: "Current time, %@", bundle: .equinox,
                                                        comment: "Clock in today's agenda heading"), time)
                Label {
                    Text(verbatim: time)
                } icon: {
                    Image(systemName: "clock")
                }
                .font(EquinoxDesign.monoTimeFont(size: metrics.agendaTimeFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .fixedSize()
                .padding(.leading, EquinoxDesign.spacingSM)
                .accessibilityLabel(description)
                .help(description)
            }
            Spacer(minLength: EquinoxDesign.spacingXS)
            Group {
                if eventCount > 0 {
                    Text(verbatim: EquinoxFormatters.eventCount(eventCount))
                } else if let emptyStatus {
                    if repeatsEmptyStatus {
                        Text(verbatim: "—")
                            .accessibilityLabel(Text(verbatim: emptyStatus))
                            .help(emptyStatus)
                    } else {
                        Text(verbatim: emptyStatus)
                    }
                }
            }
            .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .multilineTextAlignment(.trailing)
        }
        .padding(.leading, EquinoxDesign.spacingXS)
        // Leave the count clear of the overlay scroll indicator.
        .padding(.trailing, EquinoxDesign.spacingLG)
        .padding(.vertical, verticalPadding)
        .opacity(isEnabled ? 1 : EquinoxDesign.StateOpacity.disabled)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct AgendaAllDayGroup<Row: View>: View {
    let events: ArraySlice<DayEvent>
    let metrics: SizeMetrics
    @ViewBuilder let row: (DayEvent) -> Row
    @State private var isExpanded = true

    var body: some View {
        let title = String(localized: "All-day", bundle: .equinox, comment: "All-day agenda group")
        let count = events.count.formatted(.number.locale(EquinoxFormatters.appLocale))
        DisclosureGroup(isExpanded: $isExpanded) {
            LazyVStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                ForEach(events, content: row)
            }
        } label: {
            HStack(spacing: EquinoxDesign.spacingXS) {
                Text(title)
                Text(verbatim: "(\(count))")
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
            .padding(.leading, metrics.agendaTimelineColumnWidth - EquinoxDesign.spacingXS)
            .frame(maxWidth: .infinity, minHeight: metrics.agendaRowMinHeight, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { isExpanded.toggle() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, EquinoxFormatters.eventCount(events.count)].joined(separator: ", "))
        }
        // Keep calendar stripes and titles in the same columns as the timed rows.
        .padding(.leading, metrics.agendaTimeColumnWidth)
    }
}

struct AgendaTimelineMarker: View {
    let calendarColor: Color
    let isEmphasized: Bool
    let width: CGFloat

    var body: some View {
        EventStripeView(
            color: calendarColor,
            width: isEmphasized ? EquinoxDesign.EventStripe.widthHero : EquinoxDesign.EventStripe.width
        )
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .accessibilityHidden(true)
    }
}

struct AgendaRowColumns<Content: View>: View {
    let time: String?
    let subtitle: String?
    let metrics: SizeMetrics
    let calendarColor: Color
    let isEmphasized: Bool
    var isInstant = false
    var usesSecondaryTime = false
    var clockOffsets: (start: String, end: String)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let time {
                timeColumn(time)
                    .padding(.trailing, metrics.agendaTimelineColumnWidth)
                    .overlay(alignment: .trailing) {
                        if isInstant { instantMarker }
                    }
            }
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, EquinoxDesign.spacingXS + (time == nil ? metrics.agendaTimelineColumnWidth : 0))
                .padding(.trailing, EquinoxDesign.spacingSM)
        }
        .overlay(alignment: .leading) {
            if !isInstant {
                AgendaTimelineMarker(calendarColor: calendarColor, isEmphasized: isEmphasized,
                                     width: metrics.agendaTimelineColumnWidth)
                    .padding(.leading, time == nil ? 0 : metrics.agendaTimeColumnWidth)
                    .allowsHitTesting(false)
            }
        }
        .padding(.vertical, time == nil ? EquinoxDesign.spacingMicro : EquinoxDesign.spacingXS)
        .frame(maxWidth: .infinity, minHeight: metrics.agendaRowMinHeight, alignment: .leading)
    }

    private var instantMarker: some View {
        CalendarColorDot(color: calendarColor, background: EquinoxDesign.ColorToken.surfaceRaised,
                         diameter: metrics.cellDotWidth + EquinoxDesign.spacingMicro)
            .frame(width: metrics.agendaTimelineColumnWidth)
            .allowsHitTesting(false)
    }

    private func timeColumn(_ time: String) -> some View {
        VStack(alignment: .trailing, spacing: EquinoxDesign.spacingMicro) {
            clockLabel(offset: clockOffsets?.start) {
                Text(verbatim: time)
                    .font(EquinoxDesign.monoTimeFont(size: metrics.agendaTimeFontSize))
                    .foregroundStyle(usesSecondaryTime || (subtitle == nil && !isInstant) ? EquinoxDesign.ColorToken.textSecondary : .primary)
            }
            if let subtitle {
                clockLabel(offset: clockOffsets?.end) {
                    Text(verbatim: subtitle)
                        .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                        .monospacedDigit()
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(EquinoxDesign.minimumReadableFontSize / metrics.agendaEventMetaFontSize)
        .frame(width: metrics.agendaTimeColumnWidth, alignment: .trailing)
    }

    @ViewBuilder
    private func clockLabel(offset: String?, @ViewBuilder time: () -> some View) -> some View {
        if let offset {
            let zone = Text(verbatim: offset)
                .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
                    time()
                    zone
                }
                .fixedSize()
                VStack(alignment: .trailing, spacing: 0) {
                    time()
                    zone
                }
            }
        } else {
            time()
        }
    }
}

struct AgendaEventCard: View {
    let event: DayEvent
    let metrics: SizeMetrics
    let showLocation: Bool
    let now: Date
    let calendar: Calendar
    var showsTimeColumn = true
    var showsCalendarName = false
    var calendarTitleWithSource: String?
    var isFocusedEvent = false
    var isNextMeeting = false
    var showsDetails = false
    var onTap: (() -> Void)? = nil

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    @State private var showsOpenError = false

    private var calendarColor: Color {
        event.swiftUIColor
    }

    private var isDeclined: Bool {
        event.participationStatus == .declined
    }

    private var usesSecondaryText: Bool {
        isDeclined || temporalState == .past
    }

    private var visibleLocation: String? {
        guard showLocation else { return nil }
        return JoinURLPresentation.location(event.location, joinURL: event.joinURL,
                                            sourceJoinURL: event.sourceJoinURL, showsProvider: true)?.title
    }

    var body: some View {
        let title = EquinoxFormatters.eventTitle(event.title)
        let schedule = [timeRangeString, EquinoxFormatters.eventDurationLabel(for: event, calendar: calendar)]
            .compactMap { $0 }.joined(separator: ", ")
        HStack(alignment: .center, spacing: 0) {
            Group {
                if showsDetails {
                    rowLabel(title: title)
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isSelected)
                } else {
                    Button { onTap?() } label: { rowLabel(title: title) }
                        .buttonStyle(.plain)
                        .accessibilityHint(String(localized: "Show event details.", bundle: .equinox, comment: "Agenda event hint"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(eventAccessibilityLabel(title: title, schedule: schedule))
            .help(eventHelp(title: title, schedule: schedule))

            if let url = event.joinURL {
                EquinoxJoinButton(
                    url: url, accessibilityTitle: EquinoxFormatters.joinMeetingLabel(for: event, calendar: calendar, calendarTitle: calendarTitle),
                    metrics: metrics, variant: .compact(isNextMeeting: isNextMeeting, showsDetails: showsDetails),
                    isUrgent: MeetingIndicator.isJoinActionUrgent(event, now: now, calendar: calendar)
                ) {
                    showsOpenError = !URLOpener.open(url, fallback: event.sourceJoinURL)
                }
                .padding(.trailing, EquinoxDesign.spacingXS)
            }
        }
        .equinoxCard(style: timelineStyle, cornerRadius: EquinoxDesign.radiusSM, isHovered: isEnabled && isHovered)
        .padding(.horizontal, EquinoxDesign.spacingXS)
        .onHover { isHovered = $0 }
        .animation(EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion), value: isHovered)
        .alert(String(localized: "Could not open the link.", bundle: .equinox, comment: "URL open error"), isPresented: $showsOpenError) {
            Button(String(localized: "OK", bundle: .equinox, comment: "Dismiss alert"), role: .cancel) {}
        }
    }

    private var startsBeforeSlot: Bool { event.startDate < event.slotStartDate }
    private var endsAfterSlot: Bool { event.endDate > event.slotEndDate }
    private var isInstant: Bool { !event.displaysAsAllDay && event.startDate == event.endDate }

    private func rowLabel(title: String) -> some View {
        let labels = showsTimeColumn ? timeLabels : nil
        return AgendaRowColumns(time: labels?.time, subtitle: labels?.subtitle, metrics: metrics,
                                calendarColor: calendarColor, isEmphasized: isEmphasized, isInstant: isInstant,
                                usesSecondaryTime: usesSecondaryText, clockOffsets: clockOffsets) {
            eventContent(title: title)
        }
        .contentShape(Rectangle())
    }

    private var clockOffsets: (start: String, end: String)? {
        // A clipped row shows just its real start or end, followed by a word such as “Ends”.
        guard showsTimeColumn, !event.displaysAsAllDay, !startsBeforeSlot, !endsAfterSlot else { return nil }
        return EquinoxFormatters.clockChangeOffsets(from: event.startDate, to: event.endDate, timeZone: calendar.timeZone)
    }

    private var timelineStyle: EquinoxCardStyle {
        if showsDetails { return .selectedTimeline }
        return isHappeningNow ? .activeTimeline : .timeline
    }

    private var timeLabels: (time: String, subtitle: String?) {
        if event.displaysAsAllDay {
            return (String(localized: "All-day", bundle: .equinox, comment: ""), nil)
        }
        func time(_ date: Date) -> String { EquinoxFormatters.shortTime(date, timeZone: calendar.timeZone) }
        // A day boundary inside an event isn't its actual start or end.
        if startsBeforeSlot && !endsAfterSlot {
            return (time(event.slotEndDate), String(localized: "Ends", bundle: .equinox, comment: "Last day of an overnight event"))
        }
        if endsAfterSlot && !startsBeforeSlot {
            return (time(event.slotStartDate), String(localized: "Starts", bundle: .equinox, comment: "First day of an overnight event"))
        }
        return (time(event.slotStartDate), isInstant ? nil : time(event.slotEndDate))
    }

    private func eventContent(title: String) -> some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
            Text(verbatim: title)
                .font(EquinoxDesign.agendaEventTitleFont(
                    size: metrics.agendaEventTitleFontSize,
                    emphasized: isEmphasized
                ))
                .foregroundStyle(usesSecondaryText ? EquinoxDesign.ColorToken.textSecondary : .primary)
                .strikethrough(isDeclined)
                .lineLimit(showsTimeColumn ? 2 : 3)
                .fixedSize(horizontal: false, vertical: true)

            metadata
                .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var metadata: some View {
        // Another event can still be in progress when the next call is ready to join.
        let relative = isEmphasized || isNextMeeting ? relativeTimeString : nil
        let span = event.displaysAsAllDay && (startsBeforeSlot || endsAfterSlot)
            ? EquinoxFormatters.agendaDayRange(for: event, calendar: calendar) : nil
        let name = visibleCalendarTitle
        // Show the venue name here. Help and accessibility retain the rest of the directions.
        let location = visibleLocation?.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && (name == nil || ($0 != name && $0 != event.calendarTitle)) }
        let hasTiming = relative != nil || span != nil
        let hasDetails = name != nil || location != nil
        let timing = Group {
            if let relative {
                EventRelativeTimeLabel(text: relative, isCurrent: isHappeningNow)
            } else if let span {
                Text(verbatim: span).layoutPriority(1)
            }
        }
        let details = calendarAndLocation(name: name, location: location)
        let context = Group {
            if hasTiming && hasDetails {
                joinedMetadata(timing, details)
            } else {
                timing
                details
            }
        }
        if let status = event.knownParticipationStatus, let note = status.agendaNote {
            let response = HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
                Image(systemName: status.symbolName).accessibilityHidden(true)
                Text(verbatim: note)
            }
            .fontWeight(.medium)
            if hasTiming || hasDetails {
                joinedMetadata(context, response)
            } else {
                response
            }
        } else {
            context
        }
    }

    @ViewBuilder
    private func calendarAndLocation(name: String?, location: String?) -> some View {
        if let name {
            let label = Text(verbatim: name).truncationMode(.middle)
            if let location {
                joinedMetadata(label, Text(verbatim: location), allowsWrapping: calendarTitleWithSource != nil)
            } else {
                label
            }
        } else if let location {
            Text(verbatim: location)
        }
    }

    @ViewBuilder
    private func joinedMetadata(_ first: some View, _ second: some View, allowsWrapping: Bool = true) -> some View {
        let line = HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
            first
            Text(verbatim: "·")
            second
        }
        if allowsWrapping {
            ViewThatFits(in: .horizontal) {
                line.fixedSize()
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                    first
                    second
                }
            }
        } else {
            line
        }
    }

    private var visibleCalendarTitle: String? {
        guard showsCalendarName || differentiateWithoutColor || calendarTitleWithSource != nil,
              !calendarTitle.isEmpty else { return nil }
        return calendarTitle
    }

    private var calendarTitle: String { calendarTitleWithSource ?? event.calendarTitle }

    private var locationBesideCalendar: String? {
        visibleLocation.flatMap { $0 == event.calendarTitle || $0 == calendarTitle ? nil : $0 }
    }

    private func eventAccessibilityLabel(title: String, schedule: String) -> String {
        var parts = [title, schedule]
        if !calendarTitle.isEmpty { parts.append(calendarTitle) }
        if let locationBesideCalendar { parts.append(locationBesideCalendar) }
        if let status = event.knownParticipationStatus {
            parts.append(status.detailStatusLabel)
        }
        if let relativeTimeString {
            parts.append(relativeTimeString)
        }
        return parts.joined(separator: ", ")
    }

    private func eventHelp(title: String, schedule: String) -> String {
        var parts = [title, schedule]
        if let relativeTimeString { parts.append(relativeTimeString) }
        if let locationBesideCalendar { parts.append(locationBesideCalendar) }
        if !calendarTitle.isEmpty { parts.append(calendarTitle) }
        if let status = event.knownParticipationStatus { parts.append(status.detailStatusLabel) }
        return parts.joined(separator: " · ")
    }

    private var timeRangeString: String {
        if startsBeforeSlot || endsAfterSlot {
            return EquinoxFormatters.eventInterval(for: event, calendar: calendar)
        }
        if event.displaysAsAllDay { return String(localized: "All-day", bundle: .equinox, comment: "") }
        return EquinoxFormatters.timeRange(from: event.slotStartDate, to: event.slotEndDate, timeZone: calendar.timeZone)
    }

    private var relativeTimeString: String? {
        switch temporalState {
        case .ongoing:
            return EquinoxFormatters.timeRemaining(until: event.endDate, from: now, calendar: calendar)
        case .upcoming:
            return EquinoxFormatters.relativeTime(until: event.slotStartDate, from: now, calendar: calendar)
        case .notApplicable, .past:
            return nil
        }
    }

    private var isHappeningNow: Bool {
        temporalState == .ongoing
    }

    private var temporalState: AgendaEventTemporalState {
        AgendaFocus.temporalState(for: event, now: now)
    }

    private var isEmphasized: Bool {
        isHappeningNow || (isFocusedEvent && temporalState == .upcoming)
    }
}
