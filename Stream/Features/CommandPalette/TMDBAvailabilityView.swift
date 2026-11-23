import SwiftUI

struct TMDBAvailabilityView: View {
    @State private var showsOtherServices = false
    @State private var libraryItem: JellyfinItem?
    @Bindable var model: AppModel
    let media: TMDBMediaResult
    let onBack: () -> Void

    private var search: TMDBSearchModel {
        model.tmdbSearch
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .task(id: media.id) { await model.ratings.load(for: media) }
        // Direct links to the title, so services open on it rather than a
        // search.
        .task(id: "\(media.mediaType.rawValue)/\(media.id)/\(search.selectedRegion)") {
            await model.showSchedules.load(for: media)
            let staleBefore = model.showSchedules.schedule(for: media)?.linksStaleBefore()
            await model.titleLinks.load(for: media, region: search.selectedRegion, staleBefore: staleBefore)
        }
    }

    private var header: some View {
        HStack {
            Button(action: onBack) {
                Label("Results", systemImage: "chevron.left")
            }

            Spacer()

            if let letterboxdURL = media.letterboxdURL {
                Link(destination: letterboxdURL) {
                    HStack(spacing: 6) {
                        Image("LetterboxdMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 16, height: 16)
                        Text("Letterboxd")
                        Image(systemName: "arrow.up.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .accessibilityLabel("Open on Letterboxd")
                .help("Open \(media.title) on Letterboxd")
            }

            Picker(
                "Country",
                selection: Binding(
                    get: { search.selectedRegion },
                    set: { search.selectRegion($0) }
                )
            ) {
                if search.regions.isEmpty {
                    Text(search.selectedRegion).tag(search.selectedRegion)
                }
                ForEach(search.regions) { region in
                    Text(region.displayName).tag(region.isoCode)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 220)
        }
        .padding()
    }

    @ViewBuilder
    private var content: some View {
        if let rating = model.ratings.ratings(for: media)?.ageRating, !model.ageLimit.allows(rating) {
            AgeLimitedView(title: media.title, rating: rating)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if search.isLoadingProviders {
            ProgressView("Loading availability…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = search.errorMessage {
            TMDBErrorView(search: search, error: error)
        } else if let availability = search.availability {
            availabilityContent(availability)
        } else {
            ContentUnavailableView(
                "Not available in this country",
                systemImage: "globe",
                description: Text(
                    "TMDB has no provider information for \(media.title) in the selected country."
                )
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func availabilityContent(
        _ availability: TMDBWatchAvailability
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                MediaHeader(
                    item: media,
                    posterURL: search.imageConfiguration?.posterURL(
                        path: media.posterPath
                    )
                )

                RatingBadges(ratings: model.ratings.ratings(for: media))
                    .task(id: media.id) { await model.ratings.load(for: media) }

                HStack(spacing: 8) {
                    WatchlistPicker(
                        lists: model.watchlistStore.lists,
                        selected: model.watchlistStore.lists(containing: media)
                    ) { list in
                        model.toggleWatchlist(media: media, list: list)
                    } label: { isSaved in
                        Label(
                            isSaved ? "On Your Watchlist" : "Add to Watchlist",
                            systemImage: isSaved ? "bookmark.fill" : "bookmark"
                        )
                    }
                    .fixedSize()

                    WatchlistPlacementToggle()
                }
                .buttonStyle(.bordered)

                Text("Availability data by JustWatch")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if media.mediaType == .tv,
                   let links = model.titleLinks.links(for: media, region: search.selectedRegion),
                   !links.seasons.isEmpty
                {
                    EpisodePickUpView(model: model, media: media, links: links)
                }

                if let libraryItem {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("In Your Library").font(.headline)
                        Button {
                            model.openJellyfinItem(libraryItem, play: false)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "server.rack")
                                    .frame(width: 44, height: 44)
                                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.jellyfin.account?.serverName ?? "Jellyfin")
                                    let caption = libraryItem.remainingLabel.map { "Resume · \($0)" }
                                    Text(caption ?? "Play from your server")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "play.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                let mine = myOffers(in: availability)
                VStack(alignment: .leading, spacing: 10) {
                    Text("On Your Services").font(.headline)
                    if mine.isEmpty {
                        Text(noneOfMineMessage(availability))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(mine, id: \.provider.id) { offer in
                            providerButton(offer.provider, offerType: offer.type)
                        }
                    }
                }

                // Services you don't have stay folded away.
                let otherTypes = TMDBOfferType.allCases.filter { !otherProviders(availability[$0]).isEmpty }
                if !otherTypes.isEmpty {
                    DisclosureGroup(isExpanded: $showsOtherServices) {
                        VStack(alignment: .leading, spacing: 22) {
                            ForEach(otherTypes) { type in
                                providerGroup(type, providers: otherProviders(availability[type]))
                            }
                        }
                        .padding(.top, 10)
                    } label: {
                        Text("Other Services (\(otherCount(availability)))")
                            .font(.headline)
                    }
                }

                if let link = availability.link {
                    Link("View on TMDB", destination: link)
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .task(id: media.id) { await findInLibrary() }
        // Nothing on your services: start with the other ways to watch open.
        .onAppear {
            if myOffers(in: availability).isEmpty {
                showsOtherServices = true
            }
        }
    }

    /// The same title in the Jellyfin library, if it's there.
    private func findInLibrary() async {
        libraryItem = nil
        guard let client = model.jellyfin.client, let userID = model.jellyfin.account?.userID,
              let results = try? await client.search(term: media.title, userID: userID)
        else { return }
        libraryItem = JellyfinLibraryMatch.item(for: media, in: results)
    }

    private func providerGroup(
        _ type: TMDBOfferType,
        providers: [TMDBProvider]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(type.rawValue).font(.headline)
            ForEach(providers) { provider in
                providerButton(provider)
            }
        }
    }

    /// Offers on services you've set up, one per service, best kind first
    /// (subscription before rent or buy).
    private func myOffers(in availability: TMDBWatchAvailability) -> [(type: TMDBOfferType, provider: TMDBProvider)] {
        var seen = Set<TMDBProvider.ID>()
        return TMDBOfferType.allCases.flatMap { type in
            availability[type]
                .filter { model.site(for: $0) != nil && seen.insert($0.id).inserted }
                .map { (type: type, provider: $0) }
        }
    }

    private func otherProviders(_ providers: [TMDBProvider]) -> [TMDBProvider] {
        providers.filter { model.site(for: $0) == nil }
    }

    private func otherCount(_ availability: TMDBWatchAvailability) -> Int {
        Set(TMDBOfferType.allCases.flatMap { otherProviders(availability[$0]).map(\.id) }).count
    }

    private func noneOfMineMessage(_ availability: TMDBWatchAvailability) -> String {
        if TMDBOfferType.allCases.allSatisfy({ availability[$0].isEmpty }) {
            return "No offers are currently listed for this country."
        }
        return "Not on any of your services in this country."
    }

    private func providerButton(_ provider: TMDBProvider, offerType: TMDBOfferType? = nil) -> some View {
        let site = model.site(for: provider)
        let titleLink = model.titleLink(for: provider, media: media)
        let canOpen = site != nil && (titleLink != nil || site?.isTMDBProviderActionable == true)
        return Button {
            model.openProvider(provider, for: media)
        } label: {
            HStack(spacing: 12) {
                ProviderLogo(
                    url: search.imageConfiguration?.logoURL(
                        path: provider.logoPath
                    )
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name)
                    Text(
                        [offerType?.rawValue, providerDescription(for: site, opensTitle: titleLink != nil)]
                            .compactMap { $0 }
                            .joined(separator: " · ")
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if canOpen {
                    Image(systemName: "arrow.up.forward.app")
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canOpen)
    }

    private func providerDescription(for site: SavedSite?, opensTitle: Bool) -> String {
        guard let site else { return "Not configured" }
        if opensTitle {
            return "Open in \(site.name)"
        }
        guard site.resolvedSearchURLTemplate != nil else { return "Not configured" }
        return "Search in \(site.name)"
    }
}
