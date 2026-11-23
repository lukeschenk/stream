import SwiftUI

/// A movie library's front page on iPhone, iPad and Apple TV: what's in
/// progress, the watchlist and a few ways in, with the full grid a tap away.
struct MobileMovieShelvesView: View {
    let model: MobileModel
    let library: JellyfinItem

    @State private var shelves: [JellyfinShelfKind: [JellyfinItem]] = [:]
    @State private var hasLoaded = false
    /// The watchlist picked from "Go to Watchlist".
    @State private var openedList: UUID?

    private var actions: JellyfinLibraryActions {
        model.libraryActions
    }

    private var watchlistIDs: [String] {
        JellyfinShelfLoader.watchlistIDs(in: model.watchlist)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header

                ForEach(JellyfinShelfLoader.visible(shelves, actions: actions)) { shelf in
                    row(shelf)
                }
            }
            .padding(.bottom)
        }
        .overlay {
            if !hasLoaded {
                ProgressView()
            }
        }
        .navigationTitle(library.displayTitle)
        #if os(iOS)
            // The page's own header carries the title, with All Movies beside
            // it; the bar keeps only the back button.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
            }
        #endif
        .navigationDestination(item: $openedList) { listID in
            MobileWatchlistView(model: model, listID: listID)
        }
        .task(id: JellyfinShelvesKey(revision: actions.revision, watchlistIDs: watchlistIDs)) {
            await load()
        }
        #if os(iOS)
        .refreshable { await load() }
        #endif
    }

    /// The title, with the full grid one tap away beside it.
    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(library.displayTitle)
                .font(.largeTitle.bold())
            Spacer()
            NavigationLink(value: MobileRoute.jellyfinAll(library, sort: nil)) {
                Label("All Movies", systemImage: "chevron.right")
                    .labelStyle(TrailingIconLabelStyle())
                    .font(.headline)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    /// Opens a watchlist: straight to it with one list, or pick one.
    @ViewBuilder
    private var watchlistLink: some View {
        let lists = model.watchlist.lists
        if lists.count > 1 {
            Menu("Go to Watchlist") {
                ForEach(lists) { list in
                    Button(list.name) { openedList = list.id }
                }
            }
            .font(.subheadline)
        } else {
            NavigationLink("Go to Watchlist", value: MobileRoute.watchlist(WatchlistList.mainID))
                .font(.subheadline)
        }
    }

    private func row(_ shelf: JellyfinShelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(shelf.title)
                    .font(.title2.weight(.semibold))
                Spacer()
                if let sort = shelf.kind.matchingSort {
                    NavigationLink("See All", value: MobileRoute.jellyfinAll(library, sort: sort.storageValue))
                        .font(.subheadline)
                } else if shelf.kind == .watchlist {
                    watchlistLink
                }
            }
            .padding(.horizontal)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: MobileLayout.spacing) {
                    ForEach(shelf.items) { item in
                        JellyfinItemLink(item: item) {
                            JellyfinCard(
                                item: item,
                                imageURL: model.jellyfin.client?.imageURL(for: item, maxWidth: 500),
                                aspectRatio: 2 / 3,
                                width: MobileLayout.posterWidth
                            )
                        }
                        .contextMenu { JellyfinItemMenu(item: item, actions: actions) }
                    }
                }
                .padding(.horizontal)
                #if os(tvOS)
                    .padding(.vertical, 30)
                #endif
            }
            .scrollIndicators(.hidden)
            // Let cards lift past the row's edges when held.
            .scrollClipDisabled()
        }
    }

    private func load() async {
        guard let client = model.jellyfin.client, let userID = model.jellyfin.account?.userID else { return }
        let loaded = await JellyfinShelfLoader.load(
            client: client,
            userID: userID,
            library: library,
            watchlistIDs: watchlistIDs,
            previous: shelves
        )
        guard !Task.isCancelled else { return }
        shelves = loaded
        hasLoaded = true
    }
}

/// Text then icon, as in "All Movies ›".
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}
