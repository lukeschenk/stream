import Foundation

/// Opening episodes in the service sites, and remembering where to pick up.
extension AppModel {
    /// The streaming services in the sidebar, in sidebar order.
    var myServices: [StreamingService] {
        siteStore.sites.compactMap(Self.service(for:))
    }

    func progress(for media: TMDBMediaResult) -> EpisodeProgress? {
        watchlistStore.item(for: media)?.progress
    }

    /// Whether a sidebar site can open the episode, or at least its show.
    func canOpen(_ episode: TitleEpisode, links: TitleLinks? = nil) -> Bool {
        episodeDestination(episode, links: links) != nil
    }

    func openEpisode(_ episode: TitleEpisode, of media: TMDBMediaResult, links: TitleLinks? = nil) {
        guard let (site, url) = episodeDestination(episode, links: links) else { return }

        watchlistStore.recordEpisode(
            season: episode.season,
            episode: episode.number,
            title: episode.title,
            of: media
        )
        dismissCommandPalette()
        select(.site(site.id))
        navigate(to: url)
    }

    /// The episode on one of your services; or, when there's no link to the
    /// episode itself yet (often for a season still airing), the show's page.
    private func episodeDestination(_ episode: TitleEpisode, links: TitleLinks?) -> (SavedSite, URL)? {
        for site in siteStore.sites {
            if let service = Self.service(for: site), let url = episode.links[service.id] {
                return (site, url)
            }
        }
        for site in siteStore.sites {
            if let service = Self.service(for: site), let url = links?.url(for: service) {
                return (site, url)
            }
        }
        return nil
    }

    private static func service(for site: SavedSite) -> StreamingService? {
        StreamingServiceCatalog.service(forProviderName: site.tmdbProvider?.name ?? site.name)
    }
}
