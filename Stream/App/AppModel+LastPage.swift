import Foundation

/// A service page you were last on, such as a show's page.
struct RecentServicePage: Identifiable, Equatable {
    let site: SavedSite
    let url: URL
    let title: String
    let visitedAt: Date

    var id: SavedSite.ID { site.id }
}

/// Each service reopens where you left it, such as a show's page, rather
/// than at its home page.
extension AppModel {
    // MARK: Last screen

    var lastScreenKey: String {
        profile.defaultsKey("lastScreen")
    }

    /// The screen you were last on, if it still exists.
    func savedLastScreen() -> SidebarSelection? {
        guard let saved = userDefaults.string(forKey: lastScreenKey),
              let screen = SidebarSelection(storageValue: saved)
        else { return nil }

        switch screen {
        case let .site(id):
            guard siteStore.sites.contains(where: { $0.id == id }) else { return nil }
        case let .continueWatching(id):
            guard continueWatchingStore.item(id: id) != nil else { return nil }
        case let .watchlistItem(id):
            guard watchlistStore.item(id: id) != nil else { return nil }
        case let .watchlist(id):
            guard watchlistStore.lists.contains(where: { $0.id == id }) else { return nil }
        case .jellyfin:
            guard jellyfin.isSignedIn else { return nil }
        case .home:
            break
        }
        return screen
    }

    // MARK: Last page on each service

    private struct LastPage: Codable {
        var url: URL
        var title: String?
        var visitedAt: Date
    }

    private var lastPagesKey: String {
        profile.defaultsKey("lastServicePages")
    }

    private var lastPages: [String: LastPage] {
        get {
            userDefaults.data(forKey: lastPagesKey)
                .flatMap { try? JSONDecoder().decode([String: LastPage].self, from: $0) } ?? [:]
        }
        set {
            userDefaults.set(try? JSONEncoder().encode(newValue), forKey: lastPagesKey)
        }
    }

    /// Where the service was last left, if it's still on the service's site.
    func lastPage(for site: SavedSite) -> URL? {
        guard let url = lastPages[site.id.uuidString]?.url,
              BrowserURLPolicy.allowsExternalNavigation(to: url),
              belongs(url, to: site)
        else { return nil }
        return url
    }

    /// Movie and show pages last open on each service, newest first.
    var recentServicePages: [RecentServicePage] {
        let pages = lastPages
        return siteStore.sites.compactMap { site in
            guard let page = pages[site.id.uuidString],
                  let title = page.title,
                  ServiceTitlePage.isTitlePage(page.url),
                  belongs(page.url, to: site)
            else { return nil }
            return RecentServicePage(site: site, url: page.url, title: title, visitedAt: page.visitedAt)
        }
        .sorted { $0.visitedAt > $1.visitedAt }
    }

    /// Remembers the page the selected service is showing, and its title
    /// once it has one.
    func rememberPage(_ url: URL?, title: String?) {
        guard case let .site(siteID) = selection,
              let url,
              let site = siteStore.sites.first(where: { $0.id == siteID }),
              BrowserURLPolicy.allowsExternalNavigation(to: url),
              belongs(url, to: site)
        else { return }

        var pages = lastPages
        let previous = pages[site.id.uuidString]
        let cleaned = title.flatMap { BrowserPageMetadata.normalizedTitle($0) }
            .map { ServiceTitlePage.cleanTitle($0, siteName: site.name) }
            .flatMap { $0.isEmpty || $0.caseInsensitiveCompare(site.name) == .orderedSame ? nil : $0 }
        // A player page is often just titled with the service's name, so keep
        // the title from the page before it.
        let keptTitle = cleaned ?? (previous?.url == url || ServiceTitlePage.isTitlePage(url) ? previous?.title : nil)
        pages[site.id.uuidString] = LastPage(url: url, title: keptTitle, visitedAt: Date())
        lastPages = pages
    }

    func forgetLastPage(for site: SavedSite) {
        lastPages[site.id.uuidString] = nil
    }

    /// Opens the service's home page and forgets where it was.
    func openHomePage(of site: SavedSite) {
        forgetLastPage(for: site)
        if selection == .site(site.id) {
            navigate(to: site.url)
        } else {
            select(.site(site.id))
        }
    }

    /// Same site, allowing subdomains: `www.netflix.com` and `netflix.com`,
    /// or `www.disneyplus.com` and `perks.disneyplus.com`.
    private func belongs(_ url: URL, to site: SavedSite) -> Bool {
        guard let host = normalizedHost(for: url), let siteHost = normalizedHost(for: site.url) else {
            return false
        }
        return host == siteHost || host.hasSuffix("." + siteHost) || siteHost.hasSuffix("." + host)
    }
}
