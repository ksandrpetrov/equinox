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

enum AgendaTimelineEmphasis {
    case none
    case next
    case current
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
        guard showLocation, let location = event.location, !location.isEmpty else { return nil }
        return location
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

    @ViewBuilder
    private var timeColumn: some View {
        if event.displaysAsAllDay {
            Text(String(localized: "All-day", bundle: .equinox, comment: ""))
                .font(EquinoxDesign.monoTimeFont(size: metrics.agendaTimeFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(EquinoxDesign.minimumReadableFontSize / metrics.agendaTimeFontSize)
                .frame(width: metrics.agendaTimeColumnWidth, alignment: .center)
        } else {
            VStack(alignment: .center, spacing: EquinoxDesign.spacingMicro) {
                Text(EquinoxFormatters.shortTime(event.slotStartDate))
                    .foregroundStyle(.primary)
                Text(EquinoxFormatters.shortTime(event.slotEndDate))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .font(EquinoxDesign.monoTimeFont(size: metrics.agendaTimeFontSize))
            .lineLimit(1)
            .minimumScaleFactor(EquinoxDesign.minimumReadableFontSize / metrics.agendaTimeFontSize)
            .frame(width: metrics.agendaTimeColumnWidth, alignment: .center)
        }
    }

    private var eventContent: some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
            HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingXS) {
                Text(event.title)
                    .font(
                        EquinoxDesign.agendaEventTitleFont(
                            size: metrics.agendaEventTitleFontSize,
                            emphasized: isHappeningNow || isFocusedEvent
                        )
                    )
                    .foregroundStyle(isDeclined ? EquinoxDesign.ColorToken.textSecondary : .primary)
                    .strikethrough(isDeclined)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                relativeTimeLabel
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
            }

            secondaryDetails
                .font(EquinoxDesign.agendaEventMetaFont(size: metrics.agendaEventMetaFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var secondaryDetails: some View {
        if differentiateWithoutColor && !event.calendarTitle.isEmpty {
            Label([event.calendarTitle, visibleLocation].compactMap { $0 }.joined(separator: " · "), systemImage: "calendar")
        } else if let location = visibleLocation {
            Label([location, event.calendarTitle].filter { !$0.isEmpty }.joined(separator: " · "), systemImage: "mappin")
        }
    }

    private var eventAccessibilityLabel: String {
        var parts = [event.title, timeRangeString]
        if !event.calendarTitle.isEmpty {
            parts.append(event.calendarTitle)
        }
        if let location = visibleLocation {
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
        if let location = visibleLocation { parts.append(location) }
        if !event.calendarTitle.isEmpty {
            parts.append(event.calendarTitle)
        }
        return parts.joined(separator: " · ")
    }

    private var timeRangeString: String {
        if event.displaysAsAllDay { return String(localized: "All-day", bundle: .equinox, comment: "") }
        return EquinoxFormatters.timeRange(from: event.slotStartDate, to: event.slotEndDate)
    }

    private var relativeTimeString: String? {
        switch temporalState {
        case .ongoing:
            return EquinoxFormatters.relativeTimeDuringEvent()
        case .upcoming:
            return EquinoxFormatters.relativeTime(until: event.slotStartDate, from: now)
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

    @ViewBuilder
    private var relativeTimeLabel: some View {
        if isHappeningNow {
            AgendaNowLabel()
        } else if let relative = relativeTimeString {
            Text(relative)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(EquinoxDesign.ColorToken.actionText)
        }
    }
}
