import Foundation

/// Tells a movie or show's page on a streaming service apart from its home,
/// search or account pages, by the shape of the address.
enum ServiceTitlePage {
    static func isTitlePage(_ url: URL?) -> Bool {
        guard let url, let host = url.host()?.lowercased() else { return false }
        let path = url.path().lowercased()
        let parts = path.split(separator: "/").map(String.init)

        // Some services open a title over another page, naming it in the
        // query: Netflix's `browse?jbv=80994082`.
        let queryNames = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.filter { $0.value?.isEmpty == false }.map(\.name) ?? []
        if let keys = knownQueryKeys.first(where: { host == $0.key || host.hasSuffix("." + $0.key) })?.value,
           queryNames.contains(where: keys.contains)
        {
            return true
        }

        if let patterns = knownPatterns.first(where: { host == $0.key || host.hasSuffix("." + $0.key) })?.value {
            return patterns.contains { path.contains($0) }
        }

        // Elsewhere: a path like /movie/… or /series/…/season-1.
        guard parts.count >= 2 else { return false }
        return parts.dropLast().contains { genericMarkers.contains($0) }
    }

    /// Strips "Watch " and the service's name from a page title, leaving
    /// the movie or show.
    static func cleanTitle(_ title: String, siteName: String) -> String {
        // Sites use non-breaking and other odd spaces; treat them all alike.
        let spaced = title
            // Invisible formatting characters, like direction marks.
            .replacingOccurrences(of: #"\p{Cf}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[\s\u00A0\u2007\u202F\u2009\u200A]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[\u2010\u2011\u2012\u2212]"#, with: "-", options: .regularExpression)
        var cleaned = PageTitleCleaner.clean(spaced, siteName: siteName)
        // An ending that names the service, even with more after it:
        // "… - Apple TV (CA)".
        for separator in [" | ", " - ", " — ", " – "] {
            if let range = cleaned.range(of: separator, options: .backwards),
               cleaned[range.upperBound...].localizedCaseInsensitiveContains(siteName)
            {
                cleaned = String(cleaned[..<range.lowerBound])
            }
        }
        // "Prime Video: Fringe, Season 2" → "Fringe, Season 2".
        for separator in [": ", " - ", " | ", " – "] {
            let prefix = siteName + separator
            if cleaned.lowercased().hasPrefix(prefix.lowercased()) {
                cleaned.removeFirst(prefix.count)
            }
        }
        cleaned = cleaned.replacingOccurrences(
            of: #"^\s*(watch|stream)\s+"#, with: "", options: [.regularExpression, .caseInsensitive]
        )
        // "(Season 1, Episode 2)" → "· S1 E2".
        cleaned = cleaned.replacingOccurrences(
            of: #"\s*\(Season (\d+), Episode (\d+)\)"#,
            with: " · S$1 E$2",
            options: [.regularExpression, .caseInsensitive]
        )
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let knownPatterns: [String: [String]] = [
        "netflix.com": ["/title/", "/watch/"],
        "disneyplus.com": ["/browse/entity-", "/play/", "/movies/", "/series/", "/video/"],
        "primevideo.com": ["/detail/"],
        "amazon.com": ["/gp/video/detail/", "/dp/"],
        "amazon.ca": ["/gp/video/detail/", "/dp/"],
        "tv.apple.com": ["/movie/", "/show/", "/episode/"],
        "crave.ca": ["/movie/", "/movies/", "/series/", "/tv-shows/"],
        "max.com": ["/movies/", "/shows/", "/video/"],
        "paramountplus.com": ["/movies/", "/shows/"],
        "hulu.com": ["/movie/", "/series/", "/watch/"],
        "youtube.com": ["/watch"],
        "tubitv.com": ["/movies/", "/series/", "/tv-shows/"]
    ]

    private static let knownQueryKeys: [String: Set<String>] = [
        "netflix.com": ["jbv"]
    ]

    private static let genericMarkers: Set<String> = [
        "title", "titles", "watch", "movie", "movies", "film", "films", "show", "shows",
        "series", "tv-shows", "detail", "details", "video", "videos", "episode", "play"
    ]
}
