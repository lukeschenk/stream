import Observation
import SwiftUI

/// What can be done to a library item from its detail screen or context
/// menu, shared by every Jellyfin screen so a change shows up everywhere at
/// once.
@MainActor
@Observable
final class JellyfinLibraryActions {
    /// Watched, progress and favorite changes made here, by item ID.
    private(set) var userDataOverrides: [String: JellyfinUserData] = [:]
    /// Items deleted from the server.
    private(set) var deletedIDs: Set<String> = []
    /// Bumped after each change, so shelves can reload.
    private(set) var revision = 0
    /// Bumped when whole lists should load again, such as after a scan or a
    /// fixed match; grids reload on this rather than on every change.
    private(set) var reloadRequest = 0
    private(set) var isUpdating = false
    var pendingDeletion: JellyfinItem?
    /// The item whose Fix Match sheet is open.
    var fixingMatch: JellyfinItem?
    var errorMessage: String?
    /// Something worth telling the viewer that isn't an error.
    var notice: String?

    @ObservationIgnored
    let connection: JellyfinConnection
    @ObservationIgnored
    let watchlist: WatchlistStore
    @ObservationIgnored
    private let addToWatchlist: (JellyfinItem, UUID) -> Void
    @ObservationIgnored
    private let removeFromWatchlist: (WatchlistItem) -> Void
    @ObservationIgnored
    var play: (_ item: JellyfinItem, _ fromStart: Bool) -> Void = { _, _ in }
    /// Opens an item's screen, where the menu can't do it by navigation link.
    @ObservationIgnored
    var open: ((JellyfinItem) -> Void)?
    @ObservationIgnored
    var didDelete: (JellyfinItem) -> Void = { _ in }

    init(
        connection: JellyfinConnection,
        watchlist: WatchlistStore,
        addToWatchlist: ((JellyfinItem, UUID) -> Void)? = nil,
        removeFromWatchlist: ((WatchlistItem) -> Void)? = nil
    ) {
        self.connection = connection
        self.watchlist = watchlist
        self.addToWatchlist = addToWatchlist ?? { watchlist.add(jellyfinItem: $0, list: $1) }
        self.removeFromWatchlist = removeFromWatchlist ?? { watchlist.remove(id: $0.id) }
    }

    /// The item with any change made here applied.
    func resolved(_ item: JellyfinItem) -> JellyfinItem {
        userDataOverrides[item.id].map(item.with(userData:)) ?? item
    }

    /// Drops a local change once a fresh copy has come from the server, so
    /// later progress (from watching, say) isn't hidden by it.
    func serverRefreshed(itemID: String) {
        userDataOverrides[itemID] = nil
    }

    func isVisible(_ item: JellyfinItem) -> Bool {
        !deletedIDs.contains(item.id)
    }

    // MARK: Watchlist

    func canAddToWatchlist(_ item: JellyfinItem) -> Bool {
        item.kind == .movie || item.kind == .series
    }

    func isOnWatchlist(_ item: JellyfinItem) -> Bool {
        watchlist.item(forJellyfinItem: item) != nil
    }

    /// The lists a title is on.
    func lists(containing item: JellyfinItem) -> Set<UUID> {
        watchlist.lists(containing: item)
    }

    /// Adds a title to a list, or takes it off if it's there.
    func toggleWatchlist(_ item: JellyfinItem, list: UUID = WatchlistList.mainID) {
        if let entry = watchlist.item(forJellyfinItem: item, in: list) {
            removeFromWatchlist(entry)
        } else {
            addToWatchlist(item, list)
        }
        revision += 1
    }

    // MARK: Server changes

    func setPlayed(_ played: Bool, for item: JellyfinItem) async {
        await change(item) { client, userID in
            try await client.setPlayed(played, itemID: item.id, userID: userID)
        }
    }

    func setFavorite(_ favorite: Bool, for item: JellyfinItem) async {
        await change(item) { client, userID in
            try await client.setFavorite(favorite, itemID: item.id, userID: userID)
        }
    }

    func hideFromNextUp(_ item: JellyfinItem) {
        connection.hideFromNextUp(item)
        revision += 1
    }

    func removeFromContinueWatching(_ item: JellyfinItem) async {
        await change(item) { client, userID in
            try await client.resetProgress(itemID: item.id, userID: userID)
        }
    }

