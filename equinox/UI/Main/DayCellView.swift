import SwiftUI

struct DayCellView: View {
    let date: CalendarDate
    let isToday: Bool
    let isSelected: Bool
    var showsInspectedEvent = false
    var isKeyboardFocused = false
    var selectionNamespace: Namespace.ID?
    let isInCurrentMonth: Bool
    var showMonthBoundaries = false
    var eventAction: PanelPresentationState.EventAction = .create
    let eventCount: Int?
    var eventSummary: String?
    var eventTiming: String?
    let dotColors: [Color]?
    let metrics: SizeMetrics
    let calendar: Calendar
    let onSelect: () -> Void
    let onOpenEvent: (CalendarDate) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var accessibilityValue: String {
        var values: [String] = []
        if isToday && isSelected {
            values.append(String(localized: "Today, selected", bundle: .equinox, comment: "Day cell accessibility"))
        } else if isToday {
            values.append(String(localized: "Today", bundle: .equinox, comment: ""))
        } else if isSelected {
            values.append(String(localized: "Selected", bundle: .equinox, comment: "Day cell accessibility"))
        }
        if let eventCount { values.append(EquinoxFormatters.eventCount(eventCount)) }
        if showsInspectedEvent {
            values.append(String(localized: "Date of the open event", bundle: .equinox, comment: "Calendar day included in the event shown in the inspector"))
        }
        return values.joined(separator: ", ")
    }

    private var showsMonthStart: Bool {
        showMonthBoundaries && !isInCurrentMonth && date.day == 1 && date.isValid
    }

    private var hoverColor: Color {
        guard isHovered, !isSelected else { return .clear }
        return showsInspectedEvent ? EquinoxDesign.ColorToken.interactionSubtle : EquinoxDesign.ColorToken.interactionHover
    }

    private var eventPreview: String? {
        guard let eventSummary else { return nil }
        let preview = eventSummary.prefix(72)
        let title = String(preview) + (preview.endIndex == eventSummary.endIndex ? "" : "…")
        return [title, eventTiming].compactMap { $0 }.joined(separator: "\n")
    }

    private var accessibilityHint: String {
        if let eventPreview {
            let menuHint = String(localized: "Open the context menu to view this day’s events.", bundle: .equinox, comment: "Day cell with events")
            return "\(eventPreview)\n\(menuHint)"
        }
        return eventAction == .create
            ? String(localized: "Use the New Event action to create an event.", bundle: .equinox, comment: "Day cell hint")
            : String(localized: "Resume the draft on its original date.", bundle: .equinox, comment: "Day cell hint for a collapsed draft")
    }

