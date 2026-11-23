import SwiftUI

struct ProfileSwitcher: View {
    let current: AppProfile
    let onSwitch: (AppProfile) -> Void
    var onSetUpServices: (() -> Void)?
    var onNewWatchlist: (() -> Void)?
    var onImportLetterboxd: (() -> Void)?

    var body: some View {
        Menu {
            ForEach(AppProfile.allCases) { profile in
                Button {
                    onSwitch(profile)
                } label: {
                    Label(profile.displayName, systemImage: profile.systemImage)
                }
                .disabled(profile == current)
            }

            if onSetUpServices != nil || onNewWatchlist != nil || onImportLetterboxd != nil {
                Divider()
            }
            if let onSetUpServices {
                Button("Set Up Services…", systemImage: "square.grid.2x2", action: onSetUpServices)
            }
            if let onNewWatchlist {
                Button("New Watchlist…", systemImage: "text.badge.plus", action: onNewWatchlist)
            }
            if let onImportLetterboxd {
                Button("Import Letterboxd CSV…", systemImage: "square.and.arrow.down", action: onImportLetterboxd)
            }
        } label: {
            Label("\(current.displayName) Profile", systemImage: current.systemImage)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize()
        .help("Switch profile")
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The sidebar scrolls under this, so it needs its own backing.
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
