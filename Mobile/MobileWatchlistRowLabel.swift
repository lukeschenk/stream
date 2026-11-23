import SwiftUI

/// A watchlist entry: poster, title, scores and where it plays.
struct WatchlistRowLabel: View {
    let title: String
    let year: String?
    let posterURL: URL?
    /// Your service that streams it, if any.
    var service: String?
    var ratings: TitleRatings?
    /// Why it's greyed out, when it's on none of your services.
    var unavailableNote: String?
    /// New on, or leaving, one of your services.
    var alert: WatchlistAlerts.Alert?
    /// Looks up whether it's leaving, when shown.
    var check: () async -> Void = {}
    var checkID: [String]?

    var body: some View {
        HStack(spacing: 14) {
            MobileArtwork(url: posterURL, aspectRatio: 2 / 3)
                .frame(width: MobileLayout.posterWidth * 0.45)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                if let year {
                    Text(year)
                        .foregroundStyle(.secondary)
                }
                RatingBadges(ratings: ratings)
                if let service {
                    Label("Watch on \(service)", systemImage: "play.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                } else if let unavailableNote {
                    Label(unavailableNote, systemImage: "minus.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if let alert {
                    Label(alert.label, systemImage: alert.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(alert.color)
                }
            }
        }
        .opacity(unavailableNote == nil ? 1 : 0.55)
        .task(id: checkID) { await check() }
    }
}
