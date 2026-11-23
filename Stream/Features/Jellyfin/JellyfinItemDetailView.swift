import SwiftUI

/// The screen a movie opens to: its artwork, details and cast, with Play,
/// Resume, Restart and Trailer.
struct JellyfinItemDetailView: View {
    let connection: JellyfinConnection
    let item: JellyfinItem

    @Environment(\.openURL) private var openURL
    @Environment(JellyfinLibraryActions.self) private var actions

    @State private var details: JellyfinItemDetails?
    @State private var errorMessage: String?

    private let heroHeight: CGFloat = 440

    /// The freshest copy: the full details once loaded, with any watched or
    /// favorite change made anywhere in Stream.
    private var current: JellyfinItem {
        actions.resolved(details?.item ?? item)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                hero

                VStack(alignment: .leading, spacing: 28) {
                    if details != nil, current.looksUnmatched {
                        JellyfinUnmatchedNotice(item: current) { actions.fixingMatch = current }
                            .frame(maxWidth: 720, alignment: .leading)
                    }

                    if let overview = current.overview?.nilIfEmpty {
                        Text(overview)
                            .font(.body)
                            .lineSpacing(3)
                            .frame(maxWidth: 720, alignment: .leading)
                            .textSelection(.enabled)
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }

                    if let details {
                        credits(details)
                        cast(details)
                    }
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 32)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(current.displayTitle)
        // Runs again when coming back from the player, so progress is current.
        .task { await load() }
    }

    // MARK: Hero

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            backdrop

