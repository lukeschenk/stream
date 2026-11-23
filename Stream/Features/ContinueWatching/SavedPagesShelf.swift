import SwiftUI

/// Pages saved from the streaming services with "Continue Watching", shown
/// on the Continue Watching screen.
struct SavedPagesShelf: View {
    let model: AppModel

    @State private var identifying: MediaIdentificationTarget?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 20)]

    private var items: [ContinueWatchingItem] {
        model.continueWatchingStore.sortedItems
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Saved on Your Services")
                    .font(.title2.weight(.semibold))

                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    ForEach(items) { item in
                        card(item)
                    }
                }
            }
            .sheet(item: $identifying) { target in
                if let query = model.mediaIdentification.query(for: target) {
                    MediaIdentificationView(
                        query: query,
                        currentMatch: model.mediaIdentification.metadata(for: target),
                        hasMatch: model.mediaIdentification.isIdentified(target),
                        client: model.tmdbClient
                    ) { media in
                        model.mediaIdentification.associate(media, with: target)
                    }
                    .onAppear { model.mediaIdentification.cancel(target, clearResult: false) }
                }
            }
        }
    }

    private func site(for item: ContinueWatchingItem) -> SavedSite? {
        model.siteStore.sites.first { $0.id == item.siteID }
    }

    private func card(_ item: ContinueWatchingItem) -> some View {
        let site = site(for: item)
        let needsMatch = model.mediaIdentification.needsReview(.continueWatching(item.id))
        return Button {
            model.select(.continueWatching(item.id))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.secondary.opacity(0.12)
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .overlay {
                        let poster = model.tmdbSearch.imageConfiguration?.posterURL(path: item.tmdbMetadata?.posterPath)
                        AsyncImage(url: poster) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                VStack(spacing: 10) {
                                    FaviconView(url: site?.url ?? item.url)
                                        .frame(width: 28, height: 28)
                                    Text(item.title)
                                        .font(.callout.weight(.medium))
                                        .multilineTextAlignment(.center)
                                        .lineLimit(3)
                                }
                                .padding(12)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Text(item.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    FaviconView(url: site?.url ?? item.url)
                        .frame(width: 12, height: 12)
                    Text(needsMatch ? "Pick a match" : site?.name ?? item.url.host() ?? "")
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.title)
        .contextMenu {
            Button("Open in \(site?.name ?? "Browser")") { model.select(.continueWatching(item.id)) }
            let isIdentified = model.mediaIdentification.isIdentified(.continueWatching(item.id))
            Button(isIdentified ? "Change Match…" : "Identify…") {
                identifying = .continueWatching(item.id)
            }
            Divider()
            Button("Remove", role: .destructive) { model.removeContinueWatchingItem(item) }
        }
    }
}
