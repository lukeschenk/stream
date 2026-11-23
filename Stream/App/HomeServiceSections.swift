import SwiftUI

/// The movie or show page last open on each service, to jump straight back.
struct HomeJumpBackInShelf: View {
    let model: AppModel

    /// Posters found by title, by page address.
    @State private var posters: [URL: URL] = [:]

    var body: some View {
        let pages = model.recentServicePages
        if !pages.isEmpty {
            HomeShelf(title: "Jump Back In") {
                ForEach(pages) { page in
                    card(page)
                        .task(id: page.url) { await findPoster(for: page) }
                }
            }
        }
    }

    private func card(_ page: RecentServicePage) -> some View {
        Button {
            model.select(.site(page.site.id))
        } label: {
            Rectangle()
                .fill(.quaternary)
                .frame(width: 180, height: 270)
                .overlay {
                    AsyncImage(url: posters[page.url]) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Text(page.title)
                                .font(.headline)
                                .multilineTextAlignment(.center)
                                .lineLimit(4)
                                .padding(16)
                        }
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 6) {
                        FaviconView(url: page.site.url)
                            .frame(width: 16, height: 16)
                        Text(page.site.name)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 24)
                    .background {
                        LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.12))
                }
                .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help("\(page.title) — open in \(page.site.name)")
        .accessibilityLabel("\(page.title), open in \(page.site.name)")
        .contextMenu {
            Button("Open in \(page.site.name)") { model.select(.site(page.site.id)) }
            Divider()
            Button("Remove from Jump Back In") { model.forgetLastPage(for: page.site) }
        }
    }

    private func findPoster(for page: RecentServicePage) async {
        guard posters[page.url] == nil,
              let results = try? await model.tmdbClient.search(query: page.title).results,
              let match = results.first(where: { $0.posterPath != nil }),
              let poster = model.tmdbSearch.imageConfiguration?.posterURL(path: match.posterPath)
        else { return }
        posters[page.url] = poster
    }
}