            HStack(alignment: .bottom, spacing: 24) {
                poster

                VStack(alignment: .leading, spacing: 10) {
                    Text(current.displayTitle)
                        .font(.system(size: 34, weight: .bold))
                        .lineLimit(2)

                    if let tagline = details?.tagline {
                        Text(tagline)
                            .font(.title3)
                            .italic()
                            .foregroundStyle(.secondary)
                    }

                    metadata

                    actionButtons
                        .padding(.top, 6)
                }
                .padding(.bottom, 4)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 24)
        }
        .frame(height: heroHeight)
        .frame(maxWidth: .infinity)
        .clipped()
    }

    private var backdrop: some View {
        Color.secondary.opacity(0.08)
            .overlay {
                AsyncImage(url: connection.client?.backdropURL(for: current, maxWidth: 1920)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
            }
            .overlay {
                // Fade into the page so the title reads over any artwork.
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: Color(nsColor: .windowBackgroundColor).opacity(0.55), location: 0.45),
                        .init(color: Color(nsColor: .windowBackgroundColor), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay {
                LinearGradient(
                    colors: [Color(nsColor: .windowBackgroundColor).opacity(0.7), .clear],
                    startPoint: .leading,
                    endPoint: .center
                )
            }
            .clipped()
    }

    private var poster: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(2 / 3, contentMode: .fit)
            .frame(width: 180)
            .overlay {
                AsyncImage(url: connection.client?.imageURL(for: current, maxWidth: 500)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "film")
                            .font(.largeTitle)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
    }

    private var metadata: some View {
        HStack(spacing: 10) {
            ForEach(metadataParts, id: \.self) { part in
                Text(part)
            }

            if let rating = details?.officialRating {
                Text(rating)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary, lineWidth: 1))
            }

            if let score = details?.communityRating {
                Label(score.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
                    .labelStyle(.titleAndIcon)
                    .symbolRenderingMode(.multicolor)
            }

            if let critics = details?.criticRating {
                Label("\(Int(critics))%", systemImage: "rosette")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private var metadataParts: [String] {
        [
            current.productionYear.map(String.init),
            current.runtimeLabel,
            details.flatMap { $0.genres.prefix(3).joined(separator: ", ").nilIfEmpty }
        ].compactMap { $0 }
    }

    // MARK: Actions

    private var actionButtons: some View {
        HStack(spacing: 10) {
            let isPartway = current.progress != nil && !current.isPlayed

            Button {
                actions.play(current, false)
            } label: {
                Label(isPartway ? "Resume" : "Play", systemImage: "play.fill")
                    .frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)

            if isPartway {
                Button {
                    actions.play(current, true)
                } label: {
                    Label("Restart", systemImage: "arrow.counterclockwise")
                }
            }

            if details?.hasTrailer == true {
                Button {
                    Task { await playTrailer() }
                } label: {
                    Label("Trailer", systemImage: "film")
                }
            }

            if actions.canAddToWatchlist(current) {
                WatchlistPicker(
                    lists: actions.watchlist.lists,
                    selected: actions.lists(containing: current)
                ) { list in
                    actions.toggleWatchlist(current, list: list)
                } label: { onWatchlist in
                    Label(
                        onWatchlist ? "On Watchlist" : "Add to Watchlist",
                        systemImage: onWatchlist ? "bookmark.fill" : "bookmark"
                    )
                }
                .fixedSize()
                .help("Add to or remove from your watchlists")
            }

            Button {
                Task { await actions.setPlayed(!current.isPlayed, for: current) }
            } label: {
                Label(
                    current.isPlayed ? "Watched" : "Mark Watched",
                    systemImage: current.isPlayed ? "checkmark.circle.fill" : "checkmark.circle"
                )
            }
            .help(current.isPlayed ? "Mark as not watched" : "Mark as watched")

            Button {
                Task { await actions.setFavorite(!isFavorite, for: current) }
            } label: {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .foregroundStyle(isFavorite ? .pink : .primary)
            }
            .help(isFavorite ? "Remove from favorites" : "Add to favorites")

            if actions.canFixMatch(current) {
                Menu {
                    Button("Fix Match…", systemImage: "wand.and.stars") { actions.fixingMatch = current }
                    Button("Refresh Details", systemImage: "arrow.clockwise") {
                        Task { await actions.refreshMetadata(current) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            }

            if let remaining = current.remainingLabel {
                Text(remaining)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
        }
        .controlSize(.large)
        .buttonStyle(.bordered)
        .disabled(actions.isUpdating)
    }

    private var isFavorite: Bool {
        current.userData?.isFavorite ?? false
    }

    // MARK: Credits and cast

    @ViewBuilder
    private func credits(_ details: JellyfinItemDetails) -> some View {
        let rows: [(String, [String])] = [
            ("Directed by", details.names(ofType: "Director")),
            ("Written by", details.names(ofType: "Writer")),
            ("Studio", details.studios),
            ("Genres", details.genres)
        ].filter { !$0.1.isEmpty }

        if !rows.isEmpty {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(rows, id: \.0) { title, names in
                    GridRow {
                        Text(title)
                            .foregroundStyle(.secondary)
                        Text(names.prefix(4).joined(separator: ", "))
                    }
                }
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private func cast(_ details: JellyfinItemDetails) -> some View {
        let cast = details.cast
        if !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Cast")
                    .font(.title2.weight(.semibold))

                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(cast.prefix(30)) { person in
                            castCard(person)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func castCard(_ person: JellyfinItemDetails.Person) -> some View {
        VStack(spacing: 6) {
            Color.secondary.opacity(0.15)
                .frame(width: 96, height: 96)
                .overlay {
                    AsyncImage(url: connection.client?.imageURL(for: person, maxWidth: 200)) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Image(systemName: "person.fill")
                                .font(.title)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .clipShape(Circle())

            Text(person.name ?? "")
                .font(.callout.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)

            if let role = person.role?.nilIfEmpty {
                Text(role)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(width: 110)
    }

    // MARK: Loading and changes

    private func load() async {
        guard let client = connection.client, let userID = connection.account?.userID else { return }
        do {
            details = try await client.itemDetails(itemID: item.id, userID: userID)
            actions.serverRefreshed(itemID: item.id)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            connection.handle(error)
            errorMessage = error.localizedDescription
        }
    }

    private func playTrailer() async {
        guard let client = connection.client, let userID = connection.account?.userID, let details else { return }
        if details.localTrailerCount > 0,
           let trailer = try? await client.localTrailers(itemID: item.id, userID: userID).first
        {
            actions.play(trailer, true)
        } else if let url = details.remoteTrailerURL {
            openURL(url)
        }
    }
}
