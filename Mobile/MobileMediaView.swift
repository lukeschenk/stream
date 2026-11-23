import SwiftUI

/// A movie or show: where it's streaming, whether it's in your Jellyfin
/// library, and its place on your watchlist.
struct MobileMediaView: View {
    let model: MobileModel
    let media: TMDBMediaResult

    @Environment(\.openURL) private var openURL
    @Environment(\.playJellyfinItem) private var play
    @State private var availability: TMDBWatchAvailability?
    @State private var hasLoadedAvailability = false
    @State private var libraryItem: JellyfinItem?
    @State private var errorMessage: String?
    @State private var unopenedService: StreamingService?
    @State private var showsOtherWays = false

    private var region: String {
        model.search.selectedRegion
    }

    private var links: TitleLinks? {
        model.titleLinks.links(for: media, region: region)
    }

    var body: some View {
        if let rating = model.ratings.ratings(for: media)?.ageRating, !model.ageLimit.allows(rating) {
            AgeLimitedView(title: media.title, rating: rating)
        } else {
            page
        }
    }

    private var page: some View {
        List {
            header
                .listRowBackground(Color.clear)

            actions

            if media.mediaType == .tv {
                MobilePickUpSection(
                    model: model,
                    media: media,
                    links: links,
                    schedule: model.schedules.schedule(for: media),
                    open: openEpisode
                )
            }

            if !hasLoadedAvailability {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if let errorMessage {
                MobileErrorView(message: errorMessage) {
                    Task { await loadAvailability() }
                }
            } else {
                providerSections
            }
        }
        .navigationTitle(media.title)
        .task {
            model.searchHistory.record(viewed: media)
            await loadAvailability()
        }
        .task {
            // The schedule says whether a new episode has come out since the
            // links were saved.
            await model.schedules.load(for: media)
            let staleBefore = model.schedules.schedule(for: media)?.linksStaleBefore()
            await model.titleLinks.load(for: media, region: region, staleBefore: staleBefore)
        }
        .task(id: model.jellyfin.account) { await findInLibrary() }
        .alert(
            "Open \(unopenedService?.name ?? "the App")",
            isPresented: Binding(
                get: { unopenedService != nil },
                set: { if !$0 { unopenedService = nil } }
            )
        ) {
            Button("OK") { unopenedService = nil }
        } message: {
            Text("Stream can’t open \(unopenedService?.name ?? "this service") directly here. "
                + "Open its app and search for \(media.title).")
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .top, spacing: 18) {
            MobileArtwork(
                url: model.search.imageConfiguration?.posterURL(path: media.posterPath),
                aspectRatio: 2 / 3
            )
            .frame(width: MobileLayout.posterWidth)

            VStack(alignment: .leading, spacing: 6) {
                Text(media.title)
                    .font(.title2.weight(.semibold))
                Text([media.mediaType == .movie ? "Movie" : "TV Show", media.year].compactMap { $0 }
                    .joined(separator: " · "))
                    .foregroundStyle(.secondary)
                RatingBadges(ratings: model.ratings.ratings(for: media))
                    .task(id: media.id) { await model.ratings.load(for: media) }
                if !media.overview.isEmpty {
                    Text(media.overview)
                        .font(.callout)
                        .lineLimit(8)
                }
            }
        }
    }

    /// Your services that stream this, with their logos, best first.
    private var myStreaming: [(provider: TMDBProvider, service: StreamingService)] {
        var seen = Set<String>()
        return MyServices.streamingProviders(in: availability).compactMap { provider in
            guard isMine(provider),
                  let service = StreamingServiceCatalog.service(forProviderName: provider.name),
                  seen.insert(service.name).inserted
            else { return nil }
            return (provider, service)
        }
    }

    private func isMine(_ provider: TMDBProvider) -> Bool {
        !MyServices.sites(streaming: [provider], from: model.services.sites).isEmpty
    }

    @ViewBuilder
    private var actions: some View {
        Section {
            // Your services come first: that's where you'd watch it.
            ForEach(myStreaming, id: \.service.name) { offer in
                Button {
                    open(offer.service)
                } label: {
                    HStack(spacing: 14) {
                        providerLogo(offer.provider)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Watch on \(offer.service.name)")
                                .font(.headline)
                            Text(links?.url(for: offer.service) != nil ? "Opens to this title" : "Opens the app")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "play.fill")
                    }
                }
            }

            if hasLoadedAvailability, errorMessage == nil, myStreaming.isEmpty, libraryItem == nil {
                Text("Not on your services in \(regionName).")
                    .foregroundStyle(.secondary)
            }

            if let libraryItem {
                if libraryItem.kind == .series {
                    NavigationLink(value: MobileRoute.jellyfinSeries(libraryItem)) {
                        Label("Watch from Your Library", systemImage: "play.fill")
                    }
                } else {
                    Button {
                        play(libraryItem)
                    } label: {
                        Label(
                            libraryItem.progress == nil ? "Play from Your Library" : "Resume from Your Library",
                            systemImage: "play.fill"
                        )
                    }
                }
            }

            if let appleTV = links?.appleTV {
                Button {
                    openURL(appleTV)
                } label: {
                    Label("Open in the TV App", systemImage: "appletv")
                }
            }

            let lists = model.watchlist.lists
            WatchlistPicker(
                lists: lists,
                selected: model.watchlist.lists(containing: media)
            ) { list in
                model.toggleWatchlist(media, list: list)
            } label: { isSaved in
                if lists.count > 1 {
                    Label(isSaved ? "On Your Watchlists" : "Add to a Watchlist",
                          systemImage: isSaved ? "bookmark.fill" : "bookmark")
                } else {
                    Label(
                        isSaved ? "Remove from Watchlist" : "Add to Watchlist",
                        systemImage: isSaved ? "bookmark.fill" : "bookmark"
                    )
                }
            }
        }
    }

