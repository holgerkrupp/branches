#if os(macOS)
import SwiftUI

/// Overview, History, Architecture and Issues of the selected repository.
struct RepositoryDetailView: View {
    @Bindable var store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager
    let repository: Repository

    var body: some View {
        if store.isLocked(repository) {
            LockedView(
                reason: .repositories,
                chooseTitle: subscriptionManager.freeRepositoryKey == nil ? "Keep This Repository Free" : nil
            ) {
                subscriptionManager.claimRepository(repository.stableKey)
            }
            .padding(30)
            .frame(maxWidth: 480, maxHeight: .infinity)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            switch mode {
            case .plan:
                PlanView(releases: store.releases, repository: repository, appID: store.releases.mapping(for: repository)?.appID)
                    .id(repository.id)
            case .reviews:
                if let app = reviewedApp {
                    ReviewsPage(releases: store.releases, app: app)
                        .id(app.id)
                }
            case .assets:
                if let app = reviewedApp {
                    AppStoreAssetsPage(releases: store.releases, appID: app.id, appName: app.name, repository: repository)
                        .id(app.id)
                }
            case .issues:
                if let remote {
                    IssuesView(releases: store.releases, remote: remote)
                        .id(remote.id)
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
        .overlay(alignment: .top) {
            if store.loadingIDs.contains(repository.id) {
                ProgressView("Fetching history…")
                    .controlSize(.small)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .glassEffect()
                    .padding(.top, 8)
            }
        }
        // In the window's toolbar, so the system keeps them clear of the content at every size.
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: Binding(get: { mode }, set: { store.detailMode = $0 })) {
                    ForEach(RepositoryDetailMode.allCases.filter(isAvailable)) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItemGroup(placement: .primaryAction) {
                switch mode {
                case .overview, .issues, .reviews, .plan, .assets:
                    EmptyView()
                case .history:
                    historyControls
                case .architecture:
                    architectureControls
                }
            }
        }
    }

    private var remote: RemoteRef? {
        store.releases.remoteRef(repository)
    }

    /// The linked app, if its reviews can be read.
    private var reviewedApp: AppStoreApp? {
        let releases = store.releases
        guard releases.hasAppStoreCredentials, let appID = releases.mapping(for: repository)?.appID,
              !subscriptionManager.isAppLocked(appID, linked: releases.linkedApps) else { return nil }
        return releases.apps.first { $0.id == appID }
    }

    /// Issues need a hosted repository, reviews an app.
    private func isAvailable(_ mode: RepositoryDetailMode) -> Bool {
        switch mode {
        case .issues: return remote != nil
        case .reviews, .assets: return reviewedApp != nil
        case .overview, .history, .architecture, .plan: return true
        }
    }

    private var mode: RepositoryDetailMode {
        isAvailable(store.detailMode) ? store.detailMode : .overview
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
