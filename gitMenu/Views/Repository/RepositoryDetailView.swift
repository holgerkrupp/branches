#if os(macOS)
import SwiftUI

/// Overview, History, Architecture and Issues of the selected repository.
struct RepositoryDetailView: View {
    @Bindable var store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager
    let repository: Repository

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("View", selection: Binding(get: { mode }, set: { store.detailMode = $0 })) {
                    ForEach(RepositoryDetailMode.allCases.filter { $0 != .issues || gitHubName != nil }) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Spacer()

                switch mode {
                case .overview, .issues:
                    EmptyView()
                case .history:
                    historyControls
                case .architecture:
                    architectureControls
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()

            switch mode {
            case .issues:
                if let gitHubName {
                    IssuesView(releases: store.releases, fullName: gitHubName)
                        .id(gitHubName)
                }
            case .overview:
                OverviewView(store: store, repository: repository)
                    .id(repository.id)
            case .history:
                GitGraphView(
                    repository: repository,
                    store: store,
                    subscriptionManager: subscriptionManager,
                    commits: store.visibleCommits,
                    workingTreeStatus: repository.workingTreeStatus
                )
            case .architecture:
                architecture
            }
        }
    }

    private var gitHubName: String? {
        GitHubClient.fullName(of: repository.originWebURL)
    }

    /// Repositories elsewhere have no Issues tab.
    private var mode: RepositoryDetailMode {
        store.detailMode == .issues && gitHubName == nil ? .overview : store.detailMode
    }

    private var revision: ArchitectureRevision {
        store.architectureRevision ?? .current(of: repository)
    }

    @ViewBuilder
    private var architecture: some View {
        if let base = store.comparisonRevision {
            ArchitectureComparisonView(repository: repository, from: base, to: revision)
                .id(repository.id)
        } else {
            ArchitectureView(repository: repository, revision: revision)
                .id("\(repository.id)-\(revision.id)")
        }
    }

    private var historyControls: some View {
        Picker("Branch", selection: Binding(
            get: { store.selectedBranchName },
            set: { store.selectBranch($0) }
        )) {
            Text(GitMenuStore.allBranchesName).tag(GitMenuStore.allBranchesName)
            ForEach(store.selectedBranches) { branch in
                Text(branch.name).tag(branch.name)
            }
        }
        .fixedSize()
        .disabled(store.isImportingRepository)
    }

    @ViewBuilder
    private var architectureControls: some View {
        Menu("Revision: \(revision.title)") {
            ArchitectureRevisionMenu(repository: repository) { selected in
                store.architectureRevision = selected.reference == nil ? nil : selected
            }
        }
        .fixedSize()

        Menu(store.comparisonRevision.map { "Compared with: \($0.title)" } ?? "Compare…") {
            if store.comparisonRevision != nil {
                Button("Stop Comparing") { store.comparisonRevision = nil }
                Divider()
            }
            ArchitectureRevisionMenu(repository: repository) { store.comparisonRevision = $0 }
        }
        .fixedSize()
        .help("Compare the shown revision with an earlier one")
    }
}
#endif
