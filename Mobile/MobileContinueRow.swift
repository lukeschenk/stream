import SwiftUI

/// Everything you're partway through, in one row like the Mac's Home:
/// Jellyfin titles in progress, then up next, then shows you were following
/// on a service.
struct MobileContinueRow: View {
    let model: MobileModel
    let resume: [JellyfinItem]
    let nextUp: [JellyfinItem]

    @Environment(\.playJellyfinItem) private var play

    private enum Entry: Identifiable {
        case library(JellyfinItem, isUpNext: Bool)
        case followedShow(WatchlistItem, TMDBMediaResult)

        var id: String {
            switch self {
            case let .library(item, _): "library-\(item.id)"
            case let .followedShow(item, _): "show-\(item.id)"
            }
        }
    }

    private var entries: [Entry] {
        let inProgress = resume.map { Entry.library($0, isUpNext: false) }
        let upNext = nextUp.map { Entry.library($0, isUpNext: true) }
        let shows = model.watchlist.showsInProgress.compactMap { item in
            item.tmdbMetadata.map { Entry.followedShow(item, $0) }
        }
        return inProgress + upNext + shows
    }

    var body: some View {
        let entries = entries
        if !entries.isEmpty {
            MobileShelf(title: "Continue Watching") {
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
            let label = MobileContinueCard(
                title: item.seriesName ?? item.displayTitle,
                detail: [item.episodeLabel, item.remainingLabel ?? (isUpNext ? "Up next" : nil)]
                    .compactMap { $0 }.joined(separator: " · "),
                posterURL: model.jellyfin.client?.posterURL(for: item, maxWidth: 400),
                showsServerBadge: true,
                progress: item.progress
            )
            Group {
                if item.progress != nil {
                    // Partway through: carry on playing, as on the Mac.
                    Button { play(item) } label: { label }
                        .cardButtonStyle()
                } else {
                    JellyfinItemLink(item: item) { label }
                }
            }
            .contextMenu { JellyfinItemMenu(item: item, actions: model.libraryActions) }

        case let .followedShow(item, media):
            NavigationLink(value: MobileRoute.media(media)) {
                MobileContinueCard(
                    title: media.title,
                    detail: item.progress.map { "Last: \($0.label)" }
                        ?? model.schedules.schedule(for: media)?.shortSummary(),
                    posterURL: model.search.imageConfiguration?.posterURL(path: media.posterPath),
                    showsServerBadge: false,
                    progress: nil
                )
            }
            .cardButtonStyle()
            .task { await model.schedules.load(for: media) }
            .contextMenu {
                Button("Remove", systemImage: "xmark.circle") { model.watchlist.clearProgress(id: item.id) }
            }
        }
    }
}

/// A poster with a progress bar, and a server badge for library titles.
private struct MobileContinueCard: View {
    let title: String
    let detail: String?
    let posterURL: URL?
    let showsServerBadge: Bool
    let progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MobileArtwork(url: posterURL, aspectRatio: 2 / 3)
                .overlay(alignment: .bottom) {
                    if let progress {
                        ProgressView(value: progress)
                            .tint(.accentColor)
                            .padding(8)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if showsServerBadge {
                        Image(systemName: "server.rack")
                            .font(.caption2.weight(.semibold))
                            .padding(6)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(6)
                    }
                }
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Text(detail ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: MobileLayout.posterWidth)
    }
}
