import Foundation
import SwiftUI
import UserNotifications

/// Watchlist titles that just arrived on one of your services, or are about
/// to leave one.
nonisolated enum WatchlistAlerts {
    /// How long a title counts as new on a service.
    static let newFor: TimeInterval = 14 * 24 * 60 * 60
    /// How far ahead a departure counts as leaving soon.
    static let leavingWithin: TimeInterval = 30 * 24 * 60 * 60
    /// How far ahead a departure is worth a notification.
    static let notifyLeavingWithin: TimeInterval = 7 * 24 * 60 * 60

    enum Alert: Equatable {
        case new(service: String)
        case leaving(service: String, on: Date)

        var label: String {
            switch self {
            case let .new(service):
                "New on \(service)"
            case let .leaving(service, date):
                "Leaving \(service) \(date.formatted(.dateTime.month(.abbreviated).day()))"
            }
        }

        var systemImage: String {
            switch self {
            case .new: "sparkles"
            case .leaving: "clock.badge.exclamationmark"
            }
        }

        var color: Color {
            switch self {
            case .new: .green
            case .leaving: .orange
            }
        }
    }

    /// Your services it arrived on recently.
    static func newServices(of item: WatchlistItem, now: Date = Date()) -> [String] {
        (item.arrivedOn ?? [:])
            .filter { now.timeIntervalSince($0.value) < newFor && item.availableOn?.contains($0.key) == true }
            .map(\.key)
            .sorted()
    }

    /// The soonest of your services it's leaving within `window`.
    static func leaving(
        _ links: TitleLinks?,
        on sites: [SavedSite],
        within window: TimeInterval = leavingWithin,
        now: Date = Date()
    ) -> (service: String, date: Date)? {
        guard let leaving = links?.leaving, !leaving.isEmpty else { return nil }
        return sites.compactMap { site -> (String, Date)? in
            guard let service = StreamingServiceCatalog.service(forProviderName: site.name),
                  let date = leaving[service.id],
                  date > now, date.timeIntervalSince(now) < window
            else { return nil }
            return (site.name, date)
        }
        .min { $0.1 < $1.1 }
    }

    /// Leaving soon matters more than new, so it wins.
    static func alert(
        for item: WatchlistItem,
        links: TitleLinks?,
        sites: [SavedSite],
        now: Date = Date()
    ) -> Alert? {
        if let leaving = leaving(links, on: sites, now: now) {
            return .leaving(service: leaving.service, on: leaving.date)
        }
        return newServices(of: item, now: now).first.map { Alert.new(service: $0) }
    }
}

/// Local notifications, each sent once. Asks permission the first time
/// there's something to say.
@MainActor
final class StreamNotifier {
    static let shared = StreamNotifier()

    private let defaults = UserDefaults.standard
    private static let sentKey = "sentNotificationIDs"
    private static let scheduledKey = "scheduledNotificationIDs"

    /// Sends now, or at `date` if given. A later call with the same ID
    /// before then replaces it, so a moved air date is followed.
    func post(id: String, title: String, body: String, at date: Date? = nil) async {
        var sent = defaults.stringArray(forKey: Self.sentKey) ?? []
        var scheduled = defaults.stringArray(forKey: Self.scheduledKey) ?? []
        guard !sent.contains(id) else { return }
        // Already set to arrive on its own.
        if date == nil, scheduled.contains(id) {
            sent.append(id)
            defaults.set(Array(sent.suffix(500)), forKey: Self.sentKey)
            return
        }

        #if os(tvOS)
            // Apple TV shows no banners.
            _ = (title, body, scheduled)
        #else
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let trigger = date.map {
                UNTimeIntervalNotificationTrigger(timeInterval: max($0.timeIntervalSinceNow, 1), repeats: false)
            }
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            // Scheduled ones can still move, so they're kept apart from sent.
            guard date == nil else {
                if !scheduled.contains(id) {
                    scheduled.append(id)
                    defaults.set(Array(scheduled.suffix(500)), forKey: Self.scheduledKey)
                }
                return
            }
            sent.append(id)
            defaults.set(Array(sent.suffix(500)), forKey: Self.sentKey)
        #endif
    }

    /// Tells you about titles that arrived on your services.
    func announceArrivals(_ arrivals: [(item: WatchlistItem, services: [String])]) async {
        for (item, services) in arrivals {
            let names = ListFormatter.localizedString(byJoining: services)
            await post(
                id: "arrived/\(item.id)/\(services.joined(separator: ","))",
                title: "Now on \(names)",
                body: "\(item.title) from your watchlist is streaming on \(names)."
            )
        }
    }

    /// Tells you once when a watchlist title is leaving within a week.
    func announceLeaving(_ item: WatchlistItem, links: TitleLinks?, sites: [SavedSite]) async {
        guard let leaving = WatchlistAlerts.leaving(
            links, on: sites, within: WatchlistAlerts.notifyLeavingWithin
        ) else { return }
        let day = leaving.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        await post(
            id: "leaving/\(item.id)/\(leaving.service)/\(Int(leaving.date.timeIntervalSince1970))",
            title: "Leaving \(leaving.service) Soon",
            body: "\(item.title) from your watchlist leaves \(leaving.service) on \(day)."
        )
    }

    /// For shows you're following: a notification when the next episode
    /// comes out, set ahead so it arrives even when Stream is closed, or
    /// straight away for one that came out in the last two days.
    func announceEpisodes(of item: WatchlistItem, schedule: ShowSchedule?, now: Date = Date()) async {
        guard let schedule else { return }
        let show = item.tmdbMetadata?.title ?? item.title
        let place = item.availableOn?.first.map { " on \($0)" } ?? ""

        if let next = schedule.nextEpisode, next.airsAt > now {
            await post(
                id: "episode/\(item.id)/\(next.label)",
                title: "New Episode of \(show)",
                body: "\(next.label) is out\(place).",
                at: next.airsAt
            )
        }
        if let last = schedule.lastEpisode, last.airsAt <= now, now.timeIntervalSince(last.airsAt) < 2 * 86400,
           !Self.hasSeen(last, progress: item.progress)
        {
            await post(id: "episode/\(item.id)/\(last.label)", title: "New Episode of \(show)",
                       body: "\(last.label) is out\(place).")
        }
    }

    /// Whether the episode is one you've already opened, or earlier.
    nonisolated static func hasSeen(_ episode: ShowSchedule.Episode, progress: EpisodeProgress?) -> Bool {
        guard let progress else { return false }
        return (progress.season, progress.episode) >= (episode.season, episode.number)
    }
}

extension StreamNotifier {
    private static let checkedShowsKey = "followedShowsCheckedAt"

    /// Sets up new-episode notifications for every show you're following.
    /// Runs at most every few hours; schedules are saved, so it's cheap.
    func checkFollowedShows(in watchlist: WatchlistStore, schedules: ShowScheduleModel) async {
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: Self.checkedShowsKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 4 * 3600 else { return }
        defaults.set(Date(), forKey: Self.checkedShowsKey)

        for item in watchlist.showsInProgress {
            guard let media = item.tmdbMetadata else { continue }
            await schedules.load(for: media)
            await announceEpisodes(of: item, schedule: schedules.schedule(for: media))
        }
    }
}
