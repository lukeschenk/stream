import Foundation

extension AppModel {
    func addWatchlistItem(jellyfinItem: JellyfinItem, list: UUID = WatchlistList.mainID) {
        guard watchlistStore.item(forJellyfinItem: jellyfinItem, in: list) == nil else { return }
        let item = watchlistStore.add(jellyfinItem: jellyfinItem, list: list)
        mediaIdentification.identifyInBackground(.watchlist(item.id))
        analytics.track(.watchlistItemAdded)
    }

    /// Starts Jellyfin on this Mac if it's the server and isn't answering,
    /// then loads the libraries again.
    func startJellyfinIfNeeded() async {
        guard JellyfinLauncher.canStart(jellyfin.account),
              !(await JellyfinLauncher.isReachable(jellyfin))
        else { return }
        isStartingJellyfin = true
        defer { isStartingJellyfin = false }
        if await JellyfinLauncher.start(for: jellyfin) {
            await jellyfin.refreshLibraries()
        }
    }

    /// Reloads Jellyfin everywhere and has the server look for new files,
    /// reloading again once the scan has had time to find them.
    func refreshJellyfin() async {
        guard jellyfin.isSignedIn else { return }
        jellyfinRefreshCount += 1
        await jellyfin.refreshLibraries()
        await refreshWatchlistFromLibrary()
        await jellyfin.scanServerQuietly()
        try? await Task.sleep(for: .seconds(8))
        guard !Task.isCancelled else { return }
        await jellyfin.refreshLibraries()
        jellyfinRefreshCount += 1
    }

    /// Updates watchlist entries added from Jellyfin, then looks up details
    /// for any that now have a TMDB match.
    func refreshWatchlistFromLibrary() async {
        guard let client = jellyfin.client, let userID = jellyfin.account?.userID else { return }
        await watchlistStore.refreshJellyfinEntries(client: client, userID: userID)
        for item in watchlistStore.items where item.jellyfinItemID != nil && item.tmdbMetadata == nil {
            mediaIdentification.identifyInBackground(.watchlist(item.id))
        }
    }

    /// Adds a movie or show from search to a watchlist, or takes it off.
    func toggleWatchlist(media: TMDBMediaResult, list: UUID) {
        if let item = watchlistStore.item(for: media, in: list) {
            removeWatchlistItem(item)
        } else {
            let item = watchlistStore.add(title: media.title, year: media.year.flatMap(Int.init), url: nil, list: list)
            watchlistStore.associate(id: item.id, with: media)
            analytics.track(.watchlistItemAdded)
        }
    }

    /// Opens a Jellyfin title from outside the library screens, such as
    /// Home: playing it, or showing its details.
    func openJellyfinItem(_ item: JellyfinItem, play: Bool) {
        if play {
            select(.jellyfin(.resume(item)))
        } else {
            select(.jellyfin(.item(id: item.id, title: item.displayTitle)))
        }
    }

    /// The Jellyfin title a watchlist selection opens, when it was added
    /// from the library and has no web page of its own.
    var selectedJellyfinDestination: JellyfinDestination? {
        switch selection {
        case let .jellyfin(destination):
            return destination
        case let .watchlistItem(id):
            guard let item = watchlistStore.item(id: id), item.url == nil,
                  let jellyfinID = item.jellyfinItemID, jellyfin.isSignedIn
            else { return nil }
            return .item(id: jellyfinID, title: item.title)
        default:
            return nil
        }
    }

    /// Whether the selection is drawn natively rather than in the browser.
    var showsNativeContent: Bool {
        selection?.showsNativeContent == true || selectedJellyfinDestination != nil
    }
}
