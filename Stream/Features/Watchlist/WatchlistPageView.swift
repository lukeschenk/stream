import SwiftUI

/// One watchlist on the Mac: its titles in order. Drag to reorder; click
/// to watch or find where it's streaming.
struct WatchlistPageView: View {
    let model: AppModel
    let listID: WatchlistList.ID

    @AppStorage private var storedFilter: String

    init(model: AppModel, listID: WatchlistList.ID) {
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

    /// Library items for titles added from Jellyfin, for their posters.
    @State private var libraryItems: [String: JellyfinItem] = [:]
    /// Best-guess posters for titles not matched yet, by entry.
    @State private var guessedPosters: [WatchlistItem.ID: URL] = [:]
    @State private var identifying: MediaIdentificationTarget?

    private var store: WatchlistStore {
        model.watchlistStore
    }

    private var list: WatchlistList {
        store.list(id: listID)
    }

    private var items: [WatchlistItem] {
        store.items(in: listID).filter(filter.wrappedValue.includes)
    }

    var body: some View {
        List {
            WatchlistFilterPills(selection: filter)
                .listRowSeparator(.hidden)
                .padding(.vertical, 4)

            ForEach(items) { item in
                // Not a button, so click-and-drag reorders; a click opens.
                row(item)
                    .onTapGesture { open(item) }
                    .contextMenu { menu(for: item) }
                    .task(id: item.id) { await guessPoster(for: item) }
            }
            // Reordering works on the whole list, so only under All.
            .onMove(perform: filter.wrappedValue == .all ? { source, destination in
                store.move(fromOffsets: source, toOffset: destination, in: listID)
            } : nil)
        }
        .listStyle(.inset)
        .overlay {
            if items.isEmpty, filter.wrappedValue != .all, !store.items(in: listID).isEmpty {
                ContentUnavailableView(
                    "No \(filter.wrappedValue.title)",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text(
                        "Nothing in \(list.name) is a \(filter.wrappedValue == .movies ? "movie" : "show")."
                    )
                )
            } else if items.isEmpty {
                ContentUnavailableView(
                    "\(list.name) Is Empty",
                    systemImage: "bookmark",
                    description: Text("Add titles with the bookmark button on a service, or from your library.")
                )
            }
        }
        .task(id: model.jellyfin.account) { await loadLibraryItems() }
        // Look up where each title streams, to name your service.
        .task(id: items.map(\.id)) {
            model.serviceAvailability.prefetch(
                items.filter { $0.jellyfinItemID == nil }.compactMap(\.tmdbMetadata),
                region: model.tmdbSearch.selectedRegion
            )
            saveAvailability()
        }
        .sheet(item: $identifying) { target in
            if let query = model.mediaIdentification.query(for: target) {
                MediaIdentificationView(
                    query: query,
                    currentMatch: model.mediaIdentification.metadata(for: target),
                    hasMatch: model.mediaIdentification.isIdentified(target),
                    client: model.tmdbClient
                ) { media in
                    model.mediaIdentification.associate(media, with: target)
                }
                .onAppear { model.mediaIdentification.cancel(target, clearResult: false) }
            }
        }
        .onChange(of: model.serviceAvailability.pendingCount) { _, pending in
            if pending == 0 { saveAvailability() }
        }
        .navigationTitle(list.name)
        .navigationSubtitle(items.count == 1 ? "1 title" : "\(items.count) titles")
    }

    private func row(_ item: WatchlistItem) -> some View {
        HStack(spacing: 14) {
            Color.secondary.opacity(0.15)
                .frame(width: 54, height: 81)
                .overlay {
                    AsyncImage(url: posterURL(for: item)) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Image(systemName: "film").foregroundStyle(.tertiary)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text(displayTitle(item))
                    .font(.headline)
                if let year = item.year.map(String.init) ?? item.tmdbMetadata?.year {
                    Text(year)
                        .foregroundStyle(.secondary)
                }
                if let media = item.tmdbMetadata {
                    RatingBadges(ratings: model.ratings.ratings(for: media))
                        .task(id: media.id) { await model.ratings.load(for: media) }
                }
                if let source = sourceLabel(item) {
                    Label(source.title, systemImage: source.image)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isUnavailable(item) ? Color.secondary : Color.accentColor)
                }
                if let alert = alert(for: item) {
                    Label(alert.label, systemImage: alert.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(alert.color)
                }
            }

            Spacer()
        }
        .padding(.vertical, 4)
        .task(id: item.availableOn) { await checkLeaving(item) }
        .opacity(isUnavailable(item) ? 0.55 : 1)
        .contentShape(Rectangle())
    }

    /// TMDB's poster, or the library's for titles added from Jellyfin.
    private func posterURL(for item: WatchlistItem) -> URL? {
        if let path = item.tmdbMetadata?.posterPath {
            return model.tmdbSearch.imageConfiguration?.posterURL(path: path)
        }
        if let library = item.jellyfinItemID.flatMap({ libraryItems[$0] }) {
            return model.jellyfin.client?.posterURL(for: library, maxWidth: 300)
        }
        return guessedPosters[item.id]
    }

    /// For a title not matched yet, the poster of the likeliest match: the
    /// show's name with any episode part dropped.
    private func guessPoster(for item: WatchlistItem) async {
        guard item.tmdbMetadata == nil, item.jellyfinItemID == nil, guessedPosters[item.id] == nil else { return }
        var name = displayTitle(item)
        for separator in [" · ", " – ", " — ", ": "] {
            if let range = name.range(of: separator) {
                name = String(name[..<range.lowerBound])
            }
        }
        guard let results = try? await model.tmdbClient.search(query: name).results,
              let match = results.first(where: { $0.posterPath != nil }),
              let poster = model.tmdbSearch.imageConfiguration?.posterURL(path: match.posterPath)
        else { return }
        guessedPosters[item.id] = poster
    }

    /// The saved name, tidied for titles saved from a service page before
    /// page titles were cleaned up.
    private func displayTitle(_ item: WatchlistItem) -> String {
        guard let site = savedFrom(item) else { return item.title }
        return ServiceTitlePage.cleanTitle(item.title, siteName: site.name)
    }

    /// Your services streaming it now, or nil until that's been looked up.
    private func myServices(streaming item: WatchlistItem) -> [SavedSite]? {
        guard let media = item.tmdbMetadata else { return nil }
        let region = model.tmdbSearch.selectedRegion
        return model.serviceAvailability.streamingProviders(for: media, region: region)
            .map { MyServices.sites(streaming: $0, from: model.siteStore.sites) }
    }

    /// The service a title was saved from, if any.
    private func savedFrom(_ item: WatchlistItem) -> SavedSite? {
        item.url.flatMap { url in model.siteStore.sites.first { $0.url?.host() == url.host() } }
    }

    /// Your services' names streaming it: the latest lookup, or what was
    /// saved with the entry.
    private func serviceNames(for item: WatchlistItem) -> [String]? {
        myServices(streaming: item)?.map(\.name) ?? item.availableOn
    }

    /// Known to be on none of your services any more.
    private func isUnavailable(_ item: WatchlistItem) -> Bool {
        guard item.jellyfinItemID == nil || !model.jellyfin.isSignedIn else { return false }
        return serviceNames(for: item)?.isEmpty == true
    }

    /// Saves fresh lookups onto the entries, so next time they show at once.
    private func saveAvailability() {
        var found: [WatchlistItem.ID: [String]] = [:]
        for item in store.items(in: listID) {
            if let names = myServices(streaming: item)?.map(\.name) {
                found[item.id] = names
            }
        }
        let arrivals = store.setAvailability(found)
        Task { await StreamNotifier.shared.announceArrivals(arrivals) }
    }

    /// New on, or leaving, one of your services.
    private func alert(for item: WatchlistItem) -> WatchlistAlerts.Alert? {
        let links = item.tmdbMetadata.flatMap {
            model.titleLinks.links(for: $0, region: model.tmdbSearch.selectedRegion)
        }
        return WatchlistAlerts.alert(for: item, links: links, sites: model.siteStore.sites)
    }

    /// Looks up when a title on your services leaves them. Saved for weeks,
    /// so this rarely costs a lookup.
    private func checkLeaving(_ item: WatchlistItem) async {
        guard let media = item.tmdbMetadata, item.availableOn?.isEmpty == false else { return }
        let region = model.tmdbSearch.selectedRegion
        await model.titleLinks.load(for: media, region: region)
        await StreamNotifier.shared.announceLeaving(
            item, links: model.titleLinks.links(for: media, region: region), sites: model.siteStore.sites
        )
    }

    /// Where it plays: your library, your services that stream it, or that
    /// it's gone from them.
    private func sourceLabel(_ item: WatchlistItem) -> (title: String, image: String)? {
        if item.jellyfinItemID != nil, model.jellyfin.isSignedIn {
            return ("In your library", "server.rack")
        }
        if let names = serviceNames(for: item) {
            if names.isEmpty {
                return (savedFrom(item).map { "No longer on \($0.name)" } ?? "Not on your services", "minus.circle")
            }
            return ("On \(names.joined(separator: ", "))", "play.fill")
        }
        return savedFrom(item).map { ("On \($0.name)", "play.fill") }
    }

    private func loadLibraryItems() async {
        guard let client = model.jellyfin.client, let userID = model.jellyfin.account?.userID else { return }
        let found = await store.refreshJellyfinEntries(client: client, userID: userID)
        if !found.isEmpty {
            libraryItems = found
        }
    }

    private func open(_ item: WatchlistItem) {
        // Gone from your services: show where else to rent or buy it.
        if isUnavailable(item), let media = item.tmdbMetadata {
            model.showCommandPalette(query: media.title)
            model.tmdbSearch.select(media)
            return
        }
        if let jellyfinID = item.jellyfinItemID, model.jellyfin.isSignedIn {
            model.select(.jellyfin(.item(id: jellyfinID, title: item.title)))
        } else if item.url != nil {
            model.select(.watchlistItem(item.id))
        } else if let media = item.tmdbMetadata {
            model.showCommandPalette(query: media.title)
            model.tmdbSearch.select(media)
        } else {
            model.showCommandPalette(query: item.title)
        }
    }

    @ViewBuilder
    private func menu(for item: WatchlistItem) -> some View {
        Button("Open") { open(item) }
        Button("Find Providers") { model.showCommandPalette(query: item.title) }
        Button(item.tmdbMetadata == nil ? "Identify…" : "Change Match…") {
            identifying = .watchlist(item.id)
        }

        if store.lists.count > 1 {
            Menu("Move To") {
                ForEach(store.lists.filter { $0.id != item.resolvedListID }) { other in
                    Button(other.name) { store.move(itemID: item.id, toList: other.id) }
                }
            }
        }

        Divider()
        Button("Remove from \(list.name)", role: .destructive) {
            model.removeWatchlistItem(item)
        }
    }
}
