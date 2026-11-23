import Foundation
import Testing
@testable import Stream

@Suite("Jellyfin library sorting")
struct JellyfinLibrarySortTests {
    @Test func `sorting is remembered between launches`() {
        var sort = JellyfinLibrarySort()
        sort.select(.dateAdded)
        sort.unwatchedOnly = true

        let restored = JellyfinLibrarySort(storageValue: sort.storageValue)
        #expect(restored == sort)
        #expect(restored.ascending == false)
    }

    @Test func `an unknown stored value falls back to title`() {
        #expect(JellyfinLibrarySort(storageValue: "") == .default)
        #expect(JellyfinLibrarySort(storageValue: "nonsense:asc") == .default)
    }

    @Test func `picking a field starts it in its natural order`() {
        var sort = JellyfinLibrarySort()
        sort.select(.rating)
        #expect(!sort.ascending)
        sort.select(.title)
        #expect(sort.ascending)
    }

    @Test func `the library request carries the sort and filter`() async throws {
        let session = JellyfinFixtureSession([
            "/Items": (200, #"{"Items":[],"TotalRecordCount":0}"#)
        ])
        let client = JellyfinClient(
            serverURL: URL(string: "http://nas:8096")!,
            deviceID: "device",
            accessToken: "token",
            session: session
        )
        var sort = JellyfinLibrarySort()
        sort.select(.dateAdded)
        sort.unwatchedOnly = true

        _ = try await client.items(userID: "user", parentID: "lib", collectionType: "movies", sort: sort)

        let url = try #require(await session.request(at: 0)?.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "sortBy" }?.value == "DateCreated,SortName")
        #expect(query.first { $0.name == "sortOrder" }?.value == "Descending")
        #expect(query.first { $0.name == "filters" }?.value == "IsUnplayed")
    }
}

@Suite("Jellyfin item details")
struct JellyfinItemDetailsTests {
    static let movie = """
    {"Id":"m1","Name":"Accepted","Type":"Movie","ProductionYear":2006,"RunTimeTicks":55800000000,
     "Genres":["Comedy"],"Studios":[{"Name":"Universal"}],"Taglines":["Don't get rejected."],
     "OfficialRating":"PG-13","CommunityRating":6.4,"CriticRating":37,"LocalTrailerCount":0,
     "RemoteTrailers":[{"Url":"https://www.youtube.com/watch?v=abc","Name":"Trailer"}],
     "People":[{"Id":"p1","Name":"Justin Long","Role":"Bartleby","Type":"Actor","PrimaryImageTag":"t"},
               {"Id":"p2","Name":"Steve Pink","Type":"Director"}],
     "UserData":{"PlaybackPositionTicks":18000000000,"Played":false,"IsFavorite":true}}
    """

    @Test func `details decode what the screen shows`() throws {
        let details = try JSONDecoder().decode(JellyfinItemDetails.self, from: Data(Self.movie.utf8))

        #expect(details.item.displayTitle == "Accepted")
        #expect(details.genres == ["Comedy"])
        #expect(details.studios == ["Universal"])
        #expect(details.tagline == "Don't get rejected.")
        #expect(details.officialRating == "PG-13")
        #expect(details.cast.map(\.name) == ["Justin Long"])
        #expect(details.names(ofType: "Director") == ["Steve Pink"])
        #expect(details.remoteTrailerURL?.host == "www.youtube.com")
        #expect(details.hasTrailer)
        #expect(details.item.userData?.isFavorite == true)
    }

    @Test func `runtime and time left read naturally`() throws {
        let item = try JSONDecoder().decode(JellyfinItemDetails.self, from: Data(Self.movie.utf8)).item

        #expect(item.runtimeLabel == "1h 33m")
        #expect(item.remainingLabel == "1h 3m left")
        #expect(JellyfinItem.durationLabel(seconds: 45 * 60) == "45m")
        #expect(JellyfinItem.durationLabel(seconds: 2 * 3600) == "2h")
    }
}

@Suite("Watchlist order")
@MainActor
struct WatchlistOrderTests {
    private func store() -> WatchlistStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Order-\(UUID().uuidString)")
        return WatchlistStore(
            fileStore: JSONFileStore(fileName: "watchlist.json", folderName: "Stream", baseDirectory: directory)
        )
    }

    @Test func `new titles go to the top`() {
        let store = store()
        store.add(title: "First", year: nil, url: nil)
        store.add(title: "Second", year: nil, url: nil)

        #expect(store.items.map(\.title) == ["Second", "First"])
        #expect(store.items.map(\.sourceOrder) == [0, 1])
    }

    @Test func `titles can be dragged into any order`() {
        let store = store()
        for title in ["C", "B", "A"] {
            store.add(title: title, year: nil, url: nil)
        }

        store.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(store.items.map(\.title) == ["B", "C", "A"])

        store.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(store.items.map(\.title) == ["A", "B", "C"])
        #expect(store.items.map(\.sourceOrder) == [0, 1, 2])
    }

