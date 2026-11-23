import SwiftUI

/// Opening a title straight in one of your streaming services' apps.
extension MobileModel {
    /// Your services that stream a title, from availability already looked
    /// up; nil until it has been.
    func streamingServices(for media: TMDBMediaResult) -> [StreamingService]? {
        myServices(streaming: media).map { sites in
            var seen = Set<String>()
            return sites
                .compactMap { StreamingServiceCatalog.service(forProviderName: $0.tmdbProvider?.name ?? $0.name) }
                .filter { seen.insert($0.name).inserted }
        }
    }

    /// Links to try for a title on a service: the title itself when known,
    /// then the app's search.
    func launchLinks(for media: TMDBMediaResult, on service: StreamingService) -> [URL] {
        ServiceLauncher.candidates(
            for: service,
            title: media.title,
            links: titleLinks.links(for: media, region: search.selectedRegion),
            platform: .current
        )
    }

    /// Looks up the title's link if needed, then opens it in the service.
    func openTitle(
        _ media: TMDBMediaResult,
        on service: StreamingService,
        with openURL: OpenURLAction,
        failed: @escaping () -> Void = {}
    ) async {
        await titleLinks.load(for: media, region: search.selectedRegion)
        openURL.openFirst(launchLinks(for: media, on: service), failed: failed)
    }
}

extension OpenURLAction {
    /// Tries each link in turn; an app that doesn't claim a link refuses it.
    func openFirst(_ urls: [URL], failed: @escaping () -> Void = {}) {
        guard let url = urls.first else {
            failed()
            return
        }
        self(url) { accepted in
            if !accepted {
                openFirst(Array(urls.dropFirst()), failed: failed)
            }
        }
    }
}
