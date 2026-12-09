import SwiftUI

struct DayCellView: View {
    let date: CalendarDate
    let isToday: Bool
    let isSelected: Bool
    var isKeyboardFocused = false
    var selectionNamespace: Namespace.ID?
    let isInCurrentMonth: Bool
    var showMonthBoundaries = false
    var eventAction: PanelPresentationState.EventAction = .create
    let eventCount: Int?
    let dotColors: [Color]?
    let metrics: SizeMetrics
    let calendar: Calendar
    let onSelect: () -> Void
    let onDoubleClick: () -> Void

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var selectionTrigger = false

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
        return values.joined(separator: ", ")
    }

    private var showsMonthStart: Bool {
        showMonthBoundaries && !isInCurrentMonth && date.day == 1 && date.isValid
    }

    var body: some View {
        let accessibilityDateLabel = EquinoxFormatters.fullDate(date, locale: calendar.locale ?? .autoupdatingCurrent)
        let help = if let eventCount, eventCount > 0 {
            "\(accessibilityDateLabel) · \(EquinoxFormatters.eventCount(eventCount))"
        } else {
            accessibilityDateLabel
        }
        let numeralHeight = metrics.cellSize - (dotColors == nil ? 0 : EquinoxDesign.eventMarkerRowHeight)
        Button(action: {
            selectionTrigger.toggle()
            onSelect()
        }) {
            VStack(spacing: 0) {
                dayLabel
                    .foregroundStyle(textColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: numeralHeight)
                    .background {
                        dayHighlight
                            .frame(width: isToday && !showsMonthStart ? numeralHeight : nil)
                    }
                if dotColors != nil {
                    // Keep the calendar colors on the panel surface, including on the selected day.
                    Color.clear.frame(height: EquinoxDesign.eventMarkerRowHeight)
                        .overlay { dotRow }
                }
            }
            .frame(width: showsMonthStart ? nil : metrics.cellSize, height: metrics.cellSize)
            .background {
                RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
                    .fill(isHovered && !isSelected ? EquinoxDesign.ColorToken.interactionHover : .clear)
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
        .sensoryFeedback(.selection, trigger: selectionTrigger)
        .onHover { isHovered = $0 }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if date.isValid { onDoubleClick() }
        })
        .contextMenu {
            Button {
                if date.isValid { onDoubleClick() }
            } label: {
                Label(eventAction.title, systemImage: eventAction.symbol)
            }
            .disabled(!date.isValid)
        }
        .help(help)
        .accessibilityLabel(accessibilityDateLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(
            eventAction == .create
                ? String(localized: "Use the New Event action to create an event.", bundle: .equinox, comment: "Day cell hint")
                : String(localized: "Resume the draft on its original date.", bundle: .equinox, comment: "Day cell hint for a collapsed draft")
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text(eventAction.title)) {
            if date.isValid { onDoubleClick() }
        }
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
                    .stroke(CalendarMarkerOutline(color: color), lineWidth: EquinoxDesign.selectionStrokeWidth)
                    .frame(width: metrics.cellDotWidth, height: metrics.cellDotWidth)
            }
            if count > colors.count { eventCountLabel(count) }
        }
    }

    private func eventCountLabel(_ count: Int) -> some View {
        Text(count, format: .number.grouping(.never))
    }
}
