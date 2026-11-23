import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    var switchProfile: (AppProfile) -> Void = { _ in }
    @Environment(\.openSettings) private var openSettings
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingAddSite = false
    @State private var showingOnboarding = false

    var body: some View {
        NavigationSplitView {
            SidebarView(
                model: model,
                showingAddSite: $showingAddSite,
                switchProfile: switchProfile,
                setUpServices: { showingOnboarding = true }
            )
        } detail: {
            ZStack {
                BrowserView(model: model)
                    .accessibilityHidden(model.isCommandPalettePresented)

                if model.isCommandPalettePresented {
                    Color.black.opacity(0.08)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            model.dismissCommandPalette()
                        }

                    CommandPaletteView(
                        model: model,
                        onAction: perform,
                        onDismiss: model.dismissCommandPalette
                    )
                    .frame(maxWidth: 640, maxHeight: 500)
                    .padding(32)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                JellyfinMiniPlayer(nowPlaying: model.nowPlaying) { item in
                    model.openJellyfinItem(item, play: true)
                }
            }
            .animation(.snappy, value: model.nowPlaying.showsMiniPlayer)
        }
        // ⌘K opens search from anywhere, not only from a service's toolbar.
        .background {
            Button("Search") { model.showCommandPalette() }
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .navigationTitle(windowTitle)
        .navigationSubtitle(model.profile == .main ? "" : "\(model.profile.displayName) Profile")
        .sheet(isPresented: $showingOnboarding) {
            OnboardingView(model: model) {
                showingOnboarding = false
            }
        }
        .task {
            // Services chosen on another device count, so check iCloud first.
            await model.settingsSync?.refresh(timeout: .seconds(4))
            if model.needsOnboarding {
                showingOnboarding = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.settingsSync?.refresh() }
            }
        }
        .sheet(isPresented: $showingAddSite) {
            SiteEditorView(
                model: model,
                mode: .add
            )
        }
    }

    /// The service you're on, or the screen's name.
    private var windowTitle: String {
        if model.selection == .home { return "Home" }
        return model.selectedSite?.name ?? "Stream"
    }

    private func perform(_ action: CommandPaletteAction) {
        switch action {
        case let .openSite(siteID):
            model.select(.site(siteID))
        case let .continueWatching(itemID):
            model.select(.continueWatching(itemID))
        case .addSite:
            model.dismissCommandPalette()
            showingAddSite = true
        case .openSettings:
            model.dismissCommandPalette()
            openSettings()
        }
    }
}