    @Test func `a Jellyfin movie is added once and matched by TMDB ID`() {
        let store = store()
        let movie = JellyfinItem(
            id: "m1",
            name: "Accepted",
            type: "Movie",
            productionYear: 2006,
            providerIDs: ["Tmdb": "9788"]
        )

        let entry = store.add(jellyfinItem: movie)
        store.add(jellyfinItem: movie)

        #expect(store.items.count == 1)
        #expect(entry.tmdbID == 9788)
        #expect(entry.jellyfinItemID == "m1")

        let sameFilmElsewhere = JellyfinItem(
            id: "other",
            name: "Accepted",
            type: "Movie",
            providerIDs: ["Tmdb": "9788"]
        )
        #expect(store.item(forJellyfinItem: sameFilmElsewhere)?.id == entry.id)
    }
}

@Suite("Jellyfin resume position")
struct JellyfinResumeTests {
    private func item(positionSeconds: Double, played: Bool = false) -> JellyfinItem {
        JellyfinItem(
            id: "e1",
            name: "Episode",
            type: "Episode",
            runTimeTicks: 30 * 60 * 10_000_000,
            userData: JellyfinUserData(
                playbackPositionTicks: Int(positionSeconds * 10_000_000),
                played: played
            )
        )
    }

    @Test func `playback picks up where it was left off`() {
        #expect(JellyfinPlayback.startPosition(for: item(positionSeconds: 600), fromBeginning: false) == 600)
    }

    @Test func `restart, finished and barely started items start at the beginning`() {
        #expect(JellyfinPlayback.startPosition(for: item(positionSeconds: 600), fromBeginning: true) == nil)
        let finished = item(positionSeconds: 600, played: true)
        #expect(JellyfinPlayback.startPosition(for: finished, fromBeginning: false) == nil)
        #expect(JellyfinPlayback.startPosition(for: item(positionSeconds: 3), fromBeginning: false) == nil)
    }
}

@Suite("Jellyfin fixing matches")
struct JellyfinFixMatchTests {
    @Test func `file names become a title and year to search`() {
        let troy = JellyfinItem.searchGuess(from: "Troy.Director's.Cut", knownYear: 2004)
        #expect(troy.name == "Troy")
        #expect(troy.year == 2004)

        let dune = JellyfinItem.searchGuess(from: "Dune.Part.Two.2024.2160p.WEB-DL.x265", knownYear: nil)
        #expect(dune.name == "Dune Part Two")
        #expect(dune.year == 2024)

        let bracketed = JellyfinItem.searchGuess(from: "The Matrix (1999) [1080p]", knownYear: nil)
        #expect(bracketed.name == "The Matrix")
        #expect(bracketed.year == 1999)
    }

    @Test func `movies with no provider IDs look unmatched`() {
        #expect(JellyfinItem(id: "1", name: "Troy.Director's.Cut", type: "Movie").looksUnmatched)
        #expect(!JellyfinItem(id: "2", name: "Troy", type: "Movie", providerIDs: ["Tmdb": "652"]).looksUnmatched)
        #expect(!JellyfinItem(id: "3", name: "Pilot", type: "Episode").looksUnmatched)
    }

    @Test func `searching and applying a match talk to the right endpoints`() async throws {
        let session = JellyfinFixtureSession([
            "/Items/RemoteSearch/Movie": (
                200, #"[{"Name":"Troy","ProductionYear":2004,"ProviderIds":{"Tmdb":"652"}}]"#
            ),
            "/Items/RemoteSearch/Apply/m1": (204, ""),
            "/Library/Refresh": (204, "")
        ])
        let client = JellyfinClient(
            serverURL: URL(string: "http://nas:8096")!,
            deviceID: "device",
            accessToken: "token",
            session: session
        )
        let movie = JellyfinItem(id: "m1", name: "Troy.Director's.Cut", type: "Movie")

        let results = try await client.remoteSearch(for: movie, name: "Troy", year: 2004)
        #expect(results.first?.providerIDs?["Tmdb"] == "652")

        let searchBody = try #require(await session.request(at: 0)?.httpBody)
        let search = try JSONSerialization.jsonObject(with: searchBody) as? [String: Any]
        #expect(search?["ItemId"] as? String == "m1")
        #expect((search?["SearchInfo"] as? [String: Any])?["Name"] as? String == "Troy")

        try await client.applyMatch(try #require(results.first), to: "m1")
        try await client.scanLibraries()
        #expect(await session.request(at: 1)?.httpMethod == "POST")
        #expect(await session.request(at: 2)?.url?.path == "/Library/Refresh")
    }
}

@Suite("Several watchlists")
@MainActor
struct WatchlistListsTests {
    private func store() -> WatchlistStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Lists-\(UUID().uuidString)")
        return WatchlistStore(
            fileStore: JSONFileStore(fileName: "watchlist.json", folderName: "Stream", baseDirectory: directory)
        )
    }

