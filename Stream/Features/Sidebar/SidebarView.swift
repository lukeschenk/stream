import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Bindable var model: AppModel
    @Binding var showingAddSite: Bool
    var switchProfile: (AppProfile) -> Void = { _ in }
    var setUpServices: () -> Void = {}

    @State private var editingSite: SavedSite?
    @State private var renamingItem: ContinueWatchingItem?
    @State private var pendingDeletion: SidebarDeletion?
    @State private var showingWatchlistImporter = false
    @State private var editingWatchlistItem: WatchlistItem?
    @State private var identificationTarget: MediaIdentificationTarget?
    @State private var importURL: URL?
    @State private var importMessage: String?
    @State private var sitesExpanded = true
    @State private var jellyfinExpanded = true
    @State private var serverMessage: String?
    @State private var isNamingNewWatchlist = false
    @AppStorage(SettingsView.tabKey) private var settingsTab = "general"
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        List(selection: selectionBinding) {
            searchButton
            Label("Home", systemImage: "house")
                .tag(SidebarSelection.home)
            watchlistSection
            sitesSection
            jellyfinSection
        }
        .listStyle(.sidebar)
        .frame(minWidth: 240)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ProfileSwitcher(
                current: model.profile,
                onSwitch: switchProfile,
                onSetUpServices: setUpServices,
                onNewWatchlist: { isNamingNewWatchlist = true },
                onImportLetterboxd: { showingWatchlistImporter = true }
            )
        }
        .task(id: model.jellyfin.account) {
            await model.jellyfin.refreshLibraries()
            // A server on this Mac that isn't running gets started.
            if model.jellyfin.librariesError != nil {
                await model.startJellyfinIfNeeded()
            }
            // Then look for anything added since last time.
            await model.refreshJellyfin()
        }
        .sheet(item: $editingSite) { site in
            SiteEditorView(
                model: model,
                mode: .edit(site)
            )
        }
        .sheet(item: $renamingItem) { item in
            RenameContinueWatchingView(item: item) { title in
                model.continueWatchingStore.rename(id: item.id, to: title)
                model.mediaIdentification.identifyInBackground(.continueWatching(item.id))
            }
        }
        .sheet(item: $editingWatchlistItem) { item in
            WatchlistItemEditorView(item: item) { title, year, url in
                model.updateWatchlistItem(
                    item,
                    title: title,
                    year: year,
                    url: url
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { importURL != nil },
            set: {
                if !$0 {
                    importURL = nil
                }
            }
        )) {
            if let importURL {
                LetterboxdImportView(
                    url: importURL,
                    existingItems: model.watchlistStore.items,
                    client: model.tmdbClient,
                    commit: completeImport,
                    report: { importMessage = $0 }
                )
            }
        }
        .sheet(item: $identificationTarget) { target in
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
        .fileImporter(
            isPresented: $showingWatchlistImporter,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false,
            onCompletion: importWatchlist
        )
        .alert(
            pendingDeletion?.title ?? "",
            isPresented: isPresenting($pendingDeletion),
            presenting: pendingDeletion
        ) { deletion in
            Button(deletion.actionTitle, role: .destructive) {
                delete(deletion)
            }

            Button("Cancel", role: .cancel) {}
        } message: { deletion in
            Text(deletion.message)
        }
        .alert(
            "Letterboxd Import",
            isPresented: isPresenting($importMessage),
            presenting: importMessage
        ) { _ in
            Button("OK") {
                importMessage = nil
            }
        } message: { message in
            Text(message)
        }
        .alert(
            "Jellyfin",
            isPresented: isPresenting($serverMessage),
            presenting: serverMessage
        ) { _ in
            Button("OK") { serverMessage = nil }
        } message: { message in
            Text(message)
        }
    }

    private var searchButton: some View {
        Button {
            model.showCommandPalette()
        } label: {
            Label("Search", systemImage: "magnifyingglass")
        }
        .buttonStyle(.plain)
    }

    private var sitesSection: some View {
        Section("Services", isExpanded: $sitesExpanded) {
            ForEach(model.siteStore.sites) { site in
                SiteRow(site: site)
                    .tag(SidebarSelection.site(site.id))
                    .contextMenu {
                        Button("Go to Home Page") { model.openHomePage(of: site) }
                        Divider()
                        Button("Edit") { editingSite = site }
                        Divider()
                        Button("Delete", role: .destructive) {
                            pendingDeletion = .site(site)
                        }
                    }
            }
        }
    }

    private var watchlistSection: some View {
        SidebarWatchlistSections(model: model, isImporting: importURL != nil, isNamingNewList: $isNamingNewWatchlist)
    }

    private var selectionBinding: Binding<SidebarSelection?> {
        Binding(
            get: { model.selection },
            set: model.select
        )
    }

    private func site(for item: ContinueWatchingItem) -> SavedSite? {
        model.siteStore.sites.first { $0.id == item.siteID }
    }

    private func importWatchlist(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }

            importURL = url

        case let .failure(error):
            if (error as? CocoaError)?.code != .userCancelled {
                importMessage = error.localizedDescription
            }
        }
    }

    private func completeImport(_ items: [WatchlistItem]) {
        model.watchlistStore.mergeImportedItems(items)
        model.letterboxdImportSucceeded()
        importMessage = model.watchlistStore.persistenceError
            ?? "Imported \(items.count) films. \(items.filter { $0.tmdbID != nil }.count) matched to TMDB."
    }

    private func delete(_ deletion: SidebarDeletion) {
        switch deletion {
        case let .site(site):
            model.deleteSite(site)
        case let .continueWatching(item):
            model.removeContinueWatchingItem(item)
        case let .watchlistItem(item):
            model.removeWatchlistItem(item)
        }
    }

    private func isPresenting(_ item: Binding<(some Any)?>) -> Binding<Bool> {
        Binding(
            get: { item.wrappedValue != nil },
            set: { isPresented in
                if !isPresented {
                    item.wrappedValue = nil
                }
            }
        )
    }
}

