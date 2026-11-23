import SwiftUI

/// The Watchlist tab: every list, each opening to its titles.
struct MobileWatchlistsView: View {
    let model: MobileModel

    @State private var isNamingNewList = false
    @State private var renamingList: WatchlistList?
    @State private var deletingList: WatchlistList?
    @State private var listName = ""

    private var store: WatchlistStore {
        model.watchlist
    }

    var body: some View {
        List {
            ForEach(store.lists) { list in
                NavigationLink(value: MobileRoute.watchlist(list.id)) {
                    listRow(list)
                }
                .contextMenu {
                    Button("Rename…", systemImage: "pencil") {
                        listName = list.name
                        renamingList = list
                    }
                    if !list.isMain {
                        Button("Delete…", systemImage: "trash", role: .destructive) { deletingList = list }
                    }
                }
            }

            Button {
                listName = ""
                isNamingNewList = true
            } label: {
                Label("New Watchlist", systemImage: "plus")
            }
        }
        .navigationTitle("Watchlists")
        .task {
            await model.refreshWatchlistFromLibrary()
            model.availability.prefetch(store.items.compactMap(\.tmdbMetadata), region: model.search.selectedRegion)
        }
        .alert("New Watchlist", isPresented: $isNamingNewList) {
            TextField("Name, such as Family", text: $listName)
            Button("Create") { store.addList(named: listName) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename Watchlist", isPresented: isPresenting($renamingList), presenting: renamingList) { list in
            TextField("Name", text: $listName)
            Button("Rename") { store.renameList(id: list.id, to: listName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete “\(deletingList?.name ?? "")”?",
            isPresented: isPresenting($deletingList),
            titleVisibility: .visible,
            presenting: deletingList
        ) { list in
            Button("Delete List", role: .destructive) { store.deleteList(id: list.id) }
        } message: { list in
            Text("Its \(store.items(in: list.id).count) titles are removed too. This can’t be undone.")
        }
    }

    private func listRow(_ list: WatchlistList) -> some View {
        let items = store.items(in: list.id)
        return HStack(spacing: 14) {
            MobileArtwork(
                url: items.lazy.compactMap { model.posterURL(for: $0) }.first,
                aspectRatio: 2 / 3,
                placeholder: "bookmark"
            )
            .frame(width: MobileLayout.posterWidth * 0.45)

            VStack(alignment: .leading, spacing: 4) {
                Text(list.name)
                    .font(.headline)
                Text(items.count == 1 ? "1 title" : "\(items.count) titles")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func isPresenting<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

/// One watchlist's titles. Hold and drag to reorder; swipe to remove or
/// move to another list.
struct MobileWatchlistView: View {
    let model: MobileModel
    let listID: UUID

    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var storedFilter: String
    @State private var isRenaming = false
    @State private var isConfirmingDelete = false
    @State private var listName = ""

    private var store: WatchlistStore {
        model.watchlist
    }

    private var list: WatchlistList {
        store.list(id: listID)
    }

    init(model: MobileModel, listID: UUID) {
        self.model = model
        self.listID = listID
        _storedFilter = AppStorage(wrappedValue: WatchlistFilter.all.rawValue, WatchlistFilter.storageKey(for: listID))
    }

    private var filter: Binding<WatchlistFilter> {
        Binding(
            get: { WatchlistFilter(rawValue: storedFilter) ?? .all },
            set: { storedFilter = $0.rawValue }
        )
    }

    private var items: [WatchlistItem] {
        store.items(in: list.id).filter(filter.wrappedValue.includes)
    }

    var body: some View {
        List {
            WatchlistFilterPills(selection: filter)
            #if os(iOS)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            #endif

            ForEach(items) { item in
                row(for: item)
                #if os(iOS)
                    .swipeActions(edge: .trailing) {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            store.remove(id: item.id)
                        }
                    }
                    .swipeActions(edge: .leading) {
                        ForEach(store.lists.filter { $0.id != item.resolvedListID }) { other in
                            Button(other.name, systemImage: "folder") {
                                store.move(itemID: item.id, toList: other.id)
                            }
                            .tint(.indigo)
                        }
                    }
                #else
                    .contextMenu { itemMenu(for: item) }
                #endif
            }
            #if os(iOS)
            // Reordering works on the whole list, so only under All.
            .onMove(perform: filter.wrappedValue == .all ? { source, destination in
                store.move(fromOffsets: source, toOffset: destination, in: list.id)
            } : nil)
            #endif
        }
        #if os(iOS)
        .listStyle(.plain)
        #endif
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(
                    "\(list.name) Is Empty",
                    systemImage: "bookmark",
                    description: Text("Add titles from Search or your library. iCloud keeps them in sync.")
                )
            }
        }
        .navigationTitle(list.name)
        .task(id: items.map(\.id)) {
            model.availability.prefetch(items.compactMap(\.tmdbMetadata), region: model.search.selectedRegion)
            saveAvailability()
            for media in items.compactMap(\.tmdbMetadata) {
                await model.ratings.load(for: media)
            }
        }
        .onChange(of: model.availability.pendingCount) { _, pending in
            if pending == 0 { saveAvailability() }
        }
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Rename…", systemImage: "pencil") {
                        listName = list.name
                        isRenaming = true
                    }
                    if !list.isMain {
                        Button("Delete List…", systemImage: "trash", role: .destructive) {
                            isConfirmingDelete = true
                        }
                    }
                } label: {
                    Label("List", systemImage: "ellipsis")
                }
            }
        }
        #endif
        .alert("Rename Watchlist", isPresented: $isRenaming) {
            TextField("Name", text: $listName)
            Button("Rename") { store.renameList(id: list.id, to: listName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(list.name)”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete List", role: .destructive) {
                dismiss()
                store.deleteList(id: list.id)
            }
        } message: {
            Text("Its \(items.count) titles are removed too. This can’t be undone.")
        }
    }

    /// Saves fresh lookups onto the entries, so next time they show at once.
    private func saveAvailability() {
        var found: [WatchlistItem.ID: [String]] = [:]
        for item in store.items(in: list.id) {
            if let media = item.tmdbMetadata, let services = model.streamingServices(for: media) {
                found[item.id] = services.map(\.name)
            }
        }
        let arrivals = store.setAvailability(found)
        Task { await StreamNotifier.shared.announceArrivals(arrivals) }
    }

    /// Looks up when a title on your services leaves them. Saved for weeks,
    /// so this rarely costs a lookup.
    private func checkLeaving(_ item: WatchlistItem) async {
        guard let media = item.tmdbMetadata, item.availableOn?.isEmpty == false else { return }
        let region = model.search.selectedRegion
        await model.titleLinks.load(for: media, region: region)
        await StreamNotifier.shared.announceLeaving(
            item, links: model.titleLinks.links(for: media, region: region), sites: model.services.sites
        )
    }

    @ViewBuilder
    private func itemMenu(for item: WatchlistItem) -> some View {
        if store.lists.count > 1 {
            Menu("Move To", systemImage: "folder") {
                ForEach(store.lists.filter { $0.id != item.resolvedListID }) { other in
                    Button(other.name) { store.move(itemID: item.id, toList: other.id) }
                }
            }
        }
        Button("Remove from Watchlist", systemImage: "bookmark.slash", role: .destructive) {
            store.remove(id: item.id)
        }
    }

    @ViewBuilder
    private func row(for item: WatchlistItem) -> some View {
        // The latest lookup, or what was saved with the entry.
        let services = item.tmdbMetadata.flatMap { model.streamingServices(for: $0) }
            ?? item.availableOn.map { $0.compactMap(StreamingServiceCatalog.service(forProviderName:)) }
        let service = services?.first
        // Looked up and on none of your services, and not in your library.
        let unavailable = services?.isEmpty == true && item.jellyfinItemID == nil
        let savedFrom = item.url.flatMap { url in model.services.sites.first { $0.url?.host() == url.host() } }
        let label = WatchlistRowLabel(
            title: item.title,
            year: item.year.map(String.init) ?? item.tmdbMetadata?.year,
            posterURL: model.posterURL(for: item),
            service: service?.name,
            ratings: item.tmdbMetadata.flatMap { model.ratings.ratings(for: $0) },
            unavailableNote: unavailable ? (savedFrom.map { "No longer on \($0.name)" } ?? "Not on your services") : nil,
            alert: WatchlistAlerts.alert(
                for: item,
                links: item.tmdbMetadata.flatMap { model.titleLinks.links(for: $0, region: model.search.selectedRegion) },
                sites: model.services.sites
            ),
            check: { await checkLeaving(item) },
            checkID: item.availableOn
        )

        if let media = item.tmdbMetadata, let service, item.jellyfinItemID == nil {
            // On one of your services: tap to watch there, ⓘ for details.
            HStack {
                Button {
                    Task { await model.openTitle(media, on: service, with: openURL) }
                } label: {
                    label
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                NavigationLink(value: MobileRoute.media(media)) {
                    Image(systemName: "info.circle")
                        .font(.title3)
                }
                .fixedSize()
                .accessibilityLabel("Details")
            }
            #if os(iOS)
            .buttonStyle(.borderless)
            #endif
        } else if let jellyfinID = item.jellyfinItemID, model.jellyfin.isSignedIn {
            // Added from the library: open it there.
            NavigationLink(
                value: MobileRoute.jellyfinDetails(JellyfinItem(id: jellyfinID, name: item.title, type: "Movie"))
            ) {
                label
            }
        } else if let media = item.tmdbMetadata {
            NavigationLink(value: MobileRoute.media(media)) {
                label
            }
        } else {
            label
        }
    }
}

struct MobileSearchView: View {
    let model: MobileModel
    @AppStorage("searchOnlyMyServices") private var onlyMyServices = false

    private var search: TMDBSearchModel {
        model.search
    }

    private var filtersToMyServices: Bool {
        onlyMyServices && model.hasServices
    }

    private var displayedResults: [TMDBMediaResult] {
        let allowed = search.results.filter { model.ratings.allows($0, under: model.ageLimit) }
        guard filtersToMyServices else { return allowed }
        return allowed.filter { model.myServices(streaming: $0)?.isEmpty == false }
    }

    private var history: MobileSearchHistory {
        model.searchHistory
    }

    /// This week's picks that are on your services.
    private var suggestions: [TMDBMediaResult] {
        history.weeklyPicks.filter { model.myServices(streaming: $0)?.isEmpty == false }
    }

    var body: some View {
        List {
            if search.query.isEmpty {
                suggestionSections
            }

            if model.hasServices, !search.results.isEmpty {
                Toggle("Only On My Services", isOn: $onlyMyServices)
            }

            ForEach(displayedResults) { media in
                NavigationLink(value: MobileRoute.media(media)) {
                    resultRow(media)
                }
                #if os(iOS)
                .simultaneousGesture(TapGesture().onEnded { history.record(search: search.query) })
                #endif
                .onAppear {
                    if !filtersToMyServices {
                        search.loadMoreIfNeeded(after: media)
                    }
                }
            }

            if search.isSearching || search.isLoadingMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if let error = search.errorMessage {
                MobileErrorView(message: error) { search.retry() }
            } else if filtersToMyServices {
                filterFooter
            }
        }
        .navigationTitle("Search")
        .searchable(text: queryBinding, prompt: "Movies and TV shows")
        .onSubmit(of: .search) { history.record(search: search.query) }
        .task {
            await history.loadWeeklyPicks(using: model.tmdbClient)
            model.availability.prefetch(history.weeklyPicks, region: search.selectedRegion)
        }
        .task(id: search.results.map(\.id)) {
            if model.ageLimit != .none {
                await model.ratings.load(for: search.results)
            }
        }
        .task(id: PrefetchKey(ids: search.results.map(\.id), filtering: filtersToMyServices)) {
            if filtersToMyServices {
                model.availability.prefetch(search.results, region: search.selectedRegion)
            } else {
                model.availability.cancelPending()
            }
        }
    }

    @ViewBuilder
    private var suggestionSections: some View {
        if !history.searches.isEmpty {
            Section {
                ForEach(history.searches.prefix(6), id: \.self) { query in
                    Button {
                        search.query = query
                        search.queryChanged()
                    } label: {
                        Label(query, systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(.primary)
                    }
                }
            } header: {
                HStack {
                    Text("Recent Searches")
                    Spacer()
                    Button("Clear") { history.clear() }
                        .font(.caption)
                }
            }
        }

        if !history.viewed.isEmpty {
            posterSection("Recently Viewed", items: history.viewed)
        }

        if !suggestions.isEmpty {
            posterSection("Popular on Your Services", items: suggestions)
        }
    }

    private func posterSection(_ title: String, items: [TMDBMediaResult]) -> some View {
        Section(title) {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: MobileLayout.spacing) {
                    ForEach(items) { media in
                        NavigationLink(value: MobileRoute.media(media)) {
                            MobileMediaCard(
                                media: media,
                                posterURL: search.imageConfiguration?.posterURL(path: media.posterPath)
                            )
                        }
                        .cardButtonStyle()
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .listRowInsets(EdgeInsets())
        }
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { search.query },
            set: {
                search.query = $0
                search.queryChanged()
            }
        )
    }

    @ViewBuilder
    private var filterFooter: some View {
        if model.availability.pendingCount > 0 {
            Label("Checking your services…", systemImage: "hourglass")
                .foregroundStyle(.secondary)
        } else if search.canLoadMore, let last = search.results.last {
            Button("Search More Titles") {
                search.loadMoreIfNeeded(after: last)
            }
        }
    }

    private func resultRow(_ media: TMDBMediaResult) -> some View {
        HStack(spacing: 14) {
            MobileArtwork(
                url: search.imageConfiguration?.posterURL(path: media.posterPath),
                aspectRatio: 2 / 3
            )
            .frame(width: MobileLayout.posterWidth * 0.45)

            VStack(alignment: .leading, spacing: 4) {
                Text(media.title)
                    .font(.headline)
                Text([media.mediaType == .movie ? "Movie" : "TV Show", media.year].compactMap { $0 }
                    .joined(separator: " · "))
                    .foregroundStyle(.secondary)
                if let services = model.myServices(streaming: media), !services.isEmpty {
                    Label(services.map(\.name).joined(separator: " · "), systemImage: "play.tv")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
    }
}

private struct PrefetchKey: Hashable {
    let ids: [TMDBMediaResult.ID]
    let filtering: Bool
}
