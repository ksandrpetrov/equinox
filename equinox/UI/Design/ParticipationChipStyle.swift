import SwiftUI

extension DayEvent {
    /// An unknown response doesn't tell us whether the person has answered.
    var knownParticipationStatus: EventParticipationStatus? {
        participationStatus == .unknown ? nil : participationStatus
    }
}

extension EventParticipationStatus {
    var agendaNote: String? {
        switch self {
        case .pending: String(localized: "No reply yet", bundle: .equinox, comment: "Compact invitation status in the agenda")
        case .tentative: String(localized: "Maybe", bundle: .equinox, comment: "Tentative response to a calendar invitation")
        case .delegated: String(localized: "Delegated", bundle: .equinox, comment: "Invitation delegated to someone else")
        case .unknown, .accepted, .declined, .completed, .inProcess: nil
        }
    }

    var symbolName: String {
        switch self {
        case .unknown, .tentative: "questionmark.circle"
        case .pending: "envelope"
        case .accepted, .completed: "checkmark.circle.fill"
        case .declined: "xmark.circle.fill"
        case .delegated: "person.2"
        case .inProcess: "clock.arrow.circlepath"
        }
    }

    var chipForeground: Color {
        switch self {
        case .unknown, .pending: .primary.opacity(EquinoxDesign.StateOpacity.chipForegroundSubtle)
        case .accepted, .completed: EquinoxDesign.ColorToken.successText
        case .tentative, .inProcess: EquinoxDesign.ColorToken.warningText
        case .declined: EquinoxDesign.ColorToken.errorText
        case .delegated: EquinoxDesign.ColorToken.participationBlue
        }
    }
}
