import Foundation

/// The rows above a movie library's grid, loaded the same way on every
/// platform.
nonisolated enum JellyfinShelfKind: CaseIterable, Hashable, Sendable {
    case continueWatching
    case watchlist
    case recentlyAdded
    case favorites
    case unwatched
    case topRated

    var title: String {
        switch self {
        case .continueWatching: "Continue Watching"
        case .watchlist: "On Your Watchlist"
        case .recentlyAdded: "Recently Added"
        case .favorites: "Favorites"
        case .unwatched: "Haven’t Watched Yet"
        case .topRated: "Top Rated"
        }
    }

    /// The full grid's sort matching this shelf, for "See All".
    var matchingSort: JellyfinLibrarySort? {
        var sort = JellyfinLibrarySort()
        switch self {
        case .recentlyAdded:
            sort.select(.dateAdded)
        case .topRated:
            sort.select(.rating)
        case .unwatched:
            sort.unwatchedOnly = true
        case .continueWatching, .watchlist, .favorites:
            return nil
        }
        return sort
    }
}

struct JellyfinShelf: Identifiable {
    let kind: JellyfinShelfKind
    let items: [JellyfinItem]

    var id: JellyfinShelfKind { kind }
    var title: String { kind.title }
}

/// Reload shelves when something changes or the watchlist does.
struct JellyfinShelvesKey: Equatable {
    let revision: Int
    let watchlistIDs: [String]
}

@MainActor
enum JellyfinShelfLoader {
    /// Watchlist entries added from Jellyfin, in watchlist order.
    static func watchlistIDs(in watchlist: WatchlistStore) -> [String] {
        watchlist.items.compactMap(\.jellyfinItemID)
    }

    /// Loads every shelf at once. A shelf that fails is left out rather than
    /// failing the rest; `previous` keeps the random picks steady.
    static func load(
        client: JellyfinClient,
        userID: String,
        library: JellyfinItem,
        watchlistIDs: [String],
        previous: [JellyfinShelfKind: [JellyfinItem]]
    ) async -> [JellyfinShelfKind: [JellyfinItem]] {
        let id = library.id
        let type = library.collectionType

        async let resume = client.resumeItems(userID: userID, parentID: id)
        async let watchlist = client.items(ids: watchlistIDs, userID: userID)
        async let recent = client.shelfItems(
            userID: userID, parentID: id, collectionType: type, sortBy: "DateCreated,SortName"
        )
        async let favorites = client.shelfItems(
            userID: userID, parentID: id, collectionType: type, sortBy: "SortName",
            sortOrder: "Ascending", filters: "IsFavorite"
        )
        async let unwatched = client.shelfItems(
            userID: userID, parentID: id, collectionType: type, sortBy: "Random", filters: "IsUnplayed"
        )
        async let topRated = client.shelfItems(
            userID: userID, parentID: id, collectionType: type, sortBy: "CommunityRating,SortName"
        )

        var loaded: [JellyfinShelfKind: [JellyfinItem]] = [:]
        loaded[.continueWatching] = try? await resume
        loaded[.watchlist] = try? await watchlist
        loaded[.recentlyAdded] = try? await recent
        loaded[.favorites] = try? await favorites
        let freshUnwatched = try? await unwatched
        loaded[.unwatched] = previous[.unwatched] ?? freshUnwatched
        loaded[.topRated] = try? await topRated
        return loaded
    }

    /// The shelves worth showing, with changes made in Stream applied: a
    /// finished movie leaves Continue Watching straight away, for example.
    static func visible(
        _ loaded: [JellyfinShelfKind: [JellyfinItem]],
        actions: JellyfinLibraryActions
    ) -> [JellyfinShelf] {
        JellyfinShelfKind.allCases.compactMap { kind in
            var items = (loaded[kind] ?? []).filter(actions.isVisible).map(actions.resolved)
            switch kind {
            case .continueWatching:
                items = items.filter { $0.progress != nil && !$0.isPlayed }
            case .watchlist:
                items = items.filter(actions.isOnWatchlist)
            case .favorites:
                items = items.filter { $0.userData?.isFavorite == true }
            case .unwatched:
                items = items.filter { !$0.isPlayed }
            case .recentlyAdded, .topRated:
                break
            }
            return items.isEmpty ? nil : JellyfinShelf(kind: kind, items: items)
        }
    }
}
