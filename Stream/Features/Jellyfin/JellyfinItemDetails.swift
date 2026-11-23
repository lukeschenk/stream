import Foundation

// MARK: - Sorting libraries

/// How a library grid is ordered, and whether watched titles are hidden.
nonisolated struct JellyfinLibrarySort: Hashable, Sendable {
    enum Field: String, CaseIterable, Identifiable, Sendable {
        case title
        case dateAdded
        case releaseDate
        case rating
        case runtime
        case datePlayed

        var id: Self { self }

        var label: String {
            switch self {
            case .title: "Title"
            case .dateAdded: "Date Added"
            case .releaseDate: "Release Date"
            case .rating: "Rating"
            case .runtime: "Runtime"
            case .datePlayed: "Last Watched"
            }
        }

        /// Jellyfin's `sortBy`, with the title breaking ties.
        var sortBy: String {
            switch self {
            case .title: "SortName"
            case .dateAdded: "DateCreated,SortName"
            case .releaseDate: "PremiereDate,ProductionYear,SortName"
            case .rating: "CommunityRating,SortName"
            case .runtime: "Runtime,SortName"
            case .datePlayed: "DatePlayed,SortName"
            }
        }

        /// Titles read A to Z; everything else is most useful newest,
        /// highest or longest first.
        var defaultAscending: Bool {
            self == .title
        }
    }

    var field: Field = .title
    var ascending = true
    var unwatchedOnly = false

    static let `default` = JellyfinLibrarySort()

    /// Where a library's sort is remembered.
    static func storageKey(forLibraryID id: String) -> String {
        "jellyfin.librarySort.\(id)"
    }

    var queryItems: [URLQueryItem] {
        var items = [
            URLQueryItem(name: "sortBy", value: field.sortBy),
            URLQueryItem(name: "sortOrder", value: ascending ? "Ascending" : "Descending")
        ]
        if unwatchedOnly {
            items.append(URLQueryItem(name: "filters", value: "IsUnplayed"))
        }
        return items
    }

    /// A page title for orders that match a shelf, such as "Recently Added".
    func pageTitle(otherwise fallback: String) -> String {
        switch (field, unwatchedOnly) {
        case (.title, true): "Haven’t Watched Yet"
        case (.dateAdded, false) where !ascending: "Recently Added"
        case (.rating, false) where !ascending: "Top Rated"
        default: fallback
        }
    }

    /// What's applied, such as "Unwatched only · Date Added, newest first".
    var summary: String {
        let order: String = switch field {
        case .title: ascending ? "A to Z" : "Z to A"
        case .dateAdded, .releaseDate, .datePlayed: ascending ? "oldest first" : "newest first"
        case .rating: ascending ? "lowest first" : "highest first"
        case .runtime: ascending ? "shortest first" : "longest first"
        }
        let ordering = "\(field.label), \(order)"
        return unwatchedOnly ? "Unwatched only · \(ordering)" : ordering
    }

    /// Picks a field, starting it in its natural order.
    mutating func select(_ newField: Field) {
        guard newField != field else { return }
        field = newField
        ascending = newField.defaultAscending
    }

    /// Stored as `"field:asc"` or `"field:desc"`, with `":unwatched"` when
    /// watched titles are hidden.
    var storageValue: String {
        [field.rawValue, ascending ? "asc" : "desc", unwatchedOnly ? "unwatched" : nil]
            .compactMap { $0 }
            .joined(separator: ":")
    }

    init() {}

    init(storageValue: String) {
        let parts = storageValue.split(separator: ":").map(String.init)
        guard let first = parts.first, let field = Field(rawValue: first) else { return }
        self.field = field
        ascending = parts.count > 1 ? parts[1] == "asc" : field.defaultAscending
        unwatchedOnly = parts.contains("unwatched")
    }
}

// MARK: - Item details

