import OSLog
import WebKit

/// Lets a service's video keep playing in a picture-in-picture window while
/// the browser moves on to another page.
extension BrowserSession {
    struct PictureInPictureState: Equatable {
        /// `"picture-in-picture"`, `"inline"` or `"fullscreen"`.
        let mode: String
        let isPaused: Bool

        var isInPictureInPicture: Bool {
            mode == "picture-in-picture"
        }
    }

    /// Whether the page has a video under way, playing or paused partway.
    func hasStartedVideo() async -> Bool {
        let result = try? await page.callJavaScript(
            Self.findVideoScript + """
            return streamVideos(document).some(video =>
                !video.ended && video.currentTime > 1 && video.readyState > 0
            );
            """,
            contentWorld: .defaultClient
        )
        return result as? Bool ?? false
    }

    /// Pauses every video on the page, keeping its place.
    func pauseVideos() async {
        _ = try? await page.callJavaScript(
            Self.findVideoScript + "streamVideos(document).forEach(video => video.pause());",
            contentWorld: .defaultClient
        )
    }

    /// Whether the page is playing a video right now.
    func hasPlayingVideo() async -> Bool {
        let result = try? await page.callJavaScript(
            Self.findVideoScript + "return streamPlayingVideo() !== null;",
            contentWorld: .defaultClient
        )
        return result as? Bool ?? false
    }

    /// Moves the playing video into a picture-in-picture window. Returns
    /// false when there's nothing playing or the site doesn't allow it.
    func enterPictureInPicture() async -> Bool {
        let result = try? await page.callJavaScript(
            Self.findVideoScript + Self.enterScript,
            contentWorld: .defaultClient
        )
        let entered = result as? Bool ?? false
        BrowserNavigationLog.logger.notice("Picture in picture entered: \(entered, privacy: .public)")
        return entered
    }

    /// Where the picture-in-picture video is, or nil once it's gone.
    func pictureInPictureState() async -> PictureInPictureState? {
        guard let result = try? await page.callJavaScript(Self.stateScript, contentWorld: .defaultClient),
              let values = result as? [String: Any],
              let mode = values["mode"] as? String
        else { return nil }
        return PictureInPictureState(mode: mode, isPaused: values["paused"] as? Bool ?? true)
    }

    /// Brings the video back into the page.
    func exitPictureInPicture() async {
        _ = try? await page.callJavaScript(Self.exitScript, contentWorld: .defaultClient)
    }

    /// Stops a page that's no longer wanted.
    func stopPlayback() async {
        _ = try? await page.callJavaScript(
            "document.querySelectorAll('video').forEach(v => v.pause());",
            contentWorld: .defaultClient
        )
        page.stopLoading()
    }
}

private extension BrowserSession {
    /// Finds videos in the page, including inside open shadow roots, which
    /// some players use.
    static let findVideoScript = """
    function streamVideos(root) {
        let videos = Array.from(root.querySelectorAll("video"));
        for (const element of root.querySelectorAll("*")) {
            if (element.shadowRoot) {
                videos = videos.concat(streamVideos(element.shadowRoot));
            }
        }
        return videos;
    }
    function streamPlayingVideo() {
        return streamVideos(document).find(video =>
            !video.paused && !video.ended && video.readyState > 2
        ) ?? null;
    }

    """

    static let enterScript = """
    const video = streamPlayingVideo();
    if (!video) { return false; }
    globalThis.streamPictureInPictureVideo = video;
    video.disablePictureInPicture = false;
    video.removeAttribute("disablepictureinpicture");
    try {
        if (video.webkitSupportsPresentationMode
            && video.webkitSupportsPresentationMode("picture-in-picture")) {
            video.webkitSetPresentationMode("picture-in-picture");
        } else if (video.requestPictureInPicture) {
            await video.requestPictureInPicture();
        } else {
            return false;
        }
    } catch (error) {
        return false;
    }
    // The change takes a moment to show up.
    for (let attempt = 0; attempt < 20; attempt += 1) {
        if (video.webkitPresentationMode === "picture-in-picture"
            || document.pictureInPictureElement === video) {
            return true;
        }
        await new Promise(resolve => setTimeout(resolve, 100));
    }
    return false;
    """

    static let stateScript = """
    const video = globalThis.streamPictureInPictureVideo;
    if (!video || !video.isConnected) { return null; }
    const mode = video.webkitPresentationMode
        ?? (document.pictureInPictureElement === video ? "picture-in-picture" : "inline");
    return { mode: mode, paused: video.paused };
    """

    static let exitScript = """
    const video = globalThis.streamPictureInPictureVideo;
    if (!video) { return; }
    if (video.webkitSetPresentationMode && video.webkitPresentationMode === "picture-in-picture") {
        video.webkitSetPresentationMode("inline");
    } else if (document.pictureInPictureElement) {
        await document.exitPictureInPicture();
    }
    """
}
