#if os(macOS)
import SwiftUI

/// The popover's repository choice, one line however many repositories there are.
struct RepositoryPickerBar: View {
    let store: GitMenuStore
    let onOpenRepository: () -> Void
    let onBrowseRemoteRepository: () -> Void
    let onCloneRepository: () -> Void

    private var selected: Repository? { store.selectedRepository }

    var body: some View {
        HStack(spacing: 8) {
            if let selected {
                RepositoryIconView(repository: selected, size: 20, storeURL: store.releases.storeIcon(for: selected)) {
                    Image(systemName: selected.source.isRemote ? "network" : "folder")
                        .foregroundStyle(.secondary)
                }
            }

            repositoryMenu

            Spacer(minLength: 0)

            if store.isImportingRepository || !store.loadingIDs.isEmpty {
                ProgressView()
                    .controlSize(.small)
            }

            addMenu
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    private var repositoryMenu: some View {
        Menu {
            // The user's groups first, as in the main window.
            ForEach(store.releases.groups) { group in
                let members = sorted.filter { group.members.contains($0.stableKey) }
                if !members.isEmpty {
                    Section(group.name) { entries(members) }
                }
            }
            let grouped = Set(store.releases.groups.flatMap(\.members))
            let others = sorted.filter { !grouped.contains($0.stableKey) }
            if !others.isEmpty {
                Section(grouped.isEmpty ? "Repositories" : "Other Repositories") { entries(others) }
            }
        } label: {
            Text(selected?.name ?? "No Repositories")
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)
        }
        .fixedSize()
        .disabled(store.visibleRepositories.isEmpty)
        .help(selected?.path ?? "Choose a repository")
        .accessibilityLabel("Repository: \(selected?.name ?? "none")")
    }

    private var sorted: [Repository] {
        store.visibleRepositories.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func entries(_ repositories: [Repository]) -> some View {
        // Equal names are told apart by where they are.
        let names = Dictionary(grouping: store.visibleRepositories, by: \.name)
        return ForEach(repositories) { repository in
            Toggle(isOn: Binding(
                get: { repository.id == selected?.id },
                set: { _ in store.selectRepository(repository) }
            )) {
                Label(
                    names[repository.name, default: []].count > 1 ? "\(repository.name) — \(repository.path)" : repository.name,
                    systemImage: store.isLocked(repository) ? "lock" : repository.source.isRemote ? "network" : "folder"
                )
            }
        }
    }

    private var addMenu: some View {
        Menu("Add or Remove Repository", systemImage: "plus") {
            Button("Open Repository…  ⌘O", systemImage: "folder.badge.plus", action: onOpenRepository)
            Button("Browse Remote…", systemImage: "antenna.radiowaves.left.and.right", action: onBrowseRemoteRepository)
            Button("Clone…", systemImage: "square.and.arrow.down", action: onCloneRepository)
            if let selected {
                Divider()
                Button("Remove “\(selected.name)” from List", systemImage: "trash", role: .destructive) {
                    store.removeRepository(selected)
                }
            }
        }
        .labelStyle(.iconOnly)
        .fixedSize()
        .help("Add or remove a repository")
    }
}
#endif
