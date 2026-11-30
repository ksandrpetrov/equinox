import Foundation

/// Canonical meeting-provider registry shared by join URL detection, native rewrite, and UI labels.
struct MeetingProvider: Sendable, Equatable {
    let id: String
    let endpoints: [Endpoint]
    let nativeScheme: String?
    let displayName: String
    let systemImage: String

    enum Endpoint: Sendable, Equatable {
        case web(_ domain: String, paths: [String] = [])
        case webHostPrefix(_ prefix: String)
        case native(_ scheme: String, host: String, path: String? = nil)

        fileprivate func matches(scheme: String, host: String, path: String) -> Bool {
            let isWeb = scheme == "https" || scheme == "http"
            switch self {
            case .web(let domain, let paths):
                guard isWeb, host == domain || host.hasSuffix("." + domain) else { return false }
                return paths.isEmpty || paths.contains { Self.matchesPath(path, pattern: $0) }
            case .webHostPrefix(let prefix):
                return isWeb && host.hasPrefix(prefix)
            case .native(let nativeScheme, let nativeHost, let nativePath):
                guard scheme == nativeScheme, host == nativeHost else { return false }
                return nativePath.map { Self.matchesPath(path, pattern: $0) } ?? true
            }
        }

        private static func matchesPath(_ path: String, pattern: String) -> Bool {
            pattern.hasSuffix("/")
                ? path.hasPrefix(pattern)
                : path == pattern || path.hasPrefix(pattern + "/")
        }
    }
}

enum MeetingProviderRegistry {
    static let all: [MeetingProvider] = [
        MeetingProvider(
            id: "zoom",
            endpoints: [
                .web("zoom.us", paths: ["/j/", "/s/", "/w/", "/my/"]),
                .web("zoomgov.com", paths: ["/j/", "/s/", "/w/", "/my/"]),
                .native("zoommtg", host: "zoom.us", path: "/join"),
                .web("youcanbook.me", paths: ["/zoom/"]),
            ],
            nativeScheme: "zoommtg://",
            displayName: String(localized: "Zoom", bundle: .equinox, comment: "Meeting provider name"),
            systemImage: "video.fill"
        ),
        MeetingProvider(
            id: "teams",
            endpoints: [
                .web("teams.microsoft.com", paths: ["/l/meetup-join/", "/meet/"]),
                .native("msteams", host: "teams.microsoft.com", path: "/l/meetup-join/"),
            ],
            nativeScheme: "msteams://",
            displayName: String(localized: "Microsoft Teams", bundle: .equinox, comment: "Meeting provider name"),
            systemImage: "person.2.fill"
        ),
        MeetingProvider(
            id: "chime",
            endpoints: [.web("chime.aws", paths: ["/"]), .native("chime", host: "meeting")],
            nativeScheme: "chime://",
            displayName: String(localized: "Amazon Chime", bundle: .equinox, comment: "Meeting provider name"),
            systemImage: "phone.fill"
        ),
        MeetingProvider(
            id: "googleMeet",
            endpoints: [.web("meet.google.com", paths: ["/"]), .web("hangouts.google.com", paths: ["/"])],
            nativeScheme: nil,
            displayName: String(localized: "Google Meet", bundle: .equinox, comment: "Meeting provider name"),
            systemImage: "video.fill"
        ),
        MeetingProvider(
            id: "webex",
            endpoints: [.web("webex.com", paths: ["/"])],
            nativeScheme: nil,
            displayName: String(localized: "Webex", bundle: .equinox, comment: "Meeting provider name"),
            systemImage: "video.fill"
        ),
        MeetingProvider(
            id: "vk",
            endpoints: [.web("vk.com", paths: ["/call/"])],
            nativeScheme: nil,
            displayName: String(localized: "VK Calls", bundle: .equinox, comment: "Meeting provider name"),
            systemImage: "phone.fill"
        ),
        MeetingProvider(
            id: "facetime",
            endpoints: [.web("facetime.apple.com", paths: ["/join"])],
            nativeScheme: nil,
            displayName: String(localized: "FaceTime", bundle: .equinox, comment: "Meeting provider name"),
            systemImage: "facetime"
        ),
        MeetingProvider(
            id: "other",
            endpoints: [
                .web("gotomeeting.com", paths: ["/join"]),
                .web("ringcentral.com", paths: ["/j", "/join/"]),
                .web("bigbluebutton.org", paths: ["/gl"]),
                .webHostPrefix("bigbluebutton."), .webHostPrefix("bbb."),
                .web("meet.jit.si", paths: ["/"]), .web("indigo.collocall.de"), .web("public.senfcall.de"),
                .web("workplace.com", paths: ["/meet"]),
            ],
            nativeScheme: nil,
            displayName: String(localized: "Video call", bundle: .equinox, comment: "Generic meeting provider name"),
            systemImage: "video.fill"
        ),
    ]

    static func match(for url: URL) -> MeetingProvider? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else { return nil }
        let path = url.path.lowercased()
        return all.first { provider in
            provider.endpoints.contains { $0.matches(scheme: scheme, host: host, path: path) }
        }
    }
}
