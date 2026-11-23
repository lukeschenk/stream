import AVKit
import SwiftUI

struct JellyfinPlayerView: View {
    let connection: JellyfinConnection
    let nowPlaying: JellyfinNowPlaying
    let item: JellyfinItem
    var startFromBeginning = false

    /// The playback for this item, once it's ready.
    private var playback: JellyfinPlayback? {
        nowPlaying.item?.id == item.id ? nowPlaying.playback : nil
    }

    private var errorMessage: String? {
        nowPlaying.item?.id == item.id ? nowPlaying.errorMessage : nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let playback {
                JellyfinVideoPlayer(player: playback.player)
            } else if let errorMessage {
                ContentUnavailableView(
                    "Can’t Play \(item.displayTitle)",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage)
                )
                .foregroundStyle(.white)
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
        .navigationTitle(item.displayTitle)
        .navigationSubtitle(item.subtitle ?? "")
        .toolbar {
            if let playback, !playback.subtitles.isEmpty {
                ToolbarItem {
                    JellyfinSubtitleMenu(playback: playback)
                }
            }
        }
        .onAppear { nowPlaying.isShowingPlayer = true }
        // Leaving while it plays carries on in the corner; leaving while
        // paused stops and tells Jellyfin where to resume next time.
        .onDisappear { nowPlaying.playerPageClosed() }
        .task {
            await nowPlaying.play(item, fromBeginning: startFromBeginning, connection: connection)
        }
    }
}

struct JellyfinVideoPlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = JellyfinPlayerNSView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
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

/// The player with Stream's keys: ← and → skip 10 seconds (30 with Shift),
/// Space plays and pauses, and F toggles full screen. They work wherever
/// focus is in the window, except while typing.
final class JellyfinPlayerNSView: AVPlayerView {
    private var keyMonitor: Any?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startMonitoringKeys()
            window?.makeFirstResponder(self)
        } else {
            stopMonitoringKeys()
        }
    }

    private func startMonitoringKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, handle(event) else { return event }
            return nil
        }
    }

    private func stopMonitoringKeys() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let player,
              window?.isVisible == true,
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
              !(event.window?.firstResponder is NSText)
        else { return false }

        let step: Double = event.modifierFlags.contains(.shift) ? 30 : 10

        switch event.keyCode {
        case Key.leftArrow:
            skip(player, by: -step)
        case Key.rightArrow:
            skip(player, by: step)
        case Key.space:
            if player.rate == 0 { player.play() } else { player.pause() }
        case Key.fKey:
            window?.toggleFullScreen(nil)
        default:
            return false
        }
        return true
    }

    private func skip(_ player: AVPlayer, by seconds: Double) {
        let current = player.currentTime().seconds
        guard current.isFinite else { return }
        var target = max(0, current + seconds)
        if let duration = player.currentItem?.duration.seconds, duration.isFinite {
            target = min(target, max(0, duration - 1))
        }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    private enum Key {
        static let leftArrow: UInt16 = 123
        static let rightArrow: UInt16 = 124
        static let space: UInt16 = 49
        static let fKey: UInt16 = 3
    }

    // The monitor is removed in viewDidMoveToWindow when the view leaves its
    // window, which happens before it's released.
}
