import Foundation

/// The episode of a show last opened from Stream.
nonisolated struct EpisodeProgress: Codable, Hashable, Sendable {
    var season: Int
    var episode: Int
    var episodeTitle: String?
    var updatedAt: Date

    /// "S2 · E5"
    var label: String {
        "S\(season) · E\(episode)"
    }
}

/// One of your watchlists, such as "My Watchlist", "Parents" or "Family".
nonisolated struct WatchlistList: Identifiable, Codable, Hashable, Sendable {
    /// The list everything was on before there were several; entries with no
    /// list belong to it.
    static let mainID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let main = WatchlistList(id: mainID, name: "My Watchlist")

    let id: UUID
    var name: String

    var isMain: Bool { id == Self.mainID }
}

nonisolated struct WatchlistItem: Identifiable, Codable, Hashable, Sendable {
    enum Source: String, Codable, Hashable, Sendable {
        case custom
        case letterboxd
    }

    var tmdbID: Int?
    var tmdbMediaType: TMDBMediaType?
    var tmdbMetadata: TMDBMediaResult?
    /// For shows: where to pick up.
    var progress: EpisodeProgress?
    /// The Jellyfin library item this was added from, so it opens there.
    var jellyfinItemID: String?
    /// Which watchlist it's on; nil for the main one.
    var listID: UUID?
    /// The names of your services streaming it when last checked, so the
    /// label shows straight away; nil until first checked.
    var availableOn: [String]?
    /// When each of your services started streaming it, for those that
    /// arrived after it was first checked.
    var arrivedOn: [String: Date]?

    /// The watchlist it's on, with nil meaning the main one.
    var resolvedListID: UUID {
        listID ?? WatchlistList.mainID
    }
    let id: UUID
    private(set) var title: String
    private(set) var year: Int?
    private(set) var url: URL?
    let addedAt: Date?
    private(set) var sourceOrder: Int
    let source: Source

    init(
        id: UUID = UUID(),
        title: String,
        year: Int?,
        url: URL?,
        addedAt: Date?,
        sourceOrder: Int,
        source: Source,
        tmdbID: Int? = nil,
        tmdbMetadata: TMDBMediaResult? = nil,
        tmdbMediaType: TMDBMediaType? = nil
    ) {
        self.tmdbID = tmdbID
        self.tmdbMediaType = tmdbMediaType ?? tmdbMetadata?.mediaType ?? (tmdbID == nil ? nil : .movie)
        self.tmdbMetadata = tmdbMetadata
        self.id = id
        self.title = title
        self.year = year
        self.url = url
        self.addedAt = addedAt
        self.sourceOrder = sourceOrder
        self.source = source
    }

    func updating(title: String, year: Int?, url: URL?) -> Self {
        var item = self
        item.title = title
        item.year = year
        item.url = url

        return item
    }

    func withSourceOrder(_ sourceOrder: Int) -> Self {
        var item = self
        item.sourceOrder = sourceOrder

        return item
    }

    init(
        id: UUID = UUID(),
        title: String,
        year: Int?,
        letterboxdURL: URL,
        addedAt: Date?,
        sourceOrder: Int
    ) {
        self.init(
            id: id,
            title: title,
            year: year,
            url: letterboxdURL,
            addedAt: addedAt,
            sourceOrder: sourceOrder,
            source: .letterboxd
        )
    }

    private enum CodingKeys: String, CodingKey {
        case tmdbID, tmdbMetadata, tmdbMediaType, progress, jellyfinItemID, listID, availableOn, arrivedOn
        case id, title, year, url, letterboxdURL, addedAt, sourceOrder, source
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tmdbID = try values.decodeIfPresent(Int.self, forKey: .tmdbID)
        tmdbMetadata = try values.decodeIfPresent(TMDBMediaResult.self, forKey: .tmdbMetadata)
        tmdbMediaType = try values.decodeIfPresent(TMDBMediaType.self, forKey: .tmdbMediaType)
        progress = try values.decodeIfPresent(EpisodeProgress.self, forKey: .progress)
        jellyfinItemID = try values.decodeIfPresent(String.self, forKey: .jellyfinItemID)
        listID = try values.decodeIfPresent(UUID.self, forKey: .listID)
        availableOn = try values.decodeIfPresent([String].self, forKey: .availableOn)
        arrivedOn = try values.decodeIfPresent([String: Date].self, forKey: .arrivedOn)
        id = try values.decode(UUID.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        year = try values.decodeIfPresent(Int.self, forKey: .year)
        url = try values.decodeIfPresent(URL.self, forKey: .url)
            ?? values.decodeIfPresent(URL.self, forKey: .letterboxdURL)
        addedAt = try values.decodeIfPresent(Date.self, forKey: .addedAt)
        sourceOrder = try values.decode(Int.self, forKey: .sourceOrder)
        source = try values.decodeIfPresent(Source.self, forKey: .source)
            ?? .letterboxd
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(tmdbMediaType, forKey: .tmdbMediaType)
        try values.encodeIfPresent(tmdbID, forKey: .tmdbID)
        try values.encodeIfPresent(tmdbMetadata, forKey: .tmdbMetadata)
        try values.encodeIfPresent(progress, forKey: .progress)
        try values.encodeIfPresent(jellyfinItemID, forKey: .jellyfinItemID)
        try values.encodeIfPresent(listID, forKey: .listID)
        try values.encodeIfPresent(availableOn, forKey: .availableOn)
        try values.encodeIfPresent(arrivedOn, forKey: .arrivedOn)
        try values.encode(id, forKey: .id)
        try values.encode(title, forKey: .title)
        try values.encodeIfPresent(year, forKey: .year)
        try values.encodeIfPresent(url, forKey: .url)
        try values.encodeIfPresent(addedAt, forKey: .addedAt)
        try values.encode(sourceOrder, forKey: .sourceOrder)
        try values.encode(source, forKey: .source)
    }
}
