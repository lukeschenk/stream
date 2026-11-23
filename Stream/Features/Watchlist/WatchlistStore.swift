import Foundation
import Observation

@MainActor
@Observable
final class WatchlistStore {
    private(set) var items: [WatchlistItem] = []
    private(set) var persistenceError: String?
    /// Your watchlists, main one first.
    var lists: [WatchlistList] = [.main]

    @ObservationIgnored
    private let fileStore: JSONFileStore<[WatchlistItem]>
    @ObservationIgnored
    let listsFileStore: JSONFileStore<[WatchlistList]>
    /// Lists deleted here or on another device, so a device that still has
    /// one doesn't bring it back.
    @ObservationIgnored
    private(set) var deletedListIDs: Set<UUID> = []
    @ObservationIgnored
    let deletedListsFileStore: JSONFileStore<[UUID]>
    /// Called after the lists are renamed, added or removed here, so iCloud
    /// can share them.
    @ObservationIgnored
    var listsChangeHandler: (() -> Void)?

    /// Called after local edits with the IDs saved and deleted, so iCloud sync
    /// can upload them. Changes applied from iCloud don't trigger it.
    @ObservationIgnored
    var changeHandler: ((_ saved: [WatchlistItem.ID], _ deleted: [WatchlistItem.ID]) -> Void)?

    @ObservationIgnored
    private var snapshot: [WatchlistItem.ID: WatchlistItem] = [:]

    init(
        fileStore: JSONFileStore<[WatchlistItem]> = JSONFileStore(
            fileName: "letterboxd-watchlist.json",
            folderName: "Stream"
        )
    ) {
        self.fileStore = fileStore
        listsFileStore = JSONFileStore(
            fileName: "watchlists.json",
            folderName: fileStore.folderName,
            baseDirectory: fileStore.baseDirectory
        )
        deletedListsFileStore = JSONFileStore(
            fileName: "watchlists-deleted.json",
            folderName: fileStore.folderName,
            baseDirectory: fileStore.baseDirectory
        )
        load()
        loadLists()
    }

    func item(id: WatchlistItem.ID) -> WatchlistItem? {
        items.first { $0.id == id }
    }

    func item(matching url: URL) -> WatchlistItem? {
        let key = URLNormalizer.comparisonKey(for: url)

        return items.first {
            $0.url.map(URLNormalizer.comparisonKey(for:)) == key
        }
    }

    func contains(url: URL) -> Bool {
        item(matching: url) != nil
    }

    func replaceImportedItems(with newItems: [WatchlistItem]) {
        let existingIDs = items.reduce(into: [String: WatchlistItem.ID]()) {
            ids, item in
            guard item.source == .letterboxd, let url = item.url else { return }

            ids[URLNormalizer.comparisonKey(for: url)] = item.id
        }

        let importedItems = newItems.enumerated().map { index, item in
            let existing = item.url.flatMap { self.item(matching: $0) }

            return WatchlistItem(
                id: item.url.flatMap {
                    existingIDs[URLNormalizer.comparisonKey(for: $0)]
                } ?? item.id,
                title: item.title,
                year: item.year,
                url: item.url,
                addedAt: item.addedAt,
                sourceOrder: index,
                source: .letterboxd,
                tmdbID: item.tmdbID ?? existing?.tmdbID,
                tmdbMetadata: item.tmdbMetadata ?? existing?.tmdbMetadata,
                tmdbMediaType: item.tmdbMediaType ?? existing?.tmdbMediaType
            )
        }

        let customItems = items
            .filter { $0.source == .custom }
            .enumerated()
            .map { offset, item in
                item.withSourceOrder(importedItems.count + offset)
            }

        items = importedItems + customItems
        persist()
    }

    func mergeImportedItems(_ newItems: [WatchlistItem]) {
        var keys = Set(items.compactMap { $0.url.map(URLNormalizer.comparisonKey(for:)) })

        for item in newItems {
            guard let url = item.url,
                  keys.insert(URLNormalizer.comparisonKey(for: url)).inserted else { continue }

            items.append(item.withSourceOrder(items.count))
        }

        persist()
    }

