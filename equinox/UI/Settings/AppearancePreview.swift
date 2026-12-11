import SwiftUI

struct AppearancePreview: View {
    enum Content { case panel, calendar }

    let prefs: PreferencesStore
    var content: Content = .panel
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

    private var previewDates: [CalendarDate] {
        if content == .calendar {
            return monthGridDates(monthDate: Self.sampleDay, weekStartWeekday: prefs.weekStartWeekday,
                                  numRows: prefs.calendarRowCount)
        }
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
        let calendar = previewCalendar
        let month = Date.FormatStyle(locale: EquinoxFormatters.appLocale, calendar: calendar, timeZone: calendar.timeZone,
                                     capitalizationContext: .beginningOfSentence)
            .month(.wide).year().format(Self.sampleDay.date(in: calendar))
        VStack(spacing: EquinoxDesign.spacingSM) {
            HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                Text(verbatim: month)
                    .font(EquinoxDesign.calendarTitleFont(size: previewMetrics.calendarTitleFontSize))
                Spacer(minLength: 0)
                Text(String(localized: "Preview", bundle: .equinox, comment: "The settings sample is not an interactive calendar"))
                    .font(.subheadline)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            CalendarGridContent(prefs: prefs, metrics: previewMetrics, gridDates: previewDates,
                                month: Self.sampleDay, selectedDate: Self.sampleDay, showsEventDots: prefs.showEventDots) { _, date, inMonth in
                previewDayCell(date: date, inMonth: inMonth)
            }
            if content == .panel && prefs.showsAgenda {
                previewEventRow
            }
        }
        .padding(.horizontal, EquinoxDesign.panelPadding)
        .padding(.vertical, EquinoxDesign.spacingMD)
        .frame(maxWidth: previewMetrics.panelWidth)
        .panelBackground(style: previewBackgroundStyle, reduceTransparency: reduceTransparency)
        .allowsHitTesting(false)
        .accessibilityRepresentation {
            let format = content == .calendar
                ? String(localized: "Calendar preview, %@", bundle: .equinox, comment: "Sample calendar grid and its month")
                : String(localized: "Panel preview, %@", bundle: .equinox, comment: "Sample calendar panel and its month")
            Text(String(format: format, month))
        }
    }

    private var previewEventRow: some View {
        let calendar = previewCalendar
        let meetingStart = Self.meetingStart(in: calendar)
        let meetingEnd = meetingStart.addingTimeInterval(3600)
        let previewTime = meetingStart.addingTimeInterval(45 * 60)
        return AgendaRowColumns(time: EquinoxFormatters.shortTime(meetingStart),
                                subtitle: EquinoxFormatters.shortTime(meetingEnd),
                                metrics: previewMetrics, calendarColor: previewEventColor, isEmphasized: true) {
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
                    if let remaining = EquinoxFormatters.timeRemaining(until: meetingEnd, from: previewTime, calendar: calendar) {
                        EventRelativeTimeLabel(text: remaining, isCurrent: true)
                    }
                    if prefs.showLocation {
                        Text(verbatim: "·")
                        Text(String(localized: "Google Meet", bundle: .equinox, comment: "Appearance preview meeting location"))
                    }
                }
                .font(EquinoxDesign.agendaEventMetaFont(size: previewMetrics.agendaEventMetaFontSize))
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        }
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
            onOpenEvent: { _ in }
        )
    }
}

struct MenuBarPreview: View {
    let prefs: PreferencesStore
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingSM) {
            if prefs.showMeetingIndicator {
                sample(String(localized: "Without a meeting", bundle: .equinox, comment: "Normal menu bar preview"),
                       meetingIsDue: false)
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
        return HStack(spacing: EquinoxDesign.spacingSM) {
            Text(title)
                .font(.callout)
                .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            Spacer(minLength: 0)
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
    }
}
