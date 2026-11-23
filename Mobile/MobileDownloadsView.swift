#if os(iOS)
    import SwiftUI

    /// Titles saved to the phone. They play without a connection.
    struct MobileDownloadsView: View {
        @Environment(\.playJellyfinItem) private var play

        private var downloads: MobileDownloads {
            .shared
        }

        var body: some View {
            List {
                ForEach(downloads.sorted) { record in
                    Button {
                        if record.state == .finished {
                            play(record.item)
                        }
                    } label: {
                        row(record)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(
                            record.state == .downloading ? "Cancel" : "Delete",
                            systemImage: "trash",
                            role: .destructive
                        ) {
                            downloads.remove(record.item)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if downloads.records.isEmpty {
                    ContentUnavailableView(
                        "No Downloads",
                        systemImage: "arrow.down.circle",
                        description: Text("Download movies and episodes from your library to watch them offline.")
                    )
                }
            }
            .navigationTitle("Downloads")
        }

        private func row(_ record: MobileDownloads.Record) -> some View {
            HStack(spacing: 14) {
                MobileArtwork(url: downloads.posterURL(for: record.item), aspectRatio: 2 / 3)
                    .frame(width: MobileLayout.posterWidth * 0.45)

                VStack(alignment: .leading, spacing: 4) {
                    Text(record.item.seriesName ?? record.item.displayTitle)
                        .font(.headline)
                    if record.item.kind == .episode {
                        Text([record.item.episodeLabel, record.item.displayTitle].compactMap { $0 }
                            .joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    switch record.state {
                    case .downloading:
                        ProgressView(value: record.progress)
                            .tint(.accentColor)
                        Text("Downloading · \(Int(record.progress * 100))%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .finished:
                        Label("Downloaded", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    case .failed:
                        Label(
                            "Download failed. Swipe to delete, then try again.",
                            systemImage: "exclamationmark.triangle"
                        )
                            .lineLimit(2)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
    }

    /// Download, progress, or downloaded, for one library item.
    struct MobileDownloadButton<Label: View>: View {
        let item: JellyfinItem
        let model: MobileModel
        @ViewBuilder let label: (_ title: String, _ systemImage: String) -> Label

        @State private var errorMessage: String?
        @State private var confirmingRemove = false

        private var downloads: MobileDownloads {
            .shared
        }

        var body: some View {
            let record = downloads.record(for: item)
            Button {
                switch record?.state {
                case .downloading, .finished:
                    confirmingRemove = true
                case .failed, nil:
                    Task { await start() }
                }
            } label: {
                switch record?.state {
                case .downloading:
                    label("\(Int((record?.progress ?? 0) * 100))%", "arrow.down.circle.dotted")
                case .finished:
                    label("Downloaded", "checkmark.circle.fill")
                case .failed:
                    label("Retry", "exclamationmark.arrow.circlepath")
                case nil:
                    label("Download", "arrow.down.circle")
                }
            }
            .confirmationDialog(
                record?.state == .downloading ? "Cancel the download?" : "Delete the download?",
                isPresented: $confirmingRemove,
                titleVisibility: .visible
            ) {
                Button(record?.state == .downloading ? "Cancel Download" : "Delete Download", role: .destructive) {
                    downloads.remove(item)
                }
            }
            .alert("Can’t Download", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK") {}
            } message: {
                Text(errorMessage ?? "")
            }
        }

        private func start() async {
            guard let client = model.jellyfin.client, let userID = model.jellyfin.account?.userID else { return }
            do {
                try await downloads.download(item, client: client, userID: userID)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
#endif
