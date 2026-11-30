import SwiftUI

extension EventParticipationStatus {
    var chipForeground: Color {
        switch self {
        case .unknown, .pending: .primary.opacity(EquinoxDesign.StateOpacity.chipForegroundSubtle)
        case .accepted, .completed: EquinoxDesign.ColorToken.participationGreen
        case .tentative, .inProcess: EquinoxDesign.ColorToken.participationOrange
        case .declined: EquinoxDesign.ColorToken.participationRed
        case .delegated: EquinoxDesign.ColorToken.participationBlue
        }
    }

}
