import SwiftUI

struct AgendaSectionHeader: View {
    let date: CalendarDate
    let calendar: Calendar
    let now: Date
    let metrics: SizeMetrics
    let eventCount: Int
    let isSelected: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let locale = calendar.locale ?? .autoupdatingCurrent
        let dayTitle = EquinoxFormatters.relativeDayLabel(date, now: now, calendar: calendar)
            ?? EquinoxFormatters.agendaWeekday(date, locale: locale)

        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(EquinoxFormatters.agendaHeader(date, locale: locale))
                .font(EquinoxDesign.agendaSectionSubtitleFont(size: metrics.fontSize))
                .foregroundStyle(dateColor)
                .frame(width: metrics.agendaTimeColumnWidth, alignment: .trailing)
            Text(dayTitle)
                .font(EquinoxDesign.agendaSectionTitleFont(size: metrics.fontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
                .padding(.leading, metrics.agendaTimelineColumnWidth + EquinoxDesign.spacingXS)
            Spacer(minLength: EquinoxDesign.spacingXS)
            if eventCount > 0 {
                Text(EquinoxFormatters.eventCount(eventCount))
                    .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
        .padding(.leading, EquinoxDesign.spacingXS)
        .padding(.trailing, EquinoxDesign.spacingSM)
        .padding(.vertical, EquinoxDesign.spacingSM)
        .opacity(isEnabled ? 1 : EquinoxDesign.StateOpacity.disabled)
        // A pinned header covers the full width of the rows scrolling behind it.
        .background(EquinoxDesign.ColorToken.surfaceRaised)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var dateColor: Color {
        if date == CalendarDate(date: now, calendar: calendar) { return EquinoxDesign.ColorToken.presentText }
        return isSelected ? EquinoxDesign.ColorToken.actionText : EquinoxDesign.ColorToken.textSecondary
    }
}

struct AgendaHorizonControl: View {
    @Binding var heightRatio: Double
    let metrics: SizeMetrics
    let onHide: () -> Void

    var body: some View {
        Menu {
            presetButton(
                String(localized: "Standard height", bundle: .equinox, comment: "Standard agenda height"),
                ratio: AgendaLayout.defaultHeightRatio
            )
            presetButton(
                String(localized: "Expanded height", bundle: .equinox, comment: "Expanded agenda height"),
                ratio: AgendaLayout.maximumHeightRatio
            )
            Divider()
            Button(String(localized: "Hide agenda", bundle: .equinox, comment: "Agenda horizon action")) {
                onHide()
            }
        } label: {
            HStack {
                Text(String(localized: "Agenda", bundle: .equinox, comment: "Agenda section label"))
                    .font(.callout.weight(.semibold))
                Spacer()
                Image(systemName: "rectangle.expand.vertical")
                    .font(EquinoxDesign.panelIconFont(isSelected: false))
            }
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .padding(.horizontal, EquinoxDesign.spacingSM)
            .frame(height: metrics.toolbarButtonSize)
            .contentShape(Rectangle())
            .accessibilityRepresentation { Text(String(localized: "Adjust agenda height", bundle: .equinox, comment: "Agenda horizon accessibility")) }
        }
        .menuIndicator(.hidden)
        .buttonStyle(PanelButtonStyle())
        .help(String(localized: "Adjust agenda height", bundle: .equinox, comment: "Agenda horizon help"))
        .accessibilityLabel(String(localized: "Adjust agenda height", bundle: .equinox, comment: "Agenda horizon accessibility"))
    }

    private func presetButton(_ title: String, ratio: Double) -> some View {
        Button {
            heightRatio = ratio
        } label: {
            if abs(heightRatio - ratio) < 0.001 {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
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
    let time: String
    let subtitle: String?
    let metrics: SizeMetrics
    let calendarColor: Color
    let isEmphasized: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            timeColumn
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, metrics.agendaTimelineColumnWidth + EquinoxDesign.spacingXS)
                .padding(.trailing, EquinoxDesign.spacingSM)
        }
        .overlay(alignment: .leading) {
            AgendaTimelineMarker(calendarColor: calendarColor, isEmphasized: isEmphasized,
                                 width: metrics.agendaTimelineColumnWidth)
                .padding(.leading, metrics.agendaTimeColumnWidth)
                .allowsHitTesting(false)
        }
        .padding(.vertical, EquinoxDesign.spacingXS)
        .frame(maxWidth: .infinity, minHeight: metrics.agendaRowMinHeight, alignment: .leading)
    }

    private var timeColumn: some View {
        VStack(alignment: .trailing, spacing: EquinoxDesign.spacingMicro) {
            Text(verbatim: time)
                .font(EquinoxDesign.monoTimeFont(size: metrics.agendaTimeFontSize))
                .foregroundStyle(subtitle == nil ? EquinoxDesign.ColorToken.textSecondary : .primary)
            if let subtitle {
                Text(verbatim: subtitle)
                    .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                    .monospacedDigit()
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(EquinoxDesign.minimumReadableFontSize / metrics.agendaEventMetaFontSize)
        .frame(width: metrics.agendaTimeColumnWidth, alignment: .trailing)
    }
}

struct AgendaEventCard: View {
    let event: DayEvent
    let metrics: SizeMetrics
    let showLocation: Bool
    let now: Date
    let calendar: Calendar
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

    private var visibleLocation: String? {
        guard showLocation else { return nil }
        return JoinURLPresentation.location(event.location, joinURL: event.joinURL,
                                            sourceJoinURL: event.sourceJoinURL, showsProvider: true)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Group {
                if showsDetails {
                    rowLabel
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isSelected)
                } else {
                    Button { onTap?() } label: { rowLabel }
                        .buttonStyle(.plain)
                        .accessibilityHint(String(localized: "Show event details.", bundle: .equinox, comment: "Agenda event hint"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(eventAccessibilityLabel)
            .help(eventHelp)

            if let url = event.joinURL {
                EquinoxJoinButton(
                    url: url, eventTitle: event.title, metrics: metrics,
                    variant: .compact(isNextMeeting: isNextMeeting),
                    isUrgent: MeetingIndicator.isJoinActionUrgent(event, now: now, calendar: calendar)
                ) {
                    showsOpenError = !URLOpener.open(url, fallback: event.sourceJoinURL)
                }
                .padding(.trailing, EquinoxDesign.spacingXS)
            }
        }
        .equinoxCard(style: timelineStyle, isHovered: isEnabled && isHovered)
        .padding(.horizontal, EquinoxDesign.spacingXS)
        .onHover { isHovered = $0 }
        .animation(EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion), value: isHovered)
        .alert(String(localized: "Could not open the link.", bundle: .equinox, comment: "URL open error"), isPresented: $showsOpenError) {
            Button(String(localized: "OK", bundle: .equinox, comment: "Dismiss alert"), role: .cancel) {}
        }
    }

    private var startsBeforeSlot: Bool { event.startDate < event.slotStartDate }
    private var endsAfterSlot: Bool { event.endDate > event.slotEndDate }

    private var rowLabel: some View {
        let labels = timeLabels
        return AgendaRowColumns(time: labels.time, subtitle: labels.subtitle, metrics: metrics,
                                calendarColor: calendarColor, isEmphasized: isEmphasized) {
            eventContent
        }
        .contentShape(Rectangle())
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
        return (time(event.slotStartDate), time(event.slotEndDate))
    }

    private var eventContent: some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
            Text(event.title)
                .font(EquinoxDesign.agendaEventTitleFont(
                    size: metrics.agendaEventTitleFontSize,
                    emphasized: isEmphasized
                ))
                .foregroundStyle(isDeclined || temporalState == .past ? EquinoxDesign.ColorToken.textSecondary : .primary)
                .strikethrough(isDeclined)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            metadata
                .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var metadata: some View {
        let relative = isEmphasized ? relativeTimeString : nil
        let details = secondaryDetails
        let hasContext = relative != nil || details != nil
        let context = HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
            if let relative {
                AgendaRelativeTimeLabel(text: relative, isCurrent: isHappeningNow)
            }
            if let details {
                if relative != nil { Text(verbatim: "·") }
                ViewThatFits(in: .horizontal) {
                    if let secondary = details.secondary {
                        Text(verbatim: "\(details.primary) · \(secondary)").fixedSize()
                    }
                    Text(verbatim: details.primary)
                        .truncationMode(details.primary == event.calendarTitle ? .middle : .tail)
                }
            }
        }
        if let calendarTitleWithSource {
            let source = Text(verbatim: calendarTitleWithSource).truncationMode(.middle)
            if hasContext {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
                        context
                        Text(verbatim: "·")
                        source
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                        context
                        source
                    }
                }
            } else {
                source
            }
        } else if hasContext {
            context
        }
    }

    private var secondaryDetails: (primary: String, secondary: String?)? {
        let name = calendarTitleWithSource == nil && (showsCalendarName || differentiateWithoutColor) && !event.calendarTitle.isEmpty
            ? event.calendarTitle : nil
        let location = name != nil || calendarTitleWithSource != nil ? locationBesideCalendar : visibleLocation
        let span = event.displaysAsAllDay && (startsBeforeSlot || endsAfterSlot)
            ? EquinoxFormatters.agendaDayRange(for: event, calendar: calendar) : nil
        if differentiateWithoutColor, let name {
            return (name, span ?? location)
        }
        if let span { return (span, location ?? name) }
        if let location { return (location, name) }
        return name.map { ($0, nil) }
    }

    private var calendarTitle: String { calendarTitleWithSource ?? event.calendarTitle }

    private var locationBesideCalendar: String? {
        visibleLocation.flatMap { $0 == event.calendarTitle || $0 == calendarTitle ? nil : $0 }
    }

    private var eventAccessibilityLabel: String {
        var parts = [event.title, timeRangeString]
        if !calendarTitle.isEmpty { parts.append(calendarTitle) }
        if let locationBesideCalendar { parts.append(locationBesideCalendar) }
        if let status = event.participationStatus {
            parts.append(status.detailStatusLabel)
        }
        if let relativeTimeString {
            parts.append(relativeTimeString)
        }
        return parts.joined(separator: ", ")
    }

    private var eventHelp: String {
        var parts = [event.title, timeRangeString]
        if let relativeTimeString { parts.append(relativeTimeString) }
        if let locationBesideCalendar { parts.append(locationBesideCalendar) }
        if !calendarTitle.isEmpty { parts.append(calendarTitle) }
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
            return EquinoxFormatters.relativeTimeDuringEvent()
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