    /// Services you don't have, and renting or buying, folded away.
    @ViewBuilder
    private var providerSections: some View {
        let mine = Set(myStreaming.map(\.provider.id))
        let otherStreaming = MyServices.streamingProviders(in: availability).filter { !mine.contains($0.id) }
        let paid = uniqueByID((availability?[.rent] ?? []) + (availability?[.buy] ?? []))

        if !otherStreaming.isEmpty || !paid.isEmpty {
            let count = Set((otherStreaming + paid).map(\.id)).count
            #if os(tvOS)
                // No disclosure groups on Apple TV: a button shows the rest.
                Section {
                    Button(showsOtherWays ? "Hide Other Ways to Watch" : "Other Ways to Watch (\(count))") {
                        showsOtherWays.toggle()
                    }
                }
                if showsOtherWays {
                    otherWays(streaming: otherStreaming, paid: paid)
                }
            #else
                Section {
                    DisclosureGroup("Other Ways to Watch (\(count))", isExpanded: $showsOtherWays) {
                        otherWays(streaming: otherStreaming, paid: paid)
                    }
                }
            #endif
        }
    }

    @ViewBuilder
    private func otherWays(streaming: [TMDBProvider], paid: [TMDBProvider]) -> some View {
        if !streaming.isEmpty {
            Text("Streaming").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(streaming) { provider in
                providerRow(provider)
            }
        }
        if !paid.isEmpty {
            Text("Rent or Buy").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(paid) { provider in
                providerRow(provider)
            }
        }
    }

    private func providerLogo(_ provider: TMDBProvider) -> some View {
        AsyncImage(url: model.search.imageConfiguration?.logoURL(path: provider.logoPath)) { phase in
            phase.image?.resizable().scaledToFit()
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func providerRow(_ provider: TMDBProvider) -> some View {
        let service = StreamingServiceCatalog.service(forProviderName: provider.name)
        let isMine = isMine(provider)

        return Button {
            if let service {
                open(service)
            }
        } label: {
            HStack(spacing: 14) {
                providerLogo(provider)

                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name)
                    if let detail = detail(isMine: isMine, service: service) {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(isMine ? Color.accentColor : .secondary)
                    }
                }

                Spacer()

                if service != nil {
                    Image(systemName: "arrow.up.forward.app")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(service == nil)
    }

    // MARK: Actions

    private var regionName: String {
        model.search.regions.first { $0.isoCode == region }?.displayName ?? region
    }

    private func detail(isMine: Bool, service: StreamingService?) -> String? {
        let opensTitle = service.flatMap { links?.url(for: $0) } != nil
        switch (isMine, opensTitle) {
        case (true, true): return "Your service · Opens to this title"
        case (true, false): return "Your service"
        case (false, true): return "Opens to this title"
        case (false, false): return nil
        }
    }

    private func open(_ service: StreamingService) {
        #if os(tvOS)
            let platform = ServiceLauncher.Platform.appleTV
        #else
            let platform = ServiceLauncher.Platform.touch
        #endif

        let candidates = ServiceLauncher.candidates(
            for: service,
            title: media.title,
            links: links,
            platform: platform
        )
        open(candidates, fallingBackTo: service)
    }

    private func openEpisode(_ episode: TitleEpisode) {
        // No link to this episode yet (often a season still airing): open
        // the show on your service instead.
        guard let service = episode.service(preferring: model.myServices)
            ?? model.myServices.first(where: { links?.url(for: $0) != nil })
        else { return }

        model.recordEpisode(episode, of: media)
        let urls = ServiceLauncher.candidates(
            for: episode,
            service: service,
            title: media.title,
            links: links,
            platform: .current
        )
        open(urls, fallingBackTo: service)
    }

    /// Tries each link in turn; an app that doesn't claim a link refuses it.
    private func open(_ urls: [URL], fallingBackTo service: StreamingService) {
        guard let url = urls.first else {
            unopenedService = service
            return
        }

        openURL(url) { accepted in
            if !accepted {
                open(Array(urls.dropFirst()), fallingBackTo: service)
            }
        }
    }

    private func loadAvailability() async {
        do {
            availability = try await model.tmdbClient.watchProviders(for: media, region: region)
            errorMessage = nil
            // Nothing on your services: start with the other ways to watch open.
            if myStreaming.isEmpty {
                showsOtherWays = true
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoadedAvailability = true
    }

    private func findInLibrary() async {
        guard let client = model.jellyfin.client,
              let userID = model.jellyfin.account?.userID
        else {
            libraryItem = nil
            return
        }

        let candidates = (try? await client.search(term: media.title, userID: userID)) ?? []
        libraryItem = JellyfinLibraryMatch.item(for: media, in: candidates)
    }

    private func uniqueByID(_ providers: [TMDBProvider]) -> [TMDBProvider] {
        var seen = Set<Int>()
        return providers.filter { seen.insert($0.id).inserted }
    }
}
