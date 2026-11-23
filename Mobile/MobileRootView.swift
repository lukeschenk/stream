import AVKit
import SwiftUI

struct MobileRootView: View {
    let profiles: MobileProfileController

    @State private var playing: MobilePlayRequest?
    @State private var showsSettings = false
    @Environment(\.scenePhase) private var scenePhase

    private var model: MobileModel {
        profiles.model
    }

    var body: some View {
        TabView {
            Tab("Home", systemImage: "play.house") {
                NavigationStack {
                    MobileHomeView(model: model)
                        .mobileDestinations(model: model)
                    #if os(iOS)
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) {
                                Button {
                                    showsSettings = true
                                } label: {
                                    Label("Settings", systemImage: "gearshape")
                                }
                            }
                        }
                    #endif
                }
            }

            if model.jellyfin.isSignedIn {
                Tab("Library", systemImage: "film.stack") {
                    NavigationStack {
                        MobileLibrariesView(model: model)
                            .mobileDestinations(model: model)
                    }
                }
            }

            Tab("Watchlist", systemImage: "bookmark") {
                NavigationStack {
                    MobileWatchlistsView(model: model)
                        .mobileDestinations(model: model)
                }
            }

            #if os(tvOS)
                // A remote can't easily reach a corner button, so Apple TV
                // keeps Settings as a tab.
                Tab("Settings", systemImage: "gearshape") {
                    NavigationStack {
                        MobileSettingsView(profiles: profiles)
                    }
                }
            #endif

            Tab(role: .search) {
                NavigationStack {
                    MobileSearchView(model: model)
                        .mobileDestinations(model: model)
                }
            }
        }
        // A fresh view tree per profile.
        .id(profiles.current)
        .environment(\.playJellyfinItem) { item in
            playing = MobilePlayRequest(item: item, fromStart: false)
        }
        .fullScreenCover(item: $playing) { request in
            MobilePlayerView(connection: model.jellyfin, item: request.item, startFromBeginning: request.fromStart)
        }
        .jellyfinActionAlerts(model.libraryActions)
        #if os(iOS)
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                MobileSettingsView(profiles: profiles)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsSettings = false }
                        }
                    }
            }
        }
        #endif
        .onAppear(perform: connectActions)
        .onChange(of: profiles.current) { connectActions() }
        // Refresh lists after watching, since progress changed.
        .onChange(of: playing == nil) { _, closed in
            if closed { model.libraryActions.reload() }
        }
        // Pick up services and the Jellyfin server set on other devices.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.refreshLibrary() }
                Task { await model.settingsSync?.refresh() }
                Task {
                    await StreamNotifier.shared.checkFollowedShows(in: model.watchlist, schedules: model.schedules)
                }
                #if os(iOS)
                    Task {
                        if let client = model.jellyfin.client, let userID = model.jellyfin.account?.userID {
                            await MobileDownloads.shared.syncOfflineProgress(client: client, userID: userID)
                        }
                    }
                #endif
                Task { await model.trakt.syncHistory(into: model.watchlist) }
            }
        }
    }
}

private extension MobileRootView {
    func connectActions() {
        model.libraryActions.play = { item, fromStart in
            playing = MobilePlayRequest(item: item, fromStart: fromStart)
        }
    }
}

struct MobilePlayRequest: Identifiable {
    let item: JellyfinItem
    let fromStart: Bool

    var id: String { item.id }
}

struct MobilePlayerView: View {
    let connection: JellyfinConnection
    let item: JellyfinItem
    var startFromBeginning = false

