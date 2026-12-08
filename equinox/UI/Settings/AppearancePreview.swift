import SwiftUI

struct AppearancePreview: View {
    @Bindable var prefs: PreferencesStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var previewMetrics: SizeMetrics {
        let preference = SizePreference(rawValue: prefs.sizePreference) ?? .medium
        return SizeMetrics.metrics(for: preference)
    }

    private var previewCalendar: Calendar {
        Calendar.equinoxGregorian(locale: EquinoxFormatters.appLocale)
    }

    private var previewMonth: CalendarDate {
        CalendarDate(year: 2026, monthIndex: 5, day: 1)
    }

    private var previewEventColor: Color {
        EquinoxDesign.ColorToken.accent
    }

    private var previewBackgroundStyle: BackgroundStyle {
        BackgroundStyle(rawValue: prefs.backgroundStyle) ?? .glass
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsDesign.sectionHeaderBottomPadding) {
            Text(String(localized: "Preview", bundle: .equinox, comment: "Appearance preview section title"))
                .font(EquinoxDesign.sectionHeaderFont())

            VStack(spacing: EquinoxDesign.spacingMD) {
                HStack(spacing: EquinoxDesign.spacingSM) {
                    if let icon = MenuBarIconRenderer.previewImage(
                        text: MenuBarIconRenderer.iconText(
                            prefs: prefs,
                            calendar: previewCalendar,
                            today: CalendarDate(year: 2026, monthIndex: 5, day: 13)
                        ),
                        prefs: prefs,
                        colorScheme: colorScheme
                    ) {
                        Image(nsImage: icon)
                            .padding(.horizontal, MenuBarDesign.previewCapsuleHorizontalPadding)
                            .padding(.vertical, MenuBarDesign.previewCapsuleVerticalPadding)
                            .background(EquinoxDesign.ColorToken.interactionSubtle, in: Capsule())
                    }

                    Spacer(minLength: EquinoxDesign.spacingSM)
                    previewDayCell(day: 12, isToday: false, isSelected: false, inMonth: false, eventCount: 0)
                    previewDayCell(day: 13, isToday: true, isSelected: false, inMonth: true)
                    previewDayCell(day: 14, isToday: false, isSelected: true, inMonth: true, eventCount: 5)
                    previewDayCell(day: 15, isToday: false, isSelected: false, inMonth: true, eventCount: 0)
                }

                previewEventRow
            }
            .padding(.horizontal, EquinoxDesign.spacingMD)
            .padding(.vertical, EquinoxDesign.spacingMD)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelBackground(
                style: previewBackgroundStyle,
                reduceTransparency: reduceTransparency
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var previewEventRow: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .center, spacing: EquinoxDesign.spacingMicro) {
                Text(verbatim: "09:00")
                    .foregroundStyle(.primary)
                Text(verbatim: "10:00")
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .font(EquinoxDesign.monoTimeFont(size: previewMetrics.agendaTimeFontSize))
            .frame(width: previewMetrics.agendaTimeColumnWidth, alignment: .center)

            AgendaTimelineMarker(
                calendarColor: previewEventColor,
                emphasis: .current,
                width: previewMetrics.agendaTimelineColumnWidth
            )

            HStack(alignment: .firstTextBaseline, spacing: EquinoxDesign.spacingSM) {
                Text(String(localized: "Team standup", bundle: .equinox, comment: "Appearance preview sample event"))
                    .font(
                        EquinoxDesign.agendaEventTitleFont(
                            size: previewMetrics.agendaEventTitleFontSize,
                            emphasized: true
                        )
                    )
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: EquinoxDesign.spacingXS)
                AgendaNowLabel()
            }
            .padding(.leading, EquinoxDesign.spacingXS)
            .padding(.trailing, EquinoxDesign.spacingSM)

            Spacer(minLength: 0)
        }
        .padding(.vertical, EquinoxDesign.spacingXS)
        .equinoxCard(style: .activeTimeline)
        .padding(EquinoxDesign.spacingXS)
        .background(EquinoxDesign.ColorToken.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func previewDayCell(
        day: Int,
        isToday: Bool,
        isSelected: Bool,
        inMonth: Bool,
        eventCount: Int = 1
    ) -> some View {
        DayCellView(
            date: CalendarDate(year: previewMonth.year, monthIndex: previewMonth.monthIndex, day: day),
            isToday: isToday,
            isSelected: isSelected,
            isInCurrentMonth: inMonth,
            isMonthBoundaryStart: false,
            isMonthBoundaryEnd: false,
            eventCount: eventCount,
            dotColors: prefs.showEventDots ? [EquinoxDesign.ColorToken.accent] : nil,
            metrics: previewMetrics,
            calendar: previewCalendar,
            onSelect: {},
            onDoubleClick: {}
        )
        .frame(width: previewMetrics.cellSize)
    }
}
