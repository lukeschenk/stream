import SwiftUI

/// Searches for the right movie or show and tells Jellyfin to use it, for
/// titles it couldn't identify from the file name.
struct JellyfinFixMatchView: View {
    let item: JellyfinItem
    let actions: JellyfinLibraryActions

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var year: String
    @State private var results: [JellyfinRemoteSearchResult] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?
    @State private var applying: JellyfinRemoteSearchResult?

    init(item: JellyfinItem, actions: JellyfinLibraryActions) {
        self.item = item
        self.actions = actions
        let guess = item.matchSearchGuess
        _name = State(initialValue: guess.name)
        _year = State(initialValue: guess.year.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Title", text: $name)
                        .onSubmit { Task { await search() } }
                    TextField("Year", text: $year)
                        .onSubmit { Task { await search() } }
                    #if os(iOS)
                        .keyboardType(.numberPad)
                    #endif
                    Button("Search") { Task { await search() } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
                } footer: {
                    Text(
                        "Currently “\(item.displayTitle)”. Pick the right title and Jellyfin downloads its details."
                    )
                }

                Section {
                    if isSearching {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                    } else if hasSearched, results.isEmpty {
                        Text("No matches. Try a shorter title or leave out the year.")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(results) { result in
                        Button {
                            Task { await apply(result) }
                        } label: {
                            row(result)
                        }
                        .buttonStyle(.plain)
                        .disabled(applying != nil)
                    }
                }
            }
            .navigationTitle("Fix Match")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
        .task { await search() }
    }

    private func row(_ result: JellyfinRemoteSearchResult) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Color.secondary.opacity(0.15)
                .frame(width: 60, height: 90)
                .overlay {
                    AsyncImage(url: result.imageURL.flatMap(URL.init(string:))) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Image(systemName: item.kind == .series ? "tv" : "film")
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text(result.displayTitle)
                    .font(.headline)
                Text([result.productionYear.map(String.init), result.searchProviderName]
                    .compactMap { $0 }
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let overview = result.overview?.nilIfEmpty {
                    Text(overview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }

            Spacer(minLength: 0)

            if applying == result {
                ProgressView()
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 4)
    }

    private func search() async {
        let query = name.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, let client = actions.connection.client else { return }
        isSearching = true
        defer {
            isSearching = false
            hasSearched = true
        }
        do {
            results = try await client.remoteSearch(for: item, name: query, year: Int(year))
            errorMessage = nil
        } catch JellyfinError.unauthorized {
            results = []
            errorMessage = JellyfinError.needsAdministrator.localizedDescription
        } catch is CancellationError {
            return
        } catch {
            results = []
            errorMessage = error.localizedDescription
        }
    }

    private func apply(_ result: JellyfinRemoteSearchResult) async {
        applying = result
        defer { applying = nil }
        if await actions.applyMatch(result, to: item) {
            dismiss()
        }
    }
}

/// Says Jellyfin couldn't identify a title, with a way to fix it.
struct JellyfinUnmatchedNotice: View {
    let item: JellyfinItem
    let fix: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "questionmark.circle")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text("Jellyfin couldn’t identify this \(item.kind == .series ? "show" : "movie")")
                    .font(.headline)
                Text("It’s showing the file name, so there’s no poster, description or cast.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Fix Match…", action: fix)
                    .padding(.top, 2)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// A card at the top of a library listing titles Jellyfin couldn't
/// identify, each a tap away from Fix Match.
struct JellyfinUnmatchedCard: View {
    let library: JellyfinItem
    let actions: JellyfinLibraryActions

    @State private var items: [JellyfinItem] = []
    @State private var isExpanded = false

    var body: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        withAnimation { isExpanded.toggle() }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "questionmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(countLabel)
                                    .font(.headline)
                                Text("They have no poster or details. Pick the right title for each.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        ForEach(items) { item in
                            HStack {
                                Text(item.displayTitle)
                                    .lineLimit(1)
                                Spacer()
                                Button("Fix Match…") { actions.fixingMatch = item }
                            }
                            .font(.callout)
                        }
                    }
                }
                .padding()
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .task(id: actions.reloadRequest) { await load() }
    }

    private var countLabel: String {
        items.count == 1 ? "1 title isn’t matched" : "\(items.count) titles aren’t matched"
    }

    private func load() async {
        guard let client = actions.connection.client, let userID = actions.connection.account?.userID else { return }
        items = (try? await client.unmatchedItems(
            userID: userID, parentID: library.id, collectionType: library.collectionType
        )) ?? []
    }
}
