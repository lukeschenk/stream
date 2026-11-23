import AVKit
import Observation
import SwiftUI

/// The Jellyfin title playing in this window. Playback belongs here rather
/// than to the player page, so leaving the page while it plays carries on in
/// a small player in the corner instead of stopping.
@MainActor
@Observable
final class JellyfinNowPlaying {
    private(set) var item: JellyfinItem?
    private(set) var playback: JellyfinPlayback?
    private(set) var errorMessage: String?
    /// Whether the full player page is on screen.
    var isShowingPlayer = false

    @ObservationIgnored private var runTask: Task<Void, Never>?

    /// Shown in the corner while playing with the player page closed.
    var showsMiniPlayer: Bool {
        playback != nil && !isShowingPlayer
    }

    /// Starts the item, or carries on with it if it's already playing,
    /// unless asked to start over.
    func play(_ item: JellyfinItem, fromBeginning: Bool, connection: JellyfinConnection) async {
        if self.item?.id == item.id, playback != nil || runTask != nil, !fromBeginning {
            return
        }
        stop()
        self.item = item
        errorMessage = nil

        guard let client = connection.client, let userID = connection.account?.userID else {
            errorMessage = JellyfinError.notSignedIn.localizedDescription
            return
        }
        let playback = JellyfinPlayback(
            client: client,
            item: item,
            userID: userID,
            startFromBeginning: fromBeginning
        )
        runTask = Task { [weak self] in
            do {
                try await playback.prepare()
            } catch is CancellationError {
                return
            } catch {
                connection.handle(error)
                self?.errorMessage = error.localizedDescription
                return
            }
            guard !Task.isCancelled else { return }
            self?.playback = playback
            // Runs until stop() cancels it, then reports where it stopped.
            await playback.run()
        }
    }

    /// Stops playback and tells Jellyfin where it got to.
    func stop() {
        runTask?.cancel()
        runTask = nil
        playback = nil
        item = nil
    }

    /// When the player page closes: keep going small if it's playing,
    /// otherwise stop.
    func playerPageClosed() {
        isShowingPlayer = false
        if playback?.player.rate == 0 || playback == nil {
            stop()
        }
    }
}

/// The small player in the corner of the window.
struct JellyfinMiniPlayer: View {
    let nowPlaying: JellyfinNowPlaying
    let expand: (JellyfinItem) -> Void

    @State private var isHovering = false

    var body: some View {
        if nowPlaying.showsMiniPlayer, let playback = nowPlaying.playback, let item = nowPlaying.item {
            JellyfinMiniVideoView(player: playback.player)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(width: 340)
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .topLeading) {
                    if isHovering {
                        HStack(spacing: 6) {
                            miniButton("Close", systemImage: "xmark") { nowPlaying.stop() }
                            miniButton("Back to Player", systemImage: "arrow.up.left.and.arrow.down.right") {
                                expand(item)
                            }
                        }
                        .padding(8)
                    }
                }
                .shadow(radius: 12, y: 4)
                .onHover { isHovering = $0 }
                .padding(20)
                .help(item.seriesName.map { "\($0) · \(item.displayTitle)" } ?? item.displayTitle)
                .transition(.scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity))
        }
    }

    private func miniButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.bold))
                .frame(width: 26, height: 26)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }
}

/// A plain player view, without the full player's keyboard shortcuts.
private struct JellyfinMiniVideoView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .minimal
        view.allowsPictureInPicturePlayback = true
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context _: Context) {
        if view.player !== player {
            view.player = player
        }
    }
}