    /// Adds a title at the top of a watchlist, where new things go.
    @discardableResult
    func add(title: String, year: Int?, url: URL?, list: UUID = WatchlistList.mainID) -> WatchlistItem {
        var item = WatchlistItem(
            title: title,
            year: year,
            url: url,
            addedAt: Date(),
            sourceOrder: 0,
            source: .custom
        )
        item.listID = list == WatchlistList.mainID ? nil : list
        insertAtTop(item)
        return item
    }

    /// Adds a Jellyfin movie or show at the top, keeping its TMDB ID so it
    /// matches the same title elsewhere in Stream.
    @discardableResult
    func add(jellyfinItem: JellyfinItem, list: UUID = WatchlistList.mainID) -> WatchlistItem {
        if let existing = item(forJellyfinItem: jellyfinItem, in: list) {
            return existing
        }

        var item = WatchlistItem(
            title: Self.watchlistTitle(for: jellyfinItem),
            year: jellyfinItem.productionYear,
            url: nil,
            addedAt: Date(),
            sourceOrder: 0,
            source: .custom,
            tmdbID: jellyfinItem.providerIDs?["Tmdb"].flatMap(Int.init),
            tmdbMediaType: jellyfinItem.kind == .series ? .tv : .movie
        )
        item.jellyfinItemID = jellyfinItem.id
        item.listID = list == WatchlistList.mainID ? nil : list
        insertAtTop(item)
        return item
    }

    /// The watchlist entry for a Jellyfin item: added from it, or the same
    /// TMDB title. Looks in one list, or all of them.
    func item(forJellyfinItem jellyfinItem: JellyfinItem, in list: UUID? = nil) -> WatchlistItem? {
        let candidates = list.map { list in items.filter { $0.resolvedListID == list } } ?? items
        if let byID = candidates.first(where: { $0.jellyfinItemID == jellyfinItem.id }) {
            return byID
        }
        guard let tmdbID = jellyfinItem.providerIDs?["Tmdb"].flatMap(Int.init) else { return nil }
        let mediaType: TMDBMediaType = jellyfinItem.kind == .series ? .tv : .movie
        return candidates.first { $0.tmdbID == tmdbID && ($0.tmdbMediaType ?? .movie) == mediaType }
    }

    /// Reorders one list by drag, as in a SwiftUI `onMove`, with offsets
    /// counted within that list.
    func move(fromOffsets source: IndexSet, toOffset destination: Int, in list: UUID = WatchlistList.mainID) {
        let slots = items.indices.filter { items[$0].resolvedListID == list }
        var reordered = slots.map { items[$0] }
        let moving = source.sorted().map { reordered[$0] }
        for index in source.sorted(by: >) {
            reordered.remove(at: index)
        }
        let insertion = destination - source.filter { $0 < destination }.count
        reordered.insert(contentsOf: moving, at: min(max(insertion, 0), reordered.count))

        // The list's entries take back the same places among the others.
        var updated = items
        for (slot, item) in zip(slots, reordered) {
            updated[slot] = item
        }
        items = updated.enumerated().map { $0.element.withSourceOrder($0.offset) }
        persist()
    }

    /// Where new titles go: the top of their list (the default) or the
    /// bottom. Chosen with the arrow beside Add to Watchlist.
    static let addsToTopKey = "watchlist.addsToTop"

    static var addsToTop: Bool {
        // Tests run inside the app and share its settings; keep them on the
        // default so a choice made in the app can't change their results.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return true }
        return UserDefaults.standard.object(forKey: addsToTopKey) as? Bool ?? true
    }

    /// Adds a new title at the top or bottom of its list, as chosen.
    func insertAtTop(_ item: WatchlistItem) {
        let placed = Self.addsToTop ? [item] + items : items + [item]
        items = placed.enumerated().map { $0.element.withSourceOrder($0.offset) }
        persist()
    }

