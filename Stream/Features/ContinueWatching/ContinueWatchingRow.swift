import SwiftUI

struct ContinueWatchingRow: View {
    let item: ContinueWatchingItem
    let site: SavedSite?
    var needsReview = false

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .lineLimit(1)

                if needsReview {
                    Text("Pick a match").font(.caption).foregroundStyle(.secondary)
                        .help("Stream couldn’t tell which title this is. Right-click and choose Identify…")
                }
                if let site {
                    Text(site.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } icon: {
            FaviconView(url: site?.url ?? item.url)
        }
        .help(item.title)
    }
}