    @Test func `titles go on the list they're added to`() {
        let store = store()
        let family = store.addList(named: "Family")
        store.add(title: "Arrival", year: nil, url: nil)
        store.add(title: "Bluey", year: nil, url: nil, list: family.id)

        #expect(store.items(in: WatchlistList.mainID).map(\.title) == ["Arrival"])
        #expect(store.items(in: family.id).map(\.title) == ["Bluey"])
        #expect(store.lists.map(\.name) == ["My Watchlist", "Family"])
    }

    @Test func `reordering one list leaves the others alone`() {
        let store = store()
        let parents = store.addList(named: "Parents")
        for title in ["C", "B", "A"] {
            store.add(title: title, year: nil, url: nil)
        }
        store.add(title: "Z", year: nil, url: nil, list: parents.id)

        store.move(fromOffsets: IndexSet(integer: 0), toOffset: 3, in: WatchlistList.mainID)

        #expect(store.items(in: WatchlistList.mainID).map(\.title) == ["B", "C", "A"])
        #expect(store.items(in: parents.id).map(\.title) == ["Z"])
    }

    @Test func `titles move between lists and leave with a deleted list`() {
        let store = store()
        let family = store.addList(named: "Family")
        let movie = store.add(title: "Up", year: nil, url: nil)

        store.move(itemID: movie.id, toList: family.id)
        #expect(store.items(in: family.id).map(\.title) == ["Up"])
        #expect(store.items(in: WatchlistList.mainID).isEmpty)

        store.deleteList(id: family.id)
        #expect(store.items.isEmpty)
        #expect(store.lists == [.main])
    }

    @Test func `the main list can't be deleted and stays first`() {
        let store = store()
        store.deleteList(id: WatchlistList.mainID)
        #expect(store.lists.first?.isMain == true)

        let family = WatchlistList(id: UUID(), name: "Family")
        store.applyRemoteLists([family, WatchlistList(id: WatchlistList.mainID, name: "Mine")])
        #expect(store.lists.map(\.name) == ["Mine", "Family"])
    }

    @Test func `titles on a list not synced yet show on the main list`() {
        let store = store()
        var item = WatchlistItem(title: "Dune", year: nil, url: nil, addedAt: Date(), sourceOrder: 0, source: .custom)
        item.listID = UUID()
        store.applyRemoteChanges(upserts: [item], deletions: [])

        #expect(store.items(in: WatchlistList.mainID).map(\.title) == ["Dune"])
    }

    @Test func `the list an entry is on survives encoding`() throws {
        var item = WatchlistItem(title: "Dune", year: nil, url: nil, addedAt: nil, sourceOrder: 0, source: .custom)
        let list = UUID()
        item.listID = list
        let decoded = try JSONDecoder().decode(WatchlistItem.self, from: JSONEncoder().encode(item))
        #expect(decoded.listID == list)
    }
}

@Suite("Watchlist list sync")
@MainActor
struct WatchlistListSyncTests {
    private func store() -> WatchlistStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ListSync-\(UUID().uuidString)")
        return WatchlistStore(
            fileStore: JSONFileStore(fileName: "watchlist.json", folderName: "Stream", baseDirectory: directory)
        )
    }

    @Test func `lists from another device are added, not swapped in`() {
        let store = store()
        let mine = store.addList(named: "Family")
        var shared = 0
        store.listsChangeHandler = { shared += 1 }

        let theirs = WatchlistList(id: UUID(), name: "Parents")
        store.applyRemoteLists([.main, theirs])

        #expect(Set(store.lists.map(\.name)) == ["My Watchlist", "Family", "Parents"])
        #expect(store.lists.contains(mine))
        // iCloud didn't have Family, so it's shared back.
        #expect(shared == 1)
    }

    @Test func `a list deleted elsewhere goes, and stays gone`() {
        let store = store()
        let family = store.addList(named: "Family")
        store.add(title: "Bluey", year: nil, url: nil, list: family.id)

        store.applyRemoteLists([.main], deleted: [family.id])
        #expect(store.lists == [.main])
        #expect(store.items.isEmpty)

        // A device that still had it can't bring it back.
        store.applyRemoteLists([.main, family])
        #expect(store.lists == [.main])
    }

    @Test func `renames from another device win`() {
        let store = store()
        let family = store.addList(named: "Family")
        store.applyRemoteLists([.main, WatchlistList(id: family.id, name: "The Family")])
        #expect(store.lists.map(\.name) == ["My Watchlist", "The Family"])
    }
}

