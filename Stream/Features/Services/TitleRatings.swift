import Foundation
import Observation
import OSLog
import SwiftUI

/// IMDb and Rotten Tomatoes scores for a title.
nonisolated struct TitleRatings: Codable, Equatable, Sendable {
    /// "7.3"
    var imdb: String?
    /// "82%", the critics' score.
    var rottenTomatoes: String?
    /// The age rating, such as "PG-13" or "TV-14".
    var ageRating: String?

    var isEmpty: Bool {
        imdb == nil && rottenTomatoes == nil && ageRating == nil
    }
}

/// Looks scores up from OMDb by title, year and type. Needs a free key in
/// `Config/Secrets.xcconfig` (`OMDB_API_KEY`); without one, no badges show.
nonisolated struct OMDbClient: Sendable {
    let apiKey: String
    private let session: any TMDBSession

    init(apiKey: String, session: any TMDBSession = URLSession.shared) {
        self.apiKey = apiKey
        self.session = session
    }

    static var configured: OMDbClient? {
        let key = (Bundle.main.object(forInfoDictionaryKey: "OMDbAPIKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let key, !key.isEmpty, !key.hasPrefix("$(") else { return nil }
        return OMDbClient(apiKey: key)
    }

    /// By IMDb ID when known, which is exact; otherwise by title and year,
    /// which can pick the wrong title.
    func ratings(imdbID: String?, title: String, year: String?, isShow: Bool) async throws -> TitleRatings {
        var components = URLComponents(string: "https://www.omdbapi.com/")!
        if let imdbID {
            components.queryItems = [
                URLQueryItem(name: "apikey", value: apiKey),
                URLQueryItem(name: "i", value: imdbID)
            ]
        } else {
            components.queryItems = [
                URLQueryItem(name: "apikey", value: apiKey),
                URLQueryItem(name: "t", value: title),
                URLQueryItem(name: "type", value: isShow ? "series" : "movie")
            ] + (year.map { [URLQueryItem(name: "y", value: $0)] } ?? [])
        }

        let (data, _) = try await session.data(for: URLRequest(url: components.url!))
        guard let ratings = Self.ratings(from: data) else { throw OMDbError.unavailable }
        return ratings
    }

    enum OMDbError: Error {
        /// An invalid or not-yet-activated key, or the day's limit reached.
        case unavailable
    }

    /// The scores, empty when OMDb doesn't know the title, or nil when it
    /// refused (a bad key or the daily limit), so nothing is saved.
    static func ratings(from data: Data) -> TitleRatings? {
        struct Response: Decodable {
            struct Rating: Decodable {
                let source: String
                let value: String

                enum CodingKeys: String, CodingKey {
                    case source = "Source"
                    case value = "Value"
                }
            }

            let response: String?
            let error: String?
            let rated: String?
            let imdbRating: String?
            let ratings: [Rating]?

            enum CodingKeys: String, CodingKey {
                case response = "Response"
                case error = "Error"
                case rated = "Rated"
                case imdbRating
                case ratings = "Ratings"
            }
        }

        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        guard decoded.response == "True" else {
            return decoded.error?.localizedCaseInsensitiveContains("not found") == true ? TitleRatings() : nil
        }
        let imdb = decoded.imdbRating.flatMap { $0 == "N/A" ? nil : $0 }
        let tomatoes = decoded.ratings?.first { $0.source == "Rotten Tomatoes" }?.value
        let rated = decoded.rated.flatMap { ["N/A", "Not Rated", "Unrated"].contains($0) ? nil : $0 }
        return TitleRatings(imdb: imdb, rottenTomatoes: tomatoes, ageRating: rated)
    }
}

/// Scores for titles on screen, saved for a week so they show at once.
@MainActor
@Observable
final class TitleRatingsModel {
    private(set) var ratings: [String: TitleRatings] = [:]

    @ObservationIgnored private let client: OMDbClient?
    @ObservationIgnored private let cache: ExpiringCache<TitleRatings>?
    @ObservationIgnored private var loading = Set<String>()
    private static let logger = Logger(subsystem: "Stream", category: "Ratings")

    init(client: OMDbClient? = .configured, cache: ExpiringCache<TitleRatings>? = nil) {
        self.client = client
        self.cache = cache ?? (client == nil ? nil : ExpiringCache(fileName: "title-ratings-v3.json"))
    }

    static func key(for media: TMDBMediaResult) -> String {
        "\(media.mediaType.rawValue)/\(media.id)"
    }

    /// Saved or loaded scores, or nil until known.
    func ratings(for media: TMDBMediaResult) -> TitleRatings? {
        let key = Self.key(for: media)
        return ratings[key] ?? cache?.fallback(for: key)
    }

    /// Whether `limit` allows the title, as far as its rating is known.
    func allows(_ media: TMDBMediaResult, under limit: AgeRatingLimit) -> Bool {
        limit.allows(ratings(for: media)?.ageRating)
    }

    /// Looks up ratings for search results, a few at a time, so an age limit
    /// can hide the ones above it.
    func load(for results: [TMDBMediaResult]) async {
        await withTaskGroup(of: Void.self) { group in
            for media in results.prefix(40) {
                group.addTask { await self.load(for: media) }
            }
        }
    }

    func load(for media: TMDBMediaResult) async {
        let key = Self.key(for: media)
        guard let client, ratings[key] == nil, !loading.contains(key) else { return }
        if let saved = cache?.value(for: key) {
            ratings[key] = saved
            return
        }
        loading.insert(key)
        defer { loading.remove(key) }
        let found: TitleRatings
        do {
            let imdbID = try? await WikidataClient().imdbID(for: media)
            found = try await client.ratings(
                imdbID: imdbID, title: media.title, year: media.year, isShow: media.mediaType == .tv
            )
        } catch {
            Self.logger.notice("Ratings lookup failed: \(String(describing: error), privacy: .public)")
            return
        }
        ratings[key] = found
        cache?.store(found, for: key, lifetime: .oneWeek)
    }
}

/// Small IMDb and Rotten Tomatoes badges.
struct RatingBadges: View {
    let ratings: TitleRatings?

    var body: some View {
        if let ratings, !ratings.isEmpty {
            HStack(spacing: 6) {
                if let age = ratings.ageRating {
                    Text(age)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary, lineWidth: 1))
                }
                if let imdb = ratings.imdb {
                    badge("IMDb", value: imdb, background: Self.imdbYellow, foreground: .black)
                }
                if let tomatoes = ratings.rottenTomatoes {
                    badge("🍅", value: tomatoes, background: Self.tomatoRed, foreground: .white)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private static let imdbYellow = Color(red: 0.96, green: 0.77, blue: 0.09)
    private static let tomatoRed = Color(red: 0.98, green: 0.2, blue: 0.08)

    private func badge(_ label: String, value: String, background: Color, foreground: Color) -> some View {
        HStack(spacing: 3) {
            Text(label).fontWeight(.heavy)
            Text(value).fontWeight(.semibold)
        }
        .font(.caption2)
        .foregroundStyle(foreground)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(background, in: RoundedRectangle(cornerRadius: 4))
    }
}