    /// Deletes an item the viewer confirmed. It's passed in rather than read
    /// from `pendingDeletion`, which the dialog clears as it closes.
    func delete(_ item: JellyfinItem) async {
        guard let client = connection.client else { return }
        pendingDeletion = nil
        isUpdating = true
        defer { isUpdating = false }

        do {
            try await client.deleteItem(itemID: item.id)
            deletedIDs.insert(item.id)
            if let entry = watchlist.items.first(where: { $0.jellyfinItemID == item.id }) {
                removeFromWatchlist(entry)
            }
            revision += 1
            didDelete(item)
        } catch JellyfinError.unauthorized {
            // A 403 here means the user may not delete, not that the sign-in
            // ended, so don't sign out.
            errorMessage = "Your Jellyfin user isn’t allowed to delete media. "
                + "An administrator can turn on “Allow media deletion” for you in Jellyfin’s dashboard."
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Server housekeeping

    /// Reloads every screen from the server.
    func reload() {
        userDataOverrides = [:]
        revision += 1
        reloadRequest += 1
    }

    /// Asks the server to look for new files.
    func scanServer() async {
        notice = await connection.scanServer()
        // Pick up whatever the scan has found so far.
        try? await Task.sleep(for: .seconds(5))
        reload()
    }

    func canFixMatch(_ item: JellyfinItem) -> Bool {
        item.kind == .movie || item.kind == .series
    }

    func applyMatch(_ match: JellyfinRemoteSearchResult, to item: JellyfinItem) async -> Bool {
        await adminChange {
            try await $0.applyMatch(match, to: item.id)
        }
    }

    func refreshMetadata(_ item: JellyfinItem) async {
        if await adminChange({ try await $0.refreshMetadata(itemID: item.id) }) {
            notice = "Jellyfin is downloading the details for “\(item.displayTitle)” again."
        }
    }

    /// Runs something only an administrator may do, without treating a
    /// refusal as being signed out. Screens reload once Jellyfin has had a
    /// moment to fetch the new details.
    private func adminChange(_ request: (JellyfinClient) async throws -> Void) async -> Bool {
        guard let client = connection.client else { return false }
        isUpdating = true
        defer { isUpdating = false }
        do {
            try await request(client)
        } catch JellyfinError.unauthorized {
            errorMessage = JellyfinError.needsAdministrator.localizedDescription
            return false
        } catch is CancellationError {
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        reload()
        Task {
            try? await Task.sleep(for: .seconds(3))
            reload()
        }
        return true
    }

    private func change(
        _ item: JellyfinItem,
        _ request: (JellyfinClient, String) async throws -> JellyfinUserData
    ) async {
        guard let client = connection.client, let userID = connection.account?.userID else { return }
        isUpdating = true
        defer { isUpdating = false }

        do {
            userDataOverrides[item.id] = try await request(client, userID)
            revision += 1
        } catch is CancellationError {
            return
        } catch {
            connection.handle(error)
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Refresh menu

/// Reload what's shown, or have the server look for new files.
struct JellyfinRefreshMenu: View {
    let actions: JellyfinLibraryActions

    var body: some View {
        Menu {
            Button("Reload", systemImage: "arrow.clockwise") {
                actions.reload()
                Task { await actions.connection.refreshLibraries() }
            }
            Button("Scan Server for New Files", systemImage: "arrow.triangle.2.circlepath") {
                Task { await actions.scanServer() }
            }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .help("Reload, or scan the Jellyfin server for new files")
    }
}

// MARK: - Sort summary

/// Shows the order and filter in use, with a way back to everything A to Z.
struct JellyfinSortSummary: View {
    let sort: JellyfinLibrarySort
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: sort.unwatchedOnly ? "line.3.horizontal.decrease.circle.fill" : "arrow.up.arrow.down")
                .foregroundStyle(Color.accentColor)
            Text(sort.summary)
                .font(.callout)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Clear", action: clear)
                .font(.callout.weight(.medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }
}

// MARK: - Sort menu

/// The toolbar menu for ordering a library and hiding watched titles.
struct JellyfinSortMenu: View {
    let sort: JellyfinLibrarySort
    let onChange: (JellyfinLibrarySort) -> Void

    var body: some View {
        Menu {
            Picker("Sort By", selection: binding(\.field, apply: { $0.select($1) })) {
                ForEach(JellyfinLibrarySort.Field.allCases) { field in
                    Text(field.label).tag(field)
                }
            }
            .pickerStyle(.inline)

            Picker("Order", selection: binding(\.ascending, apply: { $0.ascending = $1 })) {
                Text(sort.field == .title ? "A to Z" : "Ascending").tag(true)
                Text(sort.field == .title ? "Z to A" : "Descending").tag(false)
            }
            .pickerStyle(.inline)

            Divider()

            Toggle("Unwatched Only", isOn: binding(\.unwatchedOnly, apply: { $0.unwatchedOnly = $1 }))
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .help("Sort by \(sort.field.label)")
    }

    private func binding<Value>(
        _ keyPath: KeyPath<JellyfinLibrarySort, Value>,
        apply: @escaping (inout JellyfinLibrarySort, Value) -> Void
    ) -> Binding<Value> {
        Binding(
            get: { sort[keyPath: keyPath] },
            set: { value in
                var updated = sort
                apply(&updated, value)
                if updated != sort { onChange(updated) }
            }
        )
    }
}

// MARK: - Context menu

/// The right-click menu for a library item.
struct JellyfinItemMenu: View {
    let item: JellyfinItem
    let actions: JellyfinLibraryActions

    var body: some View {
        let item = actions.resolved(item)
        let isPartway = item.progress != nil && !item.isPlayed

        if item.isPlayable {
            Button(isPartway ? "Resume" : "Play", systemImage: "play.fill") {
                actions.play(item, false)
            }
            if isPartway {
                Button("Play from Beginning", systemImage: "arrow.counterclockwise") {
                    actions.play(item, true)
                }
            }
        }

        if item.kind == .movie || item.kind == .video, let open = actions.open {
            Button("Show Details", systemImage: "info.circle") {
                open(item)
            }
        }

        Divider()

        if actions.canAddToWatchlist(item) {
            WatchlistMenu(
                lists: actions.watchlist.lists,
                selected: actions.lists(containing: item)
            ) { list in
                actions.toggleWatchlist(item, list: list)
            }
        }

        if item.isPlayed {
            Button("Mark as Unwatched", systemImage: "circle") {
                Task { await actions.setPlayed(false, for: item) }
            }
        } else {
            Button("Mark as Watched", systemImage: "checkmark.circle") {
                Task { await actions.setPlayed(true, for: item) }
            }
        }

        if item.userData?.isFavorite == true {
            Button("Remove from Favorites", systemImage: "heart.slash") {
                Task { await actions.setFavorite(false, for: item) }
            }
        } else {
            Button("Add to Favorites", systemImage: "heart") {
                Task { await actions.setFavorite(true, for: item) }
            }
        }

        if actions.canFixMatch(item) {
            Divider()
            Button("Fix Match…", systemImage: "wand.and.stars") {
                actions.fixingMatch = item
            }
            Button("Refresh Details", systemImage: "arrow.clockwise") {
                Task { await actions.refreshMetadata(item) }
            }
        }

        if item.kind == .episode, !isPartway, !item.isPlayed {
            Button("Remove from Next Up", systemImage: "xmark.circle") {
                actions.hideFromNextUp(item)
            }
        }

        if isPartway {
            Button("Remove from Continue Watching", systemImage: "xmark.circle") {
                Task { await actions.removeFromContinueWatching(item) }
            }
        }

        if item.isPlayable || item.kind == .series {
            Divider()
            Button("Delete from Server…", systemImage: "trash", role: .destructive) {
                actions.pendingDeletion = item
            }
        }
    }
}

extension View {
    /// Adds the confirmation and error alerts for `JellyfinLibraryActions`.
    func jellyfinActionAlerts(_ actions: JellyfinLibraryActions) -> some View {
        modifier(JellyfinActionAlerts(actions: actions))
    }
}

private struct JellyfinActionAlerts: ViewModifier {
    @Bindable var actions: JellyfinLibraryActions

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Delete “\(actions.pendingDeletion?.displayTitle ?? "")” from the server?",
                isPresented: Binding(
                    get: { actions.pendingDeletion != nil },
                    set: { if !$0 { actions.pendingDeletion = nil } }
                ),
                titleVisibility: .visible,
                presenting: actions.pendingDeletion
            ) { item in
                Button("Delete", role: .destructive) {
                    Task { await actions.delete(item) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This deletes its files from your Jellyfin server for everyone. It can’t be undone.")
            }
            .sheet(item: $actions.fixingMatch) { item in
                JellyfinFixMatchView(item: item, actions: actions)
            }
            .alert(
                "Jellyfin",
                isPresented: Binding(
                    get: { actions.notice != nil },
                    set: { if !$0 { actions.notice = nil } }
                )
            ) {
                Button("OK") {}
            } message: {
                Text(actions.notice ?? "")
            }
            .alert(
                "Something Went Wrong",
                isPresented: Binding(
                    get: { actions.errorMessage != nil },
                    set: { if !$0 { actions.errorMessage = nil } }
                )
            ) {
                Button("OK") {}
            } message: {
                Text(actions.errorMessage ?? "")
            }
    }
}
