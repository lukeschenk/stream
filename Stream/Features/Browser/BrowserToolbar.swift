import SwiftUI
import WebKit

struct BrowserToolbar: ToolbarContent {
    @Bindable var model: AppModel
    let session: BrowserSession
    let showsLoadingIndicator: Bool

    var body: some ToolbarContent {
        navigationItems
        browserTitleItem
        addItem
        commandPaletteItem
    }
}

private extension BrowserToolbar {
    var navigationItems: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button(action: session.goBack) {
                Image(systemName: "chevron.left")
            }
            .disabled(session.backItem == nil)
            .help("Go Back")
            .keyboardShortcut("[", modifiers: .command)

            Button(action: session.goForward) {
                Image(systemName: "chevron.right")
            }
            .disabled(session.forwardItem == nil)
            .help("Go Forward")
            .keyboardShortcut("]", modifiers: .command)

            Button {
                session.reloadOrStop()
            } label: {
                Image(systemName: reloadSystemImage)
            }
            .help(reloadLabel)
            .accessibilityLabel(reloadLabel)
            .disabled(session.page.url == nil && !showsLoadingIndicator)
            .keyboardShortcut("r", modifiers: .command)

            Button(action: goHome) {
                Image(systemName: "house")
            }
            .disabled(homeURL == nil)
            .help("Go to Site Home")
        }
    }

    var browserTitleItem: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // Just what's playing: the window title already names the
            // service, and the address is in the tooltip.
            if model.destinationURL != nil, let title = shownTitle {
                BrowserTitleView(title: title, url: session.page.url)
            }
        }
    }

    /// One + menu for saving the page: to a watchlist, or to Continue
    /// Watching. Keeps the toolbar narrow enough not to overflow.
    var addItem: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Section("Add to Watchlist") {
                    ForEach(model.watchlistStore.lists) { list in
                        Toggle(list.name, isOn: Binding(
                            get: { currentPageLists.contains(list.id) },
                            set: { _ in toggleWatchlist(list: list.id) }
                        ))
                        .keyboardShortcut(list.isMain ? KeyboardShortcut("d", modifiers: .command) : nil)
                    }
                }
                .disabled(!canAddCurrentPageToWatchlist)

                Divider()

                Toggle("Continue Watching", isOn: Binding(
                    get: { currentPageIsSaved },
                    set: { _ in toggleContinueWatching() }
                ))
                .disabled(!canSaveCurrentPage)
            } label: {
                // Always a plus; the menu ticks where the page is saved.
                Label("Save", systemImage: "plus")
            }
            .menuIndicator(.hidden)
            .disabled(!canSaveCurrentPage)
            .help(canAddCurrentPageToWatchlist
                ? "Add to a watchlist or Continue Watching"
                : "Save to Continue Watching, or open a movie or show to add it to a watchlist")
        }
    }

    var commandPaletteItem: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.showCommandPalette()
            } label: {
                Label("Command Palette", systemImage: "magnifyingglass")
            }
            .help("Search Actions, Movies, and TV Shows (⌘K)")
        }
    }

    var reloadSystemImage: String {
        showsLoadingIndicator ? "xmark" : "arrow.clockwise"
    }

    var reloadLabel: String {
        showsLoadingIndicator ? "Stop Loading" : "Reload"
    }

    /// The page's title without the service's name, or nil on pages that are
    /// only the service, like its home page.
    var shownTitle: String? {
        guard let pageTitle else { return model.selectedContinueWatchingItem?.title }
        guard let site = model.selectedSite else { return pageTitle }
        let cleaned = ServiceTitlePage.cleanTitle(pageTitle, siteName: site.name)
        return cleaned.caseInsensitiveCompare(site.name) == .orderedSame ? nil : cleaned
    }

    var canSaveCurrentPage: Bool {
        session.page.url != nil && pageTitle != nil
    }

    /// Only a movie or show's page can be added, not a home or search page.
    var canAddCurrentPageToWatchlist: Bool {
        canSaveCurrentPage && (currentPageIsOnWatchlist || ServiceTitlePage.isTitlePage(session.page.url))
    }

    var pageTitle: String? {
        BrowserPageMetadata.normalizedTitle(session.page.title)
    }

    var currentPageIsSaved: Bool {
        guard let url = session.page.url else { return false }
        return model.continueWatchingStore.contains(url: url)
    }

    var currentPageIsOnWatchlist: Bool {
        guard let url = session.page.url else { return false }
        return model.watchlistStore.contains(url: url)
    }

    var homeURL: URL? {
        if let siteURL = model.selectedSite?.url {
            return siteURL
        }

        return BrowserPageMetadata.homeURL(for: session.page.url)
    }

    func goHome() {
        guard let homeURL else { return }
        session.router.openInCurrentPage(URLRequest(url: homeURL))
    }

    func toggleContinueWatching() {
        guard let url = session.page.url, let pageTitle else { return }
        model.toggleContinueWatching(title: pageTitle, url: url)
    }

    func toggleWatchlist(list: UUID) {
        guard let url = session.page.url, let pageTitle else { return }
        model.toggleWatchlist(title: pageTitle, url: url, list: list)
    }

    var currentPageLists: Set<UUID> {
        guard let url = session.page.url else { return [] }
        return model.watchlistStore.lists(containing: url)
    }
}

enum BrowserPageMetadata {
    static func normalizedTitle(_ title: String) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    static func homeURL(for url: URL?) -> URL? {
        guard let url,
              var components = URLComponents(
                  url: url,
                  resolvingAgainstBaseURL: false
              )
        else { return nil }

        components.path = "/"
        components.query = nil
        components.fragment = nil
        return components.url
    }
}
