import SwiftUI

struct EquinoxSurface: View {
    var style: BackgroundStyle = .glass
    var cornerRadius: CGFloat = EquinoxDesign.panelCornerRadius
    var showsBorder = true
    var reduceTransparency = false
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if style == .solid || reduceTransparency || systemReduceTransparency || contrast == .increased {
                shape.fill(EquinoxDesign.ColorToken.surfacePrimary)
            } else {
                shape.fill(.regularMaterial)
                    .overlay {
                        shape.fill(EquinoxDesign.ColorToken.surfacePrimary.opacity(EquinoxDesign.StateOpacity.glassTint))
                    }
            }
        }
        .overlay {
            if showsBorder {
                shape.strokeBorder(
                    contrast == .increased ? EquinoxDesign.ColorToken.textSecondary : EquinoxDesign.ColorToken.hairlineBorder,
                    lineWidth: EquinoxDesign.hairlineWidth
                )
            }
        }
    }
}

extension View {
    func calendarPickerDayFocus(_ isFocused: Bool, metrics: SizeMetrics) -> some View {
        overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
                    .stroke(EquinoxDesign.ColorToken.focusRing, lineWidth: EquinoxDesign.focusStrokeWidth)
                    .allowsHitTesting(false)
            }
        }
    }

    func panelBackground(
        style: BackgroundStyle,
        reduceTransparency: Bool = false,
        cornerRadius: CGFloat = EquinoxDesign.panelCornerRadius
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background {
            EquinoxSurface(style: style, cornerRadius: cornerRadius, reduceTransparency: reduceTransparency)
        }
        .clipShape(shape)
    }
}

/// Track the highlighted cell in the displayed grid, including a date being previewed with the arrow keys.
struct CalendarWeekdayRow: View {
    let symbols: [String]
    let weekStartWeekday: Int
    let dates: [CalendarDate]
    let highlightedDate: CalendarDate?
    let today: CalendarDate
    let metrics: SizeMetrics
    var isShaded: (Int) -> Bool = { _ in false }

    var body: some View {
        let activeColumn = highlightedDate.flatMap { dates.firstIndex(of: $0) }.map { $0 % 7 }
        let isToday = highlightedDate == today
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { column in
                let weekday = weekdayForColumn(startDOW: weekStartWeekday, col: column)
                let active = activeColumn == column
                let normalColor = isShaded(column) ? EquinoxDesign.ColorToken.textPrimary : EquinoxDesign.ColorToken.textSecondary
                let activeColor = isToday ? EquinoxDesign.ColorToken.presentText : EquinoxDesign.ColorToken.actionText
                Text(symbols[weekday].uppercased())
                    .font(EquinoxDesign.weekdayHeaderFont(size: metrics.fontSize))
                    .foregroundStyle(active ? activeColor : normalColor)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, EquinoxDesign.spacingMicro)
                    .overlay(alignment: .bottom) {
                        if active {
                            Capsule()
                                .fill(isToday ? EquinoxDesign.ColorToken.present : EquinoxDesign.ColorToken.action)
                                .frame(width: metrics.fontSize, height: EquinoxDesign.spacingMicro)
                                .accessibilityHidden(true)
                        }
                    }
            }
        }
    }
}

struct CalendarMonthButtons: View {
    let metrics: SizeMetrics
    let canGoBack: Bool
    let canGoForward: Bool
    let onStep: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            PanelIconButton(symbol: "chevron.left", help: String(localized: "Previous month", bundle: .equinox, comment: ""),
                            buttonSize: metrics.toolbarButtonSize) { onStep(-1) }
                .disabled(!canGoBack)
            PanelIconButton(symbol: "chevron.right", help: String(localized: "Next month", bundle: .equinox, comment: ""),
                            buttonSize: metrics.toolbarButtonSize) { onStep(1) }
                .disabled(!canGoForward)
        }
        .background(EquinoxDesign.ColorToken.interactionRest, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
    }
}

/// Resolve display preferences using the first weekday of the grid being presented.
struct CalendarGridGuides {
    var highlightedColumns = IndexSet()
    var showsMonthBoundaries = true

