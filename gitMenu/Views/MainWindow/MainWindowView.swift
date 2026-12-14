import SwiftUI

enum SidebarFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unshipped = "Unshipped"
    case linked = "App Store"

    var id: String { rawValue }
}

/// Full window over the same store as the menu bar popover.
struct MainWindowView: View {
    @Bindable var store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager

    @State private var portfolio = false
    @State private var proceeds = ProceedsSelection()
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var filter = SidebarFilter.all

    private var repositories: [Repository] {
        store.visibleRepositories.filter { repository in
            let matchesSearch = search.isEmpty || repository.name.localizedCaseInsensitiveContains(search)
                || repository.path.localizedCaseInsensitiveContains(search)
            switch filter {
            case .all: return matchesSearch
            case .unshipped: return matchesSearch && (store.releases.unshippedState(for: repository)?.count ?? 0) > 0
            case .linked: return matchesSearch && store.releases.mapping(for: repository) != nil
            }
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 360)
        } detail: {
            if portfolio {
                ScopedOverview(store: store, repositories: store.visibleRepositories, app: nil) { repository in
                    store.selectRepository(repository)
                    store.detailMode = .overview
                    portfolio = false
                }
                    .navigationTitle("Overview")
            } else if let repository = store.selectedRepository {
                RepositoryDetailView(store: store, subscriptionManager: subscriptionManager, repository: repository)
                    .navigationTitle(repository.name)
                    .navigationSubtitle(repository.path)
            } else {
                ContentUnavailableView {
                    Label("No Repositories", systemImage: "externaldrive.badge.questionmark")
                } description: {
                    Text("Add a local or remote repository to get started.")
                } actions: {
                    Button("Open Repository…") { RepositoryActions(store: store, subscriptionManager: subscriptionManager).open() }
                }
            }
        }
        .environment(proceeds)
        .focusedSceneValue(\.branchesWindow, windowActions)
        .onAppear { store.repositoryViewDidAppear() }
        .onDisappear { store.repositoryViewDidDisappear() }
        .alert("Couldn’t Complete Git Operation", isPresented: Binding(
            get: { store.importErrorMessage != nil },
            set: { if !$0 { store.clearImportError() } }
        )) {
            Button("OK", role: .cancel) { store.clearImportError() }
        } message: {
            Text(store.importErrorMessage ?? "")
        }
        .sheet(isPresented: $subscriptionManager.isPaywallPresented) {
            SubscriptionPaywallView(subscriptionManager: subscriptionManager)
        }
    }

    private var windowActions: BranchesWindowActions {
        let flows = RepositoryActions(store: store, subscriptionManager: subscriptionManager)
        let repository = portfolio ? nil : store.selectedRepository
        return BranchesWindowActions(
            openLocal: flows.open, clone: flows.clone, importing: store.isImportingRepository,
            portfolio: { portfolio = true },
            search: { columns = .all; searching = true },
            refresh: { Task { await store.refreshInBackground() } },
            overview: repository.map { _ in { store.detailMode = .overview } },
            history: repository.map { _ in { store.detailMode = .history } },
            repository: repository
        )
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            Button {
                portfolio = true
            } label: {
                Label("Overview", systemImage: "chart.bar")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            Picker("Filter", selection: $filter) {
                ForEach(SidebarFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            List(selection: Binding(
                get: { portfolio ? nil : store.selectedRepository?.id },
                set: { id in
                    if let repository = store.repositories.first(where: { $0.id == id }) { portfolio = false; store.selectRepository(repository) }
                }
            )) {
                ForEach(repositories) { repository in
                    row(repository)
                        .tag(repository.id)
                        .contextMenu {
                            Button("Hide Repository") { store.releases.setHidden(true, for: repository) }
                            Button("Remove from List", role: .destructive) { store.removeRepository(repository) }
                        }
                }
            }
            .overlay {
                if repositories.isEmpty, !store.repositories.isEmpty {
                    Text("No matching repositories").foregroundStyle(.secondary)
                }
            }

            HStack {
                let actions = RepositoryActions(store: store, subscriptionManager: subscriptionManager)
                Menu("Add", systemImage: "plus") {
                    Button("Open Repository…") { actions.open() }
                    Button("Browse Remote…") { actions.browseRemote() }
                    Button("Clone…") { actions.clone() }
                }
                .fixedSize()
                .disabled(store.isImportingRepository)
                Spacer()
                if store.isImportingRepository || store.releases.isSyncing {
                    ProgressView().controlSize(.small)
                }
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await store.refreshInBackground() } }
                    .labelStyle(.iconOnly)
                    .help("Refresh remotes and release status")
            }
            .padding(10)
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Search repositories")
        .searchFocused($searching)
    }

    private func row(_ repository: Repository) -> some View {
        HStack(spacing: 8) {
            Image(systemName: repository.source.isRemote ? "network" : "folder")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(repository.name).lineLimit(1)
                if let version = store.releases.status(for: repository)?.current {
                    Text("\(version.versionString) · \(version.stateTitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            ReleaseBadge(store: store, repository: repository)
        }
        .help(repository.path)
    }
}

/// Unshipped commit count and release state of a linked repository; empty otherwise.
struct ReleaseBadge: View {
    let store: GitMenuStore
    let repository: Repository

    var body: some View {
        HStack(spacing: 5) {
            if let count = store.releases.unshippedState(for: repository)?.count, count > 0 {
                Text("↑\(count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 5)
                    .background(Color.orange.opacity(0.2), in: Capsule())
                    .help("\(count) unshipped commits")
                    .accessibilityLabel("\(count) unshipped commits")
            }
            if let version = store.releases.status(for: repository)?.current {
                Image(systemName: version.symbolName)
                    .foregroundStyle(version.tint)
                    .help(version.stateTitle)
                    .accessibilityLabel(version.stateTitle)
            }
        }
    }
}

extension AppStoreVersion {
    var symbolName: String {
        if isLive { return "checkmark.circle.fill" }
        if state.contains("REJECTED") || state == "INVALID_BINARY" { return "xmark.octagon.fill" }
        if state.contains("REVIEW") { return "clock.fill" }
        return "pencil.circle.fill"
    }

    var tint: Color {
        if isLive { return .green }
        if state.contains("REJECTED") || state == "INVALID_BINARY" { return .red }
        if state.contains("REVIEW") { return .orange }
        return .secondary
    }
}
