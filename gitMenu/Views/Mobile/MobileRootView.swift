#if os(iOS)
import SwiftUI

struct MobileRootView: View {
    let releases: ReleaseStore
    @Bindable var subscriptionManager: SubscriptionManager

    @State private var model: MobileRepositories
    @AppStorage("appSort") private var sort = AppSort.name
    @State private var filter = SidebarFilter.all
    @State private var search = ""
    @State private var selection: SidebarSelection?
    @Environment(\.scenePhase) private var scenePhase
    /// The view an entry was opened at from the dashboard.
    @State private var openMode = RepositoryDetailMode.overview
    @State private var showsSettings = false
    @State private var pendingFirst: RemoteRepository?
    @State private var showsAccounts = false
    @State private var appsError: String?
    @State private var newGroupFor: SidebarItem?
    @State private var newGroupName = ""
    @State private var showsOnboarding = false

    init(releases: ReleaseStore, subscriptionManager: SubscriptionManager) {
        self.releases = releases
        self.subscriptionManager = subscriptionManager
        _model = State(initialValue: MobileRepositories(releases: releases))
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            NavigationStack { detail }
        }
        .environment(subscriptionManager)
        .task(id: "\(sort.rawValue) \(releases.apps.count)") {
            if sort.needsSales { await releases.loadLifetimeSales() }
        }
        .linkReportAlert(releases)
        .claimsFreePlan(subscriptionManager, releases: releases, hosted: model.hostedKeys)
        .confirmationDialog(
            "Use this as your free repository?",
            isPresented: Binding(get: { pendingFirst != nil }, set: { if !$0 { pendingFirst = nil } }),
            titleVisibility: .visible,
            presenting: pendingFirst
        ) { remote in
            Button("Add") {
                subscriptionManager.claimRepository("git:" + remote.id)
                model.add(remote, subscription: subscriptionManager)
            }
        } message: { remote in
            Text("\(remote.path)\n\nThe free version stays with the first repository you add. Only Pro lets you use others.")
        }
        .sheet(isPresented: $showsSettings) {
            MobileSettingsView(model: model, subscriptionManager: subscriptionManager)
        }
        .sheet(isPresented: $showsOnboarding) {
            BranchesOnboardingView(releases: releases, onFinished: { showsOnboarding = false }, onGitConnected: {
                await model.refresh()
            }, onAppStoreConnected: {
                await model.refresh()
            })
        }
        .sheet(isPresented: $subscriptionManager.isPaywallPresented, onDismiss: subscriptionManager.dismissPaywall) {
            SubscriptionPaywallView(subscriptionManager: subscriptionManager)
        }
        .alert("New Group", isPresented: Binding(get: { newGroupFor != nil }, set: { if !$0 { newGroupFor = nil } })) {
            TextField("Name", text: $newGroupName)
            Button("Cancel", role: .cancel) {}
            Button("Create", action: createGroup)
        }
        // Repositories synced from another device appear after launch.
        .task(id: releases.libraryEntries.map(\.key)) { await model.refresh() }
        // Accounts set up on the Mac can arrive at any time.
        .onChange(of: scenePhase) {
            if scenePhase == .active, releases.reloadAccounts() {
                Task { await model.refresh() }
            }
        }
    }

    // MARK: - Sidebar

    private var items: [SidebarItem] {
        releases.sidebarItems(repositories: model.added, apps: releases.apps)
    }

    /// Sales of apps the plan does not include are not shown.
    private var rankingValues: [String: Double] {
        let linked = releases.linkedApps
        let unlocked = releases.apps.filter { !subscriptionManager.isAppLocked($0.id, linked: linked) }
        return releases.rankingValues(of: unlocked, by: sort)
    }

    private var sidebar: some View {
        let items = items
        let values = rankingValues
        let list = releases.sidebarList(items, search: search, filter: filter, sort: sort, values: values)
        let isNarrowed = !search.isEmpty || filter != .all

        return List(selection: Binding(get: { selection }, set: { openMode = .overview; selection = $0 })) {
            Section {
                Picker("Filter", selection: $filter) {
                    ForEach(SidebarFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .selectionDisabled()

            Section {
                NavigationLink(value: SidebarSelection.dashboard) { DashboardRow() }
                SidebarFolders(releases: releases, list: list, isNarrowed: isNarrowed) { item in
                    row(item, value: item.app.flatMap { values[$0.id] })
                }
                if let appsError {
                    Text(appsError).foregroundStyle(.red)
                }
            }

            if model.added.isEmpty {
                Section {
                    Text("Add repositories from your Git accounts below, or add them on your Mac and they appear here through iCloud.")
                        .foregroundStyle(.secondary)
                    if releases.signedInHosts.isEmpty {
                        Button("Sign In to a Git Account") { showsSettings = true }
                    }
                }
            }

            if filter == .all {
                remoteSections
            }
        }
        .navigationTitle("Branches")
        .searchable(text: $search, prompt: "Search apps and repositories")
        .refreshable {
            await CachingTransport.$asksServer.withValue(true) { await model.refresh() }
            await loadApps()
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gear") { showsSettings = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Sort", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort By", selection: $sort) {
                        ForEach(AppSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Divider()
                    Button("Link All to App Store Apps", systemImage: "link") {
                        Task {
                            await releases.linkAll(model.added.filter { !model.isLocked($0, by: subscriptionManager) }) {
                                subscriptionManager.allowsAutomaticLink($0, appID: $1, linked: releases.linkedApps)
                            }
                        }
                    }
                    .disabled(releases.isLinking)
                }
            }
        }
        .task {
            showsOnboarding = !AppPreferences.onboardingCompleted
            await loadApps()
        }
    }

    private func row(_ item: SidebarItem, value: Double?) -> some View {
        NavigationLink(value: item.id) {
            SidebarItemRow(
                releases: releases,
                item: item,
                sort: sort,
                value: value,
                isLocked: item.repository.map { model.isLocked($0, by: subscriptionManager) } ?? false
            )
        }
        .contextMenu {
            Menu("Move to Group") {
                ForEach(releases.groups) { group in
                    Button(group.name) { releases.move(item, to: group.id) }
                }
                Button("None") { releases.move(item, to: nil) }
                Divider()
                Button("New Group…") {
                    newGroupName = ""
                    newGroupFor = item
                }
            }
            if let app = item.app {
                HideAppButton(releases: releases, appID: app.id)
            }
            if let repository = item.repository {
                Button("Remove from iCloud List", systemImage: "trash", role: .destructive) {
                    releases.removeFromLibrary(repository.stableKey)
                }
            }
        }
        .swipeActions {
            if let app = item.app {
                HideAppButton(releases: releases, appID: app.id)
            }
        }
    }

    @ViewBuilder
    private var remoteSections: some View {
        let remote = model.notAdded.filter { search.isEmpty || $0.path.localizedCaseInsensitiveContains(search) }
        if !remote.isEmpty {
            Section(isExpanded: Binding(get: { showsAccounts || !search.isEmpty || model.added.isEmpty }, set: { showsAccounts = $0 })) {
                ForEach(remote) { repository in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(repository.path).lineLimit(1)
                            Text(repository.host).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Add", systemImage: "plus") { add(repository) }
                            .buttonStyle(.bordered)
                    }
                    .selectionDisabled()
                }
            } header: {
                Text("On Your Accounts (\(remote.count))")
            }
        }
        if model.macOnlyCount > 0 {
            Section {
                Text("\(model.macOnlyCount) saved repositories are only available on your Mac. Add their server under Settings if it is self-hosted.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func add(_ remote: RemoteRepository) {
        guard subscriptionManager.canAddRepository("git:" + remote.id, existing: model.hostedKeys) else {
            subscriptionManager.presentPaywall(.repositories) { model.add(remote, subscription: subscriptionManager) }
            return
        }
        if !subscriptionManager.isUnlimited, subscriptionManager.freeRepositoryKey == nil {
            pendingFirst = remote
        } else {
            model.add(remote, subscription: subscriptionManager)
        }
    }

    private func createGroup() {
        let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let item = newGroupFor else { return }
        let group = RepositoryGroup(name: name)
        releases.groups.append(group)
        releases.move(item, to: group.id)
    }

    private func loadApps() async {
        guard releases.hasAppStoreCredentials else { return }
        do {
            try await releases.loadApps()
            appsError = nil
        } catch is CancellationError {
        } catch {
            appsError = error.localizedDescription
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private func repositoryDetail(_ repository: Repository) -> some View {
        if model.isLocked(repository, by: subscriptionManager) {
            LockedView(
                reason: .repositories,
                chooseTitle: subscriptionManager.freeRepositoryKey == nil ? "Keep This Repository Free" : nil
            ) {
                subscriptionManager.claimRepository(repository.stableKey)
            }
            .padding(30)
            .navigationTitle(repository.name)
        } else {
            MobileRepositoryView(releases: releases, repository: repository, opensWith: openMode)
        }
    }

    /// Without hidden apps and repositories the plan does not include.
    private var dashboardItems: [SidebarItem] {
        items.filter { item in
            if let app = item.app, releases.isAppHidden(app.id) { return false }
            return item.repository.map { !model.isLocked($0, by: subscriptionManager) } ?? true
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .dashboard:
            DashboardView(releases: releases, items: dashboardItems) { item, mode in
                openMode = mode
                selection = item.id
            }
        case let .repository(id):
            if let repository = model.added.first(where: { $0.id == id }) {
                repositoryDetail(repository)
                    .id(id)
            } else {
                ContentUnavailableView("Select a Repository", systemImage: "arrow.triangle.branch")
            }
        case let .app(id):
            if let app = releases.apps.first(where: { $0.id == id }) {
                if let repository = model.linked(to: id) {
                    repositoryDetail(repository)
                        .id(id)
                } else {
                    AppDetailView(releases: releases, repositories: model.added, app: app, opensWith: openMode)
                        .id(id)
                }
            }
        case nil:
            ContentUnavailableView("Select a Repository", systemImage: "arrow.triangle.branch")
        }
    }
}
#endif
