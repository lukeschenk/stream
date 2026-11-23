import Foundation

/// Saving the screen you were on, so Stream reopens there.
extension SidebarSelection {
    /// A short string, such as "watchlist:<id>" or "jellyfin.library:<id>".
    var storageValue: String? {
        switch self {
        case .home: "home"
        case let .site(id): "site:\(id.uuidString)"
        case let .continueWatching(id): "continueWatching:\(id.uuidString)"
        case let .watchlistItem(id): "watchlistItem:\(id.uuidString)"
        case let .watchlist(id): "watchlist:\(id.uuidString)"
        case .jellyfin(.watching): "jellyfin.watching"
        case let .jellyfin(.library(id)): "jellyfin.library:\(id)"
        case let .jellyfin(.item(id, title)): "jellyfin.item:\(id)|\(title)"
        // Reopening shouldn't start playing again: show the title instead.
        case let .jellyfin(.resume(item)): "jellyfin.item:\(item.id)|\(item.displayTitle)"
        }
    }

    init?(storageValue: String) {
        let parts = storageValue.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts[0]
        let value = parts.count > 1 ? parts[1] : ""
        switch kind {
        case "home": self = .home
        case "site":
            guard let id = UUID(uuidString: value) else { return nil }
            self = .site(id)
        case "continueWatching":
            guard let id = UUID(uuidString: value) else { return nil }
            self = .continueWatching(id)
        case "watchlistItem":
            guard let id = UUID(uuidString: value) else { return nil }
            self = .watchlistItem(id)
        case "watchlist":
            guard let id = UUID(uuidString: value) else { return nil }
            self = .watchlist(id)
        case "jellyfin.watching": self = .jellyfin(.watching)
        case "jellyfin.library":
            guard !value.isEmpty else { return nil }
            self = .jellyfin(.library(id: value))
        case "jellyfin.item":
            let pieces = value.split(separator: "|", maxSplits: 1).map(String.init)
            guard let id = pieces.first, !id.isEmpty else { return nil }
            self = .jellyfin(.item(id: id, title: pieces.count > 1 ? pieces[1] : ""))
        default: return nil
        }
    }
}
