import SwiftUI

enum JellyfinRoute: Hashable {
    case series(JellyfinItem)
    case folder(JellyfinItem)
    case details(JellyfinItem)
    /// A library's full grid, with sorting and filters.
    case allItems(JellyfinItem, sort: String?)
    case player(JellyfinItem, fromStart: Bool)
}

/// The detail pane for a Jellyfin sidebar row: a library grid or the
/// Continue Watching overview, with details, series and playback pushed on
/// top.
struct JellyfinBrowseView: View {
    let model: AppModel
    let destination: JellyfinDestination

    @State private var path: [JellyfinRoute] = []
    @State private var didAutoplay = false
    @State private var actions: JellyfinLibraryActions

    init(model: AppModel, destination: JellyfinDestination) {
        self.model = model
        self.destination = destination
        _actions = State(initialValue: JellyfinLibraryActions(
            connection: model.jellyfin,
            watchlist: model.watchlistStore,
            addToWatchlist: { model.addWatchlistItem(jellyfinItem: $0, list: $1) },
            removeFromWatchlist: model.removeWatchlistItem
        ))
    }

    private var connection: JellyfinConnection {
        model.jellyfin
    }

    var body: some View {
        NavigationStack(path: $path) {
            root
                .navigationDestination(for: JellyfinRoute.self) { route in
                    destination(for: route)
                        // Pushed screens don't reliably inherit the stack's
                        // environment on macOS, so hand it over directly.
                        .environment(actions)
                }
        }
        .environment(actions)
        .jellyfinActionAlerts(actions)
        .onChange(of: model.jellyfinRefreshCount) { actions.reload() }
        .refreshShortcut { Task { await model.refreshJellyfin() } }
        .onAppear {
            actions.play = { item, fromStart in path.append(.player(item, fromStart: fromStart)) }
            actions.open = open
            actions.didDelete = { item in
                // Leave screens showing the deleted item.
                path.removeAll { $0.item?.id == item.id }
            }
        }
        .id(destination)
    }

    @ViewBuilder
    private func destination(for route: JellyfinRoute) -> some View {
                    switch route {
                    case let .series(series):
                        JellyfinSeriesView(connection: connection, series: series, onPlay: play)
                    case let .folder(folder):
                        JellyfinLibraryView(connection: connection, parent: folder, onOpen: open)
                    case let .details(item):
                        JellyfinItemDetailView(connection: connection, item: item)
                    case let .allItems(library, sort):
                        JellyfinLibraryView(connection: connection, parent: library, onOpen: open, initialSort: sort)
                    case let .player(item, fromStart):
                        JellyfinPlayerView(
                            connection: connection,
                            nowPlaying: model.nowPlaying,
                            item: item,
                            startFromBeginning: fromStart
                        )
                    }
    }

    @ViewBuilder
    private var root: some View {
        if !connection.isSignedIn {
            ContentUnavailableView(
                "Not Signed In",
                systemImage: "server.rack",
                description: Text("Sign in to your Jellyfin server in Settings.")
            )
        } else {
            switch destination {
            case .watching:
                JellyfinWatchingView(model: model, onOpen: open)
            case let .library(id):
                if let library = connection.library(id: id) {
                    if library.collectionType == "movies" {
                        JellyfinMovieShelves(
                            connection: connection,
                            library: library,
                            onOpen: open,
                            onSeeAll: { sort in path.append(.allItems(library, sort: sort?.storageValue)) },
                            onOpenWatchlist: { model.select(.watchlist($0)) }
                        )
                    } else {
                        JellyfinLibraryView(connection: connection, parent: library, onOpen: open)
                    }
                } else {
                    ContentUnavailableView(
                        "Library Unavailable",
                        systemImage: "rectangle.stack.badge.minus",
                        description: Text("This library is no longer on the server.")
                    )
                }
            case let .item(id, title):
                JellyfinItemDetailView(
                    connection: connection,
                    item: JellyfinItem(id: id, name: title, type: "Movie")
                )
            case let .resume(item):
                JellyfinItemDetailView(connection: connection, item: item)
                    .onAppear {
                        guard !didAutoplay else { return }
                        didAutoplay = true
                        path.append(.player(item, fromStart: false))
                    }
            }
        }
    }

