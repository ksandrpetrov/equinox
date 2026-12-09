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

        HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
            Text(dayTitle)
                .font(EquinoxDesign.agendaSectionTitleFont(size: metrics.fontSize))
                .foregroundStyle(isSelected ? EquinoxDesign.ColorToken.actionText : .primary)
            Text(EquinoxFormatters.agendaHeader(date, locale: locale))
                .font(EquinoxDesign.agendaSectionSubtitleFont(size: metrics.fontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .layoutPriority(1)
            Spacer(minLength: 0)
            if eventCount > 0 {
                Text(EquinoxFormatters.eventCount(eventCount))
                    .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
        .padding(.horizontal, EquinoxDesign.spacingSM)
        .padding(.vertical, EquinoxDesign.spacingSM)
        .opacity(isEnabled ? 1 : EquinoxDesign.StateOpacity.disabled)
        // A pinned header covers the full width of the rows scrolling behind it.
        .background(EquinoxDesign.ColorToken.surfaceRaised)
        .accessibilityAddTraits(.isHeader)
    }
}

struct AgendaHorizonControl: View {
    @Binding var heightRatio: Double
    let metrics: SizeMetrics
    let onHide: () -> Void

    var body: some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            horizonLine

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
                HStack(spacing: EquinoxDesign.spacingXS) {
                    Text(String(localized: "Agenda", bundle: .equinox, comment: "Agenda section label"))
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .padding(.horizontal, EquinoxDesign.spacingSM)
                .frame(minHeight: metrics.toolbarButtonSize)
                .contentShape(Rectangle())
                .accessibilityRepresentation { Text(String(localized: "Adjust agenda height", bundle: .equinox, comment: "Agenda horizon accessibility")) }
            }
            .menuIndicator(.hidden)
            .buttonStyle(PanelButtonStyle())
            .help(String(localized: "Adjust agenda height", bundle: .equinox, comment: "Agenda horizon help"))
            .accessibilityLabel(String(localized: "Adjust agenda height", bundle: .equinox, comment: "Agenda horizon accessibility"))

            horizonLine
        }
        .frame(height: metrics.toolbarButtonSize)
    }

    private var horizonLine: some View {
        Rectangle()
            .fill(EquinoxDesign.ColorToken.separator)
            .frame(maxWidth: .infinity)
            .frame(height: EquinoxDesign.monthBoundaryWidth)
            .accessibilityHidden(true)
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
    let emphasis: AgendaTimelineEmphasis
    let width: CGFloat

    var body: some View {
        EventStripeView(
            color: calendarColor,
            width: emphasis == .none ? EquinoxDesign.EventStripe.width : EquinoxDesign.EventStripe.widthHero
        )
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .accessibilityHidden(true)
    }
}

