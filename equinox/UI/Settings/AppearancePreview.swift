import SwiftUI

struct AppearancePreview: View {
    let prefs: PreferencesStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var previewMetrics: SizeMetrics {
        let preference = SizePreference(rawValue: prefs.sizePreference) ?? .medium
        return SizeMetrics.metrics(for: preference)
    }

    private var previewCalendar: Calendar {
        Calendar.equinoxGregorian(locale: EquinoxFormatters.appLocale)
    }

    static let sampleDay = CalendarDate(year: 2026, monthIndex: 8, day: 29)

    fileprivate static func meetingStart(in calendar: Calendar) -> Date {
        sampleDay.date(in: calendar).addingTimeInterval(9 * 3600)
    }

    private var previewWeek: [CalendarDate] {
        // The 29th is always in the fifth row, whichever weekday starts the grid.
        let dates = monthGridDates(monthDate: Self.sampleDay, weekStartWeekday: prefs.weekStartWeekday, numRows: 5)
        return Array(dates.suffix(7))
    }

    private var previewEventColor: Color {
        EquinoxDesign.ColorToken.accent
    }

    private var previewBackgroundStyle: BackgroundStyle {
        BackgroundStyle(rawValue: prefs.backgroundStyle) ?? .glass
    }

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingSM) {
            CalendarGridContent(prefs: prefs, metrics: previewMetrics, gridDates: previewWeek,
                                month: Self.sampleDay, selectedDate: Self.sampleDay) { date, inMonth in
                previewDayCell(date: date, inMonth: inMonth)
            }
            if prefs.showsAgenda {
                previewEventRow
            }
        }
        .padding(.horizontal, EquinoxDesign.panelPadding)
        .padding(.vertical, EquinoxDesign.spacingMD)
        .frame(maxWidth: previewMetrics.panelWidth)
        .panelBackground(style: previewBackgroundStyle, reduceTransparency: reduceTransparency)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var previewEventRow: some View {
        let meetingStart = Self.meetingStart(in: previewCalendar)
        return HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .center, spacing: EquinoxDesign.spacingMicro) {
                Text(EquinoxFormatters.shortTime(meetingStart))
                    .foregroundStyle(.primary)
                Text(EquinoxFormatters.shortTime(meetingStart.addingTimeInterval(3600)))
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .font(EquinoxDesign.monoTimeFont(size: previewMetrics.agendaTimeFontSize))
            .lineLimit(1)
            .minimumScaleFactor(EquinoxDesign.minimumReadableFontSize / previewMetrics.agendaTimeFontSize)
            .frame(width: previewMetrics.agendaTimeColumnWidth, alignment: .center)

            AgendaTimelineMarker(
                calendarColor: previewEventColor,
                emphasis: .current,
                width: previewMetrics.agendaTimelineColumnWidth
            )

            VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                Text(String(localized: "Team standup", bundle: .equinox, comment: "Appearance preview sample event"))
                    .font(
                        EquinoxDesign.agendaEventTitleFont(
                            size: previewMetrics.agendaEventTitleFontSize,
                            emphasized: true
                        )
                    )
                    .lineLimit(1)
                HStack(spacing: EquinoxDesign.spacingXS) {
                    AgendaRelativeTimeLabel(text: EquinoxFormatters.relativeTimeDuringEvent(), emphasis: .current)
                    if prefs.showLocation {
                        Text(verbatim: "·")
                        Text(String(localized: "Google Meet", bundle: .equinox, comment: "Appearance preview meeting location"))
                    }
                }
                .font(EquinoxDesign.agendaEventMetaFont(size: previewMetrics.agendaEventMetaFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, EquinoxDesign.spacingXS)
            .padding(.trailing, EquinoxDesign.spacingSM)
        }
        .padding(.vertical, EquinoxDesign.spacingXS)
        .equinoxCard(style: .activeTimeline)
        .padding(EquinoxDesign.spacingXS)
        .background(EquinoxDesign.ColorToken.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func previewDayCell(date: CalendarDate, inMonth: Bool) -> some View {
        let isToday = date == Self.sampleDay
        let eventCount = isToday ? 5 : ([28, 1, 3].contains(date.day) ? 1 : 0)
        return DayCellView(
            date: date,
            isToday: isToday,
            isSelected: isToday,
            isInCurrentMonth: inMonth,
            showMonthBoundaries: prefs.showMonthBoundaries,
            eventCount: eventCount,
            dotColors: prefs.showEventDots ? [previewEventColor] : nil,
            metrics: previewMetrics,
            calendar: previewCalendar,
            onSelect: {},
            onDoubleClick: {}
        )
    }
}

struct MenuBarPreview: View {
    let prefs: PreferencesStore
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            if prefs.showMeetingIndicator {
                sample(String(localized: "Without a meeting", bundle: .equinox, comment: "Normal menu bar preview"),
                       meetingIsDue: false)
                Divider()
                sample(String(localized: "With a meeting", bundle: .equinox, comment: "Menu bar preview with the camera"),
                       meetingIsDue: true)
            } else {
                sample(String(localized: "Preview", bundle: .equinox, comment: "Sample menu bar item"), meetingIsDue: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func sample(_ title: String, meetingIsDue: Bool) -> some View {
        let calendar = Calendar.equinoxGregorian(locale: EquinoxFormatters.appLocale)
        var renderer = MenuBarIconRenderer()
        let clock = prefs.clockFormat ?? ""
        let icon = renderer.statusImage(
            prefs: prefs, calendar: calendar, today: AppearancePreview.sampleDay,
            meetingIsDue: meetingIsDue, clockIsVisible: !clock.isEmpty, scale: displayScale
        )
        return VStack(spacing: EquinoxDesign.spacingXS) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            HStack(spacing: EquinoxDesign.spacingXS) {
                if let icon {
                    Image(nsImage: icon).renderingMode(.template)
                }
                if !clock.isEmpty {
                    let formatter = EquinoxFormatters.formatter(key: "preview.clock.\(clock)") { $0.dateFormat = clock }
                    Text(verbatim: formatter.string(from: AppearancePreview.meetingStart(in: calendar)))
                        .font(EquinoxDesign.monoTimeFont(size: MenuBarDesign.clockFontSize))
                }
            }
            .fixedSize()
            .frame(minHeight: EquinoxDesign.ControlWidth.menuBarPickerPreviewHeight)
        }
        .frame(maxWidth: .infinity)
    }
}
