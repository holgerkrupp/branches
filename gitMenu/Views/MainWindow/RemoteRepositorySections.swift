#if os(macOS)
import SwiftUI

/// Repositories that are known but not added on this Mac: synced from another Mac, or
/// fetched from the signed-in Git accounts.
struct RemoteRepositorySections: View {
    let store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager
    let search: String

    @State private var showsAccounts = false

    private var releases: ReleaseStore { store.releases }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search)
    }

    private var loadedKeys: Set<String> { Set(store.repositories.map(\.stableKey)) }

    private var missing: [LibraryEntry] {
        let loaded = loadedKeys
        return releases.libraryEntries.filter { !loaded.contains($0.key) && matches($0.name) }
    }

    private var onAccounts: [RemoteRepository] {
        let known = loadedKeys.union(releases.libraryEntries.map(\.key))
        return releases.accountRepositories.filter { remote in
            !known.contains("git:" + remote.id) && matches(remote.path)
        }
    }

    var body: some View {
        if !missing.isEmpty {
            Section("Not on This Mac") {
                ForEach(missing) { entry in
                    row(entry.name, detail: entry.address ?? "Local folder", symbol: entry.isRemote ? "network" : "folder.badge.questionmark") {
                        if entry.isRemote, let address = entry.address {
                            Button("Add", systemImage: "plus") { add(address) }
                                .buttonStyle(.bordered)
                        } else {
                            Button("Locate…", systemImage: "folder") { RepositoryActions(store: store, subscriptionManager: subscriptionManager).open() }
                                .buttonStyle(.bordered)
                                .help("Choose this repository's folder on this Mac")
                        }
                    }
                    .contextMenu {
                        Button("Remove from iCloud List", role: .destructive) { releases.removeFromLibrary(entry.key) }
                    }
                }
            }
        }

        if !onAccounts.isEmpty {
            Section(isExpanded: Binding(get: { showsAccounts || !search.isEmpty }, set: { showsAccounts = $0 })) {
                ForEach(onAccounts) { remote in
                    row(
                        String(remote.path.split(separator: "/").last ?? ""),
                        detail: remote.host + "/" + remote.path + (remote.isFork ? " · Fork" : "") + (remote.isArchived ? " · Archived" : ""),
                        symbol: "network"
                    ) {
                        Button("Add", systemImage: "plus") { add(remote.cloneURL) }
                            .buttonStyle(.bordered)
                    }
                }
            } header: {
                Text("On Your Accounts (\(onAccounts.count))")
            }
        }
    }

    private func add(_ address: String) {
        store.addRemoteRepository(from: address)
    }

    private func row(_ name: String, detail: String, symbol: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            action()
                .controlSize(.small)
        }
        .help(detail)
        .selectionDisabled()
    }
}
#endif