    /// The watchlist entry for a TMDB title, if there is one.
    func item(for media: TMDBMediaResult) -> WatchlistItem? {
        items.first {
            $0.tmdbID == media.id && ($0.tmdbMediaType ?? .movie) == media.mediaType
        }
    }

    /// Shows with an episode in progress, most recent first.
    var showsInProgress: [WatchlistItem] {
        items
            .filter { $0.progress != nil }
            .sorted { ($0.progress?.updatedAt ?? .distantPast) > ($1.progress?.updatedAt ?? .distantPast) }
    }

    /// Remembers the episode just opened, adding the show to the watchlist
    /// if it isn't there yet.
    func recordEpisode(season: Int, episode: Int, title: String?, of media: TMDBMediaResult, at date: Date = Date()) {
        let progress = EpisodeProgress(season: season, episode: episode, episodeTitle: title, updatedAt: date)

        if let existing = item(for: media), let index = items.firstIndex(where: { $0.id == existing.id }) {
            items[index].progress = progress
            persist()
            return
        }

        var item = WatchlistItem(
            title: media.title,
            year: media.year.flatMap(Int.init),
            url: nil,
            addedAt: date,
            sourceOrder: items.count,
            source: .custom,
            tmdbID: media.id,
            tmdbMetadata: media,
            tmdbMediaType: media.mediaType
        )
        item.progress = progress
        items.append(item)
        persist()
    }

    func clearProgress(id: WatchlistItem.ID) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].progress != nil else { return }
        items[index].progress = nil
        persist()
    }

    func associate(id: WatchlistItem.ID, with media: TMDBMediaResult?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].tmdbID = media?.id
        items[index].tmdbMediaType = media?.mediaType
        items[index].tmdbMetadata = media
        persist()
    }

    func update(
        id: WatchlistItem.ID,
        title: String,
        year: Int?,
        url: URL?
    ) {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return
        }

        items[index] = items[index].updating(title: title, year: year, url: url)
        persist()
    }

    func remove(id: WatchlistItem.ID) {
        items.removeAll { $0.id == id }
        items = items.enumerated().map {
            $0.element.withSourceOrder($0.offset)
        }

        persist()
    }

    /// Applies changes that came from iCloud without echoing them back.
    func applyRemoteChanges(upserts: [WatchlistItem], deletions: [WatchlistItem.ID]) {
        guard !upserts.isEmpty || !deletions.isEmpty else { return }

        let removed = Set(deletions)
        var byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in removed {
            byID[id] = nil
        }
        for item in upserts where !removed.contains(item.id) {
            byID[item.id] = item
        }

        items = Self.ordered(Array(byID.values))
        write()
        takeSnapshot()
    }

    private func load() {
        do {
            items = try Self.ordered(fileStore.load(defaultValue: []))
            persistenceError = nil
        } catch {
            items = []
            persistenceError = error.localizedDescription
        }
        takeSnapshot()
    }

    func persist() {
        write()

        let current = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let saved = items.filter { snapshot[$0.id] != $0 }.map(\.id)
        let deleted = snapshot.keys.filter { current[$0] == nil }
        snapshot = current

        if !saved.isEmpty || !deleted.isEmpty {
            changeHandler?(saved, Array(deleted))
        }
    }

    private func write() {
        do {
            try fileStore.save(items)
            persistenceError = nil
        } catch {
            persistenceError = error.localizedDescription
        }
    }

    private func takeSnapshot() {
        snapshot = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Watchlist order, with the date added breaking ties between items
    /// numbered on different devices.
    private static func ordered(_ items: [WatchlistItem]) -> [WatchlistItem] {
        items.sorted {
            if $0.sourceOrder != $1.sourceOrder {
                return $0.sourceOrder < $1.sourceOrder
            }
            return ($0.addedAt ?? .distantPast) < ($1.addedAt ?? .distantPast)
        }
    }
}