@Suite("Show search guesses")
struct ShowSearchGuessTests {
    @Test func `box set names search for the show`() {
        #expect(JellyfinItem.searchGuess(from: "Aladdin Complete Series", knownYear: nil).name == "Aladdin")
        #expect(JellyfinItem.searchGuess(from: "The.Office.S01-S09.1080p", knownYear: nil).name == "The Office")
        #expect(JellyfinItem.searchGuess(from: "Bluey Season 2", knownYear: nil).name == "Bluey")
    }
}

@Suite("Service availability cache")
@MainActor
struct ServiceAvailabilityCacheTests {
    @Test func `saved answers show straight away after relaunch`() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Availability-\(UUID().uuidString)")
        let cache = ExpiringCache<[TMDBProvider]>(
            fileStore: JSONFileStore(fileName: "availability.json", folderName: "Stream", baseDirectory: directory)
        )
        let media = TMDBMediaResult(
            id: 652, mediaType: .movie, title: "Troy", overview: "", posterPath: nil, releaseDate: "2004-05-14"
        )
        let key = ServiceAvailabilityModel.key(for: media, region: "CA")
        cache.store([TMDBProvider(id: 8, name: "Netflix", logoPath: nil)], for: key, lifetime: .oneDay)

        let model = ServiceAvailabilityModel(client: TMDBClient(), cache: cache)
        #expect(model.streamingProviders(for: media, region: "CA")?.map(\.name) == ["Netflix"])

        // Still current, so prefetching doesn't look it up again.
        model.prefetch([media], region: "CA")
        #expect(model.pendingCount == 0)
    }
}

@Suite("Saved service labels")
@MainActor
struct WatchlistAvailabilityTests {
    @Test func `where a title streams is saved with it and survives encoding`() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Avail-\(UUID().uuidString)")
        let store = WatchlistStore(
            fileStore: JSONFileStore(fileName: "watchlist.json", folderName: "Stream", baseDirectory: directory)
        )
        let item = store.add(title: "Lupin", year: nil, url: nil)
        var saves = 0
        store.changeHandler = { _, _ in saves += 1 }

        store.setAvailability([item.id: ["Netflix"]])
        store.setAvailability([item.id: ["Netflix"]])
        #expect(store.item(id: item.id)?.availableOn == ["Netflix"])
        // Unchanged answers don't save or sync again.
        #expect(saves == 1)

        let saved = try #require(store.item(id: item.id))
        let decoded = try JSONDecoder().decode(WatchlistItem.self, from: JSONEncoder().encode(saved))
        #expect(decoded.availableOn == ["Netflix"])
    }
}

@Suite("OMDb ratings")
struct OMDbRatingsTests {
    @Test func `IMDb and Rotten Tomatoes scores are read`() {
        let json = """
        {"Title":"The Adam Project","Rated":"PG-13","imdbRating":"6.7","Response":"True",
         "Ratings":[{"Source":"Internet Movie Database","Value":"6.7/10"},
                    {"Source":"Rotten Tomatoes","Value":"68%"}]}
        """
        let ratings = OMDbClient.ratings(from: Data(json.utf8))
        #expect(ratings?.imdb == "6.7")
        #expect(ratings?.rottenTomatoes == "68%")
        #expect(ratings?.ageRating == "PG-13")
    }

    @Test func `missing titles and N/A scores give no badges`() {
        let notFound = Data(#"{"Response":"False","Error":"Movie not found!"}"#.utf8)
        #expect(OMDbClient.ratings(from: notFound)?.isEmpty == true)
        #expect(OMDbClient.ratings(from: Data(#"{"Response":"True","imdbRating":"N/A"}"#.utf8))?.isEmpty == true)
        // A refused key isn't saved as "no scores".
        #expect(OMDbClient.ratings(from: Data(#"{"Response":"False","Error":"Invalid API key!"}"#.utf8)) == nil)
    }
}

@Suite("Reopening the last screen")
struct LastScreenTests {
    @Test func `screens survive being saved`() {
        let screens: [SidebarSelection] = [
            .home,
            .site(UUID()),
            .watchlist(UUID()),
            .jellyfin(.watching),
            .jellyfin(.library(id: "abc")),
            .jellyfin(.item(id: "m1", title: "Troy: Director's Cut"))
        ]
        for screen in screens {
            #expect(screen.storageValue.flatMap(SidebarSelection.init(storageValue:)) == screen)
        }
    }

    @Test func `playing reopens as the title, not playing again`() {
        let movie = JellyfinItem(id: "m1", name: "Troy", type: "Movie")
        let saved = SidebarSelection.jellyfin(.resume(movie)).storageValue
        #expect(saved.flatMap(SidebarSelection.init(storageValue:)) == .jellyfin(.item(id: "m1", title: "Troy")))
    }
}
