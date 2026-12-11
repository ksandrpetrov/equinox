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

/// The event form and the date navigator share the same weekday columns and day targets.
struct CalendarPickerGrid<Day: View>: View {
    let dates: [CalendarDate]
    let calendar: Calendar
    let weekStartWeekday: Int
    let metrics: SizeMetrics
    @ViewBuilder let day: (CalendarDate) -> Day

    var body: some View {
        VStack(spacing: EquinoxDesign.spacingMicro) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { column in
                    let weekday = weekdayForColumn(startDOW: weekStartWeekday, col: column)
                    Text(calendar.shortStandaloneWeekdaySymbols[weekday].uppercased())
                        .font(EquinoxDesign.weekdayHeaderFont(size: metrics.fontSize))
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .frame(width: metrics.cellSize)
                }
            }
            ForEach(0..<(dates.count / 7), id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(Array(dates[(row * 7)..<(row * 7 + 7)]), id: \.julian, content: day)
                }
            }
        }
    }
}

struct CalendarDayHighlight: View {
    let isToday: Bool
    let isSelected: Bool
    let metrics: SizeMetrics
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isToday ? metrics.cellSize / 2 : metrics.cellRadius, style: .continuous)
        if isSelected {
            shape.fill(isToday ? EquinoxDesign.ColorToken.present : EquinoxDesign.ColorToken.action)
        } else if isToday {
            shape
                .fill(EquinoxDesign.ColorToken.present.opacity(EquinoxDesign.StateOpacity.currentEventBackground))
                .strokeBorder(
                    EquinoxDesign.ColorToken.present,
                    lineWidth: contrast == .increased ? EquinoxDesign.focusStrokeWidth : EquinoxDesign.selectionStrokeWidth
                )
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
