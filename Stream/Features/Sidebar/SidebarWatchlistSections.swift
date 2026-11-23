import SwiftUI

/// The Watchlists section: one row per list, each opening its own page.
struct SidebarWatchlistSections: View {
    let model: AppModel
    let isImporting: Bool
    @Binding var isNamingNewList: Bool

    @State private var isExpanded = true
    @State private var renamingList: WatchlistList?
    @State private var listName = ""
    @State private var deletingList: WatchlistList?

    private var store: WatchlistStore {
        model.watchlistStore
    }

    var body: some View {
        Section(store.lists.count > 1 ? "Watchlists" : "Watchlist", isExpanded: $isExpanded) {
            ForEach(store.lists) { list in
                Label(list.name, systemImage: "bookmark")
                    .badge(store.items(in: list.id).count)
                    .tag(SidebarSelection.watchlist(list.id))
                    .contextMenu { listMenu(for: list) }
            }

            if isImporting {
                Label("Matching films…", systemImage: "hourglass")
                    .foregroundStyle(.secondary)
            }
        }
        .alert("New Watchlist", isPresented: $isNamingNewList) {
            TextField("Name, such as Family", text: $listName)
            Button("Create") {
                let list = store.addList(named: listName)
                model.select(.watchlist(list.id))
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: isNamingNewList) { _, naming in
            if naming { listName = "" }
        }
        .alert("Rename Watchlist", isPresented: isPresenting($renamingList), presenting: renamingList) { list in
            TextField("Name", text: $listName)
            Button("Rename") { store.renameList(id: list.id, to: listName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete “\(deletingList?.name ?? "")”?",
            isPresented: isPresenting($deletingList),
            titleVisibility: .visible,
            presenting: deletingList
        ) { list in
            Button("Delete List", role: .destructive) {
                if model.selection == .watchlist(list.id) {
                    model.select(.home)
                }
                store.deleteList(id: list.id)
            }
        } message: { list in
            Text("Its \(store.items(in: list.id).count) titles are removed too. This can’t be undone.")
        }
    }

    @ViewBuilder
    private func listMenu(for list: WatchlistList) -> some View {
        Button("Rename…") {
            listName = list.name
            renamingList = list
        }
        Button("New Watchlist…") { isNamingNewList = true }
        if !list.isMain {
            Divider()
            Button("Delete List…", role: .destructive) { deletingList = list }
        }
    }

    private func isPresenting<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue != nil },
            set: { if !$0 { value.wrappedValue = nil } }
        )
    }
}
