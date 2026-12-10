#if os(macOS)
import SwiftUI

/// Visibility and App Store links of every known repository.
struct RepositorySettingsView: View {
    let store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager

    @State private var search = ""
    @State private var mapped: Repository?

    private var releases: ReleaseStore { store.releases }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search)
    }

    /// Account repositories that have not been added yet.
    private var otherRepositories: [GitHubRepository] {
        let added = Set(store.repositories.compactMap { GitHubClient.fullName(of: $0.originWebURL)?.lowercased() })
        return releases.accountRepositories.filter { !added.contains($0.id) && matches($0.fullName) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Search repositories", text: $search)
                    .textFieldStyle(.roundedBorder)
                Toggle("Hide Forks", isOn: Binding(get: { releases.hidesForks }, set: { releases.hidesForks = $0 }))
                Toggle("Hide Archived", isOn: Binding(get: { releases.hidesArchived }, set: { releases.hidesArchived = $0 }))
                Button("Refresh") {
                    Task { await releases.refreshGitHub(store.repositories) }
                }
            }
            if releases.githubLogin == nil {
                Text("Sign in to GitHub under Accounts to detect forks and archived repositories.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            List {
                Section("Added") {
                    ForEach(store.repositories.filter { matches($0.name) || matches($0.path) }) { repository in
                        row(repository)
                    }
                }
                if !otherRepositories.isEmpty {
                    Section("On GitHub") {
                        ForEach(otherRepositories) { remote in
                            HStack {
                                Text(remote.fullName)
                                tags(remote)
                                Spacer()
                                Button("Add") { store.addRemoteRepository(from: remote.cloneURL) }
                                    .disabled(!subscriptionManager.canUseRemoteFeatures || store.isImportingRepository)
                                    .help(subscriptionManager.canUseRemoteFeatures
                                          ? "Browse this repository"
                                          : "Remote browsing needs Remote Git Pro (see Accounts)")
                            }
                        }
                    }
                }
            }
            if let error = store.importErrorMessage {
                Text(error).font(.callout).foregroundStyle(.red)
            }
        }
        .padding(16)
        .sheet(item: $mapped) { repository in
            AppStoreMappingSheet(releases: store.releases, repository: repository)
        }
    }

    @ViewBuilder
    private func tags(_ metadata: GitHubRepository) -> some View {
        if metadata.isFork {
            Text("Fork").font(.caption).foregroundStyle(.secondary)
        }
        if metadata.isArchived {
            Text("Archived").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ repository: Repository) -> some View {
        let filtered = releases.isFiltered(repository)
        return HStack {
            VStack(alignment: .leading) {
                HStack {
                    Text(repository.name)
                    if let metadata = releases.metadata(for: repository) { tags(metadata) }
                }
                Text(repository.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if releases.hasAppStoreCredentials || releases.mapping(for: repository) != nil {
                Button(releases.mapping(for: repository)?.appName ?? "Link App…") { mapped = repository }
            }
            Toggle("Show \(repository.name)", isOn: Binding(
                get: { !releases.isHidden(repository) },
                set: { releases.setHidden(!$0, for: repository) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(filtered)
            .help(filtered ? "Hidden by the bulk filter" : "Show in the menu and main window")
        }
    }
}
#endif
