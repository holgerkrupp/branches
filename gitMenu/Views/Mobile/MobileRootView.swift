#if os(iOS)
import SwiftUI

private enum MobileSelection: Hashable {
    case repository(UUID)
    case app(String)
}

struct MobileRootView: View {
    let releases: ReleaseStore
    @Bindable var subscriptionManager: SubscriptionManager

    @State private var model: MobileRepositories
    @AppStorage("sidebarTab") private var tab = SidebarTab.repositories
    @AppStorage("repositorySort") private var sort = RepositorySort.name
    @AppStorage("appSort") private var appSort = AppSort.name
    @State private var filter = SidebarFilter.all
    @State private var search = ""
    @State private var selection: MobileSelection?
    @State private var showsSettings = false
    @AppStorage("showsHiddenApps") private var showsHiddenApps = false
    @State private var pendingFirst: RemoteRepository?
    @State private var showsAccounts = false
    @State private var appsError: String?
    @State private var newGroupFor: Repository?
    @State private var newGroupName = ""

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
        .task(id: "\(tab == .apps) \(appSort.rawValue) \(releases.apps.count)") {
            if tab == .apps, appSort.needsSales { await releases.loadLifetimeSales() }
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
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            Section {
                Picker("Show", selection: $tab) {
                    ForEach(SidebarTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if tab == .repositories {
                    Picker("Filter", selection: $filter) {
                        ForEach(SidebarFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .selectionDisabled()

            if tab == .repositories {
                repositorySections
            } else {
                appRows
            }
        }
        .navigationTitle("Branches")
        .searchable(text: $search, prompt: tab == .apps ? "Search apps" : "Search repositories")
        .refreshable {
            await model.refresh()
            if tab == .apps { await loadApps() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gear") { showsSettings = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Sort", systemImage: "arrow.up.arrow.down") {
                    if tab == .apps {
                        Picker("Sort Apps By", selection: $appSort) {
                            ForEach(AppSort.allCases) { Text($0.rawValue).tag($0) }
                        }
                    } else {
                        Picker("Sort By", selection: $sort) {
                            ForEach(RepositorySort.allCases) { Text($0.rawValue).tag($0) }
                        }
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
        .task(id: tab) { if tab == .apps { await loadApps() } }
    }

    // MARK: Repositories

    private var shown: [Repository] {
        let matching = model.added.filter { repository in
            guard search.isEmpty || repository.path.localizedCaseInsensitiveContains(search)
                    || repository.name.localizedCaseInsensitiveContains(search) else { return false }
            switch filter {
            case .all: return true
            case .unshipped: return releases.unshippedCount(for: repository) > 0
            case .linked: return releases.mapping(for: repository) != nil
            }
        }
        return matching.sorted { first, second in
            if sort == .releaseDate {
                let a = releases.releaseDate(for: first) ?? .distantPast
                let b = releases.releaseDate(for: second) ?? .distantPast
                if a != b { return a > b }
            }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    @ViewBuilder
    private var repositorySections: some View {
        let repositories = shown
        let grouped = Set(releases.groups.flatMap(\.members))

        ForEach(releases.groups) { group in
            let members = repositories.filter { group.members.contains($0.stableKey) }
            if !members.isEmpty {
                Section(group.name) { ForEach(members) { row($0) } }
            }
        }
        Section(releases.groups.isEmpty ? "" : "Other") {
            ForEach(repositories.filter { !grouped.contains($0.stableKey) }) { row($0) }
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
                            Button("Add") { add(repository) }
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
    }

    private func row(_ repository: Repository) -> some View {
        NavigationLink(value: MobileSelection.repository(repository.id)) {
            HStack {
                if let icon = releases.storeIcon(for: repository) {
                    AppIconView(url: icon, repository: nil, size: 32)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(repository.name)
                        if model.isLocked(repository, by: subscriptionManager) {
                            Image(systemName: "lock").font(.caption).foregroundStyle(.secondary)
                                .accessibilityLabel("Locked")
                        }
                    }
                    if sort == .releaseDate, let released = releases.releaseDate(for: repository) {
                        Text("Released \(released.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ReleaseStatusLines(releases: releases, repository: repository)
                }
                Spacer(minLength: 4)
                ReleaseBadge(releases: releases, repository: repository)
            }
        }
        .contextMenu {
            Menu("Move to Group") {
                ForEach(releases.groups) { group in
                    Button(group.name) { releases.groups.move(repository.stableKey, to: group.id) }
                }
                Button("None") { releases.groups.move(repository.stableKey, to: nil) }
                Divider()
                Button("New Group…") {
                    newGroupName = ""
                    newGroupFor = repository
                }
            }
            Button("Remove from iCloud List", systemImage: "trash", role: .destructive) {
                releases.removeFromLibrary(repository.stableKey)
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
        guard !name.isEmpty, let repository = newGroupFor else { return }
        let group = RepositoryGroup(name: name)
        releases.groups.append(group)
        releases.groups.move(repository.stableKey, to: group.id)
    }

    // MARK: Apps

    private var apps: [AppStoreApp] {
        let matching = releases.apps
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.bundleID.localizedCaseInsensitiveContains(search) }
        return releases.sorted(matching, by: appSort, values: rankingValues, repository: model.linked(to:))
    }

    /// Sales of apps the plan does not include are not shown.
    private var rankingValues: [String: Double] {
        let linked = releases.linkedApps
        let unlocked = releases.apps.filter { !subscriptionManager.isAppLocked($0.id, linked: linked) }
        return releases.rankingValues(of: unlocked, by: appSort)
    }

    @ViewBuilder
    private var appRows: some View {
        if let appsError {
            Text(appsError).foregroundStyle(.red)
        }
        if !releases.hasAppStoreCredentials, releases.apps.isEmpty {
            Text("Add an App Store Connect key to list your apps.").foregroundStyle(.secondary)
            Button("Open Settings") { showsSettings = true }
        }
        let values = rankingValues
        ForEach(apps.filter { showsHiddenApps || !releases.isAppHidden($0.id) }) { app in
            let repository = model.linked(to: app.id)
            NavigationLink(value: MobileSelection.app(app.id)) {
                HStack(spacing: 10) {
                    AppIconView(url: releases.appIcons[app.id], repository: nil, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                        Text(repository?.name ?? "Not linked")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        AppRankingCaption(sort: appSort, value: values[app.id])
                        if releases.isRemovedFromSale(app.id) { RemovedFromSaleLabel() }
                        ForEach(releases.isRemovedFromSale(app.id) ? [] : releases.appStatus(app.id, repository: repository)?.platforms ?? []) { platform in
                            if let version = platform.current {
                                Text("\(platform.platform.title) \(version.versionString) · \(version.stateTitle)")
                                    .font(.caption)
                                    .foregroundStyle(version.tint)
                            }
                        }
                    }
                }
            }
            .contextMenu { HideAppButton(releases: releases, appID: app.id) }
            .swipeActions { HideAppButton(releases: releases, appID: app.id) }
        }
        HiddenAppsToggle(releases: releases, apps: apps, showsHidden: $showsHiddenApps)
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
            MobileRepositoryView(releases: releases, repository: repository)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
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
                    AppDetailView(releases: releases, repositories: model.added, app: app)
                        .id(id)
                }
            }
        case nil:
            ContentUnavailableView("Select a Repository", systemImage: "arrow.triangle.branch")
        }
    }
}
#endif
