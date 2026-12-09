import SwiftUI

struct EventDetailHeroHeader: View {
    let event: DayEvent
    let metrics: SizeMetrics
    var calendarTitleWithSource: String?
    @State private var titleIsTruncated = false
    @State private var showsFullTitle = false

    private var isDeclined: Bool {
        event.participationStatus == .declined
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) {
            HStack(alignment: .top, spacing: EquinoxDesign.spacingXS) {
                Text(event.title)
                    .font(EquinoxDesign.calendarTitleFont(size: metrics.calendarTitleFontSize))
                    .foregroundStyle(isDeclined ? EquinoxDesign.ColorToken.textSecondary : .primary)
                    .strikethrough(isDeclined)
                    .lineLimit(showsFullTitle ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .onPreferenceChange(Text.LayoutKey.self) { layouts in
                        titleIsTruncated = layouts.contains { $0.layout.isTruncated }
                    }

                if titleIsTruncated || showsFullTitle {
                    PanelIconButton(
                        symbol: showsFullTitle ? "chevron.up" : "chevron.down",
                        help: showsFullTitle
                            ? String(localized: "Collapse title", bundle: .equinox, comment: "Collapse a long event title")
                            : String(localized: "Show full title", bundle: .equinox, comment: "Expand a long event title"),
                        buttonSize: metrics.toolbarButtonSize
                    ) {
                        showsFullTitle.toggle()
                    }
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: EquinoxDesign.spacingMD) { eventLabels }
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingSM) { eventLabels }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var eventLabels: some View {
        let calendarTitle = calendarTitleWithSource ?? event.calendarTitle
        if !calendarTitle.isEmpty {
            EventDetailCalendarLabel(title: calendarTitle, color: event.swiftUIColor)
        }
        if let status = event.participationStatus {
            EventDetailStatusLabel(status: status)
        }
        if !event.allowsContentModifications {
            Label(String(localized: "Read Only", bundle: .equinox, comment: "Calendar is read only"), systemImage: "lock")
                .font(.subheadline)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .fixedSize()
        }
    }
}

struct EventDetailCalendarLabel: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: EquinoxDesign.spacingXS) {
            CalendarColorDot(color: color)
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
    }
}

struct EventDetailStatusLabel: View {
    let status: EventParticipationStatus

    var body: some View {
        Label(status.detailStatusLabel, systemImage: status.detailSymbolName)
            .font(.subheadline)
            .foregroundStyle(status.chipForeground)
            .fixedSize()
    }
}

struct EventDetailMetadataCard: View {
    let event: DayEvent
    let calendar: Calendar
    let openLink: (URL) -> Void

    var body: some View {
        VStack(spacing: 0) {
            row(symbol: event.isEventAllDay ? "calendar" : "clock") {
                EventDetailSchedule(event: event, calendar: calendar)
            }
            if let location = JoinURLPresentation.location(event.location, joinURL: event.joinURL,
                                                          sourceJoinURL: event.sourceJoinURL, showsProvider: false) {
                divider
                row(symbol: "mappin.and.ellipse") {
                    Text(location)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityLabel(String(localized: "Location", bundle: .equinox, comment: "Event detail metadata label"))
                        .accessibilityValue(location)
                }
            }
            if let url = JoinURLPresentation.supplementalEventURL(eventURL: event.url, sourceJoinURL: event.sourceJoinURL ?? event.joinURL) {
                divider
                Button {
                    openLink(url)
                } label: {
                    row(symbol: "link", color: EquinoxDesign.ColorToken.actionText) {
                        HStack(spacing: EquinoxDesign.spacingSM) {
                            Text(url.host() ?? url.absoluteString)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(EquinoxDesign.ColorToken.actionText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PanelButtonStyle())
                .help(url.absoluteString)
                .accessibilityLabel(String(localized: "Open Link", bundle: .equinox, comment: "Event URL action"))
                .accessibilityValue(url.host() ?? url.absoluteString)
                .accessibilityHint(url.absoluteString)
            }
        }
        .padding(.horizontal, EquinoxDesign.spacingSM)
        .padding(.vertical, EquinoxDesign.spacingXS)
        .background(EquinoxDesign.ColorToken.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous))
    }

    private var divider: some View {
        SettingsDivider()
            .padding(.leading, EquinoxDesign.ControlWidth.metadataIcon + EquinoxDesign.spacingSM)
    }

    private func row(symbol: String, color: Color = EquinoxDesign.ColorToken.textSecondary,
                     @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(color)
                .frame(width: EquinoxDesign.ControlWidth.metadataIcon)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.trailing, EquinoxDesign.spacingXS)
        .padding(.vertical, EquinoxDesign.spacingSM)
    }
}

private struct EventDetailSchedule: View {
    let event: DayEvent
    let calendar: Calendar