/// Everything the detail screen shows about one title, on top of the
/// fields the library grid already has.
nonisolated struct JellyfinItemDetails: Decodable, Sendable {
    nonisolated struct Person: Decodable, Hashable, Identifiable, Sendable {
        let id: String
        let name: String?
        let role: String?
        let type: String?
        let primaryImageTag: String?

        enum CodingKeys: String, CodingKey {
            case id = "Id"
            case name = "Name"
            case role = "Role"
            case type = "Type"
            case primaryImageTag = "PrimaryImageTag"
        }
    }

    nonisolated struct NamedItem: Decodable, Hashable, Sendable {
        let name: String?

        enum CodingKeys: String, CodingKey {
            case name = "Name"
        }
    }

    nonisolated struct Trailer: Decodable, Hashable, Sendable {
        let url: String?
        let name: String?

        enum CodingKeys: String, CodingKey {
            case url = "Url"
            case name = "Name"
        }
    }

    let item: JellyfinItem
    let genres: [String]
    let studios: [String]
    let people: [Person]
    let tagline: String?
    let officialRating: String?
    let communityRating: Double?
    let criticRating: Double?
    let remoteTrailers: [Trailer]
    let localTrailerCount: Int

    enum CodingKeys: String, CodingKey {
        case genres = "Genres"
        case studios = "Studios"
        case people = "People"
        case taglines = "Taglines"
        case officialRating = "OfficialRating"
        case communityRating = "CommunityRating"
        case criticRating = "CriticRating"
        case remoteTrailers = "RemoteTrailers"
        case localTrailerCount = "LocalTrailerCount"
    }

    init(from decoder: any Decoder) throws {
        item = try JellyfinItem(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
        studios = (try container.decodeIfPresent([NamedItem].self, forKey: .studios) ?? []).compactMap(\.name)
        people = try container.decodeIfPresent([Person].self, forKey: .people) ?? []
        tagline = (try container.decodeIfPresent([String].self, forKey: .taglines))?.first?.nilIfEmpty
        officialRating = try container.decodeIfPresent(String.self, forKey: .officialRating)?.nilIfEmpty
        communityRating = try container.decodeIfPresent(Double.self, forKey: .communityRating)
        criticRating = try container.decodeIfPresent(Double.self, forKey: .criticRating)
        remoteTrailers = try container.decodeIfPresent([Trailer].self, forKey: .remoteTrailers) ?? []
        localTrailerCount = try container.decodeIfPresent(Int.self, forKey: .localTrailerCount) ?? 0
    }

    var cast: [Person] {
        people.filter { $0.type == "Actor" || $0.type == "GuestStar" }
    }

    func names(ofType type: String) -> [String] {
        people.filter { $0.type == type }.compactMap(\.name)
    }

    /// The first trailer link the server knows, usually YouTube.
    var remoteTrailerURL: URL? {
        remoteTrailers.lazy.compactMap { $0.url.flatMap(URL.init(string:)) }.first
    }

    var hasTrailer: Bool {
        localTrailerCount > 0 || remoteTrailerURL != nil
    }
}

nonisolated extension JellyfinItem {
    /// A copy with updated watched, progress or favorite state.
    func with(userData: JellyfinUserData) -> JellyfinItem {
        JellyfinItem(
            id: id,
            name: name,
            type: type,
            collectionType: collectionType,
            seriesName: seriesName,
            seriesID: seriesID,
            seasonID: seasonID,
            indexNumber: indexNumber,
            parentIndexNumber: parentIndexNumber,
            productionYear: productionYear,
            runTimeTicks: runTimeTicks,
            overview: overview,
            imageTags: imageTags,
            seriesPrimaryImageTag: seriesPrimaryImageTag,
            backdropImageTags: backdropImageTags,
            userData: userData,
            providerIDs: providerIDs,
            sortName: sortName
        )
    }

    /// "1h 33m" or "48m".
    static func durationLabel(seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 60 else { return nil }
        let minutes = Int((seconds / 60).rounded())
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    var runtimeLabel: String? {
        runTimeTicks.flatMap { Self.durationLabel(seconds: Double($0) / Self.ticksPerSecond) }
    }

    /// "1h 2m left" while partway through.
    var remainingLabel: String? {
        guard progress != nil, !isPlayed, let runTimeTicks else { return nil }
        let remaining = Double(runTimeTicks) / Self.ticksPerSecond - resumePositionSeconds
        return Self.durationLabel(seconds: remaining).map { "\($0) left" }
    }
}

// MARK: - Client

nonisolated extension JellyfinClient {
    func itemDetails(itemID: String, userID: String) async throws -> JellyfinItemDetails {
        try await send(
            path: "Items/\(itemID)",
            query: [URLQueryItem(name: "userId", value: userID)]
        )
    }

    func localTrailers(itemID: String, userID: String) async throws -> [JellyfinItem] {
        try await send(
            path: "Items/\(itemID)/LocalTrailers",
            query: [URLQueryItem(name: "userId", value: userID)]
        )
    }

    /// Marks an item watched or not, returning its updated user data.
    func setPlayed(_ played: Bool, itemID: String, userID: String) async throws -> JellyfinUserData {
        try await send(
            path: "UserPlayedItems/\(itemID)",
            method: played ? "POST" : "DELETE",
            query: [URLQueryItem(name: "userId", value: userID)]
        )
    }

    func setFavorite(_ favorite: Bool, itemID: String, userID: String) async throws -> JellyfinUserData {
        try await send(
            path: "UserFavoriteItems/\(itemID)",
            method: favorite ? "POST" : "DELETE",
            query: [URLQueryItem(name: "userId", value: userID)]
        )
    }

    /// Saves where an item was left off, for progress made offline.
    func saveProgress(seconds: Double, itemID: String, userID: String) async throws {
        let _: JellyfinUserData = try await send(
            path: "UserItems/\(itemID)/UserData",
            method: "POST",
            query: [URLQueryItem(name: "userId", value: userID)],
            body: ["PlaybackPositionTicks": JellyfinPlaybackReport.ticks(fromSeconds: seconds)]
        )
    }

    /// Clears where an item was left off, taking it out of Continue
    /// Watching without marking it watched.
    func resetProgress(itemID: String, userID: String) async throws -> JellyfinUserData {
        try await send(
            path: "UserItems/\(itemID)/UserData",
            method: "POST",
            query: [URLQueryItem(name: "userId", value: userID)],
            body: ["PlaybackPositionTicks": 0]
        )
    }

    /// Deletes the item and its files from the server. Needs a user allowed
    /// to delete media.
    func deleteItem(itemID: String) async throws {
        try await sendWithoutResponse(path: "Items/\(itemID)", method: "DELETE")
    }

    /// A shelf of items from one library, such as recently added or
    /// favorites.
    func shelfItems(
        userID: String,
        parentID: String,
        collectionType: String?,
        sortBy: String,
        sortOrder: String = "Descending",
        filters: String? = nil,
        limit: Int = 20
    ) async throws -> [JellyfinItem] {
        var query = [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "parentId", value: parentID),
            URLQueryItem(name: "recursive", value: "true"),
            URLQueryItem(name: "includeItemTypes", value: Self.itemTypes(forCollectionType: collectionType)),
            URLQueryItem(name: "sortBy", value: sortBy),
            URLQueryItem(name: "sortOrder", value: sortOrder),
            URLQueryItem(name: "limit", value: String(limit))
        ] + Self.shelfFields
        if let filters {
            query.append(URLQueryItem(name: "filters", value: filters))
        }
        let response: JellyfinItemsResponse = try await send(path: "Items", query: query)
        return allowed(response.items)
    }

    /// Partly watched items in one library, most recent first.
    func resumeItems(userID: String, parentID: String, limit: Int = 20) async throws -> [JellyfinItem] {
        let response: JellyfinItemsResponse = try await send(
            path: "UserItems/Resume",
            query: [
                URLQueryItem(name: "userId", value: userID),
                URLQueryItem(name: "parentId", value: parentID),
                URLQueryItem(name: "mediaTypes", value: "Video"),
                URLQueryItem(name: "limit", value: String(limit))
            ] + Self.shelfFields
        )
        return allowed(response.items)
    }

    /// Specific items, in the order asked for.
    func items(ids: [String], userID: String) async throws -> [JellyfinItem] {
        guard !ids.isEmpty else { return [] }
        let response: JellyfinItemsResponse = try await send(
            path: "Items",
            query: [
                URLQueryItem(name: "userId", value: userID),
                URLQueryItem(name: "ids", value: ids.joined(separator: ","))
            ] + Self.shelfFields
        )
        let byID = Dictionary(response.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    private static let shelfFields = [
        URLQueryItem(name: "fields", value: "Overview,PrimaryImageAspectRatio,ProviderIds"),
        URLQueryItem(name: "enableUserData", value: "true")
    ]

    /// A tall poster: the show's for an episode, the item's own otherwise.
    func posterURL(for item: JellyfinItem, maxWidth: Int) -> URL? {
        if item.kind == .episode, let seriesID = item.seriesID, let tag = item.seriesPrimaryImageTag {
            return url(
                path: "Items/\(seriesID)/Images/Primary",
                query: [
                    URLQueryItem(name: "fillWidth", value: String(maxWidth)),
                    URLQueryItem(name: "quality", value: "90"),
                    URLQueryItem(name: "tag", value: tag)
                ]
            )
        }
        return imageURL(for: item, maxWidth: maxWidth)
    }

    /// The wide artwork behind a title, falling back to its thumbnail.
    func backdropURL(for item: JellyfinItem, maxWidth: Int) -> URL? {
        if let tag = item.backdropImageTags?.first {
            return url(
                path: "Items/\(item.id)/Images/Backdrop/0",
                query: [
                    URLQueryItem(name: "fillWidth", value: String(maxWidth)),
                    URLQueryItem(name: "quality", value: "90"),
                    URLQueryItem(name: "tag", value: tag)
                ]
            )
        }
        return landscapeImageURL(for: item, maxWidth: maxWidth)
    }

    func imageURL(for person: JellyfinItemDetails.Person, maxWidth: Int) -> URL? {
        guard let tag = person.primaryImageTag else { return nil }
        return url(
            path: "Items/\(person.id)/Images/Primary",
            query: [
                URLQueryItem(name: "fillWidth", value: String(maxWidth)),
                URLQueryItem(name: "quality", value: "90"),
                URLQueryItem(name: "tag", value: tag)
            ]
        )
    }
}