    @MainActor
    func weekdayBackground(metrics: SizeMetrics) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { column in
                let leading = column == 0 || !highlightedColumns.contains(column - 1) ? metrics.cellRadius : 0
                let trailing = column == 6 || !highlightedColumns.contains(column + 1) ? metrics.cellRadius : 0
                UnevenRoundedRectangle(
                    topLeadingRadius: leading, bottomLeadingRadius: leading,
                    bottomTrailingRadius: trailing, topTrailingRadius: trailing
                )
                .fill(highlightedColumns.contains(column) ? EquinoxDesign.ColorToken.weekendTint : .clear)
            }
        }
        .opacity(EquinoxDesign.StateOpacity.weekendHighlight)
        .accessibilityHidden(true)
    }
}

extension CalendarGridGuides {
    @MainActor
    init(preferences: PreferencesStore, weekStartWeekday: Int) {
        highlightedColumns = IndexSet((0..<7).filter { preferences.isWeekdayHighlighted($0, weekStartWeekday: weekStartWeekday) })
        showsMonthBoundaries = preferences.showMonthBoundaries
    }
}

/// Each row contributes half the gap so the line continues across adjacent cells.
struct CalendarMonthBoundary: View {
    let gridDates: [CalendarDate]
    let index: Int
    let rowSpacing: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let row = index / 7
        let column = index % 7
        let date = gridDates[index]
        let flags = monthGridBoundaryFlags(
            for: date, monthIndex: date.monthIndex, col: column, row: row,
            gridDates: gridDates, showMonthBoundaries: true
        )
        let line = Rectangle().fill(contrast == .increased
            ? EquinoxDesign.ColorToken.textSecondary : EquinoxDesign.ColorToken.monthBoundary)
        let width = EquinoxDesign.monthBoundaryWidth
        let halfGap = rowSpacing / 2
        return ZStack {
            if flags.start && column > 0 {
                line.frame(width: width).frame(maxWidth: .infinity, alignment: .leading)
            }
            if flags.end && column < 6 {
                line.frame(width: width).frame(maxWidth: .infinity, alignment: .trailing)
            }
            if index >= 7 && gridDates[index - 7].monthIndex != date.monthIndex {
                line.frame(height: width).frame(maxHeight: .infinity, alignment: .top)
            }
            if index + 7 < gridDates.count && gridDates[index + 7].monthIndex != date.monthIndex {
                line.frame(height: width).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .opacity(contrast == .increased ? 1 : EquinoxDesign.StateOpacity.monthBoundary)
        .padding(.top, row == 0 ? 0 : -halfGap)
        .padding(.bottom, index + 7 < gridDates.count ? -halfGap : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The event form and the date navigator share the same weekday columns and day targets.
struct CalendarPickerGrid<Day: View>: View {
    let dates: [CalendarDate]
    let calendar: Calendar
    let weekStartWeekday: Int
    let highlightedDate: CalendarDate?
    let today: CalendarDate
    let metrics: SizeMetrics
    let guides: CalendarGridGuides
    @ViewBuilder let day: (CalendarDate) -> Day

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingMicro) {
            CalendarWeekdayRow(symbols: calendar.shortStandaloneWeekdaySymbols, weekStartWeekday: weekStartWeekday,
                               dates: dates, highlightedDate: highlightedDate, today: today, metrics: metrics,
                               isShaded: guides.highlightedColumns.contains)
                .frame(width: metrics.cellSize * 7)
                .padding(.bottom, EquinoxDesign.spacingMicro)
            ForEach(0..<(dates.count / 7), id: \.self) { row in
                HStack(spacing: 0) {
                    let week = dates[(row * 7)..<(row * 7 + 7)]
                    ForEach(week.enumerated(), id: \.element.julian) { column, date in
                        day(date)
                            .background {
                                if guides.showsMonthBoundaries {
                                    CalendarMonthBoundary(gridDates: dates, index: row * 7 + column, rowSpacing: EquinoxDesign.spacingMicro)
                                }
                            }
                    }
                }
            }
        }
        .background { guides.weekdayBackground(metrics: metrics) }
    }
}

struct CalendarDayHighlight: View {
    let isToday: Bool
    let isSelected: Bool
    let metrics: SizeMetrics
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if isToday {
            let shape = Capsule()
            if isSelected {
                shape.fill(EquinoxDesign.ColorToken.present)
            } else {
                shape
                    .fill(EquinoxDesign.ColorToken.present.opacity(EquinoxDesign.StateOpacity.currentEventBackground))
                    .strokeBorder(
                        EquinoxDesign.ColorToken.present,
                        lineWidth: contrast == .increased ? EquinoxDesign.focusStrokeWidth : EquinoxDesign.selectionStrokeWidth
                    )
                    // AppKit can draw short straight segments outside the curved stroke.
                    .clipShape(shape)
            }
        } else if isSelected {
            RoundedRectangle(cornerRadius: metrics.cellRadius, style: .continuous)
                .fill(EquinoxDesign.ColorToken.action)
        }
    }
}

struct PanelButtonStyle: ButtonStyle {
    var isSelected: Bool = false
    var isProminent: Bool = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM, style: .continuous)
                    .fill(backgroundColor(isPressed: configuration.isPressed))
            )
            .overlay {
                if isSelected && !isProminent {
                    RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM, style: .continuous)
                        .strokeBorder(EquinoxDesign.ColorToken.accentRing, lineWidth: EquinoxDesign.selectionStrokeWidth)
                }
            }
            .opacity(isEnabled ? 1 : EquinoxDesign.StateOpacity.disabled)
            .scaleEffect(pressScale(isPressed: configuration.isPressed))
            .onHover { isHovered = $0 }
            .animation(EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion), value: isSelected)
            .animation(EquinoxDesign.animation(EquinoxDesign.hoverAnimation, reduceMotion: reduceMotion), value: isHovered)
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        if isProminent {
            return isEnabled && (isPressed || isHovered)
                ? EquinoxDesign.ColorToken.actionStrong
                : EquinoxDesign.ColorToken.action
        }
        if isSelected { return EquinoxDesign.ColorToken.accentSoft }
        guard isEnabled else { return .clear }
        if isPressed { return EquinoxDesign.ColorToken.interactionPress }
        if isHovered { return EquinoxDesign.ColorToken.interactionHover }
        return .clear
    }

    private func pressScale(isPressed: Bool) -> CGFloat {
        guard isEnabled, isPressed, !reduceMotion else { return 1 }
        return EquinoxDesign.pressScale
    }
}

