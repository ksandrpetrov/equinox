import EventKit
import Foundation

enum CalendarAccessMapping {
    enum AccessKind: Equatable {
        case fullAccess
        case writeOnly
        case notDetermined
        case restricted
        case denied
        case unknown

        var canRequestFullAccess: Bool {
            self == .notDetermined || self == .writeOnly
        }
    }

    static func accessKind(for status: EKAuthorizationStatus) -> AccessKind {
        switch status {
        case .fullAccess, .authorized:
            return .fullAccess
        case .writeOnly:
            return .writeOnly
        case .notDetermined:
            return .notDetermined
        case .restricted:
            return .restricted
        case .denied:
            return .denied
        @unknown default:
            return .unknown
        }
    }

    static func currentKind() -> AccessKind {
        accessKind(for: EKEventStore.authorizationStatus(for: .event))
    }

    static func guiStatus(for kind: AccessKind) -> CalendarAccessStatus {
        switch kind {
        case .fullAccess:
            return .authorized
        case .writeOnly:
            return .writeOnly
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        case .restricted:
            return .restricted
        case .unknown:
            return .notDetermined
        }
    }
}
