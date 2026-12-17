import SwiftUI

enum SidebarSelection: Hashable {
    case dashboard
    case repository(UUID)
    /// An app without a repository here.
    case app(String)
}

enum SidebarFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case apps = "Apps"
    case unshipped = "Unshipped"

    var id: String { rawValue }
}

/// One entry of the sidebar: a repository, an app, or both when they are linked.
struct SidebarItem: Identifiable {
    let id: SidebarSelection
    let repository: Repository?
    let app: AppStoreApp?

    var name: String { app?.name ?? repository?.name ?? "" }
    /// What a group remembers the entry by.
    var key: String { repository?.stableKey ?? app.map { "app:" + $0.id } ?? "" }
    /// Includes the app's own key, from before it was linked.
    var keys: Set<String> { Set([key] + (app.map { ["app:" + $0.id] } ?? [])) }
}

/// The sidebar's folders and loose entries, searched, filtered and sorted.
struct SidebarList {
    var pinned: [SidebarItem] = []
    var groups: [(group: RepositoryGroup, items: [SidebarItem])] = []
    var loose: [SidebarItem] = []
    var new: [SidebarItem] = []
    var hidden: [SidebarItem] = []

    var isEmpty: Bool { groups.allSatisfy(\.items.isEmpty) && loose.isEmpty && new.isEmpty && hidden.isEmpty }
}

extension ReleaseStore {
    func sidebarItems(repositories: [Repository], apps: [AppStoreApp]) -> [SidebarItem] {
        let byID = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var linked: Set<String> = []
        let own = repositories.map { repository in
            let app = mapping(for: repository).flatMap { byID[$0.appID] }
            if let app { linked.insert(app.id) }
            return SidebarItem(id: .repository(repository.id), repository: repository, app: app)
        }
        return own + apps.filter { !linked.contains($0.id) }.map { SidebarItem(id: .app($0.id), repository: nil, app: $0) }
    }

    func sidebarList(
        _ items: [SidebarItem],
        search: String,
        filter: SidebarFilter,
        sort: AppSort,
        values: [String: Double]
    ) -> SidebarList {
        let matching = items.filter { item in
            let texts = [item.name, item.repository?.name, item.repository?.path, item.app?.bundleID].compactMap { $0 }
            guard search.isEmpty || texts.contains(where: { $0.localizedCaseInsensitiveContains(search) }) else { return false }
            switch filter {
            case .all: return true
            case .apps: return item.app != nil || item.repository.map { mapping(for: $0) != nil || !channels(for: $0).isEmpty } ?? false
            case .unshipped: return item.repository.map { unshippedCount(for: $0) > 0 } ?? false
            }
        }

        /// Highest first; entries without the figure follow by name.
        func value(_ item: SidebarItem) -> Double {
            var result: Double?
            switch sort {
            case .name: result = 0
            case .releaseDate:
                let date = item.repository.flatMap { releaseDate(for: $0) }
                    ?? item.app.flatMap { appStatus($0.id, repository: item.repository)?.platforms.compactMap(\.releaseDate).max() }
                result = date?.timeIntervalSinceReferenceDate
            case .revenue, .downloads: result = item.app.flatMap { values[$0.id] }
            }
            return result ?? -.greatestFiniteMagnitude
        }
        var ranked: [(item: SidebarItem, value: Double)] = []
        for item in matching { ranked.append((item, value(item))) }
        ranked.sort { (first: (item: SidebarItem, value: Double), second: (item: SidebarItem, value: Double)) -> Bool in
            if first.value != second.value { return first.value > second.value }
            return first.item.name.localizedStandardCompare(second.item.name) == .orderedAscending
        }
        var rest: [SidebarItem] = ranked.map { $0.item }
        let pinned = pinnedKeys.compactMap { key in rest.first { $0.keys.contains(key) } }
        var pinnedIDs = Set<SidebarSelection>()
        for item in pinned { pinnedIDs.insert(item.id) }
        rest.removeAll { pinnedIDs.contains($0.id) }

        func take(_ belongs: (SidebarItem) -> Bool) -> [SidebarItem] {
            let taken = rest.filter(belongs)
            rest.removeAll(where: belongs)
            return taken
        }
        var list = SidebarList()
        list.pinned = pinned
        list.hidden = take { item in item.app.map { isAppHidden($0.id) } ?? false }
        list.groups = groups.map { group in (group, take { !group.members.isDisjoint(with: $0.keys) }) }
        list.new = take { item in item.app.map { isUnreleased($0.id) } ?? false }
        list.loose = rest
        return list
    }

    /// `nil` takes the entry out of its group.
    func move(_ item: SidebarItem, to groupID: RepositoryGroup.ID?) {
        for key in item.keys { groups.move(key, to: nil) }
        if let groupID { groups.move(item.key, to: groupID) }
    }

    func group(of item: SidebarItem) -> RepositoryGroup? {
        groups.first { !$0.members.isDisjoint(with: item.keys) }
    }
}

/// Groups first, then loose entries, then the automatic folders.
struct SidebarFolders<Row: View>: View {
    let releases: ReleaseStore
    let list: SidebarList
    /// A search or filter is active: matches inside a closed folder would be missed.
    let isNarrowed: Bool
    var onRename: ((RepositoryGroup) -> Void)?
    /// Drops the dragged entries on a group, or outside of all groups for `nil`.
    var onDrop: ([String], RepositoryGroup.ID?) -> Void = { _, _ in }
    @ViewBuilder let row: (SidebarItem) -> Row

