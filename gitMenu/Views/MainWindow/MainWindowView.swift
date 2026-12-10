import SwiftUI

enum SidebarFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unshipped = "Unshipped"
    case linked = "Linked"

    var id: String { rawValue }
}

enum RepositorySort: String, CaseIterable, Identifiable {
    case name = "Name"
    case releaseDate = "Release Date"

    var id: String { rawValue }
}

enum SidebarTab: String, CaseIterable, Identifiable {
    case repositories = "Repositories"
    case apps = "Apps"

    var id: String { rawValue }
}

/// Full window over the same store as the menu bar popover.
struct MainWindowView: View {
    @Bindable var store: GitMenuStore
    @Bindable var subscriptionManager: SubscriptionManager

    @State private var search = ""
    @State private var filter = SidebarFilter.all
    @AppStorage("repositorySort") private var sort = RepositorySort.name
    @AppStorage("sidebarTab") private var tab = SidebarTab.repositories
    @State private var selectedAppID: String?
    @State private var appsError: String?
    @Environment(\.openSettings) private var openSettings

    private var repositories: [Repository] {
        sorted(filteredRepositories)
    }

    /// Newest release first; repositories never released follow by name.
    private func sorted(_ repositories: [Repository]) -> [Repository] {
        let dates = sort == .releaseDate
            ? Dictionary(uniqueKeysWithValues: repositories.map { ($0.id, store.releases.releaseDate(for: $0)) })
            : [:]
        return repositories.sorted { first, second in
            let a = dates[first.id] ?? nil, b = dates[second.id] ?? nil
            if a != b { return (a ?? .distantPast) > (b ?? .distantPast) }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    private var filteredRepositories: [Repository] {
        store.visibleRepositories.filter { repository in
            let matchesSearch = search.isEmpty || repository.name.localizedCaseInsensitiveContains(search)
                || repository.path.localizedCaseInsensitiveContains(search)
            switch filter {
            case .all: return matchesSearch
            case .unshipped: return matchesSearch && store.releases.unshippedCount(for: repository) > 0
            case .linked: return matchesSearch && store.releases.mapping(for: repository) != nil
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 360)
        } detail: {
            if tab == .apps {
                appDetail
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

    private var sidebar: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $tab) {
                ForEach(SidebarTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.top, 6)

            if tab == .repositories {
                repositoryList
            } else {
                appList
            }

            sidebarBar
        }
        .searchable(text: $search, placement: .sidebar, prompt: tab == .apps ? "Search apps" : "Search repositories")
    }

    private var repositoryList: some View {
        VStack(spacing: 0) {
            Picker("Filter", selection: $filter) {
                ForEach(SidebarFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            List(selection: Binding(
                get: { store.selectedRepository?.id },
                set: { id in
                    if let repository = store.repositories.first(where: { $0.id == id }) { store.selectRepository(repository) }
                }
            )) {
                if groups.isEmpty {
                    rows(repositories)
                } else {
                    groupSections
                }
                if filter == .all {
                    RemoteRepositorySections(store: store, subscriptionManager: subscriptionManager, search: search)
                }
            }
            .overlay {
                if repositories.isEmpty, !store.repositories.isEmpty, groups.isEmpty || isNarrowed {
                    Text("No matching repositories").foregroundStyle(.secondary)
                }
            }

        }
    }

    // MARK: - Apps

    private var apps: [AppStoreApp] {
        let releases = store.releases
        let matching = releases.apps.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.bundleID.localizedCaseInsensitiveContains(search)
        }
        func released(_ app: AppStoreApp) -> Date {
            guard sort == .releaseDate else { return .distantPast }
            let repository = store.linkedRepository(for: app.id)
            return releases.appStatus(app.id, repository: repository)?.platforms.compactMap(\.releaseDate).max() ?? .distantPast
        }
        return matching.sorted { first, second in
            let a = released(first), b = released(second)
            return a != b ? a > b : first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    private var selectedApp: AppStoreApp? {
        store.releases.apps.first { $0.id == selectedAppID }
    }

    @ViewBuilder
    private var appList: some View {
        Group {
            if !store.releases.hasAppStoreCredentials, store.releases.apps.isEmpty {
                ContentUnavailableView {
                    Label("No App Store Account", systemImage: "key")
                } description: {
                    Text("Add an App Store Connect key to list your apps.")
                } actions: {
                    Button("Open Settings") { openSettings() }
                }
            } else {
                AppListView(store: store, apps: apps, selection: $selectedAppID)
                    .overlay {
                        if let appsError, store.releases.apps.isEmpty {
                            Text(appsError).foregroundStyle(.red).padding()
                        } else if store.releases.apps.isEmpty {
                            ProgressView("Loading apps…")
                        }
                    }
            }
        }
        .frame(maxHeight: .infinity)
        .task { await loadApps() }
    }

    @ViewBuilder
    private var appDetail: some View {
        if let app = selectedApp {
            if let repository = store.linkedRepository(for: app.id) {
                RepositoryDetailView(store: store, subscriptionManager: subscriptionManager, repository: repository)
                    .navigationTitle(app.name)
                    .navigationSubtitle(repository.path)
                    .task(id: repository.id) { store.selectRepository(repository) }
            } else {
                AppDetailView(store: store, app: app)
                    .id(app.id)
            }
        } else {
            ContentUnavailableView("Select an App", systemImage: "app.dashed")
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
                }
                .fixedSize()
                .disabled(store.isImportingRepository)
                Menu("Sort", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort By", selection: $sort) {
                        ForEach(RepositorySort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                .fixedSize()
                .help("Sorted by \(sort.rawValue.lowercased())")
                Spacer()
                if store.isImportingRepository || store.releases.isSyncing {
                    ProgressView().controlSize(.small)
                }
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task {
                        await store.refreshInBackground()
                        if tab == .apps { await loadApps() }
                    }
                }
                .labelStyle(.iconOnly)
                .help("Refresh remotes and release status")
            }
            .padding(10)
    }

    // MARK: - Groups

    private var groups: [RepositoryGroup] { store.releases.groups }

    /// A search or filter is active, so only groups with matches are worth showing.
    private var isNarrowed: Bool { !search.isEmpty || filter != .all }

    private var groupSections: some View {
        let repositories = repositories
        let grouped = Set(groups.flatMap(\.members))
        let others = repositories.filter { !grouped.contains($0.stableKey) }

        return Group {
            ForEach(groups) { group in
                let members = repositories.filter { group.members.contains($0.stableKey) }
                if !members.isEmpty || !isNarrowed {
                    Section(isExpanded: Binding(
                        get: { isNarrowed || !group.isCollapsed },
                        set: { expanded in update(group.id) { $0.isCollapsed = !expanded } }
                    )) {
                        rows(members)
                        if members.isEmpty {
                            Text("Drag repositories here")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .dropDestination(for: String.self) { keys, _ in move(keys, to: group.id) }
                        }
                    } header: {
                        header(group)
                    }
                }
            }
            if !others.isEmpty || !isNarrowed {
                Section {
                    rows(others)
                } header: {
                    Text("Other")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .dropDestination(for: String.self) { keys, _ in move(keys, to: nil) }
                }
            }
        }
    }

    private func header(_ group: RepositoryGroup) -> some View {
        Text(group.name)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { keys, _ in move(keys, to: group.id) }
            .contextMenu {
                Button("Rename Group…") { rename(group) }
                Button("Move Up") { store.releases.groups.shift(group.id, by: -1) }
                    .disabled(group.id == groups.first?.id)
                Button("Move Down") { store.releases.groups.shift(group.id, by: 1) }
                    .disabled(group.id == groups.last?.id)
                Divider()
                // Only the folder goes; its repositories stay in the list.
                Button("Delete Group", role: .destructive) {
                    store.releases.groups.removeAll { $0.id == group.id }
                }
            }
    }

    private func rows(_ repositories: [Repository]) -> some View {
        ForEach(repositories) { repository in
            row(repository)
                .tag(repository.id)
                .itemProvider { NSItemProvider(object: repository.stableKey as NSString) }
                .dropDestination(for: String.self) { keys, _ in
                    move(keys, to: groups.group(of: repository.stableKey)?.id)
                }
                .contextMenu {
                    groupMenu(repository)
                    Divider()
                    Button("Hide Repository") { store.releases.setHidden(true, for: repository) }
                    Button("Remove from List", role: .destructive) { store.removeRepository(repository) }
                }
        }
    }

    @ViewBuilder
    private func groupMenu(_ repository: Repository) -> some View {
        let current = groups.group(of: repository.stableKey)
        Menu("Move to Group") {
            ForEach(groups) { group in
                Button(group.name) { store.releases.groups.move(repository.stableKey, to: group.id) }
                    .disabled(group.id == current?.id)
            }
            if !groups.isEmpty { Divider() }
            Button("New Group…") { createGroup(with: repository) }
        }
        if let current {
            Button("Remove from “\(current.name)”") {
                store.releases.groups.move(repository.stableKey, to: nil)
            }
        }
    }

    /// Dropped text is only accepted if it names a listed repository.
    private func move(_ keys: [String], to groupID: RepositoryGroup.ID?) {
        for key in keys where store.repositories.contains(where: { $0.stableKey == key }) {
            store.releases.groups.move(key, to: groupID)
        }
    }

    private func createGroup(with repository: Repository? = nil) {
        guard let name = TextInputPrompt.request(
            title: "New Group",
            message: "Enter a name for the group.",
            placeholder: "Developer Tools",
            actionTitle: "Create"
        ) else { return }
        let group = RepositoryGroup(name: name)
        store.releases.groups.append(group)
        if let repository {
            store.releases.groups.move(repository.stableKey, to: group.id)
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
        update(group.id) { $0.name = name }
    }

    private func update(_ id: RepositoryGroup.ID, _ change: (inout RepositoryGroup) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&store.releases.groups[index])
    }

    private func row(_ repository: Repository) -> some View {
        HStack(spacing: 8) {
            RepositoryIconView(repository: repository, size: 28) {
                Image(systemName: repository.source.isRemote ? "network" : "folder")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(repository.name).lineLimit(1)
                if sort == .releaseDate, let released = store.releases.releaseDate(for: repository) {
                    Text("Released \(released.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.releases.status(for: repository)?.platforms ?? []) { platform in
                    if let version = platform.current {
                        HStack(spacing: 4) {
                            Image(systemName: version.symbolName)
                                .foregroundStyle(version.tint)
                                .accessibilityHidden(true)
                            Text("\(platform.platform.title) \(version.versionString) · \(version.stateTitle)")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            ReleaseBadge(store: store, repository: repository)
        }
        .help(repository.path)
    }
}

/// Unshipped commit count of a linked repository; empty otherwise.
struct ReleaseBadge: View {
    let store: GitMenuStore
    let repository: Repository

    var body: some View {
        let count = store.releases.unshippedCount(for: repository)
        if count > 0 {
            let detail = AppStorePlatform.allCases.compactMap { platform in
                store.releases.unshippedStates(for: repository)[platform]?.count.map { "\(platform.title): \($0)" }
            }.joined(separator: ", ")
            Text("↑\(count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 5)
                .background(Color.orange.opacity(0.2), in: Capsule())
                .help("Unshipped commits — \(detail)")
                .accessibilityLabel("Unshipped commits, \(detail)")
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
