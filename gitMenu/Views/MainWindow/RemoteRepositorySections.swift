#if os(macOS)
import SwiftUI

/// Repositories that are known but not added on this Mac: synced from another Mac, or
/// fetched from the GitHub account.
struct RemoteRepositorySections: View {
    let store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager
    let search: String

    @State private var showsGitHub = false

    private var releases: ReleaseStore { store.releases }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search)
    }

    private var loadedKeys: Set<String> { Set(store.repositories.map(\.stableKey)) }

    private var missing: [LibraryEntry] {
        guard !store.isImportingRepository else { return [] }
        let loaded = loadedKeys
        return releases.libraryEntries.filter { !loaded.contains($0.key) && matches($0.name) }
    }

    private var onGitHub: [GitHubRepository] {
        let known = loadedKeys.union(releases.libraryEntries.map(\.key))
        return releases.accountRepositories.filter { remote in
            !known.contains("git:github.com/" + remote.id) && matches(remote.fullName)
        }
    }

    var body: some View {
        if !missing.isEmpty {
            Section("Not on This Mac") {
                ForEach(missing) { entry in
                    row(entry.name, detail: entry.address ?? "Local folder", symbol: entry.isRemote ? "network" : "folder.badge.questionmark") {
                        if entry.isRemote, let address = entry.address {
                            Button("Add") { add(address) }
                        } else {
                            Button("Locate…") { RepositoryActions(store: store, subscriptionManager: subscriptionManager).open() }
                                .help("Choose this repository's folder on this Mac")
                        }
                    }
                    .contextMenu {
                        Button("Remove from iCloud List", role: .destructive) { releases.removeFromLibrary(entry.key) }
                    }
                }
            }
        }

        if !onGitHub.isEmpty {
            Section(isExpanded: Binding(get: { showsGitHub || !search.isEmpty }, set: { showsGitHub = $0 })) {
                ForEach(onGitHub) { remote in
                    row(
                        String(remote.fullName.split(separator: "/").last ?? ""),
                        detail: remote.fullName + (remote.isFork ? " · Fork" : "") + (remote.isArchived ? " · Archived" : ""),
                        symbol: "network"
                    ) {
                        Button("Add") { add(remote.cloneURL) }
                    }
                }
            } header: {
                Text("On GitHub (\(onGitHub.count))")
            }
        }
    }

    private func add(_ address: String) {
        guard subscriptionManager.requestAccess(to: .browse, onUnlock: { add(address) }) else { return }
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
                .disabled(store.isImportingRepository)
        }
        .help(detail)
        .selectionDisabled()
    }
}
#endif