    @AppStorage("showsNewApps") private var showsNew = true
    @AppStorage("showsHiddenApps") private var showsHidden = false

    var body: some View {
        ForEach(list.groups, id: \.group.id) { entry in
            if !entry.items.isEmpty || !isNarrowed {
                groupFolder(entry.group, entry.items)
            }
        }
        ForEach(list.loose, content: row)
        folder("New Apps", "folder.badge.plus", list.new, isExpanded: $showsNew)
        folder("Hidden", "eye.slash", list.hidden, isExpanded: $showsHidden)
    }

    private func groupFolder(_ group: RepositoryGroup, _ items: [SidebarItem]) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { isNarrowed || !group.isCollapsed },
            set: { expanded in
                guard let index = releases.groups.firstIndex(where: { $0.id == group.id }) else { return }
                releases.groups[index].isCollapsed = !expanded
            }
        )) {
            ForEach(items, content: row)
            if items.isEmpty {
                Text("Drag repositories or apps here")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .selectionDisabled()
                    .dropDestination(for: String.self) { keys, _ in onDrop(keys, group.id) }
            }
        } label: {
            HStack {
                Label(group.name, systemImage: "folder")
                Spacer(minLength: 4)
                Text("\(items.count)").font(.caption).foregroundStyle(.secondary)
                Menu {
                    groupActions(group)
                } label: {
                    Label("Group Actions", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.borderless)
                .fixedSize()
            }
            .contentShape(Rectangle())
            .selectionDisabled()
            .dropDestination(for: String.self) { keys, _ in onDrop(keys, group.id) }
            .contextMenu { groupActions(group) }
        }
    }

    @ViewBuilder
    private func groupActions(_ group: RepositoryGroup) -> some View {
        if let onRename {
            Button("Rename Group…", systemImage: "pencil") { onRename(group) }
        }
        Button("Move Up", systemImage: "arrow.up") { releases.groups.shift(group.id, by: -1) }
            .disabled(group.id == releases.groups.first?.id)
        Button("Move Down", systemImage: "arrow.down") { releases.groups.shift(group.id, by: 1) }
            .disabled(group.id == releases.groups.last?.id)
        Divider()
        // Only the folder goes; its entries stay in the list.
        Button("Delete Group", systemImage: "trash", role: .destructive) {
            releases.groups.removeAll { $0.id == group.id }
        }
    }

    @ViewBuilder
    private func folder(_ title: String, _ symbol: String, _ items: [SidebarItem], isExpanded: Binding<Bool>) -> some View {
        if !items.isEmpty {
            DisclosureGroup(isExpanded: Binding(
                get: { isNarrowed || isExpanded.wrappedValue },
                set: { isExpanded.wrappedValue = $0 }
            )) {
                ForEach(items, content: row)
            } label: {
                Label(title, systemImage: symbol)
                    .badge(items.count)
                    .selectionDisabled()
            }
        }
    }
}

/// A repository and its app as one row.
struct SidebarItemRow: View {
    let releases: ReleaseStore
    let item: SidebarItem
    let sort: AppSort
    /// The figure the list is sorted by, for revenue and downloads.
    let value: Double?
    var isLoading = false
    var isLocked = false
    var isPinned = false

    var body: some View {
        HStack(spacing: 8) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1)
                    if isLocked {
                        Image(systemName: "lock").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("Locked")
                    }
                    if isLoading {
                        ProgressView().controlSize(.mini).accessibilityLabel("Fetching history")
                    }
                }
                if item.app != nil {
                    Text(item.repository?.name ?? "Not linked")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                AppRankingCaption(sort: sort, value: value)
                if sort == .releaseDate, let released = item.repository.flatMap({ releases.releaseDate(for: $0) }) {
                    Text("Released \(released.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let app = item.app, releases.isRemovedFromSale(app.id) {
                    RemovedFromSaleLabel()
                } else {
                    VersionLines(platforms: platforms)
                }
                if let repository = item.repository {
                    ChannelVersionLines(releases: releases, repository: repository)
                }
            }
            Spacer(minLength: 4)
            let open = releases.plan(for: item.repository, appID: item.app?.id).openCount
            if open > 0 {
                Label("\(open)", systemImage: "checklist")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(open) open tasks")
            }
            if let repository = item.repository {
                ReleaseBadge(releases: releases, repository: repository)
            }
        }
        .listRowBackground(isPinned ? Color.secondary.opacity(0.08) : nil)
        .accessibilityValue(isPinned ? "Pinned" : "")
    }

    private var platforms: [AppStorePlatformStatus] {
        let status = item.repository.flatMap { releases.status(for: $0) }
            ?? item.app.flatMap { releases.appStatus($0.id, repository: nil) }
        return status?.platforms ?? []
    }

    private var storeIcon: URL? {
        item.app.flatMap { releases.appIcons[$0.id] } ?? item.repository.flatMap { releases.storeIcon(for: $0) }
    }

    @ViewBuilder
    private var icon: some View {
        #if os(macOS)
        if let repository = item.repository {
            RepositoryIconView(repository: repository, size: 28, storeURL: storeIcon) {
                Image(systemName: repository.source.isRemote ? "network" : "folder")
                    .foregroundStyle(.secondary)
            }
        } else {
            AppIconView(url: storeIcon, repository: nil, size: 28)
        }
        #else
        if item.app != nil || storeIcon != nil {
            AppIconView(url: storeIcon, repository: nil, size: 32)
        } else {
            Image(systemName: "network").foregroundStyle(.secondary).frame(width: 32)
                .accessibilityHidden(true)
        }
        #endif
    }
}
