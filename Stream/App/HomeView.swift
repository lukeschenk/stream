import SwiftUI

struct HomeView: View {
    let model: AppModel
    @State private var jellyfinResume: [JellyfinItem] = []
    @State private var jellyfinNextUp: [JellyfinItem] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                // What you were last watching, or what's up next, leads.
                if let latest = jellyfinResume.first ?? jellyfinNextUp.first {
                    HomeJellyfinHero(
                        item: latest,
                        label: jellyfinResume.isEmpty ? "Up Next" : "Continue Watching",
                        artworkURL: model.jellyfin.client?.backdropURL(for: latest, maxWidth: 1920),
                        resume: { model.openJellyfinItem(latest, play: true) },
                        details: { model.openJellyfinItem(latest, play: false) }
                    )
                }
                HomeContinueRow(
                    model: model,
                    resume: jellyfinResume,
                    nextUp: jellyfinNextUp,
                    featuredID: (jellyfinResume.first ?? jellyfinNextUp.first)?.id
                ) { item in
                    model.jellyfin.hideFromNextUp(item)
                    jellyfinNextUp.removeAll { $0.id == item.id }
                }
                watchlistShelf
            }
            .padding(.bottom, 32)
            .padding(.top, jellyfinResume.isEmpty && jellyfinNextUp.isEmpty ? 24 : 0)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem {
                Button { model.showCommandPalette() } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .help("Find a movie or TV show")
            }
        }
        .task {
            await StreamNotifier.shared.checkFollowedShows(in: model.watchlistStore, schedules: model.showSchedules)
        }
        .task(id: HomeJellyfinKey(account: model.jellyfin.account, refresh: model.jellyfinRefreshCount)) {
            await loadJellyfin()
        }
        .refreshShortcut {
            Task { await model.refreshJellyfin() }
        }
    }

    private func loadJellyfin() async {
        guard let client = model.jellyfin.client, let userID = model.jellyfin.account?.userID else {
            jellyfinResume = []
            jellyfinNextUp = []
            return
        }
        async let resume = client.resumeItems(userID: userID)
        async let nextUp = client.nextUp(userID: userID)
        let loadedResume = (try? await resume) ?? []
        let loadedNextUp = model.jellyfin.withoutHiddenNextUp((try? await nextUp) ?? [])
        guard !Task.isCancelled else { return }
        jellyfinResume = loadedResume
        jellyfinNextUp = loadedNextUp
    }

    /// One row per watchlist.
    private var watchlistShelf: some View {
        ForEach(model.watchlistStore.lists) { list in
            watchlistShelf(for: list)
        }
    }

    private func watchlistShelf(for list: WatchlistList) -> some View {
        let items = model.watchlistStore.items(in: list.id).compactMap { item in
            item.tmdbMetadata.map { (id: item.id, media: $0) }
        }
        return Group {
            if !items.isEmpty {
                HomeShelf(title: model.watchlistStore.lists.count > 1 ? list.name : "Watchlist") {
                    ForEach(items, id: \.id) { item in
                        card(item.media, actionLabel: "Find Providers") { showProviders(for: item.media) }
                    }
                }
            }
        }
    }

    private func card(
        _ media: TMDBMediaResult,
        actionLabel: String,
        showsPlayIcon: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        HomePosterCard(
            media: media,
            posterURL: model.tmdbSearch.imageConfiguration?.posterURL(path: media.posterPath),
            actionLabel: actionLabel,
            showsPlayIcon: showsPlayIcon,
            action: action
        )
    }

    private func showProviders(for media: TMDBMediaResult) {
        model.showCommandPalette(query: media.title)
        model.tmdbSearch.select(media)
    }
}

private enum HomeShelfLayout {
    static let posterWidth: CGFloat = 180
    static let spacing: CGFloat = 20
}

struct HomeShelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(x: 0)
    @State private var metrics = HomeShelfScrollMetrics(offset: 0, viewportWidth: 0, contentWidth: 0)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                ControlGroup {
                    Button("Previous Titles", systemImage: "chevron.left") { page(by: -1) }
                        .disabled(metrics.offset <= 1)
                    Button("Next Titles", systemImage: "chevron.right") { page(by: 1) }
                        .disabled(metrics.offset >= metrics.maximumOffset - 1)
                }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .accessibilityLabel("\(title) navigation")
            }
            .padding(.horizontal, 32)
            ScrollView(.horizontal) {
                LazyHStack(spacing: HomeShelfLayout.spacing) { content }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 4)
            }
            .frame(height: 290)
            .scrollIndicators(.visible, axes: .horizontal)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollPosition($position)
            .onScrollGeometryChange(for: HomeShelfScrollMetrics.self) { geometry in
                HomeShelfScrollMetrics(
                    offset: max(0, geometry.contentOffset.x),
                    viewportWidth: geometry.containerSize.width,
                    contentWidth: geometry.contentSize.width
                )
            } action: { _, updated in
                metrics = updated
            }
        }
    }

    private func page(by direction: CGFloat) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            position.scrollTo(x: metrics.destination(direction: direction))
        }
    }
}

struct HomeShelfScrollMetrics: Equatable {
    let offset: CGFloat
    let viewportWidth: CGFloat
    let contentWidth: CGFloat

    var maximumOffset: CGFloat {
        max(0, contentWidth - viewportWidth)
    }

    func destination(direction: CGFloat) -> CGFloat {
        // Keep one card overlapping between pages to preserve the reader's place.
        let cardStride = HomeShelfLayout.posterWidth + HomeShelfLayout.spacing
        let pageWidth = max(cardStride, viewportWidth - cardStride)
        return min(maximumOffset, max(0, offset + direction * pageWidth))
    }
}

private struct HomePosterCard: View {
    let media: TMDBMediaResult
    let posterURL: URL?
    let actionLabel: String
    let showsPlayIcon: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HomeArtwork(url: posterURL, contentMode: .fill, placeholderTitle: media.title)
                .frame(width: HomeShelfLayout.posterWidth, height: 270)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            if showsPlayIcon {
                                Image(systemName: "play.fill")
                            }
                            Text([media.year, media.mediaType == .movie ? "Movie" : "TV Show"]
                                .compactMap(\.self).joined(separator: " · "))
                        }
                        .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.white)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 24)
                    .background {
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.9)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.12))
                }
                .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(actionLabel): \(media.title)")
        .help("\(media.title) — \(actionLabel)")
        .contextMenu {
            Button(actionLabel, action: action)
        }
    }
}

private struct HomeArtwork: View {
    let url: URL?
    let contentMode: ContentMode
    let placeholderTitle: String?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                GeometryReader { geometry in
                    AsyncImage(url: url) { image in
                        image.resizable().aspectRatio(contentMode: contentMode)
                    } placeholder: {
                        VStack(spacing: 12) {
                            Image(systemName: "film").font(.largeTitle).foregroundStyle(.tertiary)
                            if let placeholderTitle {
                                Text(placeholderTitle).font(.headline).multilineTextAlignment(.center).lineLimit(3)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                }
            }
            .accessibilityHidden(true)
    }
}

private struct HomeJellyfinKey: Equatable {
    let account: JellyfinAccount?
    let refresh: Int
}