// MARK: - Several lists

extension WatchlistStore {
    /// A list by ID, falling back to the main one for entries whose list
    /// hasn't synced yet.
    func list(id: UUID) -> WatchlistList {
        lists.first { $0.id == id } ?? lists.first { $0.isMain } ?? .main
    }

    /// One list's entries in their order. Entries on a list this device
    /// doesn't know yet show on the main list.
    func items(in list: UUID) -> [WatchlistItem] {
        let known = Set(lists.map(\.id))
        return items.filter { item in
            let itemList = known.contains(item.resolvedListID) ? item.resolvedListID : WatchlistList.mainID
            return itemList == list
        }
    }

    /// The lists a TMDB title is on.
    func lists(containing media: TMDBMediaResult) -> Set<UUID> {
        Set(items.filter {
            $0.tmdbID == media.id && ($0.tmdbMediaType ?? .movie) == media.mediaType
        }.map(\.resolvedListID))
    }

    /// The lists a Jellyfin title is on.
    func lists(containing jellyfinItem: JellyfinItem) -> Set<UUID> {
        Set(lists.map(\.id).filter { item(forJellyfinItem: jellyfinItem, in: $0) != nil })
    }

    func item(for media: TMDBMediaResult, in list: UUID) -> WatchlistItem? {
        items.first {
            $0.resolvedListID == list && $0.tmdbID == media.id && ($0.tmdbMediaType ?? .movie) == media.mediaType
        }
    }

    func item(matching url: URL, in list: UUID) -> WatchlistItem? {
        let key = URLNormalizer.comparisonKey(for: url)
        return items.first { $0.resolvedListID == list && $0.url.map(URLNormalizer.comparisonKey(for:)) == key }
    }

    /// The lists a page is saved on.
    func lists(containing url: URL) -> Set<UUID> {
        let key = URLNormalizer.comparisonKey(for: url)
        return Set(items.filter { $0.url.map(URLNormalizer.comparisonKey(for:)) == key }.map(\.resolvedListID))
    }

    /// Saves which of your services stream each title, for those that
    /// changed, in one save. Returns the titles that arrived on a service
    /// since they were last checked, with the services' names.
    @discardableResult
    func setAvailability(
        _ services: [WatchlistItem.ID: [String]],
        at date: Date = Date()
    ) -> [(item: WatchlistItem, services: [String])] {
        var changed = false
        var arrivals: [(item: WatchlistItem, services: [String])] = []
        for index in items.indices {
            guard let names = services[items[index].id], items[index].availableOn != names else { continue }
            let previous = items[index].availableOn
            var arrived = (items[index].arrivedOn ?? [:]).filter { names.contains($0.key) }
            if let previous {
                let new = names.filter { !previous.contains($0) }
                for name in new {
                    arrived[name] = date
                }
                if !new.isEmpty {
                    arrivals.append((items[index], new))
                }
            }
            items[index].availableOn = names
            items[index].arrivedOn = arrived.isEmpty ? nil : arrived
            changed = true
        }
        if changed {
            persist()
        }
        return arrivals
    }

    /// Moves an entry to another list, at the top.
    func move(itemID: WatchlistItem.ID, toList list: UUID) {
        guard let index = items.firstIndex(where: { $0.id == itemID }), items[index].resolvedListID != list else {
            return
        }
        var item = items.remove(at: index)
        item.listID = list == WatchlistList.mainID ? nil : list
        insertAtTop(item)
    }

    // MARK: Managing lists

    @discardableResult
    func addList(named name: String) -> WatchlistList {
        let list = WatchlistList(id: UUID(), name: Self.cleanName(name, fallback: "New List"))
        lists.append(list)
        listsChanged()
        return list
    }

