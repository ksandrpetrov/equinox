import Foundation

/// Detects video-conference join URLs in event text fields.
enum JoinURLDetection {
    private static let linkDetector: NSDataDetector? = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
    )

    static func detectJoinURL(location: String?, url: URL?, notes: String?) -> URL? {
        // Calendar invitations can put the same link in both fields.
        if let location, location != url?.absoluteString,
           let found = detectJoinURL(in: location, knownURL: url) { return found }
        if let url {
            // Punctuation at the end of a structured URL can be part of a token.
            // A prose detector would discard it as sentence punctuation.
            if MeetingProviderRegistry.match(for: url) != nil { return url }
            if url.scheme == nil, let found = detectJoinURL(in: url.absoluteString) { return found }
        }
        if let notes, let found = detectJoinURL(in: notes) { return found }
        return nil
    }

    static func detectJoinURL(in text: String, knownURL: URL? = nil) -> URL? {
        guard let detector = linkDetector else { return nil }
        var found: URL?
        detector.enumerateMatches(
            in: text,
            options: [],
            range: NSRange(location: 0, length: text.utf16.count)
        ) { result, _, stop in
            guard let result, let url = result.url else { return }
            if MeetingProviderRegistry.match(for: url) != nil {
                if let knownURL, matchRange(of: knownURL, for: result, in: text) != nil {
                    found = knownURL
                } else {
                    found = url
                }
                stop.pointee = true
            }
        }
        return found
    }

    private static func matchRange(of knownURL: URL, for link: NSTextCheckingResult, in text: String) -> Range<String.Index>? {
        guard let detected = link.url, let range = Range(link.range, in: text) else { return nil }
        if knownURL == detected { return range }
        // The prose detector may trim punctuation from a password. Restore it only
        // when the complete invitation URL is written at this exact match.
        let full = knownURL.absoluteString
        guard full.hasPrefix(detected.absoluteString) else { return nil }
        return text.range(of: full, options: [.anchored, .literal], range: range.lowerBound..<text.endIndex)
    }
}

extension JoinURLDetection {
    /// Removes detected join URLs from notes so detail views do not duplicate the join action.
    static func notesForDisplay(notes: String?, excludingJoinURL joinURL: URL?) -> String? {
        guard var text = notes?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        guard let joinURL else { return text }

        var candidates: Set<URL> = [joinURL]
        if let native = NativeJoinURL.nativeURLString(from: joinURL), let nativeURL = URL(string: native) {
            candidates.insert(nativeURL)
        }
        // Remove complete detected links only: a meeting URL may be a prefix of
        // another meeting, a password-bearing URL, or a parameter inside another link.
        let matches = linkDetector?.matches(
            in: text, range: NSRange(text.startIndex..., in: text)
        ) ?? []
        for match in matches.reversed() {
            guard let range = candidates.lazy.compactMap({ matchRange(of: $0, for: match, in: text) }).first else { continue }
            let lineRange = text.lineRange(for: range)
            // Remove a URL-only line with its newline, but preserve paragraphs and
            // indentation elsewhere (including notes whose meeting URL is in location).
            if text[lineRange].trimmingCharacters(in: .whitespacesAndNewlines) == text[range] {
                text.removeSubrange(lineRange)
            } else {
                text.removeSubrange(range)
            }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        return text.isEmpty ? nil : text
    }
}
