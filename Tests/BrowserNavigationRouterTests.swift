import Foundation
import Testing
@testable import Stream

@MainActor
@Suite("Browser navigation router")
struct BrowserNavigationRouterTests {
    @Test func `tracks a programmatic load through its policy phase`() throws {
        let router = BrowserNavigationRouter()
        try router.openDestination(#require(URL(string: "https://example.com")))
        let request = try #require(router.request)

        #expect(!router.isPerformingLoad)

        router.loadDidBegin(request.id)
        #expect(router.isPerformingLoad)

        router.loadDidEnd(request.id)
        #expect(!router.isPerformingLoad)
    }

    @Test func `stale completion cannot clear a replacement load`() throws {
        let router = BrowserNavigationRouter()
        try router.openDestination(#require(URL(string: "https://example.com")))
        let firstRequest = try #require(router.request)
        router.loadDidBegin(firstRequest.id)

        try router.openDestination(#require(URL(string: "https://example.org")))
        let replacementRequest = try #require(router.request)
        router.loadDidBegin(replacementRequest.id)

        router.loadDidEnd(firstRequest.id)
        #expect(router.isPerformingLoad)

        router.loadDidEnd(replacementRequest.id)
        #expect(!router.isPerformingLoad)
    }

    @Test func `only secure credential-free web URLs are accepted`() {
        #expect(
            BrowserURLPolicy.allowsExternalNavigation(
                to: URL(string: "https://example.com/watch?id=1")
            )
        )
        #expect(
            !BrowserURLPolicy.allowsExternalNavigation(
                to: URL(string: "http://example.com")
            )
        )
        #expect(
            !BrowserURLPolicy.allowsExternalNavigation(
                to: URL(string: "file:///tmp/movie")
            )
        )
        #expect(
            !BrowserURLPolicy.allowsExternalNavigation(
                to: URL(string: "https://user:secret@example.com")
            )
        )
    }

    @Test func `plain HTTP links on a page open over HTTPS`() throws {
        let router = BrowserNavigationRouter()
        let accepted = try router.openInCurrentPage(
            URLRequest(url: #require(URL(string: "http://perks.disneyplus.com:80/en_us/welcome?x=1")))
        )

        #expect(accepted)
        #expect(router.blockedNavigationMessage == nil)
        guard case let .load(request, _) = router.request?.action else {
            Issue.record("Expected a load")
            return
        }
        #expect(request.url?.absoluteString == "https://perks.disneyplus.com/en_us/welcome?x=1")
    }

    @Test func `router preserves but blocks insecure legacy destinations`() throws {
        let router = BrowserNavigationRouter()
        let accepted = try router.openDestination(
            #require(URL(string: "http://example.com"))
        )

        #expect(!accepted)
        #expect(router.request == nil)
        #expect(router.blockedNavigationMessage != nil)
    }

    @Test func `site and search inputs require HTTPS`() {
        #expect(
            SiteDraft(name: "Secure", address: "https://example.com")
                .siteURLIsValid
        )
        #expect(
            !SiteDraft(name: "Legacy", address: "http://example.com")
                .siteURLIsValid
        )
        #expect(
            StreamingSearchURL.isValidTemplate(
                "https://example.com/search?q={query}"
            )
        )
        #expect(
            !StreamingSearchURL.isValidTemplate(
                "http://example.com/search?q={query}"
            )
        )
    }

    @Test func `Letterboxd imports upgrade HTTP and enforce size limits`() throws {
        let csv = "Name,Letterboxd URI\nMovie,http://letterboxd.com/film/movie/\n"
        let result = try LetterboxdWatchlistImporter.importItems(
            from: Data(csv.utf8)
        )
        #expect(result.items.first?.url?.scheme == "https")

        let fileURL = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
        try Data(csv.utf8).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        #expect(throws: LetterboxdWatchlistImportError.self) {
            try LetterboxdWatchlistImporter.importItems(
                contentsOf: fileURL,
                maximumBytes: 4
            )
        }
    }
}

@Suite("Service title pages")
struct ServiceTitlePageTests {
    @Test func `movie and show pages are recognized`() {
        for address in [
            "https://www.netflix.com/title/80057281",
            "https://www.netflix.com/browse?jbv=80994082",
            "https://www.disneyplus.com/browse/entity-7d2c5b4e-1f0a",
            "https://www.primevideo.com/detail/0ABC123/",
            "https://tv.apple.com/ca/show/severance/umc.cmc.1srk2goyh2q2zdxcx605w8vtx",
            "https://www.crave.ca/en/series/the-last-of-us-12345"
        ] {
            #expect(ServiceTitlePage.isTitlePage(URL(string: address)), "\(address)")
        }
    }

    @Test func `home, search and account pages are not`() {
        for address in [
            "https://www.netflix.com/browse",
            "https://www.netflix.com/search?q=dune",
            "https://www.disneyplus.com/en-ca/home",
            "https://www.primevideo.com/",
            "https://tv.apple.com/ca",
            "https://example.com/account/settings"
        ] {
            #expect(!ServiceTitlePage.isTitlePage(URL(string: address)), "\(address)")
        }
    }

    @Test func `page titles are cleaned down to the title`() {
        let cleaned = ServiceTitlePage.cleanTitle("Watch Stranger Things | Netflix", siteName: "Netflix")
        #expect(cleaned == "Stranger Things")
        let prime = ServiceTitlePage.cleanTitle("Prime Video: Fringe, Season 2", siteName: "Prime Video")
        #expect(prime == "Fringe, Season 2")
        let appleTV = ServiceTitlePage.cleanTitle(
            "Watch The Hunt – Brothers (Season 1, Episode 2) - Apple TV (CA)", siteName: "Apple TV"
        )
        #expect(appleTV == "The Hunt – Brothers · S1 E2")
        let nonBreaking = ServiceTitlePage.cleanTitle(
            "Watch\u{00A0}The Hunt\u{00A0}– Brothers (Season\u{00A0}1, Episode\u{00A0}2)"
                + "\u{00A0}\u{2010} Apple\u{00A0}TV (CA)",
            siteName: "Apple TV"
        )
        #expect(nonBreaking == "The Hunt – Brothers · S1 E2")
        let marked = ServiceTitlePage.cleanTitle("\u{200E}Watch The Hunt – Brothers - Apple TV", siteName: "Apple TV")
        #expect(marked == "The Hunt – Brothers")
    }
}
