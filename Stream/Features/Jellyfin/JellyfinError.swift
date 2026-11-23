import Foundation

nonisolated enum JellyfinError: LocalizedError, Equatable {
    case invalidServerAddress
    case notSignedIn
    case invalidCredentials
    case unauthorized
    case invalidResponse
    case noPlayableSource
    case quickConnectDisabled
    case quickConnectExpired
    case server(statusCode: Int)
    /// Shown instead of `unauthorized` for things only an administrator can
    /// do, such as scanning or fixing matches.
    case needsAdministrator

    var errorDescription: String? {
        switch self {
        case .needsAdministrator:
            "Only a Jellyfin administrator can do this. Sign in to Stream as an administrator, "
                + "or ask one to make your user an administrator in Jellyfin's dashboard."
        case .invalidServerAddress:
            "Enter a server address such as http://192.168.1.20:8096."
        case .notSignedIn:
            "Sign in to Jellyfin in Settings."
        case .invalidCredentials:
            "The username or password is incorrect."
        case .unauthorized:
            "Jellyfin signed this device out. Sign in again in Settings."
        case .invalidResponse:
            "The Jellyfin server returned a response Stream could not read."
        case .noPlayableSource:
            "Jellyfin could not find a way to stream this item to Stream."
        case .quickConnectDisabled:
            "Quick Connect is turned off on this server. Turn it on in Jellyfin’s dashboard under General, "
                + "or sign in with your password."
        case .quickConnectExpired:
            "The code expired before it was approved. Try again."
        case let .server(statusCode):
            "The Jellyfin server could not complete the request (\(statusCode))."
        }
    }
}
