import SwiftUI

struct SizeMetrics {
    var commandBarHeight: CGFloat { toolbarButtonSize * 2 + EquinoxDesign.spacingSM }
    var dayMarkerInset: CGFloat { EquinoxDesign.eventMarkerRowHeight - EquinoxDesign.spacingMicro }

    let fontSize: CGFloat
    let calendarTitleFontSize: CGFloat
    let cellSize: CGFloat
    let cellRadius: CGFloat
    let cellDotWidth: CGFloat
    let agendaTimeColumnWidth: CGFloat
    let agendaTimelineColumnWidth: CGFloat
    let agendaEventTitleFontSize: CGFloat
    let agendaEventMetaFontSize: CGFloat
    let agendaTimeFontSize: CGFloat
    let agendaRowMinHeight: CGFloat
    let panelWidth: CGFloat
    let sheetWidth: CGFloat
    let toolbarButtonSize: CGFloat
    let weekColumnWidth: CGFloat

    static func metrics(for preference: SizePreference) -> SizeMetrics {
        switch preference {
        case .small:
            return SizeMetrics(fontSize: 12, calendarTitleFontSize: 19, cellSize: 30,
                               cellRadius: EquinoxDesign.cellRadius, cellDotWidth: 4,
                               agendaTimeColumnWidth: 58, agendaTimelineColumnWidth: 16,
                               agendaEventTitleFontSize: 12, agendaEventMetaFontSize: 11,
                               agendaTimeFontSize: 11, agendaRowMinHeight: 28,
                               panelWidth: 340, sheetWidth: 340, toolbarButtonSize: 28,
                               weekColumnWidth: 24)
        case .medium:
            return SizeMetrics(fontSize: 14, calendarTitleFontSize: 21, cellSize: 36,
                               cellRadius: EquinoxDesign.cellRadius, cellDotWidth: 4,
                               agendaTimeColumnWidth: 64, agendaTimelineColumnWidth: 18,
                               agendaEventTitleFontSize: 13, agendaEventMetaFontSize: 11,
                               agendaTimeFontSize: 12, agendaRowMinHeight: 30,
                               panelWidth: 380, sheetWidth: 380, toolbarButtonSize: 30,
                               weekColumnWidth: 24)
        case .large:
            return SizeMetrics(fontSize: 16, calendarTitleFontSize: 23, cellSize: 40,
                               cellRadius: EquinoxDesign.cellRadius, cellDotWidth: 4.5,
                               agendaTimeColumnWidth: 68, agendaTimelineColumnWidth: 20,
                               agendaEventTitleFontSize: 14, agendaEventMetaFontSize: 12,
                               agendaTimeFontSize: 13, agendaRowMinHeight: 32,
                               panelWidth: 420, sheetWidth: 420, toolbarButtonSize: 32,
                               weekColumnWidth: 24)
        }
    }
}

enum SizePreference: Int, CaseIterable {
    case small = 0
    case medium = 1
    case large = 2
}
