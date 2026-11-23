import SwiftUI

/// Everything you're partway through, in one row: Jellyfin titles in
/// progress and up next, the last movie or show page on each service, and
/// shows you were following on a service.
struct HomeContinueRow: View {
    let model: AppModel
    let resume: [JellyfinItem]
    let nextUp: [JellyfinItem]
    /// Already shown large above, so left out here.
    let featuredID: String?
    let removeFromNextUp: (JellyfinItem) -> Void

    /// Posters for service pages, found by title.
    @State private var servicePosters: [URL: URL] = [:]

    private enum Entry: Identifiable {
        case library(JellyfinItem, isUpNext: Bool)
        case servicePage(RecentServicePage)
        case followedShow(WatchlistItem, TMDBMediaResult)

        var id: String {
            switch self {
            case let .library(item, _): "library-\(item.id)"
            case let .servicePage(page): "page-\(page.id)"
            case let .followedShow(item, _): "show-\(item.id)"
            }
        }
    }

    private var entries: [Entry] {
        let inProgress = resume.filter { $0.id != featuredID }.map { Entry.library($0, isUpNext: false) }
        let pages = model.recentServicePages.map(Entry.servicePage)
        let upNext = nextUp.filter { $0.id != featuredID }.map { Entry.library($0, isUpNext: true) }
        let shows = model.watchlistStore.showsInProgress.compactMap { item in
            item.tmdbMetadata.map { Entry.followedShow(item, $0) }
        }
        return inProgress + pages + upNext + shows
    }

    var body: some View {
        let entries = entries
        if !entries.isEmpty {
            HomeShelf(title: "Continue Watching") {
                ForEach(entries) { entry in
                    card(for: entry)
                }
            }
        }
    }

    @ViewBuilder
    private func card(for entry: Entry) -> some View {
        switch entry {
        case let .library(item, isUpNext):
            HomeContinueCard(
                title: item.seriesName ?? item.displayTitle,
                detail: [item.episodeLabel, item.remainingLabel ?? (isUpNext ? "Up next" : nil)]
                    .compactMap { $0 }.joined(separator: " · "),
                posterURL: model.jellyfin.client?.posterURL(for: item, maxWidth: 400),
                source: .library(model.jellyfin.account?.serverName ?? "Jellyfin"),
                progress: item.progress
            ) {
                model.openJellyfinItem(item, play: true)
            }
            .contextMenu {
                Button(item.progress == nil ? "Play" : "Resume", systemImage: "play.fill") {
                    model.openJellyfinItem(item, play: true)
                }
                Button("Show Details", systemImage: "info.circle") { model.openJellyfinItem(item, play: false) }
                if isUpNext {
                    Divider()
                    Button("Remove from Next Up", systemImage: "xmark.circle") { removeFromNextUp(item) }
                }
            }

        case let .servicePage(page):
            HomeContinueCard(
                title: page.title,
                detail: nil,
                posterURL: servicePosters[page.url],
                source: .service(page.site),
                progress: nil
            ) {
                model.select(.site(page.site.id))
            }
            .task(id: page.url) { await findPoster(for: page) }
            .contextMenu {
                Button("Open in \(page.site.name)") { model.select(.site(page.site.id)) }
                Divider()
                Button("Remove", systemImage: "xmark.circle") { model.forgetLastPage(for: page.site) }
            }

        case let .followedShow(item, media):
            HomeContinueCard(
                title: media.title,
                detail: item.progress.map { "Last: \($0.label)" },
                posterURL: model.tmdbSearch.imageConfiguration?.posterURL(path: media.posterPath),
                source: nil,
                progress: nil
            ) {
                model.showCommandPalette(query: media.title)
                model.tmdbSearch.select(media)
            }
            .contextMenu {
                Button("Find Where to Watch") {
                    model.showCommandPalette(query: media.title)
                    model.tmdbSearch.select(media)
                }
                Divider()
                Button("Remove", systemImage: "xmark.circle") { model.watchlistStore.clearProgress(id: item.id) }
            }
        }
    }

    private func findPoster(for page: RecentServicePage) async {
        guard servicePosters[page.url] == nil,
              let results = try? await model.tmdbClient.search(query: page.title).results,
              let match = results.first(where: { $0.posterPath != nil }),
              let poster = model.tmdbSearch.imageConfiguration?.posterURL(path: match.posterPath)
        else { return }
        servicePosters[page.url] = poster
    }
}

/// A poster card saying where it plays.
struct HomeContinueCard: View {
    enum Source {
        case library(String)
        case service(SavedSite)
    }

    let title: String
    let detail: String?
    let posterURL: URL?
    let source: Source?
    let progress: Double?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Rectangle()
                    .fill(.quaternary)
                    .frame(width: 180, height: 240)
                    .overlay {
                        AsyncImage(url: posterURL) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                Text(title)
                                    .font(.headline)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(4)
                                    .padding(14)
                            }
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let progress {
                            ProgressView(value: progress)
                                .tint(.accentColor)
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .topLeading) { sourceBadge }
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(detail ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 180, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }

    @ViewBuilder
    private var sourceBadge: some View {
        switch source {
        case let .library(name):
            Image(systemName: "server.rack")
                .font(.caption2.weight(.semibold))
                .padding(6)
                .background(.ultraThinMaterial, in: Circle())
                .padding(8)
                .help("Plays from \(name)")
        case let .service(site):
            FaviconView(url: site.url)
                .frame(width: 18, height: 18)
                .padding(5)
                .background(.ultraThinMaterial, in: Circle())
                .padding(8)
                .help("Opens in \(site.name)")
        case nil:
            EmptyView()
        }
    }
}