    var body: some View {
        let accessibilityDateLabel = EquinoxFormatters.fullDate(date, locale: calendar.locale ?? .autoupdatingCurrent)
        let daySummary = if let eventCount, eventCount > 0 {
            "\(accessibilityDateLabel) · \(EquinoxFormatters.eventCount(eventCount))"
        } else {
            accessibilityDateLabel
        }
        Button(action: onSelect) {
            CalendarDayLabel(
                date: date, isToday: isToday, isSelected: isSelected, isInCurrentMonth: isInCurrentMonth,
                showsMonthStart: showsMonthStart, selectionNamespace: selectionNamespace, eventCount: eventCount,
                dotColors: dotColors, metrics: metrics, calendar: calendar
            )
            .background {
                RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
                    .fill(hoverColor)
            }
            .overlay {
                if isKeyboardFocused {
                    keyboardFocusRing
                        .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .animation(EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion), value: isHovered)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!date.isValid)
        .onHover { isHovered = $0 }
        .help([daySummary, eventPreview].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityLabel(accessibilityDateLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text(eventAction.title)) {
            if date.isValid { onOpenEvent(date) }
        }
    }

    @ViewBuilder
    private var keyboardFocusRing: some View {
        let outset = EquinoxDesign.focusStrokeWidth + EquinoxDesign.selectionStrokeWidth
        let shape = RoundedRectangle(cornerRadius: metrics.cellRadius + outset, style: .continuous)
            .strokeBorder(EquinoxDesign.ColorToken.focusRing, lineWidth: EquinoxDesign.focusStrokeWidth)
            .padding(-outset)
        if let selectionNamespace {
            shape.matchedGeometryEffect(id: "focused-day", in: selectionNamespace)
        } else {
            shape
        }
    }
}

/// Join adjacent cells within one week, keeping the event markers on the panel surface.
struct InspectedEventHighlight: View {
    let joinsPrevious: Bool
    let joinsNext: Bool
    let isSelected: Bool
    let metrics: SizeMetrics
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if !isSelected || joinsPrevious || joinsNext {
            let stroke = contrast == .increased ? EquinoxDesign.focusStrokeWidth : EquinoxDesign.selectionStrokeWidth
            let leading = joinsPrevious ? 0 : metrics.cellRadius
            let trailing = joinsNext ? 0 : metrics.cellRadius
            // End the outline under the selection to avoid a second contour around it.
            let capInset = isSelected ? metrics.cellSize / 2 : EquinoxDesign.spacingMicro
            UnevenRoundedRectangle(topLeadingRadius: leading, bottomLeadingRadius: leading,
                                   bottomTrailingRadius: trailing, topTrailingRadius: trailing)
                .fill(EquinoxDesign.ColorToken.actionTint)
                .strokeBorder(EquinoxDesign.ColorToken.actionText, lineWidth: stroke)
                .padding(.leading, joinsPrevious ? -stroke : capInset)
                .padding(.trailing, joinsNext ? -stroke : capInset)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Both calendar grids use the same day numeral, selection shape and event markers.
struct CalendarDayLabel: View {
    let date: CalendarDate
    let isToday: Bool
    let isSelected: Bool
    let isInCurrentMonth: Bool
    var showsMonthStart = false
    var selectionNamespace: Namespace.ID?
    let eventCount: Int?
    let dotColors: [Color]?
    let metrics: SizeMetrics
    let calendar: Calendar
    var markerBackground: Color = EquinoxDesign.ColorToken.surfacePrimary
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        let numeralHeight = metrics.cellSize - (dotColors == nil ? 0 : EquinoxDesign.eventMarkerRowHeight)
        // A two-digit day needs side insets even when the marker row shortens the highlight.
        let todayWidth = max(numeralHeight, 2 * metrics.fontSize)
        VStack(spacing: 0) {
            dayLabel
                .foregroundStyle(textColor)
                .frame(maxWidth: .infinity)
                .frame(height: numeralHeight)
                .background {
                    dayHighlight
                        .frame(width: isToday && !showsMonthStart ? todayWidth : nil)
                }
            if dotColors != nil {
                // Keep the calendar colors on the panel surface, including on the selected day.
                Color.clear.frame(height: EquinoxDesign.eventMarkerRowHeight)
                    .overlay { dotRow }
            }
        }
        .frame(width: showsMonthStart ? nil : metrics.cellSize, height: metrics.cellSize)
    }

    @ViewBuilder
    private var dayLabel: some View {
        let numeral = Text("\(date.day)")
            .font(EquinoxDesign.dayNumeralFont(size: metrics.fontSize, emphasized: isToday || isSelected))
            .contentTransition(.numericText())
        if showsMonthStart {
            let dateLabel = Text(EquinoxFormatters.agendaHeader(date, locale: calendar.locale ?? .autoupdatingCurrent))
                .font(EquinoxDesign.weekdayHeaderFont(size: metrics.fontSize))
            ViewThatFits(in: .horizontal) {
                dateLabel
                dateLabel.fontWidth(.condensed)
                numeral
            }
            .lineLimit(1)
            .padding(.horizontal, EquinoxDesign.spacingMicro)
        } else {
            numeral
        }
    }

    @ViewBuilder
    private var dayHighlight: some View {
        let highlight = CalendarDayHighlight(isToday: isToday, isSelected: isSelected, metrics: metrics)
        if isSelected, let selectionNamespace {
            highlight.matchedGeometryEffect(id: "selected-day", in: selectionNamespace)
                .transition(.identity)
        } else {
            highlight
        }
    }

    private var textColor: Color {
        if isSelected { return EquinoxDesign.onAccentForeground }
        if isToday { return EquinoxDesign.ColorToken.presentText }
        if isInCurrentMonth { return .primary }
        return EquinoxDesign.ColorToken.textSecondary
    }

    @ViewBuilder
    private var dotRow: some View {
        if let dotColors, let eventCount, eventCount > 0 {
            let colors = dotColors.prefix(3)
            ViewThatFits(in: .horizontal) {
                if !differentiateWithoutColor {
                    markers(colors, count: eventCount)
                    if colors.count > 1 && eventCount > colors.count {
                        markers(colors.prefix(1), count: eventCount)
                    }
                }
                eventCountLabel(eventCount)
                if eventCount > 99 {
                    Text(String(localized: "99+", bundle: .equinox, comment: "Day marker when the full event count cannot fit"))
                }
            }
            .font(EquinoxDesign.calendarEventCountFont)
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .lineLimit(1)
            .padding(.horizontal, EquinoxDesign.spacingMicro)
            .accessibilityHidden(true)
        }
    }

    private func markers(_ colors: ArraySlice<Color>, count: Int) -> some View {
        HStack(spacing: EquinoxDesign.spacingMicro) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                Circle()
                    .fill(color)
                    .stroke(CalendarMarkerOutline(color: color, background: markerBackground), lineWidth: EquinoxDesign.selectionStrokeWidth)
                    .frame(width: metrics.cellDotWidth, height: metrics.cellDotWidth)
            }
            if count > colors.count { eventCountLabel(count) }
        }
    }

    private func eventCountLabel(_ count: Int) -> some View {
        Text(count, format: .number.grouping(.never))
    }
}
