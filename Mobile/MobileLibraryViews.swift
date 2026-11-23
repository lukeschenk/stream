import SwiftUI

/// The Library tab: each library as a big artwork tile.
struct MobileLibrariesView: View {
    let model: MobileModel

    @State private var isRefreshing = false

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 300), spacing: MobileLayout.spacing)]
    }

    var body: some View {
        ScrollView {
            #if os(iOS)
                if !MobileDownloads.shared.records.isEmpty {
                    NavigationLink(value: MobileRoute.downloads) {
                        HStack {
                            Label("Downloads", systemImage: "arrow.down.circle.fill")
                                .font(.headline)
                            Spacer()
                            Text("\(MobileDownloads.shared.records.count)")
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.tertiary)
                        }
                        .padding()
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .padding([.horizontal, .top])
                }
            #endif

            LazyVGrid(columns: columns, spacing: MobileLayout.spacing) {
                ForEach(model.jellyfin.libraries) { library in
                    NavigationLink(value: MobileRoute.jellyfinFolder(library)) {
                        tile(library)
                    }
                    .cardButtonStyle()
                }
            }
            .padding()

            if let error = model.jellyfin.librariesError {
                MobileErrorView(message: error) {
                    Task { await model.jellyfin.refreshLibraries() }
                }
            }
        }
        .overlay {
            if model.jellyfin.isLoadingLibraries, model.jellyfin.libraries.isEmpty {
                ProgressView()
            }
        }
        .navigationTitle(model.jellyfin.account?.serverName ?? "Library")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await refresh() }
                } label: {
                    if isRefreshing {
                        ProgressView()
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshing)
            }
        }
        #if os(iOS)
        .refreshable { await refresh() }
        #endif
        .task(id: model.jellyfin.account) {
            await model.jellyfin.refreshLibraries()
        }
    }

    private func tile(_ library: JellyfinItem) -> some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: model.jellyfin.client?.imageURL(for: library, maxWidth: 900)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: library.librarySystemImage)
                            .font(.system(size: 44))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                Label(library.displayTitle, systemImage: library.librarySystemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding()
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    /// Reloads, and has the server look for new files.
    private func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await model.refreshLibrary()
    }
}

struct MobileLibraryGridView: View {
    let model: MobileModel
    let parent: JellyfinItem
    /// A stored sort to start from, replacing the remembered one.
    let initialSort: String?

    @State private var items: [JellyfinItem] = []
    @State private var totalCount: Int?
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// Bumped on every reload so pages from an older sort are dropped.
    @State private var generation = 0
    @AppStorage private var storedSort: String

    /// A shelf's "See All" order, for this visit only.
    @State private var shelfSort: JellyfinLibrarySort?

    init(model: MobileModel, parent: JellyfinItem, initialSort: String? = nil) {
        self.model = model
        self.parent = parent
        self.initialSort = initialSort
        _storedSort = AppStorage(wrappedValue: "", JellyfinLibrarySort.storageKey(forLibraryID: parent.id))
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

    private var actions: JellyfinLibraryActions {
        model.libraryActions
    }

    /// Two wide columns on iPhone, more on bigger screens; cards fill them.
    private var columns: [GridItem] {
        #if os(tvOS)
            [GridItem(.adaptive(minimum: MobileLayout.posterWidth), spacing: MobileLayout.spacing)]
        #else
            [GridItem(.adaptive(minimum: 150), spacing: MobileLayout.spacing)]
        #endif
    }

    /// The A–Z bar, for title order on touch screens.
    private var showsIndex: Bool {
        #if os(tvOS)
            false
        #else
            sort.field == .title && (totalCount ?? 0) > 30
        #endif
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if sort != .default {
                    JellyfinSortSummary(sort: sort) { setSort(.default) }
                        .padding([.horizontal, .top])
                }

                JellyfinUnmatchedCard(library: parent, actions: actions)
                    .padding([.horizontal, .top])

                LazyVGrid(columns: columns, alignment: .leading, spacing: MobileLayout.spacing) {
                    ForEach(items.filter(actions.isVisible)) { item in
                        let shown = actions.resolved(item)
                        JellyfinItemLink(item: shown) {
                            JellyfinCard(
                                item: shown,
                                imageURL: model.jellyfin.client?.imageURL(for: shown, maxWidth: 500),
                                aspectRatio: 2 / 3,
                                width: nil
                            )
                        }
                        .id(item.id)
                        .contextMenu { JellyfinItemMenu(item: shown, actions: actions) }
                        .onAppear {
                            if item.id == items.last?.id {
                                Task { await loadMore() }
                            }
                        }
                    }
                }
                .padding()
                .padding(.trailing, showsIndex ? 14 : 0)

                if isLoading {
                    ProgressView().padding()
                } else if let errorMessage {
                    MobileErrorView(message: errorMessage) {
                        Task { await loadMore() }
                    }
                }
            }
            #if os(iOS)
            .overlay(alignment: .trailing) {
                if showsIndex {
                    MobileLetterIndex { letter in
                        Task { await jump(to: letter, with: proxy) }
                    }
                }
            }
            #endif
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
        .onChange(of: actions.reloadRequest) {
            Task { await reload() }
        }
        #if os(iOS)
        .refreshable { await reload() }
        #endif
        .toolbar {
            ToolbarItem {
                JellyfinSortMenu(sort: sort, onChange: setSort)
            }
        }
        .task {
            if items.isEmpty {
                await loadMore()
            }
        }
    }

