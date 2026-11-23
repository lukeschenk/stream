import Foundation

// MARK: - Fixing matches

/// A match Jellyfin found for an item, from TMDB and its other sources.
/// Sent back unchanged to apply it.
nonisolated struct JellyfinRemoteSearchResult: Codable, Hashable, Identifiable, Sendable {
    let name: String?
    let productionYear: Int?
    let imageURL: String?
    let overview: String?
    let providerIDs: [String: String]?
    let searchProviderName: String?
    let premiereDate: String?

    var id: String {
        providerIDs?.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            ?? "\(name ?? "")-\(productionYear ?? 0)"
    }

    var displayTitle: String {
        name?.nilIfEmpty ?? "Untitled"
    }

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case productionYear = "ProductionYear"
        case imageURL = "ImageUrl"
        case overview = "Overview"
        case providerIDs = "ProviderIds"
        case searchProviderName = "SearchProviderName"
        case premiereDate = "PremiereDate"
    }
}

private nonisolated struct JellyfinRemoteSearchQuery: Encodable {
    struct SearchInfo: Encodable {
        let name: String
        let year: Int?

        enum CodingKeys: String, CodingKey {
            case name = "Name"
            case year = "Year"
        }
    }

    let searchInfo: SearchInfo
    let itemID: String
    let includeDisabledProviders = false

    enum CodingKeys: String, CodingKey {
        case searchInfo = "SearchInfo"
        case itemID = "ItemId"
        case includeDisabledProviders = "IncludeDisabledProviders"
    }
}

nonisolated extension JellyfinItem {
    /// Jellyfin found nothing for it, so it's showing the file name with no
    /// details.
    var looksUnmatched: Bool {
        guard kind == .movie || kind == .series else { return false }
        return (providerIDs ?? [:]).isEmpty
    }

    /// A title and year to search for, guessed from a file name such as
    /// "Troy.Director's.Cut.2004.1080p".
    var matchSearchGuess: (name: String, year: Int?) {
        Self.searchGuess(from: displayTitle, knownYear: productionYear)
    }

    static func searchGuess(from fileName: String, knownYear: Int?) -> (name: String, year: Int?) {
        var text = fileName.replacingOccurrences(of: "[._]+", with: " ", options: .regularExpression)
        var year = knownYear

        // A year, with or without brackets, ends the title.
        if let range = text.range(of: #"[\(\[]?\b(19|20)\d{2}\b[\)\]]?"#, options: .regularExpression) {
            let found = text[range].filter(\.isNumber)
            year = year ?? Int(found)
            text = String(text[..<range.lowerBound])
        }

        // So do edition and quality words.
        let noise = #"\b(the complete series|complete series|the complete|complete|season ?\d+|seasons? \d+ ?- ?\d+|"#
            + #"s\d{1,2}(e\d{1,2})?|director'?s cut|extended|unrated|remastered|theatrical|special edition|imax|"#
            + #"2160p|1080p|720p|480p|4k|uhd|hdr|bluray|blu ray|brrip|webrip|web dl|dvdrip|x264|x265|hevc)\b"#
        if let range = text.range(of: noise, options: [.regularExpression, .caseInsensitive]) {
            text = String(text[..<range.lowerBound])
        }

        let name = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—[](),")))
        return (name.isEmpty ? fileName : name, year)
    }
}

nonisolated extension JellyfinClient {
    /// Possible matches for a movie or show. Needs an administrator.
    func remoteSearch(for item: JellyfinItem, name: String, year: Int?) async throws -> [JellyfinRemoteSearchResult] {
        try await send(
            path: "Items/RemoteSearch/\(item.kind == .series ? "Series" : "Movie")",
            method: "POST",
            body: JellyfinRemoteSearchQuery(searchInfo: .init(name: name, year: year), itemID: item.id)
        )
    }

    /// Tells Jellyfin which title an item is; it then downloads that title's
    /// details and artwork. Needs an administrator.
    func applyMatch(_ match: JellyfinRemoteSearchResult, to itemID: String) async throws {
        try await sendWithoutResponse(
            path: "Items/RemoteSearch/Apply/\(itemID)",
            method: "POST",
            query: [URLQueryItem(name: "replaceAllImages", value: "true")],
            body: match
        )
    }

    /// Movies or shows in a library Jellyfin couldn't identify.
    func unmatchedItems(userID: String, parentID: String, collectionType: String?) async throws -> [JellyfinItem] {
        let response: JellyfinItemsResponse = try await send(
            path: "Items",
            query: [
                URLQueryItem(name: "userId", value: userID),
                URLQueryItem(name: "parentId", value: parentID),
                URLQueryItem(name: "recursive", value: "true"),
                URLQueryItem(name: "includeItemTypes", value: Self.itemTypes(forCollectionType: collectionType)),
                URLQueryItem(name: "hasTmdbId", value: "false"),
                URLQueryItem(name: "sortBy", value: "SortName"),
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "fields", value: "ProviderIds,PrimaryImageAspectRatio")
            ]
        )
        // The server filter is a first pass; check each one.
        return response.items.filter(\.looksUnmatched)
    }

    // MARK: Refreshing

    /// Downloads an item's details and artwork again. Needs an administrator.
    func refreshMetadata(itemID: String) async throws {
        try await sendWithoutResponse(
            path: "Items/\(itemID)/Refresh",
            method: "POST",
            query: [
                URLQueryItem(name: "metadataRefreshMode", value: "FullRefresh"),
                URLQueryItem(name: "imageRefreshMode", value: "FullRefresh"),
                URLQueryItem(name: "replaceAllMetadata", value: "false"),
                URLQueryItem(name: "replaceAllImages", value: "false")
            ],
            body: [String: String]()
        )
    }

    /// Looks for new and changed files in every library. Needs an
    /// administrator.
    func scanLibraries() async throws {
        try await sendWithoutResponse(path: "Library/Refresh", method: "POST")
    }
}

extension JellyfinConnection {
    // MARK: Next Up

    /// Jellyfin can't hide one show from Next Up, so episodes removed from it
    /// are remembered here, per Jellyfin user.
    private var hiddenNextUpKey: String? {
        account.map { "jellyfin.hiddenNextUp.\($0.userID)" }
    }

    func hideFromNextUp(_ item: JellyfinItem) {
        guard let key = hiddenNextUpKey else { return }
        var ids = UserDefaults.standard.stringArray(forKey: key) ?? []
        ids.removeAll { $0 == item.id }
        ids.append(item.id)
        // Old ones fall away; they're past episodes by then.
        UserDefaults.standard.set(Array(ids.suffix(200)), forKey: key)
    }

    /// Next Up without the episodes removed from it. Watching on brings the
    /// show back with its new next episode.
    func withoutHiddenNextUp(_ items: [JellyfinItem]) -> [JellyfinItem] {
        guard let key = hiddenNextUpKey else { return items }
        let hidden = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        return items.filter { !hidden.contains($0.id) }
    }

    /// Starts a scan without reporting anything, for refreshing on open.
    /// Users who aren't administrators just skip it.
    func scanServerQuietly() async {
        try? await client?.scanLibraries()
    }

    /// Starts a scan for new files, returning what to tell the viewer.
    func scanServer() async -> String {
        guard let client else { return JellyfinError.notSignedIn.localizedDescription }
        do {
            try await client.scanLibraries()
            return "Jellyfin is scanning your libraries. New titles show up as it finds them, "
                + "which can take a few minutes."
        } catch JellyfinError.unauthorized {
            return JellyfinError.needsAdministrator.localizedDescription
        } catch {
            return error.localizedDescription
        }
    }
}
