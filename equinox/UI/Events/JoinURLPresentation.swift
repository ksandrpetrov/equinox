import Foundation
import UniformTypeIdentifiers

/// Presentation of meeting links, locations and related event pages.
enum JoinURLPresentation {
    struct Location: Equatable {
        let title: String
        var address: String?
        var url: URL?

        var destination: URL? {
            if let url { return url }
            guard let address else { return nil }
            return Self.mapsURL(path: "/place", item: URLQueryItem(name: "address", value: address))
        }

        var mapSearchURL: URL? {
            guard !title.contains("://") else { return nil }
            let matches = Self.detector?.matches(in: title, range: NSRange(title.startIndex..., in: title)) ?? []
            guard !matches.contains(where: { $0.resultType == .link || $0.resultType == .phoneNumber }) else { return nil }
            let query = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return Self.mapsURL(path: "/search", item: URLQueryItem(name: "query", value: query))
        }

        private static func mapsURL(path: String, item: URLQueryItem) -> URL? {
            var maps = URLComponents()
            maps.scheme = "https"
            maps.host = "maps.apple.com"
            maps.path = path
            maps.queryItems = [item]
            maps.percentEncodedQuery = maps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return maps.url
        }

        /// A postal address may occupy the whole field or follow a venue name on its own line.
        /// Keep mixed directions as selectable text and preserve links supplied by the invitation.
        func recognizingPostalAddress() -> Self {
            guard url == nil, address == nil, let match = Self.detector?.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  match.resultType == .address, match.addressComponents?[.street] != nil,
                  let range = Range(match.range, in: title), range.upperBound == title.endIndex else { return self }
            let prefix = title[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            guard prefix.isEmpty || prefix.last?.isNewline == true else { return self }
            let name = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.contains(where: \.isNewline) else { return self }
            let address = String(title[range])
            return Self(title: name.isEmpty ? address : name, address: address)
        }

        private static let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.address.rawValue | NSTextCheckingResult.CheckingType.link.rawValue
                | NSTextCheckingResult.CheckingType.phoneNumber.rawValue
        )
    }

    static func meetingDisplayName(for url: URL) -> String {
        MeetingProviderRegistry.match(for: url)?.displayName
            ?? String(localized: "Video call", bundle: .equinox, comment: "Generic meeting provider name")
    }

    static func meetingSystemImage(for url: URL) -> String {
        MeetingProviderRegistry.match(for: url)?.systemImage ?? "video.fill"
    }

    static func location(_ location: String?, joinURL: URL?, sourceJoinURL: URL?, showsProvider: Bool) -> Location? {
        guard let value = location?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if let joinURL {
            if value == joinURL.absoluteString || value == sourceJoinURL?.absoluteString {
                return showsProvider ? Location(title: meetingDisplayName(for: joinURL)) : nil
            }
            if !showsProvider && value == meetingDisplayName(for: joinURL) { return nil }
        }
        // A room or directions can contain a link. Only make the whole row a link when it is one.
        guard value.contains("://"), !value.contains(where: \.isWhitespace),
              let parts = URLComponents(string: value), let scheme = parts.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = parts.host?.lowercased(), !host.isEmpty,
              let url = parts.url else { return Location(title: value) }
        return mapLocation(url, host: host, components: parts) ?? Location(title: linkTitle(for: url), url: url)
    }

    /// Use only place information already in the invitation. A short link doesn't contain a venue name.
    private static func mapLocation(_ url: URL, host: String, components: URLComponents) -> Location? {
        if host == "maps.apple" || host.hasSuffix(".maps.apple") || host == "maps.app.goo.gl" {
            return Location(title: mapLocationTitle, url: url)
        }
        let nameKey: String
        switch (host, components.path) {
        case ("maps.apple.com", "/place"): nameKey = "name"
        case ("maps.apple.com", ""), ("maps.apple.com", "/"): nameKey = "q"
        case ("maps.apple.com", "/search"): nameKey = "query"
        case ("www.google.com", "/maps/search/"), ("www.google.com", "/maps/search"),
             ("google.com", "/maps/search/"), ("google.com", "/maps/search"):
            guard components.queryItems?.contains(URLQueryItem(name: "api", value: "1")) == true else { return nil }
            nameKey = "query"
        default: return nil
        }
        var parts = components
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        let items = parts.queryItems ?? []
        func field(_ key: String) -> String? {
            guard let raw = items.first(where: { $0.name == key })?.value else { return nil }
            let text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return text.isEmpty ? nil : text
        }
        let name = field(nameKey)
        let address = host == "maps.apple.com" && nameKey != "query" ? field("address") : nil
        return Location(title: name ?? address ?? mapLocationTitle, address: address, url: url)
    }

    private static var mapLocationTitle: String {
        String(localized: "Map location", bundle: .equinox, comment: "A map link without a place name or address")
    }

    static func linkTitle(for url: URL) -> String {
        url.host() == nil ? url.absoluteString : url.formatted(.url.scheme(.never).port(.always).path(.always))
    }

    /// Only use a filename supplied by the path. Query items may contain credentials or tracking data.
    static func documentLabel(for url: URL) -> (name: String, host: String)? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host(), !host.isEmpty, !url.hasDirectoryPath, !url.pathExtension.isEmpty,
              let type = UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .compositeContent) || type.conforms(to: .image) || type.conforms(to: .rtf)
                  || (type.conforms(to: .plainText) && !type.conforms(to: .sourceCode)) else { return nil }
        let name = url.lastPathComponent
        guard !name.contains("/"), name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return (name, url.formatted(.url.scheme(.never).port(.always).path(.never)))
    }

    static func supplementalEventURL(eventURL: URL?, sourceJoinURL: URL?, locationURL: URL? = nil) -> URL? {
        guard let eventURL, eventURL != sourceJoinURL, eventURL != locationURL else { return nil }
        return eventURL
    }
}