    @Environment(\.dismiss) private var dismiss
    @State private var playback: JellyfinPlayback?
    @State private var errorMessage: String?
    /// Close and subtitles show with the player's own controls: on a tap,
    /// hiding again after a few seconds.
    @State private var showsOverlay = true
    @State private var overlayTap = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let playback {
                PlayerViewController(playback: playback) {
                    showsOverlay.toggle()
                    overlayTap += 1
                }
                .ignoresSafeArea()
            } else if let errorMessage {
                VStack(spacing: 20) {
                    ContentUnavailableView(
                        "Can’t Play \(item.displayTitle)",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage)
                    )
                    Button("Close") { dismiss() }
                }
                .foregroundStyle(.white)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        #if os(iOS)
        // The player keeps its own buttons in the top corners, so these sit
        // in the middle, where nothing else is.
        .overlay(alignment: .top) {
            if showsOverlay || playback == nil {
                HStack(spacing: 4) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Close")

                    if let playback, !playback.subtitles.isEmpty {
                        JellyfinSubtitleMenu(playback: playback)
                            .labelStyle(.iconOnly)
                            .frame(width: 36, height: 36)
                    }
                }
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showsOverlay)
        .task(id: overlayTap) {
            guard showsOverlay else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { showsOverlay = false }
        }
        #endif
        // Cancelled when the player closes, which stops playback and tells
        // Jellyfin where to resume next time.
        .task { await run() }
    }

    private func run() async {
        guard let client = connection.client,
              let userID = connection.account?.userID
        else {
            errorMessage = JellyfinError.notSignedIn.localizedDescription
            return
        }

        #if os(iOS)
            let localURL = MobileDownloads.shared.localURL(for: item)
        #else
            let localURL: URL? = nil
        #endif
        let playback = JellyfinPlayback(
            client: client,
            item: item,
            userID: userID,
            startFromBeginning: startFromBeginning,
            localURL: localURL
        )
        #if os(iOS)
            if localURL != nil {
                let id = item.id
                playback.offlineStartPosition = MobileDownloads.shared.startPosition(for: item)
                playback.onOfflineProgress = { seconds, duration, reached in
                    Task { @MainActor in
                        MobileDownloads.shared.saveProgress(
                            for: id, seconds: seconds, duration: duration, reachedServer: reached
                        )
                    }
                }
            }
        #endif

        do {
            try await playback.prepare()
        } catch is CancellationError {
            return
        } catch {
            connection.handle(error)
            errorMessage = error.localizedDescription
            return
        }

        self.playback = playback
        await playback.run()
    }
}

private struct PlayerViewController: UIViewControllerRepresentable {
    let playback: JellyfinPlayback
    /// Called on taps that show or hide the player's controls.
    var onTap: () -> Void = {}

    private var player: AVPlayer {
        playback.player
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        #if os(iOS)
            controller.allowsPictureInPicturePlayback = true
            controller.canStartPictureInPictureAutomaticallyFromInline = true
            // Watch taps without taking them from the player.
            let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
            tap.cancelsTouchesInView = false
            tap.delegate = context.coordinator
            controller.view.addGestureRecognizer(tap)
        #endif
        return controller
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: () -> Void

        init(onTap: @escaping () -> Void) {
            self.onTap = onTap
        }

        @objc func tapped() {
            onTap()
        }

        func gestureRecognizer(
            _: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.onTap = onTap
        if controller.player !== player {
            controller.player = player
        }
        #if os(tvOS)
            controller.transportBarCustomMenuItems = subtitleMenu.map { [$0] } ?? []
        #endif
    }

    #if os(tvOS)
        /// Jellyfin's subtitles, chosen from the player's transport bar.
        private var subtitleMenu: UIMenu? {
            guard !playback.subtitles.isEmpty else { return nil }
            let playback = playback
            let choices = [(index: Int?.none, title: "Off")]
                + playback.subtitles.map { (index: Int?.some($0.index), title: $0.title) }
            let actions = choices.map { choice in
                UIAction(title: choice.title, state: playback.selectedSubtitle == choice.index ? .on : .off) { _ in
                    Task { await playback.selectSubtitle(choice.index) }
                }
            }
            return UIMenu(
                title: "Subtitles",
                image: UIImage(systemName: "captions.bubble"),
                options: .singleSelection,
                children: actions
            )
        }
    #endif
}
