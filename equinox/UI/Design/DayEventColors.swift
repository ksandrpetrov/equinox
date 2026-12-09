import SwiftUI

/// Preserve the calendar color inside each marker, even when it blends into the surface.
struct CalendarMarkerOutline: ShapeStyle {
    let color: Color
    var background: Color = EquinoxDesign.ColorToken.surfacePrimary

    func resolve(in environment: EnvironmentValues) -> Color {
        func luminance(_ value: Color.Resolved) -> Float {
            0.2126 * value.linearRed + 0.7152 * value.linearGreen + 0.0722 * value.linearBlue
        }
        let marker = color.resolve(in: environment)
        let panel = luminance(background.resolve(in: environment))
        let ink = luminance(marker) * marker.opacity + panel * (1 - marker.opacity)
        let contrast = (max(ink, panel) + 0.05) / (min(ink, panel) + 0.05)
        return contrast < 3 ? EquinoxDesign.ColorToken.textSecondary : .clear
    }
}

struct CalendarColorDot: View {
    let color: Color
    var background: Color = EquinoxDesign.ColorToken.surfacePrimary

    var body: some View {
        Circle()
            .fill(color)
            .strokeBorder(CalendarMarkerOutline(color: color, background: background),
                          lineWidth: EquinoxDesign.selectionStrokeWidth)
            .frame(width: EquinoxDesign.ControlWidth.calendarColorDot, height: EquinoxDesign.ControlWidth.calendarColorDot)
            .accessibilityHidden(true)
    }
}

extension DayEvent {
    var swiftUIColor: Color {
        Color(
            red: calendarColorRed,
            green: calendarColorGreen,
            blue: calendarColorBlue,
            opacity: calendarColorAlpha
        )
    }

    static func makeSwiftUIDotColors(for events: [DayEvent]) -> [Color]? {
        guard let colors = makeUniqueCalendarEvents(for: events) else { return nil }
        return colors.map(\.swiftUIColor)
    }
}
