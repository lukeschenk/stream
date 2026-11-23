import Foundation

enum SidebarSelection: Hashable {
    case home
    case site(SavedSite.ID)
    case continueWatching(ContinueWatchingItem.ID)
    case watchlistItem(WatchlistItem.ID)
    /// A whole watchlist's page.
    case watchlist(WatchlistList.ID)
    case jellyfin(JellyfinDestination)

    /// Selections drawn natively rather than in the web browser.
    var showsNativeContent: Bool {
        switch self {
        case .home, .jellyfin, .watchlist: true
        case .site, .continueWatching, .watchlistItem: false
        }
    }
}

enum JellyfinDestination: Hashable {
    /// Continue Watching and Next Up from the server.
    case watching
    case library(id: String)
    /// One title, such as a watchlist entry added from Jellyfin.
    case item(id: String, title: String)
    /// Plays an item straight away, over its detail screen.
    case resume(JellyfinItem)
}
