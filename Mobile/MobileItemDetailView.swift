import SwiftUI

/// A movie's screen on iPhone, iPad and Apple TV: artwork, details and cast,
/// with Play, Resume, Restart, Trailer and the watchlist.
struct MobileItemDetailView: View {
    let model: MobileModel
    let item: JellyfinItem

    @Environment(\.openURL) private var openURL
    @State private var details: JellyfinItemDetails?
    @State private var errorMessage: String?

    private var actions: JellyfinLibraryActions {
        model.libraryActions
    }

    private var client: JellyfinClient? {
        model.jellyfin.client
    }

    private var current: JellyfinItem {
        actions.resolved(details?.item ?? item)
    }

    private var isPartway: Bool {
        current.progress != nil && !current.isPlayed
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                hero

                VStack(alignment: .leading, spacing: 24) {
                    playButtons

                    if details != nil, current.looksUnmatched {
                        JellyfinUnmatchedNotice(item: current) { actions.fixingMatch = current }
                    }

                    if let overview = current.overview?.nilIfEmpty {
                        Text(overview)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }

                    if let details {
                        credits(details)
                    }
                }
                .padding(.horizontal)

                if let details, !details.cast.isEmpty {
                    cast(details.cast)
                }
            }
            .padding(.bottom, 32)
        }
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        #if os(iOS)
            .ignoresSafeArea(edges: .top)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
        #endif
            .toolbar {
                if actions.canFixMatch(current) {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("Fix Match…", systemImage: "wand.and.stars") { actions.fixingMatch = current }
                            Button("Refresh Details", systemImage: "arrow.clockwise") {
                                Task { await actions.refreshMetadata(current) }
                            }
                        } label: {
                            Label("More", systemImage: "ellipsis")
                        }
                    }
                }
            }
            .task(id: actions.revision) { await load() }
    }

    // MARK: Hero

    private var hero: some View {
        Color.black
            .aspectRatio(heroAspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                AsyncImage(url: client?.backdropURL(for: current, maxWidth: 1600)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.3),
                        .init(color: .black.opacity(0.7), location: 0.7),
                        .init(color: .black, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(current.displayTitle)
                        .font(.largeTitle.bold())
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)

                    if let tagline = details?.tagline {
                        Text(tagline)
                            .font(.subheadline)
                            .italic()
                            .foregroundStyle(.secondary)
                    }

                    metadata
                }
                .padding()
            }
            .clipped()
    }

    private var heroAspectRatio: CGFloat {
        #if os(tvOS)
            16 / 7
        #else
            4 / 3.4
        #endif
    }

    private var metadata: some View {
        let parts = [
            current.productionYear.map(String.init),
            current.runtimeLabel,
            details?.officialRating,
            details?.communityRating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) },
            details.flatMap { $0.genres.prefix(2).joined(separator: ", ").nilIfEmpty }
        ].compactMap { $0 }

        return Text(parts.joined(separator: " · "))
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
    }

    // MARK: Buttons

    private var playButtons: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                actions.play(current, false)
            } label: {
                VStack(spacing: 4) {
                    Label(isPartway ? "Resume" : "Play", systemImage: "play.fill")
                        .font(.headline)
                    if let remaining = current.remainingLabel {
                        Text(remaining)
                            .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            if isPartway, let progress = current.progress {
                ProgressView(value: progress)
                    .tint(.accentColor)
            }

            HStack(alignment: .top, spacing: 0) {
                if isPartway {
                    iconButton("Restart", systemImage: "arrow.counterclockwise") {
                        actions.play(current, true)
                    }
                }

                if details?.hasTrailer == true {
                    iconButton("Trailer", systemImage: "film") {
                        Task { await playTrailer() }
                    }
                }

                if actions.canAddToWatchlist(current) {
                    WatchlistPicker(
                        lists: actions.watchlist.lists,
                        selected: actions.lists(containing: current)
                    ) { list in
                        actions.toggleWatchlist(current, list: list)
                    } label: { onWatchlist in
                        iconLabel("Watchlist", systemImage: onWatchlist ? "bookmark.fill" : "bookmark")
                    }
                    #if os(tvOS)
                    .buttonStyle(.bordered)
                    #else
                    .buttonStyle(.plain)
                    #endif
                }

                iconButton(
                    "Watched",
                    systemImage: current.isPlayed ? "checkmark.circle.fill" : "checkmark.circle"
                ) {
                    Task { await actions.setPlayed(!current.isPlayed, for: current) }
                }

                #if os(iOS)
                    if current.isPlayable {
                        MobileDownloadButton(item: current, model: model) { title, systemImage in
                            iconLabel(title, systemImage: systemImage)
                        }
                        .buttonStyle(.plain)
                    }
                #endif

                let isFavorite = current.userData?.isFavorite ?? false
                iconButton("Favorite", systemImage: isFavorite ? "heart.fill" : "heart") {
                    Task { await actions.setFavorite(!isFavorite, for: current) }
                }
            }
            .disabled(actions.isUpdating)
        }
    }

    private func iconLabel(_ title: String, systemImage: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title3)
                .frame(height: 26)
            Text(title)
                .font(.caption2)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func iconButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            iconLabel(title, systemImage: systemImage)
        }
        #if os(tvOS)
        .buttonStyle(.bordered)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel(title)
    }

    // MARK: Credits and cast

    @ViewBuilder
    private func credits(_ details: JellyfinItemDetails) -> some View {
        let rows: [(String, [String])] = [
            ("Directed by", details.names(ofType: "Director")),
            ("Written by", details.names(ofType: "Writer")),
            ("Studio", details.studios)
        ].filter { !$0.1.isEmpty }

        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows, id: \.0) { title, names in
                    (Text(title + "  ").foregroundStyle(.secondary) + Text(names.prefix(3).joined(separator: ", ")))
                        .font(.footnote)
                }
            }
        }
    }

    private func cast(_ people: [JellyfinItemDetails.Person]) -> some View {
        MobileShelf(title: "Cast") {
            ForEach(people.prefix(30)) { person in
                VStack(spacing: 6) {
                    Color.secondary.opacity(0.2)
                        .frame(width: 80, height: 80)
                        .overlay {
                            AsyncImage(url: client?.imageURL(for: person, maxWidth: 200)) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else {
                                    Image(systemName: "person.fill")
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .clipShape(Circle())
                    Text(person.name ?? "")
                        .font(.caption.weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if let role = person.role?.nilIfEmpty {
                        Text(role)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(width: 92)
            }
        }
    }

    // MARK: Loading

    private func load() async {
        guard let client, let userID = model.jellyfin.account?.userID else { return }
        do {
            details = try await client.itemDetails(itemID: item.id, userID: userID)
            actions.serverRefreshed(itemID: item.id)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            model.jellyfin.handle(error)
            errorMessage = error.localizedDescription
        }
    }

    private func playTrailer() async {
        guard let client, let userID = model.jellyfin.account?.userID, let details else { return }
        if details.localTrailerCount > 0,
           let trailer = try? await client.localTrailers(itemID: item.id, userID: userID).first
        {
            actions.play(trailer, true)
        } else if let url = details.remoteTrailerURL {
            openURL(url)
        }
    }
}