    private func open(_ item: JellyfinItem) {
        switch item.kind {
        case .series:
            path.append(.series(item))
        case .movie, .video:
            path.append(.details(item))
        case .episode:
            path.append(.player(item, fromStart: false))
        case .season, .folder, .other:
            path.append(.folder(item))
        }
    }

    private func play(_ item: JellyfinItem) {
        path.append(.player(item, fromStart: false))
    }
}

private extension JellyfinRoute {
    var item: JellyfinItem? {
        switch self {
        case let .series(item), let .folder(item), let .details(item), let .allItems(item, _), let .player(item, _):
            item
        }
    }
}

// MARK: - Library grid

struct JellyfinLibraryView: View {
    let connection: JellyfinConnection
    let parent: JellyfinItem
    let onOpen: (JellyfinItem) -> Void

    @Environment(JellyfinLibraryActions.self) private var actions

    @State private var items: [JellyfinItem] = []
    @State private var totalCount: Int?
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// Bumped on every reload so pages from an older sort are dropped.
    @State private var generation = 0
    @AppStorage private var storedSort: String

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 190), spacing: 20)]

    /// A shelf's "See All" order, for this visit only.
    @State private var shelfSort: JellyfinLibrarySort?

    init(
        connection: JellyfinConnection,
        parent: JellyfinItem,
        onOpen: @escaping (JellyfinItem) -> Void,
        initialSort: String? = nil
    ) {
        self.connection = connection
        self.parent = parent
        self.onOpen = onOpen
        _storedSort = AppStorage(wrappedValue: "", Self.sortKey(for: parent))
        _shelfSort = State(initialValue: initialSort.map(JellyfinLibrarySort.init(storageValue:)))
    }

    private var defaultTitle: String {
        parent.collectionType == "movies" ? "All Movies" : parent.displayTitle
    }

    private var sort: JellyfinLibrarySort {
        shelfSort ?? JellyfinLibrarySort(storageValue: storedSort)
    }

    private func setSort(_ newSort: JellyfinLibrarySort) {
        if shelfSort != nil {
            shelfSort = newSort
        } else {
            storedSort = newSort.storageValue
        }
        Task { await reload() }
    }

    static func sortKey(for library: JellyfinItem) -> String {
        JellyfinLibrarySort.storageKey(forLibraryID: library.id)
    }

    var body: some View {
        ScrollView {
            if sort != .default {
                JellyfinSortSummary(sort: sort) { setSort(.default) }
                    .frame(maxWidth: 520, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .top], 24)
            }

            JellyfinUnmatchedCard(library: parent, actions: actions)
                .padding([.horizontal, .top], 24)

            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                ForEach(items.filter(actions.isVisible)) { item in
                    let shown = actions.resolved(item)
                    JellyfinPosterCard(
                        item: shown,
                        imageURL: connection.client?.imageURL(for: shown, maxWidth: 400),
                        aspectRatio: 2 / 3
                    ) {
                        onOpen(shown)
                    }
                    .contextMenu { JellyfinItemMenu(item: shown, actions: actions) }
                    .onAppear {
                        if item.id == items.last?.id {
                            Task { await loadMore() }
                        }
                    }
                }
            }
            .padding(24)

            JellyfinLoadingFooter(isLoading: isLoading, errorMessage: errorMessage) {
                Task { await loadMore() }
            }
        }
        .overlay {
            if !isLoading, errorMessage == nil, totalCount == 0 {
                if sort.unwatchedOnly {
                    ContentUnavailableView(
                        "All Watched",
                        systemImage: "checkmark.circle",
                        description: Text("Turn off Unwatched Only to see everything.")
                    )
                } else {
                    ContentUnavailableView("Nothing Here Yet", systemImage: "film.stack")
                }
            }
        }
        .navigationTitle(sort.pageTitle(otherwise: defaultTitle))
        .toolbar {
            ToolbarItem {
                JellyfinRefreshMenu(actions: actions)
            }
            ToolbarItem {
                JellyfinSortMenu(sort: sort, onChange: setSort)
            }
        }
        .onChange(of: actions.reloadRequest) {
            Task { await reload() }
        }
        .task {
            if items.isEmpty {
                await loadMore()
            }
        }
    }

    private func reload() async {
        generation += 1
        items = []
        totalCount = nil
        errorMessage = nil
        isLoading = false
        await loadMore()
    }

    private func loadMore() async {
        guard !isLoading,
              let client = connection.client,
              let userID = connection.account?.userID
        else { return }

        if let totalCount, items.count >= totalCount {
            return
        }

        isLoading = true
        let started = generation
        defer {
            if started == generation { isLoading = false }
        }

        do {
            let page = try await client.items(
                userID: userID,
                parentID: parent.id,
                collectionType: parent.collectionType,
                startIndex: items.count,
                sort: sort
            )
            guard started == generation else { return }
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            totalCount = page.items.isEmpty ? items.count : page.totalCount
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard started == generation else { return }
            connection.handle(error)
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Continue Watching and Next Up

struct JellyfinWatchingView: View {
    let model: AppModel
    let onOpen: (JellyfinItem) -> Void

    private var connection: JellyfinConnection {
        model.jellyfin
    }

    @Environment(JellyfinLibraryActions.self) private var actions

    @State private var resume: [JellyfinItem] = []
    @State private var nextUp: [JellyfinItem] = []
    @State private var hasLoaded = false
    @State private var errorMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 20)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                shelf("Continue Watching", items: resume.filter(actions.isVisible).map(actions.resolved).filter {
                    $0.progress != nil && !$0.isPlayed
                })
                shelf("Next Up", items: nextUp.filter(actions.isVisible))
                SavedPagesShelf(model: model)
            }
            // Fill the width even when empty, so the empty message isn't
            // squeezed into the width of the padding.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)

            JellyfinLoadingFooter(isLoading: !hasLoaded, errorMessage: errorMessage) {
                Task { await load() }
            }
        }
        .overlay {
            if hasLoaded, errorMessage == nil, resume.isEmpty, nextUp.isEmpty,
               model.continueWatchingStore.sortedItems.isEmpty {
                ContentUnavailableView(
                    "Nothing in Progress",
                    systemImage: "play.circle",
                    description: Text("Start something from a library and it will show up here.")
                )
            }
        }
        .navigationTitle(connection.account?.serverName ?? "Jellyfin")
        // Reload when returning from the player so progress is current, and
        // after changes from a context menu.
        .task(id: actions.revision) { await load() }
    }

    @ViewBuilder
    private func shelf(_ title: String, items: [JellyfinItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.title2.weight(.semibold))

                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    ForEach(items) { item in
                        JellyfinPosterCard(
                            item: item,
                            imageURL: connection.client?.landscapeImageURL(for: item, maxWidth: 600),
                            aspectRatio: 16 / 9
                        ) {
                            onOpen(item)
                        }
                        .contextMenu { JellyfinItemMenu(item: item, actions: actions) }
                    }
                }
            }
        }
    }

    private func load() async {
        guard let client = connection.client,
              let userID = connection.account?.userID
        else { return }

        do {
            async let resumeItems = client.resumeItems(userID: userID)
            async let nextUpItems = client.nextUp(userID: userID)
            let (loadedResume, loadedNextUp) = try await (resumeItems, nextUpItems)
            resume = loadedResume
            nextUp = connection.withoutHiddenNextUp(loadedNextUp)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            connection.handle(error)
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
    }
}

// MARK: - Shared pieces

struct JellyfinPosterCard: View {
    let item: JellyfinItem
    let imageURL: URL?
    let aspectRatio: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                artwork

                Text(item.displayTitle)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)

                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.overview ?? item.displayTitle)
    }

    private var artwork: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                AsyncImage(url: imageURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: item.kind == .series ? "tv" : "film")
                            .font(.title)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let progress = item.progress, !item.isPlayed {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                        .padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if item.isPlayed {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(6)
                } else if let unplayed = item.userData?.unplayedItemCount, unplayed > 0, item.kind == .series {
                    Text("\(unplayed)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct JellyfinLoadingFooter: View {
    let isLoading: Bool
    let errorMessage: String?
    let retry: () -> Void

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
            } else if let errorMessage {
                VStack(spacing: 8) {
                    Text(errorMessage)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Try Again", action: retry)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 24)
    }
}
