import AVFoundation
import SwiftUI

/// iPhone, iPad and Apple TV app: Jellyfin playback, the iCloud watchlist,
/// and where to watch on your streaming services.
@main
struct StreamMobileApp: App {
    @State private var profiles = MobileProfileController()

    init() {
        // Play sound even with the iPhone's silent switch on.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            MobileRootView(profiles: profiles)
        }
    }
}

/// Owns the active profile and the model built for it.
@MainActor
@Observable
final class MobileProfileController {
    private(set) var current: AppProfile
    private(set) var model: MobileModel

    @ObservationIgnored
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let profile = userDefaults
            .string(forKey: AppProfile.activeProfileKey)
            .flatMap(AppProfile.init(rawValue:)) ?? .main
        current = profile
        model = MobileModel(profile: profile)
    }

    func switchTo(_ profile: AppProfile) {
        guard profile != current else { return }

        current = profile
        model = MobileModel(profile: profile)
        userDefaults.set(profile.rawValue, forKey: AppProfile.activeProfileKey)
    }
}

/// Everything one profile sees on iPhone, iPad and Apple TV. Uses the same
/// stores and file layout as the Mac app.
@MainActor
@Observable
final class MobileModel {
    let profile: AppProfile
    /// The streaming services this profile has, kept as sites so they match
    /// the Mac app's data.
    let services: SiteStore
    let watchlist: WatchlistStore
    let jellyfin: JellyfinConnection
    let trakt: TraktConnection
    let tmdbClient: TMDBClient
    let search: TMDBSearchModel
    let availability: ServiceAvailabilityModel
    let titleLinks = TitleLinksModel()
    let schedules = ShowScheduleModel()
    /// IMDb and Rotten Tomatoes scores, when an OMDb key is set.
    let ratings = TitleRatingsModel()
    let searchHistory: MobileSearchHistory
    /// Watched, favorite, watchlist and delete for library items, shared by
    /// every screen.
    let libraryActions: JellyfinLibraryActions
    /// Library items for watchlist entries added from Jellyfin, by ID, for
    /// their posters.
    private(set) var watchlistLibraryItems: [String: JellyfinItem] = [:]
    /// The highest age rating this profile may see.
    var ageLimit: AgeRatingLimit = .none {
        didSet { ageLimitDidChange(from: oldValue) }
    }

    private(set) var watchlistSync: WatchlistCloudSync?
    private(set) var settingsSync: ProfileSettingsCloudSync?

    @ObservationIgnored
    private let userDefaults: UserDefaults

    init(profile: AppProfile, userDefaults: UserDefaults = .standard) {
        self.profile = profile
        self.userDefaults = userDefaults
        let folder = profile.storageFolderName
        services = SiteStore(fileStore: JSONFileStore(fileName: "sites.json", folderName: folder))
        watchlist = WatchlistStore(
            fileStore: JSONFileStore(fileName: "letterboxd-watchlist.json", folderName: folder)
        )
        jellyfin = JellyfinConnection(profile: profile, userDefaults: userDefaults)
        searchHistory = MobileSearchHistory(profile: profile, userDefaults: userDefaults)
        ageLimit = AgeRatingLimit.stored(for: profile, in: userDefaults)
        libraryActions = JellyfinLibraryActions(connection: jellyfin, watchlist: watchlist)
        trakt = TraktConnection(profile: profile, userDefaults: userDefaults)
        let client = TMDBClient()
        tmdbClient = client
        search = TMDBSearchModel(client: client, userDefaults: userDefaults)
        availability = ServiceAvailabilityModel(client: client, cache: ServiceAvailabilityModel.savedCache())

        if isICloudSyncPreferred {
            startICloudSync()
        }
        Task { await trakt.syncHistory(into: watchlist) }
    }

    private func startICloudSync() {
        watchlistSync = WatchlistCloudSync(store: watchlist, profile: profile)
        settingsSync = ProfileSettingsCloudSync(
            sites: services, jellyfin: jellyfin, watchlist: watchlist, profile: profile
        )
    }

    // MARK: Services

    var hasServices: Bool {
        MyServices.hasLinkedServices(services.sites)
    }

    func hasService(_ service: StreamingService) -> Bool {
        guard let host = service.host else { return false }
        return services.sites.contains { $0.url?.host()?.lowercased() == host }
    }

