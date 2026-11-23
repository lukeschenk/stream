import Foundation
import Observation

/// What Search shows before you type: your recent searches, titles you
/// looked at, and popular picks on your services.
@MainActor
@Observable
final class MobileSearchHistory {
    private(set) var searches: [String] = []
    private(set) var viewed: [TMDBMediaResult] = []
    /// This week's picks, before filtering to your services.
    private(set) var weeklyPicks: [TMDBMediaResult] = []

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let searchesKey: String
    @ObservationIgnored private let viewedKey: String
    @ObservationIgnored private var loadedWeekly = false

    static let limit = 10

    init(profile: AppProfile, userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        searchesKey = profile.defaultsKey("search.recentQueries")
        viewedKey = profile.defaultsKey("search.recentlyViewed")
        searches = userDefaults.stringArray(forKey: searchesKey) ?? []
        viewed = userDefaults.data(forKey: viewedKey)
            .flatMap { try? JSONDecoder().decode([TMDBMediaResult].self, from: $0) } ?? []
    }

    func record(search: String) {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count > 1 else { return }
        searches.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
        searches.insert(query, at: 0)
        searches = Array(searches.prefix(Self.limit))
        userDefaults.set(searches, forKey: searchesKey)
    }

    func record(viewed media: TMDBMediaResult) {
        viewed.removeAll { $0.id == media.id && $0.mediaType == media.mediaType }
        viewed.insert(media, at: 0)
        viewed = Array(viewed.prefix(Self.limit))
        userDefaults.set(try? JSONEncoder().encode(viewed), forKey: viewedKey)
    }

    func clear() {
        searches = []
        viewed = []
        userDefaults.removeObject(forKey: searchesKey)
        userDefaults.removeObject(forKey: viewedKey)
    }

    func loadWeeklyPicks(using client: TMDBClient) async {
        guard !loadedWeekly else { return }
        loadedWeekly = true
        weeklyPicks = (try? await client.weeklyMovies()) ?? []
    }
}