    var body: some View {
        let start = event.startDate
        let end = event.endDate
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
            if event.isEventAllDay {
                let last = inclusiveAllDayEnd(start: start, end: end, calendar: calendar)
                heading(String(localized: "All-day", bundle: .equinox, comment: ""))
                dateLabel(from: start, through: last)
            } else if calendar.isSameCivilDay(start, end) {
                heading(EquinoxFormatters.timeRange(from: start, to: end, timeZone: calendar.timeZone))
                dateLabel(from: start, through: end)
            } else {
                Grid(alignment: .leading, horizontalSpacing: EquinoxDesign.spacingSM, verticalSpacing: EquinoxDesign.spacingXS) {
                    endpoint(String(localized: "Starts", bundle: .equinox, comment: "Start of a multi-day event"), date: start)
                    endpoint(String(localized: "Ends", bundle: .equinox, comment: "End of a multi-day event"), date: end)
                }
                if event.isRecurring { recurrenceLabel }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "When", bundle: .equinox, comment: "Event detail metadata label"))
        .accessibilityValue(accessibleInterval)
    }

    private var recurrenceText: String {
        String(localized: "Repeats", bundle: .equinox, comment: "This event is part of a series")
    }

    private var accessibleInterval: String {
        let interval = EquinoxFormatters.eventInterval(for: event, calendar: calendar)
        return event.isRecurring ? "\(interval), \(recurrenceText)" : interval
    }

    private var recurrenceLabel: some View {
        Label(recurrenceText, systemImage: "repeat")
            .font(.subheadline)
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .fixedSize()
    }

    private func heading(_ text: String) -> some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            timeLabel(text)
                .layoutPriority(1)
            if event.isRecurring {
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    recurrenceLabel
                    recurrenceLabel.labelStyle(.iconOnly).help(recurrenceText)
                }
            }
        }
    }

    private func timeLabel(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold).monospacedDigit())
            .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
    }

    private func dateLabel(from first: Date, through last: Date) -> some View {
        let startDay = CalendarDate(date: first, calendar: calendar)
        let endDay = CalendarDate(date: last, calendar: calendar)
        return Text(startDay == endDay
                    ? EquinoxFormatters.fullDate(startDay)
                    : EquinoxFormatters.dateRange(from: startDay, through: endDay))
            .font(.callout)
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
    }

    private func endpoint(_ label: String, date: Date) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            timeLabel(EquinoxFormatters.shortTime(date, timeZone: calendar.timeZone))
                .fixedSize()
            Text(EquinoxFormatters.compactWeekdayDate(CalendarDate(date: date, calendar: calendar)))
                .font(.callout)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        }
    }
}

struct EventDetailNotesCard: View {
    let notes: String

    var body: some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
            Text(String(localized: "Notes", bundle: .equinox, comment: "Event detail notes section"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                .accessibilityAddTraits(.isHeader)
            Text(notes)
                .font(.body)
                .lineSpacing(EquinoxDesign.spacingMicro)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

private extension EventParticipationStatus {
    var detailSymbolName: String {
        switch self {
        case .unknown, .pending: "clock.badge.questionmark"
        case .accepted: "checkmark.circle.fill"
        case .tentative: "questionmark.circle.fill"
        case .declined: "xmark.circle.fill"
        case .delegated: "person.2.fill"
        case .completed: "checkmark.circle.fill"
        case .inProcess: "clock.arrow.circlepath"
        }
    }
}
