import SwiftUI

struct DayCellView: View {
    let date: CalendarDate
    let isToday: Bool
    let isSelected: Bool
    var isKeyboardFocused = false
    var selectionNamespace: Namespace.ID?
    let isInCurrentMonth: Bool
    let isMonthBoundaryStart: Bool
    let isMonthBoundaryEnd: Bool
    let eventCount: Int
    let dotColors: [Color]?
    let metrics: SizeMetrics
    let calendar: Calendar
    let onSelect: () -> Void
    let onDoubleClick: () -> Void

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var contrast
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
        values.append(EquinoxFormatters.eventCount(eventCount))
        return values.joined(separator: ", ")
    }

    var body: some View {
        let accessibilityDateLabel = EquinoxFormatters.fullDate(date, locale: calendar.locale ?? .autoupdatingCurrent)
        Button(action: {
            selectionTrigger.toggle()
            onSelect()
        }) {
            ZStack {
                RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
                    .fill(isHovered && !isSelected ? EquinoxDesign.ColorToken.interactionHover : .clear)
                    .overlay {
                        if isToday && !isSelected {
                            RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
                                .strokeBorder(
                                    EquinoxDesign.ColorToken.present,
                                    lineWidth: contrast == .increased ? EquinoxDesign.focusStrokeWidth : EquinoxDesign.selectionStrokeWidth
                                )
                        }
                    }

                if isSelected {
                    selectedBackground
                        .transition(.identity)
                }

                Text("\(date.day)")
                    .font(EquinoxDesign.dayNumeralFont(size: metrics.fontSize, emphasized: isToday || isSelected))
                    .foregroundStyle(textColor)
                    .contentTransition(.numericText())
                    .padding(.bottom, dotColors == nil ? 0 : metrics.dayMarkerInset)
            }
            .frame(width: metrics.cellSize, height: metrics.cellSize)
            .overlay(alignment: .bottom) {
                dotRow
            }
            .overlay {
                if isKeyboardFocused {
                    keyboardFocusRing
                        .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                if isMonthBoundaryStart {
                    Rectangle()
                        .fill(EquinoxDesign.ColorToken.monthBoundary)
                        .opacity(EquinoxDesign.StateOpacity.monthBoundary)
                        .frame(width: EquinoxDesign.monthBoundaryWidth)
                }
            }
            .overlay(alignment: .trailing) {
                if isMonthBoundaryEnd {
                    Rectangle()
                        .fill(EquinoxDesign.ColorToken.monthBoundary)
                        .opacity(EquinoxDesign.StateOpacity.monthBoundary)
                        .frame(width: EquinoxDesign.monthBoundaryWidth)
                }
            }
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
                Label(String(localized: "New Event", bundle: .equinox, comment: "Day cell context action"), systemImage: "plus")
            }
            .disabled(!date.isValid)
        }
        .help(eventCount > 0 ? "\(accessibilityDateLabel) · \(EquinoxFormatters.eventCount(eventCount))" : accessibilityDateLabel)
        .accessibilityLabel(accessibilityDateLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(
            String(localized: "Use the New Event action to create an event.", bundle: .equinox, comment: "Day cell hint")
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text(String(localized: "New Event", bundle: .equinox, comment: "Day cell accessibility action"))) {
            if date.isValid { onDoubleClick() }
        }
    }

    @ViewBuilder
    private var selectedBackground: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
            .fill(EquinoxDesign.ColorToken.action)
        if let selectionNamespace {
            shape.matchedGeometryEffect(id: "selected-day", in: selectionNamespace)
        } else {
            shape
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
        if let dotColors, eventCount > 0 {
            ViewThatFits(in: .horizontal) {
                if !differentiateWithoutColor {
                    markers(dotColors, limit: 3)
                    if eventCount > 3 && dotColors.count > 1 {
                        markers(dotColors, limit: 1)
                    }
                }
                eventCountLabel
                if eventCount > 99 {
                    Text(String(localized: "99+", bundle: .equinox, comment: "Day marker when the full event count cannot fit"))
                }
            }
            .font(EquinoxDesign.microFont())
            .foregroundStyle(textColor)
            .lineLimit(1)
            .padding(.horizontal, EquinoxDesign.spacingXS)
            .frame(height: EquinoxDesign.eventMarkerRowHeight)
            .accessibilityHidden(true)
        }
    }

    private func markers(_ colors: [Color], limit: Int) -> some View {
        HStack(spacing: EquinoxDesign.spacingMicro) {
            ForEach(Array(colors.prefix(limit).enumerated()), id: \.offset) { _, color in
                Circle()
                    .fill(isSelected ? EquinoxDesign.onAccentForeground : color)
                    .frame(width: metrics.cellDotWidth, height: metrics.cellDotWidth)
            }
            if eventCount > 3 { eventCountLabel }
        }
    }

    private var eventCountLabel: some View {
        Text(eventCount, format: .number.grouping(.never))
    }
}
