import Foundation

/// GUI presentation helpers for detected join URLs (labels, SF Symbols).
enum JoinURLPresentation {
    static func meetingDisplayName(for url: URL) -> String {
        MeetingProviderRegistry.match(for: url)?.displayName
            ?? String(localized: "Video call", bundle: .equinox, comment: "Generic meeting provider name")
    }

    static func meetingSystemImage(for url: URL) -> String {
        MeetingProviderRegistry.match(for: url)?.systemImage ?? "video.fill"
    }

    /// Keep a physical address or a different URL intact, even when it contains a meeting link.
    static func location(_ location: String?, joinURL: URL?, sourceJoinURL: URL?, showsProvider: Bool) -> String? {
        guard let value = location?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        guard let joinURL else { return value }
        if value == joinURL.absoluteString || value == sourceJoinURL?.absoluteString {
            return showsProvider ? meetingDisplayName(for: joinURL) : nil
        }
        if !showsProvider && value == meetingDisplayName(for: joinURL) { return nil }
        return value
    }

    static func supplementalEventURL(eventURL: URL?, sourceJoinURL: URL?) -> URL? {
        guard let eventURL else { return nil }
        return eventURL == sourceJoinURL ? nil : eventURL
    }
}
