import AppKit
import OSLog

/// Starts the Jellyfin server on this Mac when Stream needs it and it isn't
/// running.
@MainActor
enum JellyfinLauncher {
    static let bundleIdentifier = "Jellyfin.Server"

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Stream", category: "Jellyfin")

    /// Jellyfin's Mac app, if it's installed.
    static var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// Whether the account's server is this Mac, so Stream can start it.
    static func canStart(_ account: JellyfinAccount?) -> Bool {
        guard let account, appURL != nil else { return false }
        return isThisMac(account.serverURL)
    }

    static func isThisMac(_ url: URL) -> Bool {
        if JellyfinClient.isLoopback(url) { return true }
        guard let host = url.host()?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else {
            return false
        }
        let name = ProcessInfo.processInfo.hostName.lowercased()
        return localAddresses().contains(host) || host == name
            || host == name + ".local" || name == host + ".local"
    }

    /// This Mac's own network addresses.
    private static func localAddresses() -> Set<String> {
        var addresses = Set<String>()
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return addresses }
        defer { freeifaddrs(list) }

        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = pointer.pointee.ifa_addr else { continue }
            let family = address.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let size = family == UInt8(AF_INET) ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size
            let length = socklen_t(size)
            if getnameinfo(address, length, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                let text = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                addresses.insert(text.split(separator: "%").first.map(String.init)?.lowercased() ?? text)
            }
        }
        return addresses
    }

    /// Whether the server answers.
    static func isReachable(_ connection: JellyfinConnection) async -> Bool {
        guard let account = connection.account else { return false }
        let client = JellyfinClient(serverURL: account.serverURL, deviceID: "reachability")
        return (try? await client.publicSystemInfo()) != nil
    }

    /// Starts Jellyfin in the background and waits up to a minute for it to
    /// answer. Returns whether it did.
    @discardableResult
    static func start(for connection: JellyfinConnection) async -> Bool {
        guard canStart(connection.account), let appURL else { return false }
        if await isReachable(connection) { return true }

        if !isRunning {
            logger.notice("Starting Jellyfin")
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            _ = try? await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        }

        for _ in 0 ..< 60 {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return false }
            if await isReachable(connection) {
                logger.notice("Jellyfin is up")
                return true
            }
        }
        logger.error("Jellyfin didn't answer after starting")
        return false
    }
}
