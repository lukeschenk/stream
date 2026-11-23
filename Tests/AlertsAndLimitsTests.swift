import Foundation
import Testing
@testable import Stream

@Suite("Age rating limits")
struct AgeRatingLimitTests {
    @Test func `ratings map to levels`() {
        #expect(AgeRatingLimit.level(of: "G") == 1)
        #expect(AgeRatingLimit.level(of: "TV-Y7") == 1)
        #expect(AgeRatingLimit.level(of: "PG") == 2)
        #expect(AgeRatingLimit.level(of: "US-PG-13") == 3)
        #expect(AgeRatingLimit.level(of: "TV-MA") == 4)
        #expect(AgeRatingLimit.level(of: "de/16") == 4)
        #expect(AgeRatingLimit.level(of: "Approved") == nil)
    }

    @Test func `limits hide only titles known to be above them`() {
        #expect(AgeRatingLimit.pg.allows("PG"))
        #expect(AgeRatingLimit.pg.allows("TV-G"))
        #expect(!AgeRatingLimit.pg.allows("PG-13"))
        #expect(!AgeRatingLimit.teen.allows("R"))
        #expect(AgeRatingLimit.pg.allows(nil))
        #expect(AgeRatingLimit.pg.allows("Not a rating"))
        #expect(AgeRatingLimit.none.allows("NC-17"))
    }

    @Test func `kids default to PG and main to no limit`() {
        let defaults = UserDefaults(suiteName: "AgeLimit-\(UUID().uuidString)")!
        #expect(AgeRatingLimit.stored(for: .kids, in: defaults) == .pg)
        #expect(AgeRatingLimit.stored(for: .main, in: defaults) == .none)
        AgeRatingLimit.little.save(for: .kids, in: defaults)
        #expect(AgeRatingLimit.stored(for: .kids, in: defaults) == .little)
    }

    @Test func `the Jellyfin client leaves out titles above the limit`() {
        var client = JellyfinClient(serverURL: URL(string: "http://server")!, deviceID: "test")
        client.ageLimit = .pg
        var rated = JellyfinItem(id: "1", name: "Cars", type: "Movie")
        rated.officialRating = "G"
        var adult = JellyfinItem(id: "2", name: "Alien", type: "Movie")
        adult.officialRating = "R"
        let unrated = JellyfinItem(id: "3", name: "Home Video", type: "Movie")
        #expect(client.allowed([rated, adult, unrated]).map(\.id) == ["1", "3"])
    }
}

@Suite("New and leaving on your services")
@MainActor
struct WatchlistAlertsTests {
    private func store() -> WatchlistStore {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Alerts-\(UUID().uuidString)")
        return WatchlistStore(
            fileStore: JSONFileStore(fileName: "watchlist.json", folderName: "Stream", baseDirectory: directory)
        )
    }

    @Test func `a service is new only after the first check`() throws {
        let store = store()
        let item = store.add(title: "Severance", year: nil, url: nil)
        let now = Date()

        #expect(store.setAvailability([item.id: []], at: now).isEmpty)
        let arrivals = store.setAvailability([item.id: ["Apple TV"]], at: now)
        #expect(arrivals.map(\.services) == [["Apple TV"]])

        let saved = try #require(store.item(id: item.id))
        #expect(WatchlistAlerts.newServices(of: saved, now: now) == ["Apple TV"])
        #expect(WatchlistAlerts.newServices(of: saved, now: now.addingTimeInterval(15 * 86400)).isEmpty)
    }

    @Test func `leaving soon picks the soonest of your services`() throws {
        let now = Date()
        let netflix = try #require(StreamingServiceCatalog.service(forProviderName: "Netflix"))
        var links = TitleLinks()
        links.leaving = [netflix.id: now.addingTimeInterval(5 * 86400)]
        let sites = [SavedSite(name: "Netflix", urlString: "https://netflix.com")]

        let leaving = try #require(WatchlistAlerts.leaving(links, on: sites, now: now))
        #expect(leaving.service == "Netflix")
        #expect(WatchlistAlerts.leaving(links, on: sites, within: 86400, now: now) == nil)
        #expect(WatchlistAlerts.leaving(links, on: [], now: now) == nil)
    }

    @Test func `episodes you've opened don't count as new`() {
        let episode = ShowSchedule.Episode(season: 2, number: 5, title: nil, airsAt: Date())
        let behind = EpisodeProgress(season: 2, episode: 4, updatedAt: Date())
        let caughtUp = EpisodeProgress(season: 2, episode: 5, updatedAt: Date())
        #expect(!StreamNotifier.hasSeen(episode, progress: behind))
        #expect(StreamNotifier.hasSeen(episode, progress: caughtUp))
        #expect(!StreamNotifier.hasSeen(episode, progress: nil))
    }
}