extension PanelPresentationState.EventAction {
    var title: String {
        switch self {
        case .create: String(localized: "New Event", bundle: .equinox, comment: "Create an event")
        case .resumeDraft: String(localized: "Resume draft", bundle: .equinox, comment: "Resume the collapsed event form")
        }
    }

    var symbol: String {
        self == .create ? "plus" : "square.and.pencil"
    }
}

struct PanelIconButton: View {
    let symbol: String
    var help: String = ""
    var accessibilityLabel: String = ""
    var isSelected: Bool = false
    var buttonSize: CGFloat = EquinoxDesign.toolbarButtonSize
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            panelIconLabel(
                symbol: symbol,
                isSelected: isSelected,
                buttonSize: buttonSize
            )
        }
        .buttonStyle(PanelButtonStyle(isSelected: isSelected))
        .help(help)
        .panelAccessibilityLabel(
            accessibilityLabel.isEmpty ? help : accessibilityLabel,
            hint: help
        )
    }
}

struct PanelIconMenuButton<MenuContent: View>: View {
    let symbol: String
    var help: String = ""
    var accessibilityLabel: String = ""
    var buttonSize: CGFloat = EquinoxDesign.toolbarButtonSize
    @ViewBuilder let menuContent: () -> MenuContent

    var body: some View {
        Menu {
            menuContent()
        } label: {
            panelIconLabel(symbol: symbol, buttonSize: buttonSize)
        }
        .menuIndicator(.hidden)
        .buttonStyle(PanelButtonStyle())
        .help(help)
        .panelAccessibilityLabel(
            accessibilityLabel.isEmpty ? help : accessibilityLabel,
            hint: help
        )
    }
}

func panelIconLabel(
    symbol: String,
    isSelected: Bool = false,
    buttonSize: CGFloat
) -> some View {
    Image(systemName: symbol)
        .font(EquinoxDesign.panelIconFont(isSelected: isSelected))
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(isSelected ? EquinoxDesign.ColorToken.actionText : Color.primary)
        .frame(width: buttonSize, height: buttonSize)
        .contentShape(Rectangle())
}
