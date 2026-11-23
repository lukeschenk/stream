import SwiftUI

/// A movie library's front page: what's in progress, the watchlist, and a
/// few ways in, with the full sortable grid a page away.
struct JellyfinMovieShelves: View {
    let connection: JellyfinConnection
    let library: JellyfinItem
    let onOpen: (JellyfinItem) -> Void
    /// Opens the full grid, sorted to match the shelf when one is given.
    let onSeeAll: (JellyfinLibrarySort?) -> Void
    /// Opens a watchlist's page, from the watchlist shelf.
    var onOpenWatchlist: ((WatchlistList.ID) -> Void)?

    @Environment(JellyfinLibraryActions.self) private var actions

    @State private var shelves: [JellyfinShelfKind: [JellyfinItem]] = [:]

    private var watchlistIDs: [String] {
        JellyfinShelfLoader.watchlistIDs(in: actions.watchlist)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(JellyfinShelfLoader.visible(shelves, actions: actions)) { shelf in
                    row(shelf)
                }
            }
            .padding(.vertical, 24)
        }
        .navigationTitle(library.displayTitle)
        .toolbar {
            ToolbarItem {
                JellyfinRefreshMenu(actions: actions)
            }
            ToolbarItem {
                Button {
                    onSeeAll(nil)
                } label: {
                    Label("All Movies", systemImage: "square.grid.3x3")
                }
                .help("See every movie, with sorting and filters")
            }
        }
        .task(id: JellyfinShelvesKey(revision: actions.revision, watchlistIDs: watchlistIDs)) {
            await load()
        }
    }

    private func row(_ shelf: JellyfinShelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(shelf.title)
                    .font(.title2.weight(.semibold))
                Spacer()
                if let sort = shelf.kind.matchingSort {
                    Button("See All") { onSeeAll(sort) }
                        .buttonStyle(.link)
                } else if shelf.kind == .watchlist, let onOpenWatchlist {
                    let lists = actions.watchlist.lists
                    if lists.count > 1 {
                        Menu("Go to Watchlist") {
                            ForEach(lists) { list in
                                Button(list.name) { onOpenWatchlist(list.id) }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .foregroundStyle(Color.accentColor)
                    } else {
                        Button("Go to Watchlist") { onOpenWatchlist(WatchlistList.mainID) }
                            .buttonStyle(.link)
                    }
                }
            }
            .padding(.horizontal, 24)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 20) {
                    ForEach(shelf.items) { item in
                        JellyfinPosterCard(
                            item: item,
                            imageURL: connection.client?.imageURL(for: item, maxWidth: 400),
                            aspectRatio: 2 / 3
                        ) {
                            onOpen(item)
                        }
                        .frame(width: 150)
                        .contextMenu { JellyfinItemMenu(item: item, actions: actions) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 4)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func load() async {
        guard let client = connection.client, let userID = connection.account?.userID else { return }
        let loaded = await JellyfinShelfLoader.load(
            client: client,
            userID: userID,
            library: library,
            watchlistIDs: watchlistIDs,
            previous: shelves
        )
        guard !Task.isCancelled else { return }
        shelves = loaded
    }
}