private extension SidebarView {
    @ViewBuilder
    var jellyfinServerMenu: some View {
        Button("Reload") {
            Task { await model.jellyfin.refreshLibraries() }
        }
        Button("Scan Server for New Files") {
            Task { serverMessage = await model.jellyfin.scanServer() }
        }
        if JellyfinLauncher.canStart(model.jellyfin.account) {
            Divider()
            Button("Start Jellyfin") {
                Task { await model.startJellyfinIfNeeded() }
            }
            .disabled(model.isStartingJellyfin)
        }
    }

    @ViewBuilder
    var jellyfinSection: some View {
        if let account = model.jellyfin.account {
            Section(account.serverName ?? "Jellyfin", isExpanded: $jellyfinExpanded) {
                Label("Continue Watching", systemImage: "play.circle")
                    .tag(SidebarSelection.jellyfin(.watching))
                    .contextMenu { jellyfinServerMenu }

                ForEach(model.jellyfin.libraries) { library in
                    Label(library.displayTitle, systemImage: library.librarySystemImage)
                        .tag(SidebarSelection.jellyfin(.library(id: library.id)))
                        .contextMenu { jellyfinServerMenu }
                }

                if model.isStartingJellyfin {
                    Label("Starting Jellyfin…", systemImage: "hourglass")
                        .foregroundStyle(.secondary)
                } else if let error = model.jellyfin.librariesError, JellyfinLauncher.canStart(model.jellyfin.account) {
                    Button {
                        Task { await model.startJellyfinIfNeeded() }
                    } label: {
                        Label("Jellyfin isn’t running. Start It", systemImage: "play.circle.fill")
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .buttonStyle(.plain)
                    .help(error)
                } else if let error = model.jellyfin.librariesError {
                    Button {
                        Task { await model.jellyfin.refreshLibraries() }
                    } label: {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .buttonStyle(.plain)
                    .help("Try again")
                }
            }
        } else {
            Section("Jellyfin") {
                Button {
                    settingsTab = "jellyfin"
                    openSettings()
                } label: {
                    Label("Connect Jellyfin…", systemImage: "server.rack")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