    /// Scrolls to the first title under a letter, loading more of the
    /// library until it's there.
    private func jump(to letter: String, with proxy: ScrollViewProxy) async {
        func target() -> JellyfinItem? {
            let visible = items.filter(actions.isVisible)
            if let exact = visible.first(where: { $0.indexLetter == letter }) {
                return exact
            }
            // No titles under that letter: the next one along.
            return sort.ascending
                ? visible.first { $0.indexLetter > letter }
                : visible.first { $0.indexLetter < letter }
        }

        while target() == nil || (target()?.indexLetter != letter && !isComplete) {
            guard !isComplete, !Task.isCancelled else { break }
            let before = items.count
            await loadMore()
            if items.count == before { break }
        }
        if let item = target() {
            proxy.scrollTo(item.id, anchor: .top)
        }
    }

    private var isComplete: Bool {
        totalCount.map { items.count >= $0 } ?? false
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
              let client = model.jellyfin.client,
              let userID = model.jellyfin.account?.userID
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
            model.jellyfin.handle(error)
            errorMessage = error.localizedDescription
        }
    }
}

struct MobileSeriesView: View {
    let model: MobileModel
    let series: JellyfinItem

    @Environment(\.playJellyfinItem) private var play
    @State private var seasons: [JellyfinItem] = []
    @State private var selectedSeasonID: String?
    @State private var episodes: [JellyfinItem] = []
    @State private var errorMessage: String?

    private var current: JellyfinItem {
        model.libraryActions.resolved(series)
    }

    var body: some View {
        List {
            if current.looksUnmatched {
                JellyfinUnmatchedNotice(item: current) { model.libraryActions.fixingMatch = current }
            }

            if let overview = series.overview {
                Text(overview)
                    .foregroundStyle(.secondary)
            }

            if seasons.count > 1 {
                Picker("Season", selection: $selectedSeasonID) {
                    ForEach(seasons) { season in
                        Text(season.displayTitle).tag(Optional(season.id))
                    }
                }
            }

            Section {
                ForEach(episodes) { episode in
                    Button {
                        play(episode)
                    } label: {
                        episodeRow(episode)
                    }
                    #if os(iOS)
                    .swipeActions(edge: .leading) {
                        MobileDownloadButton(item: episode, model: model) { title, systemImage in
                            Label(title, systemImage: systemImage)
                        }
                        .tint(.accentColor)
                    }
                    #endif
                }
            }

            if let errorMessage {
                MobileErrorView(message: errorMessage) {
                    Task { await loadSeasons() }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Fix Match…", systemImage: "wand.and.stars") {
                        model.libraryActions.fixingMatch = current
                    }
                    Button("Refresh Details", systemImage: "arrow.clockwise") {
                        Task { await model.libraryActions.refreshMetadata(current) }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .navigationTitle(series.displayTitle)
        .task { await loadSeasons() }
        .task(id: selectedSeasonID) { await loadEpisodes() }
    }

    private func episodeRow(_ episode: JellyfinItem) -> some View {
        HStack(alignment: .top, spacing: 14) {
            MobileArtwork(
                url: model.jellyfin.client?.imageURL(for: episode, maxWidth: 500),
                aspectRatio: 16 / 9,
                progress: episode.progress,
                isPlayed: episode.isPlayed
            )
            .frame(width: MobileLayout.landscapeWidth * 0.6)

            VStack(alignment: .leading, spacing: 4) {
                Text([episode.episodeLabel, episode.displayTitle].compactMap { $0 }.joined(separator: " · "))
                    .font(.headline)
                if let overview = episode.overview {
                    Text(overview)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func loadSeasons() async {
        guard let client = model.jellyfin.client,
              let userID = model.jellyfin.account?.userID
        else { return }

        do {
            seasons = try await client.seasons(seriesID: series.id, userID: userID)
            errorMessage = nil
            if selectedSeasonID == nil {
                selectedSeasonID = (
                    seasons.first { ($0.userData?.unplayedItemCount ?? 0) > 0 } ?? seasons.first
                )?.id
            }
        } catch is CancellationError {
            return
        } catch {
            model.jellyfin.handle(error)
            errorMessage = error.localizedDescription
        }
    }

    private func loadEpisodes() async {
        guard let seasonID = selectedSeasonID,
              let client = model.jellyfin.client,
              let userID = model.jellyfin.account?.userID
        else { return }

        do {
            episodes = try await client.episodes(seriesID: series.id, seasonID: seasonID, userID: userID)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            model.jellyfin.handle(error)
            errorMessage = error.localizedDescription
        }
    }
}

#if os(iOS)
/// The A–Z strip down the right edge: tap or drag to jump to a letter.
struct MobileLetterIndex: View {
    static let letters = ["#"] + (65 ... 90).map { String(UnicodeScalar($0)!) }

    let jump: (String) -> Void
    @State private var current: String?

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ForEach(Self.letters, id: \.self) { letter in
                    Text(letter)
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(current == letter ? Color.primary : Color.accentColor)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let step = geometry.size.height / CGFloat(Self.letters.count)
                        let index = min(max(Int(value.location.y / step), 0), Self.letters.count - 1)
                        let letter = Self.letters[index]
                        if letter != current {
                            current = letter
                            jump(letter)
                        }
                    }
                    .onEnded { _ in current = nil }
            )
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: current)
            #endif
        }
        .frame(width: 18)
        .frame(maxHeight: 520)
        .padding(.trailing, 2)
        .accessibilityHidden(true)
    }
}
#endif
