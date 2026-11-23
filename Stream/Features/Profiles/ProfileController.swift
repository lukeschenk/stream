import Foundation
import Observation

/// Owns the active profile and the `AppModel` built for it. Switching profiles
/// builds a fresh model so every store reads that profile's data.
@MainActor
@Observable
final class ProfileController {
    private(set) var current: AppProfile
    private(set) var model: AppModel

    @ObservationIgnored
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let profile = userDefaults
            .string(forKey: AppProfile.activeProfileKey)
            .flatMap(AppProfile.init(rawValue:)) ?? .main
        current = profile
        model = AppModel(profile: profile)
    }

    func switchTo(_ profile: AppProfile) {
        guard profile != current else { return }

        current = profile
        #if os(macOS)
            model.nowPlaying.stop()
        #endif
        model = AppModel(profile: profile)
        userDefaults.set(profile.rawValue, forKey: AppProfile.activeProfileKey)
    }
}
