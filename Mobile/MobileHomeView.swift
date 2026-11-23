import SwiftUI

struct MobileHomeView: View {
    let model: MobileModel

    @State private var resume: [JellyfinItem] = []
    @State private var nextUp: [JellyfinItem] = []
    @State private var errorMessage: String?

    private var jellyfin: JellyfinConnection {
        model.jellyfin
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if !jellyfin.isSignedIn || !model.hasServices {
                    MobileGetStarted(model: model)
                        .padding(.horizontal)
                }

                MobileContinueRow(model: model, resume: resume, nextUp: nextUp)
                if let errorMessage {
                    MobileErrorView(message: errorMessage) {
                        Task { await load() }
                    }
                }

                watchlistShelf
            }
            .padding(.vertical)
        }
        .navigationTitle(model.profile == .main ? "Home" : "\(model.profile.displayName) Home")
        .task(id: HomeLoadKey(account: jellyfin.account, revision: model.libraryActions.revision)) { await load() }
        #if os(iOS)
            .refreshable { await load() }
        #endif
    }

    /// One row per watchlist.
    private var watchlistShelf: some View {
        ForEach(model.watchlist.lists) { list in
            watchlistShelf(for: list)
        }
    }

    @ViewBuilder
    private func watchlistShelf(for list: WatchlistList) -> some View {
        let items = model.watchlist.items(in: list.id).filter { $0.tmdbMetadata != nil || $0.jellyfinItemID != nil }
        if !items.isEmpty {
            MobileShelf(title: model.watchlist.lists.count > 1 ? list.name : "Watchlist") {
                ForEach(items) { item in
                    watchlistCard(item)
                }
            }
        }
    }

    /// A watchlist title: its library page if it came from Jellyfin, its
    /// streaming page otherwise.
    @ViewBuilder
    private func watchlistCard(_ item: WatchlistItem) -> some View {
        let label = VStack(alignment: .leading, spacing: 6) {
            MobileArtwork(url: model.posterURL(for: item), aspectRatio: 2 / 3)
            Text(item.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            if let year = item.year.map(String.init) ?? item.tmdbMetadata?.year {
                Text(year)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: MobileLayout.posterWidth)

        if let jellyfinID = item.jellyfinItemID, jellyfin.isSignedIn {
            NavigationLink(
                value: MobileRoute.jellyfinDetails(JellyfinItem(id: jellyfinID, name: item.title, type: "Movie"))
            ) { label }
                .cardButtonStyle()
        } else if let media = item.tmdbMetadata {
            NavigationLink(value: MobileRoute.media(media)) { label }
                .cardButtonStyle()
        }
    }

    private func load() async {
        Task { await model.refreshWatchlistFromLibrary() }
        Task { await StreamNotifier.shared.checkFollowedShows(in: model.watchlist, schedules: model.schedules) }
        guard let client = jellyfin.client,
              let userID = jellyfin.account?.userID
        else {
            resume = []
            nextUp = []
            return
        }

        do {
            async let resumeItems = client.resumeItems(userID: userID)
            async let nextUpItems = client.nextUp(userID: userID)
            let (loadedResume, loadedNextUp) = try await (resumeItems, nextUpItems)
            resume = loadedResume
            nextUp = jellyfin.withoutHiddenNextUp(loadedNextUp)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            jellyfin.handle(error)
            errorMessage = error.localizedDescription
        }
    }
}

struct MobileMediaCard: View {
    let media: TMDBMediaResult
    let posterURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MobileArtwork(url: posterURL, aspectRatio: 2 / 3)
            Text(media.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            if let year = media.year {
                Text(year)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: MobileLayout.posterWidth)
    }
}

/// Shown until Jellyfin and at least one service are set up.
private struct MobileGetStarted: View {
    let model: MobileModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Set Up Stream")
                .font(.title2.weight(.semibold))

            if !model.hasServices {
                NavigationLink {
                    MobileServicesView(model: model)
                } label: {
                    Label("Choose your streaming services", systemImage: "square.grid.2x2")
                }
            }
            if !model.jellyfin.isSignedIn {
                NavigationLink {
                    JellyfinSettingsView(connection: model.jellyfin, profile: model.profile)
                        .navigationTitle("Jellyfin")
                } label: {
                    Label("Connect your Jellyfin server", systemImage: "server.rack")
                }
            }

            Text("Your watchlist syncs from your Mac through iCloud.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct HomeLoadKey: Equatable {
    let account: JellyfinAccount?
    let revision: Int
}
