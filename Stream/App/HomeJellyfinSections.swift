import SwiftUI

extension View {
    /// ⌘R on a native screen. Service pages keep ⌘R for reloading the page,
    /// which their toolbar provides.
    func refreshShortcut(_ action: @escaping () -> Void) -> some View {
        background {
            Button("Refresh", action: action)
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}

/// The top of Home when something from Jellyfin is in progress.
struct HomeJellyfinHero: View {
    let item: JellyfinItem
    let label: String
    let artworkURL: URL?
    let resume: () -> Void
    let details: () -> Void

    var body: some View {
        Color.black
            .frame(height: 360)
            .overlay {
                AsyncImage(url: artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
            }
            .overlay {
                LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(label).font(.subheadline.weight(.medium))
                    Text(item.seriesName ?? item.displayTitle).font(.largeTitle.bold()).lineLimit(2)
                    Text(caption)
                        .foregroundStyle(.secondary)
                    if let progress = item.progress {
                        ProgressView(value: progress)
                            .tint(.accentColor)
                            .frame(maxWidth: 260)
                    }
                    HStack(spacing: 10) {
                        Button(item.progress == nil ? "Play" : "Resume", systemImage: "play.fill", action: resume)
                            .buttonStyle(.borderedProminent)
                        Button("Details", systemImage: "info.circle", action: details)
                            .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                }
                .frame(maxWidth: 600, alignment: .leading)
                .padding(32)
            }
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .clipped()
    }

    /// "S2 · E5 — Episode Title · 23m left" or "2006 · 1h 2m left".
    private var caption: String {
        let what: String? = item.kind == .episode
            ? [item.episodeLabel, item.displayTitle].compactMap { $0 }.joined(separator: " — ")
            : item.productionYear.map(String.init)
        return [what, item.remainingLabel].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Continue Watching and Next Up from the Jellyfin server.
struct HomeJellyfinShelves: View {
    let model: AppModel
    let resume: [JellyfinItem]
    let nextUp: [JellyfinItem]
    let removeFromNextUp: (JellyfinItem) -> Void

    var body: some View {
        if !resume.isEmpty {
            shelf("Continue Watching", items: resume)
        }
        if !nextUp.isEmpty {
            shelf("Next Up", items: nextUp, removable: true)
        }
    }

    private func shelf(_ title: String, items: [JellyfinItem], removable: Bool = false) -> some View {
        HomeShelf(title: title) {
            ForEach(items) { item in
                JellyfinPosterCard(
                    item: item,
                    imageURL: model.jellyfin.client?.landscapeImageURL(for: item, maxWidth: 700),
                    aspectRatio: 16 / 9
                ) {
                    model.openJellyfinItem(item, play: true)
                }
                .frame(width: 320)
                .contextMenu {
                    Button("Resume", systemImage: "play.fill") { model.openJellyfinItem(item, play: true) }
                    Button("Show Details", systemImage: "info.circle") { model.openJellyfinItem(item, play: false) }
                    if removable {
                        Divider()
                        Button("Remove from Next Up", systemImage: "xmark.circle") { removeFromNextUp(item) }
                    }
                }
            }
        }
    }
}
