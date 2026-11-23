import Foundation
import SwiftUI

/// The highest age rating a profile may see. The Kids profile defaults to PG;
/// titles above it are hidden from search and the Jellyfin library, and
/// their pages say they aren't available. Titles with no known rating show.
nonisolated enum AgeRatingLimit: String, CaseIterable, Identifiable, Sendable {
    case little
    case pg
    case teen
    case none

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .little: "G and TV-Y"
        case .pg: "PG and TV-PG"
        case .teen: "PG-13 and TV-14"
        case .none: "No limit"
        }
    }

    /// The highest level allowed, matching `level(of:)`.
    private var maxLevel: Int {
        switch self {
        case .little: 1
        case .pg: 2
        case .teen: 3
        case .none: .max
        }
    }

    /// Whether a title with this rating may show. Unknown ratings may.
    func allows(_ rating: String?) -> Bool {
        guard self != .none, let rating, let level = Self.level(of: rating) else { return true }
        return level <= maxLevel
    }

    /// 1 for all ages, 2 for PG, 3 for teens, 4 for adults, or nil when the
    /// rating isn't one Stream knows. Accepts US film and TV ratings, common
    /// UK ones, and country prefixes such as "US-PG-13" or "de/12".
    static func level(of rating: String) -> Int? {
        var text = rating.trimmingCharacters(in: .whitespaces).uppercased()
        if let range = text.range(of: #"^[A-Z]{2}[-/]"#, options: .regularExpression),
           !["TV-", "NC-", "PG-"].contains(String(text[range]))
        {
            text.removeSubrange(range)
        }
        switch text {
        case "G", "TV-Y", "TV-Y7", "TV-Y7-FV", "TV-G", "U", "0", "6", "ALL": return 1
        case "PG", "TV-PG", "GP", "7", "9", "10": return 2
        case "PG-13", "TV-14", "M", "12", "12A", "13", "14": return 3
        case "R", "NC-17", "TV-MA", "X", "15", "16", "17", "18", "R18", "MA15+", "R18+": return 4
        default: return nil
        }
    }

    // MARK: Saving

    static func key(for profile: AppProfile) -> String {
        profile.defaultsKey("ageRatingLimit")
    }

    static func stored(for profile: AppProfile, in defaults: UserDefaults = .standard) -> AgeRatingLimit {
        defaults.string(forKey: key(for: profile)).flatMap(AgeRatingLimit.init(rawValue:))
            ?? (profile == .kids ? .pg : .none)
    }

    func save(for profile: AppProfile, in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.key(for: profile))
    }
}

/// Shown in place of a title's page when the profile's limit hides it.
struct AgeLimitedView: View {
    let title: String
    let rating: String

    var body: some View {
        ContentUnavailableView(
            "Not Available in This Profile",
            systemImage: "hand.raised",
            description: Text("\(title) is rated \(rating), above this profile’s limit.")
        )
    }
}

/// Picks the profile's limit, for Settings on the Mac and iPhone.
struct AgeRatingLimitPicker: View {
    @Binding var limit: AgeRatingLimit

    var body: some View {
        Picker("Allow up to", selection: $limit) {
            ForEach(AgeRatingLimit.allCases) { limit in
                Text(limit.title).tag(limit)
            }
        }
    }
}
