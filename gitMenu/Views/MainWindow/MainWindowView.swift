#if os(macOS)
import SwiftUI

/// Full window over the same store as the menu bar popover.
struct MainWindowView: View {
    @Bindable var store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager

    @State private var search = ""
    @State private var filter = SidebarFilter.all
    @AppStorage("appSort") private var sort = AppSort.name
    @State private var selectedAppID: String?
    /// The view an app without a repository was opened at from the dashboard.
    @State private var appMode = RepositoryDetailMode.overview
    @State private var appsError: String?
    @Environment(\.openSettings) private var openSettings

    private var items: [SidebarItem] {
        store.releases.sidebarItems(repositories: store.visibleRepositories, apps: store.releases.apps)
    }

    /// Sales of apps the plan does not include are not shown.
    private var rankingValues: [String: Double] {
        let releases = store.releases
        let linked = releases.linkedApps
        let unlocked = releases.apps.filter { !subscriptionManager.isAppLocked($0.id, linked: linked) }
        return releases.rankingValues(of: unlocked, by: sort)
    }

    private var selectedApp: AppStoreApp? {
        store.releases.apps.first { $0.id == selectedAppID }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 360)
        } detail: {
            detail
        }
        .onOpenURL { store.openIntegrationURL($0) }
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
        .environment(subscriptionManager)
        .task { await loadApps() }
        .task(id: "\(sort.rawValue) \(store.releases.apps.count)") {
            if sort.needsSales { await store.releases.loadLifetimeSales() }
        }
        .linkReportAlert(store.releases)
        .claimsFreePlan(subscriptionManager, releases: store.releases, hosted: store.hostedKeys, isLoaded: store.hasLoadedAll && store.loadingIDs.isEmpty)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            Picker("Filter", selection: $filter) {
                ForEach(SidebarFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            sidebarRows

            sidebarBar
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Search apps and repositories")
    }

    /// A linked repository and its app are one entry, so either selects it.
    private var selection: Binding<SidebarSelection?> {
        Binding(
            get: {
                if store.showsDashboard { return .dashboard }
                if let selectedAppID, store.linkedRepository(for: selectedAppID) == nil { return .app(selectedAppID) }
                let repository = selectedAppID.flatMap { store.linkedRepository(for: $0) } ?? store.selectedRepository
                return repository.map { .repository($0.id) }
            },
            set: { new in
                if new != nil { store.showsDashboard = new == .dashboard }
                switch new {
                case .dashboard:
                    selectedAppID = nil
                case let .app(id):
                    appMode = .overview
                    selectedAppID = id
                case let .repository(id):
                    selectedAppID = nil
                    if let repository = store.repositories.first(where: { $0.id == id }) { store.selectRepository(repository) }
                case nil:
                    break
                }
            }
        )
    }

    private var sidebarRows: some View {
        let items = items
        let values = rankingValues
        let list = store.releases.sidebarList(items, search: search, filter: filter, sort: sort, values: values)
        let isNarrowed = !search.isEmpty || filter != .all

        return List(selection: selection) {
            DashboardRow().tag(SidebarSelection.dashboard)
            if !list.pinned.isEmpty {
                Section("Pinned") {
                    ForEach(list.pinned) { item in
                        row(item, value: item.app.flatMap { values[$0.id] }, among: items)
                    }
                }
            }
            SidebarFolders(
                releases: store.releases,
                list: list,
                isNarrowed: isNarrowed,
                onRename: rename,
                onDrop: { keys, groupID in move(keys, to: groupID, among: items) }
            ) { item in
                row(item, value: item.app.flatMap { values[$0.id] }, among: items)
            }
            if let appsError, store.releases.apps.isEmpty {
                Text(appsError).font(.caption).foregroundStyle(.red).selectionDisabled()
            }
            if !store.releases.hasAppStoreCredentials {
                Button("Connect App Store…", systemImage: "key") { openSettings() }
                    .buttonStyle(.borderless)
                    .selectionDisabled()
            }
            if filter == .all {
                RemoteRepositorySections(store: store, subscriptionManager: subscriptionManager, search: search)
            }
        }
        .overlay {
            if isNarrowed, !items.isEmpty, list.isEmpty {
                Text("No matches").foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ item: SidebarItem, value: Double?, among items: [SidebarItem]) -> some View {
        SidebarItemRow(
            releases: store.releases,
            item: item,
            sort: sort,
            value: value,
            isLoading: item.repository.map { store.loadingIDs.contains($0.id) } ?? false,
            isPinned: store.releases.isPinned(item)
        )
        .tag(item.id)
        .help(item.repository?.path ?? item.app?.bundleID ?? "")
        .itemProvider { NSItemProvider(object: item.key as NSString) }
        .dropDestination(for: String.self) { keys, _ in
            move(keys, to: store.releases.group(of: item)?.id, among: items)
        }
        .contextMenu {
            Button(store.releases.isPinned(item) ? "Unpin" : "Pin", systemImage: store.releases.isPinned(item) ? "pin.slash" : "pin") {
                store.releases.setPinned(!store.releases.isPinned(item), for: item)
            }
            if store.releases.isPinned(item) {
                Button("Move Up", systemImage: "arrow.up") {
                    let index = store.releases.pinnedKeys.firstIndex { item.keys.contains($0) } ?? 0
                    store.releases.movePinned(item, to: index - 1)
                }
                Button("Move Down", systemImage: "arrow.down") {
                    let index = store.releases.pinnedKeys.firstIndex { item.keys.contains($0) } ?? 0
                    store.releases.movePinned(item, to: index + 1)
                }
            }
            Divider()
            groupMenu(item)
            Divider()
            if let app = item.app {
                HideAppButton(releases: store.releases, appID: app.id)
            }
            if let repository = item.repository {
                if !repository.source.isRemote {
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([repository.url])
                    }
                }
                Button("Hide Repository") { store.releases.setHidden(true, for: repository) }
                Button("Remove from List", role: .destructive) { store.removeRepository(repository) }
            }
        }
    }

    /// Without hidden apps and repositories the plan does not include.
    private var dashboardItems: [SidebarItem] {
        items.filter { item in
            if let app = item.app, store.releases.isAppHidden(app.id) { return false }
            return item.repository.map { !store.isLocked($0) } ?? true
        }
    }

    private func show(_ item: SidebarItem, mode: RepositoryDetailMode) {
        store.showsDashboard = false
        if let repository = item.repository {
            selectedAppID = nil
            store.selectRepository(repository)
            store.detailMode = mode
        } else {
            appMode = mode
            selectedAppID = item.app?.id
        }
    }

    @ViewBuilder
    private var detail: some View {
        if store.showsDashboard {
            DashboardView(releases: store.releases, items: dashboardItems, open: show)
        } else if let app = selectedApp, store.linkedRepository(for: app.id) == nil {
            AppDetailView(releases: store.releases, repositories: store.visibleRepositories, app: app, opensWith: appMode)
                .id(app.id)
        } else if let repository = selectedApp.flatMap({ store.linkedRepository(for: $0.id) }) ?? store.selectedRepository {
            let appID = store.releases.mapping(for: repository)?.appID
            RepositoryDetailView(store: store, subscriptionManager: subscriptionManager, repository: repository)
                .navigationTitle(store.releases.apps.first { $0.id == appID }?.name ?? repository.name)
                .navigationSubtitle(repository.path)
                // An app picked before it was linked.
                .task(id: selectedAppID) { if selectedAppID != nil { store.selectRepository(repository) } }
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

    private func loadApps() async {
        do {
            try await store.releases.loadApps()
            appsError = nil
        } catch {
            appsError = error.localizedDescription
        }
    }

    private var sidebarBar: some View {
            HStack {
                let actions = RepositoryActions(store: store, subscriptionManager: subscriptionManager)
                Menu("Add", systemImage: "plus") {
                    Button("Open Repository…") { actions.open() }
                    Button("Browse Remote…") { actions.browseRemote() }
                    Button("Clone…") { actions.clone() }
                    Divider()
                    Button("New Group…") { createGroup() }
                    Divider()
                    Button("Link All to App Store Apps") { store.linkAllApps() }
                        .disabled(store.releases.isLinking)
                }
                .fixedSize()
                .disabled(store.isImportingRepository)
                Menu("Sort", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort By", selection: $sort) {
                        ForEach(AppSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                .fixedSize()
                .help("Sorted by \(sort.rawValue.lowercased())")
                Spacer()
                if store.isImportingRepository || !store.loadingIDs.isEmpty || store.releases.isSyncing || store.releases.isLinking {
                    ProgressView().controlSize(.small)
                }
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task {
                        await CachingTransport.$asksServer.withValue(true) {
                            await store.refreshInBackground()
                        }
                        await loadApps()
                    }
                }
                .labelStyle(.iconOnly)
                .help("Refresh remotes and release status")
            }
            .padding(10)
    }

    // MARK: - Groups

    private var groups: [RepositoryGroup] { store.releases.groups }

    @ViewBuilder
    private func groupMenu(_ item: SidebarItem) -> some View {
        let current = store.releases.group(of: item)
        Menu("Move to Group") {
            ForEach(groups) { group in
                Button(group.name) { store.releases.move(item, to: group.id) }
                    .disabled(group.id == current?.id)
            }
            if !groups.isEmpty { Divider() }
            Button("New Group…") { createGroup(with: item) }
        }
        if let current {
            Button("Remove from “\(current.name)”") {
                store.releases.move(item, to: nil)
            }
        }
    }

    /// Dropped text is only accepted if it names a listed entry.
    private func move(_ keys: [String], to groupID: RepositoryGroup.ID?, among items: [SidebarItem]) {
        for item in items where keys.contains(item.key) {
            store.releases.move(item, to: groupID)
        }
    }

    private func createGroup(with item: SidebarItem? = nil) {
        guard let name = TextInputPrompt.request(
            title: "New Group",
            message: "Enter a name for the group.",
            placeholder: "Group name",
            actionTitle: "Create"
        ) else { return }
        let group = RepositoryGroup(name: name)
        store.releases.groups.append(group)
        if let item {
            store.releases.move(item, to: group.id)
        }
    }

    private func rename(_ group: RepositoryGroup) {
        guard let name = TextInputPrompt.request(
            title: "Rename Group",
            message: "Enter a new name.",
            placeholder: group.name,
            defaultValue: group.name,
            actionTitle: "Rename"
        ) else { return }
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            store.releases.groups[index].name = name
        }
    }
}
#endif