    func setService(_ option: ServiceOption, enabled: Bool) {
        if enabled {
            guard !hasService(option.service) else { return }
            services.addSite(option.siteDraft())
        } else {
            for site in services.sites where site.url?.host()?.lowercased() == option.service.host {
                services.deleteSite(id: site.id)
            }
        }
    }

    /// Your saved services that stream a title, or `nil` while unknown.
    func myServices(streaming media: TMDBMediaResult) -> [SavedSite]? {
        availability
            .streamingProviders(for: media, region: search.selectedRegion)
            .map { MyServices.sites(streaming: $0, from: services.sites) }
    }

    // MARK: Library

    /// Reloads the library and has the server look for new files, then
    /// reloads again once the scan has had time to find them.
    func refreshLibrary() async {
        guard jellyfin.isSignedIn else { return }
        libraryActions.reload()
        await jellyfin.refreshLibraries()
        await refreshWatchlistFromLibrary()
        await jellyfin.scanServerQuietly()
        try? await Task.sleep(for: .seconds(8))
        await jellyfin.refreshLibraries()
        libraryActions.reload()
    }

    // MARK: Watchlist

    /// Brings entries added from Jellyfin up to date and loads their
    /// posters.
    func refreshWatchlistFromLibrary() async {
        guard let client = jellyfin.client, let userID = jellyfin.account?.userID else { return }
        let found = await watchlist.refreshJellyfinEntries(client: client, userID: userID)
        if !found.isEmpty {
            watchlistLibraryItems = found
        }
    }

    /// A watchlist entry's poster: TMDB's, or the library's.
    func posterURL(for item: WatchlistItem) -> URL? {
        if let path = item.tmdbMetadata?.posterPath {
            return search.imageConfiguration?.posterURL(path: path)
        }
        return item.jellyfinItemID
            .flatMap { watchlistLibraryItems[$0] }
            .flatMap { jellyfin.client?.imageURL(for: $0, maxWidth: 400) }
    }

    func watchlistItem(for media: TMDBMediaResult) -> WatchlistItem? {
        watchlist.item(for: media)
    }

    // MARK: Episodes

    /// This profile's services, in the order they were added.
    var myServices: [StreamingService] {
        services.sites.compactMap {
            StreamingServiceCatalog.service(forProviderName: $0.tmdbProvider?.name ?? $0.name)
        }
    }

    func progress(for media: TMDBMediaResult) -> EpisodeProgress? {
        watchlist.item(for: media)?.progress
    }

    func recordEpisode(_ episode: TitleEpisode, of media: TMDBMediaResult) {
        watchlist.recordEpisode(season: episode.season, episode: episode.number, title: episode.title, of: media)
    }

    /// Adds a title to a list, or takes it off if it's there.
    func toggleWatchlist(_ media: TMDBMediaResult, list: UUID = WatchlistList.mainID) {
        if let item = watchlist.item(for: media, in: list) {
            watchlist.remove(id: item.id)
        } else {
            let item = watchlist.add(title: media.title, year: media.year.flatMap(Int.init), url: nil, list: list)
            watchlist.associate(id: item.id, with: media)
        }
    }

    // MARK: iCloud

    private var iCloudSyncKey: String {
        profile.defaultsKey(WatchlistCloudSync.preferenceKey)
    }

    private var isICloudSyncPreferred: Bool {
        userDefaults.object(forKey: iCloudSyncKey) as? Bool ?? true
    }

    var canSyncWithICloud: Bool {
        WatchlistCloudSync.containerIdentifier != nil
    }

    var isSyncingWithICloud: Bool {
        watchlistSync != nil
    }

    func setICloudSyncEnabled(_ enabled: Bool) {
        userDefaults.set(enabled, forKey: iCloudSyncKey)

        if enabled, watchlistSync == nil {
            startICloudSync()
        } else if !enabled {
            watchlistSync?.stop()
            watchlistSync = nil
            settingsSync?.stop()
            settingsSync = nil
        }
    }
}

extension MobileModel {
    func ageLimitDidChange(from oldValue: AgeRatingLimit) {
        guard ageLimit != oldValue else { return }
        ageLimit.save(for: profile, in: userDefaults)
    }
}