    func renameList(id: UUID, to name: String) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        lists[index].name = Self.cleanName(name, fallback: lists[index].name)
        listsChanged()
    }

    /// Deletes a list and everything on it. The main list can't be deleted.
    func deleteList(id: UUID) {
        guard id != WatchlistList.mainID else { return }
        lists.removeAll { $0.id == id }
        deletedListIDs.insert(id)
        try? deletedListsFileStore.save(Array(deletedListIDs))
        items.removeAll { $0.resolvedListID == id }
        items = items.enumerated().map { $0.element.withSourceOrder($0.offset) }
        persist()
        listsChanged()
    }

    /// Merges lists from iCloud: names from iCloud, lists either side has,
    /// less any deleted on either side. Shares back anything iCloud was
    /// missing, so one device can't wipe out another's lists.
    func applyRemoteLists(_ remote: [WatchlistList], deleted remoteDeleted: [UUID] = []) {
        let deleted = deletedListIDs.union(remoteDeleted)
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let localIDs = Set(lists.map(\.id))

        let merged = Self.withMain(
            lists.map { remoteByID[$0.id] ?? $0 } + remote.filter { !localIDs.contains($0.id) }
        ).filter { !deleted.contains($0.id) }

        let iCloudIsMissing = Set(merged.map(\.id)) != Set(Self.withMain(remote).map(\.id))
            || deleted != Set(remoteDeleted)
        deletedListIDs = deleted
        try? deletedListsFileStore.save(Array(deleted))
        if merged != lists {
            lists = merged
            items.removeAll { deleted.contains($0.resolvedListID) }
            saveLists()
        }
        if iCloudIsMissing {
            listsChangeHandler?()
        }
    }

    func loadLists() {
        lists = Self.withMain((try? listsFileStore.load(defaultValue: [])) ?? [])
        deletedListIDs = Set((try? deletedListsFileStore.load(defaultValue: [])) ?? [])
    }

    private func listsChanged() {
        saveLists()
        listsChangeHandler?()
    }

    private func saveLists() {
        try? listsFileStore.save(lists)
    }

    /// The main list always exists and comes first.
    private static func withMain(_ lists: [WatchlistList]) -> [WatchlistList] {
        let main = lists.first { $0.isMain } ?? .main
        return [main] + lists.filter { !$0.isMain }
    }

    private static func cleanName(_ name: String, fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}

// MARK: - Titles added from Jellyfin

extension WatchlistStore {
    /// Brings entries added from Jellyfin up to date with the library: a
    /// fixed match's name and year, and its TMDB ID so it matches elsewhere.
    /// Returns the library items by ID, for their artwork.
    @discardableResult
    func refreshJellyfinEntries(client: JellyfinClient, userID: String) async -> [String: JellyfinItem] {
        var seen = Set<String>()
        let ids = items.compactMap(\.jellyfinItemID).filter { seen.insert($0).inserted }
        guard !ids.isEmpty, let found = try? await client.items(ids: ids, userID: userID) else { return [:] }
        let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var changed = false
        for index in items.indices {
            guard let jellyfinID = items[index].jellyfinItemID, let libraryItem = byID[jellyfinID] else { continue }
            let title = Self.watchlistTitle(for: libraryItem)
            if items[index].title != title || items[index].year != libraryItem.productionYear {
                items[index] = items[index].updating(
                    title: title, year: libraryItem.productionYear, url: items[index].url
                )
                changed = true
            }
            if let tmdbID = libraryItem.providerIDs?["Tmdb"].flatMap(Int.init), items[index].tmdbID != tmdbID {
                items[index].tmdbID = tmdbID
                items[index].tmdbMediaType = libraryItem.kind == .series ? .tv : .movie
                changed = true
            }
        }
        if changed {
            persist()
        }
        return byID
    }

    /// The name to save for a library title: its own once Jellyfin has
    /// identified it, otherwise a cleaned-up file name.
    static func watchlistTitle(for item: JellyfinItem) -> String {
        item.looksUnmatched ? item.matchSearchGuess.name : item.displayTitle
    }
}