struct AgendaEventCard: View {
    let event: DayEvent
    let metrics: SizeMetrics
    let showLocation: Bool
    let now: Date
    let calendar: Calendar
    var showsCalendarName = false
    var isFocusedEvent = false
    var onTap: (() -> Void)? = nil

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            Button {
                onTap?()
            } label: {
                HStack(alignment: .center, spacing: 0) {
                    timeColumn

                    AgendaTimelineMarker(
                        calendarColor: calendarColor,
                        emphasis: timelineEmphasis,
                        width: metrics.agendaTimelineColumnWidth
                    )

                    eventContent
                        .padding(.leading, EquinoxDesign.spacingXS)
                        .padding(.trailing, EquinoxDesign.spacingSM)
                }
                .padding(.vertical, EquinoxDesign.spacingXS)
                .frame(
                    maxWidth: .infinity,
                    minHeight: metrics.agendaRowMinHeight,
                    alignment: .leading
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(eventAccessibilityLabel)
            .accessibilityHint(String(localized: "Show event details.", bundle: .equinox, comment: "Agenda event hint"))

            if let url = event.joinURL {
                EquinoxJoinButton(
                    url: url,
                    variant: .compact,
                    metrics: metrics,
                    isProminent: isJoinUrgent
                ) {
                    showsOpenError = !URLOpener.open(url, fallback: event.sourceJoinURL)
                }
                .padding(.trailing, EquinoxDesign.spacingXS)
            }
        }
        .equinoxCard(style: isHappeningNow ? .activeTimeline : .timeline, isHovered: isHovered)
        .padding(.horizontal, EquinoxDesign.spacingXS)
        .help(eventHelp)
        .onHover { isHovered = $0 }
        .animation(EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion), value: isHovered)
        .alert(String(localized: "Could not open the link.", bundle: .equinox, comment: "URL open error"), isPresented: $showsOpenError) {
            Button(String(localized: "OK", bundle: .equinox, comment: "Dismiss alert"), role: .cancel) {}
        }
    }

    private var startsBeforeSlot: Bool { event.startDate < event.slotStartDate }
    private var endsAfterSlot: Bool { event.endDate > event.slotEndDate }

    private var timeColumn: some View {
        VStack(spacing: EquinoxDesign.spacingMicro) {
            if event.displaysAsAllDay {
                Text(String(localized: "All-day", bundle: .equinox, comment: ""))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            } else {
                let labels = timedLabels
                Text(verbatim: labels.time)
                    .foregroundStyle(.primary)
                Text(verbatim: labels.subtitle)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
        .font(EquinoxDesign.monoTimeFont(size: metrics.agendaTimeFontSize))
        .lineLimit(1)
        .minimumScaleFactor(EquinoxDesign.minimumReadableFontSize / metrics.agendaTimeFontSize)
        .frame(width: metrics.agendaTimeColumnWidth)
    }

    private var timedLabels: (time: String, subtitle: String) {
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
        let relative = relativeTimeString
        let details = secondaryDetails
        return VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
            Text(event.title)
                .font(EquinoxDesign.agendaEventTitleFont(
                    size: metrics.agendaEventTitleFontSize,
                    emphasized: isHappeningNow || isFocusedEvent
                ))
                .foregroundStyle(isDeclined || temporalState == .past ? EquinoxDesign.ColorToken.textSecondary : .primary)
                .strikethrough(isDeclined)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if relative != nil || details != nil {
                HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
                    if let relative {
                        AgendaRelativeTimeLabel(text: relative, emphasis: timelineEmphasis)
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
                .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var secondaryDetails: (primary: String, secondary: String?)? {
        let name = (showsCalendarName || differentiateWithoutColor) && !event.calendarTitle.isEmpty
            ? event.calendarTitle : nil
        let location = visibleLocation.flatMap { $0 == name ? nil : $0 }
        let span = event.displaysAsAllDay && (startsBeforeSlot || endsAfterSlot)
            ? EquinoxFormatters.agendaDayRange(for: event, calendar: calendar) : nil
        if differentiateWithoutColor, let name {
            return (name, span ?? location)
        }
        if let span { return (span, location ?? name) }
        if let location { return (location, name) }
        return name.map { ($0, nil) }
    }

    private var eventAccessibilityLabel: String {
        var parts = [event.title, timeRangeString]
        if !event.calendarTitle.isEmpty {
            parts.append(event.calendarTitle)
        }
        if let location = visibleLocation, location != event.calendarTitle {
            parts.append(location)
        }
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
        if let location = visibleLocation, location != event.calendarTitle { parts.append(location) }
        if !event.calendarTitle.isEmpty {
            parts.append(event.calendarTitle)
        }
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

    private var timelineEmphasis: AgendaTimelineEmphasis {
        if isHappeningNow { return .current }
        if isFocusedEvent, temporalState == .upcoming { return .next }
        return .none
    }

    private var isJoinUrgent: Bool {
        MeetingIndicator.isJoinActionUrgent(event, now: now)
    }
}
