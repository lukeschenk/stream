import SwiftUI

/// Adds a title to a watchlist: a plain button while there's one list, or a
/// menu of lists, each ticked when the title is on it.
struct WatchlistPicker<Label: View>: View {
    let lists: [WatchlistList]
    /// The lists the title is on.
    let selected: Set<UUID>
    let toggle: (UUID) -> Void
    @ViewBuilder let label: (_ isOnAny: Bool) -> Label

    var body: some View {
        if lists.count <= 1 {
            Button {
                toggle(WatchlistList.mainID)
            } label: {
                label(!selected.isEmpty)
            }
        } else {
            Menu {
                ForEach(lists) { list in
                    Toggle(list.name, isOn: Binding(
                        get: { selected.contains(list.id) },
                        set: { _ in toggle(list.id) }
                    ))
                }
            } label: {
                label(!selected.isEmpty)
            }
        }
    }
}

/// The watchlist entries for context menus: one line per list, so every
/// list is a single click away.
struct WatchlistMenu: View {
    let lists: [WatchlistList]
    let selected: Set<UUID>
    let toggle: (UUID) -> Void

    var body: some View {
        if lists.count <= 1 {
            let isOn = selected.contains(WatchlistList.mainID)
            Button(
                isOn ? "Remove from Watchlist" : "Add to Watchlist",
                systemImage: isOn ? "bookmark.slash" : "bookmark"
            ) {
                toggle(WatchlistList.mainID)
            }
        } else {
            ForEach(lists) { list in
                let isOn = selected.contains(list.id)
                Button(
                    isOn ? "Remove from \(list.name)" : "Add to \(list.name)",
                    systemImage: isOn ? "bookmark.slash" : "bookmark"
                ) {
                    toggle(list.id)
                }
            }
        }
    }
}

// MARK: - Filter

/// All, movies or shows, for a watchlist's page.
enum WatchlistFilter: String, CaseIterable, Identifiable {
    case all
    case movies
    case shows

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .movies: "Movies"
        case .shows: "Shows"
        }
    }

    func includes(_ item: WatchlistItem) -> Bool {
        switch self {
        case .all: true
        case .movies: (item.tmdbMediaType ?? .movie) == .movie
        case .shows: item.tmdbMediaType == .tv
        }
    }

    /// Where a list's choice is remembered.
    static func storageKey(for listID: UUID) -> String {
        "watchlistFilter.\(listID.uuidString)"
    }
}

/// The All / Movies / Shows pills at the top of a watchlist.
struct WatchlistFilterPills: View {
    @Binding var selection: WatchlistFilter

    var body: some View {
        HStack(spacing: 8) {
            ForEach(WatchlistFilter.allCases) { filter in
                Button {
                    selection = filter
                } label: {
                    Text(filter.title)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .foregroundStyle(selection == filter ? Color.white : Color.primary)
                        .background(
                            selection == filter ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == filter ? .isSelected : [])
            }
        }
    }
}

/// Toggles whether new titles go to the top or bottom of a watchlist.
struct WatchlistPlacementToggle: View {
    @AppStorage(WatchlistStore.addsToTopKey) private var addsToTop = true

    var body: some View {
        Button {
            addsToTop.toggle()
        } label: {
            Label(
                addsToTop ? "Add to Top" : "Add to Bottom",
                systemImage: addsToTop ? "arrow.up.to.line" : "arrow.down.to.line"
            )
            .labelStyle(.iconOnly)
        }
        .help(addsToTop ? "New titles go to the top of the list" : "New titles go to the bottom of the list")
        .accessibilityValue(addsToTop ? "Top" : "Bottom")
    }
}
