import SwiftUI
import WebKit

struct BrowserView: View {
    @Bindable var model: AppModel
    @State private var session: BrowserSession
    /// Service pages left with a video started, paused and kept so coming
    /// back picks up where you were. The newest is last.
    @State private var parkedSessions: [BrowserSession] = []
    @State private var isVideoInformationPresented = false
    @State private var showsLoadingIndicator = false

    init(model: AppModel) {
        self.model = model
        _session = State(initialValue: BrowserSession(profile: model.profile))
    }

    var body: some View {
        browserContent
            .task(id: model.navigationRequest?.id) {
                await openRequest(model.navigationRequest?.url)
            }
            .onChange(of: session.router.request?.id, initial: true) {
                session.startQueuedNavigation()
            }
            .onDisappear {
                session.cancelNavigation()
            }
            .task(id: pageInteractionID) {
                await session.setPageInteractionBlocked(
                    model.isCommandPalettePresented || showsNativeContent
                )
            }
            .onChange(of: session.page.url) { _, url in
                session.videoDiagnostics.clear()
                model.activateSite(matching: url)
                model.rememberPage(url, title: session.page.title)
            }
            .onChange(of: session.page.title) { _, title in
                model.rememberPage(session.page.url, title: title)
            }
            .focusedSceneValue(\.showVideoInformation) {
                isVideoInformationPresented = true
            }
            .sheet(isPresented: $isVideoInformationPresented) {
                VideoInformationView(diagnostics: session.videoDiagnostics)
            }
            .task(id: session.page.isLoading) {
                await updateLoadingIndicator()
            }
            .toolbar {
                if !model.isCommandPalettePresented, !showsNativeContent {
                    BrowserToolbar(
                        model: model,
                        session: session,
                        showsLoadingIndicator: showsLoadingIndicator
                    )
                }
            }
            .alert(
                "Navigation Blocked",
                isPresented: blockedNavigationBinding
            ) {
                Button("OK", action: session.router.clearBlockedNavigationMessage)
            } message: {
                Text(session.router.blockedNavigationMessage ?? "")
            }
    }
}

private extension BrowserView {
    @ViewBuilder
    var browserContent: some View {
        if model.selection == .home {
            HomeView(model: model)
        } else if case let .watchlist(listID) = model.selection {
            WatchlistPageView(model: model, listID: listID)
        } else if let destination = model.selectedJellyfinDestination {
            JellyfinBrowseView(model: model, destination: destination)
        } else if model.navigationRequest != nil {
            BrowserPaneView(page: session.page)
        } else {
            ContentUnavailableView(
                "No Site Selected",
                systemImage: "globe",
                description: Text("Select a site or a Continue Watching item.")
            )
        }
    }

    var showsNativeContent: Bool {
        model.showsNativeContent
    }

    var pageInteractionID: PageInteractionID {
        PageInteractionID(
            isBlocked: model.isCommandPalettePresented || showsNativeContent,
            url: session.page.url
        )
    }

    var blockedNavigationBinding: Binding<Bool> {
        Binding(
            get: { session.router.blockedNavigationMessage != nil },
            set: { presented in
                if !presented {
                    session.router.clearBlockedNavigationMessage()
                }
            }
        )
    }

    /// How many paused pages to keep; older ones are let go.
    static let parkedLimit = 3

    /// Opens a sidebar choice. Leaving a service with a video started pauses
    /// it and keeps the page; returning to that service brings it back.
    func openRequest(_ url: URL?) async {
        let leavingSite = url.map { !sameSite($0, session.page.url) } ?? model.showsNativeContent
        if leavingSite, session.page.url != nil, await session.hasStartedVideo() {
            await session.pauseVideos()
            park(session)
            session = BrowserSession(profile: model.profile)
        }

        if let url, let index = parkedSessions.lastIndex(where: { sameSite(url, $0.page.url) }) {
            // Back to a service you left mid-video: the same page, paused.
            session = parkedSessions.remove(at: index)
            return
        }

        guard let url, !Task.isCancelled else { return }
        session.router.openDestination(url)
    }

    private func park(_ leaving: BrowserSession) {
        parkedSessions.removeAll { $0 === leaving || sameSite($0.page.url, leaving.page.url) }
        parkedSessions.append(leaving)
        while parkedSessions.count > Self.parkedLimit {
            let oldest = parkedSessions.removeFirst()
            Task { await oldest.stopPlayback() }
        }
    }

    /// Same site, allowing subdomains such as `www.` and `perks.`.
    func sameSite(_ first: URL?, _ second: URL?) -> Bool {
        guard let first = model.normalizedHost(for: first), let second = model.normalizedHost(for: second) else {
            return false
        }
        return first == second || first.hasSuffix("." + second) || second.hasSuffix("." + first)
    }

    func updateLoadingIndicator() async {
        guard session.page.isLoading else {
            showsLoadingIndicator = false
            return
        }

        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled, session.page.isLoading else { return }
        showsLoadingIndicator = true
    }
}

private struct PageInteractionID: Hashable {
    let isBlocked: Bool
    let url: URL?
}
