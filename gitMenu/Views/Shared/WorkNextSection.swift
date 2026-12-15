import SwiftUI

/// The open work of some entries, ready to rank, and where each item opens.
struct WorkNextSource {
    var entries: [WorkNextEntry] = []
    var destinations: [String: (item: SidebarItem, mode: RepositoryDetailMode)] = [:]
    /// `false` while an issue list is not loaded, so counts are not presented as complete.
    var isComplete = true
}

extension ReleaseStore {
    /// One entry for a repository, with its linked App Store app, as the overviews scope work.
    func sidebarItem(for repository: Repository) -> SidebarItem {
        let app = mapping(for: repository).flatMap { mapping in apps.first { $0.id == mapping.appID } }
        return SidebarItem(id: .repository(repository.id), repository: repository, app: app)
    }

    /// Reads cached plan, triage and issue state only; it makes no requests.
    func workNextSource(for items: [SidebarItem]) -> WorkNextSource {
        var source = WorkNextSource()
        for item in items {
            let focus = item.repository.map(self.focus(for:))?.category ?? .unclassified
            let plan = self.plan(for: item.repository, appID: item.app?.id)
            for (index, task) in plan.tasks.enumerated() where !task.isDone {
                let id = "plan:\(item.key):\(task.id)"
                source.entries.append(WorkNextEntry(id: id, scope: item.key, title: task.title, triage: task.triage, order: index, focus: focus))
                source.destinations[id] = (item, .plan)
            }
            guard let repository = item.repository, let remote = remoteRef(repository), login(for: remote.host) != nil else { continue }
            guard let issues = issueList(remote, open: true) else { source.isComplete = false; continue }
            for (index, issue) in issues.enumerated() {
                let triage = self.triage(for: RemoteIssueTriageKey(repository: repository.stableKey, number: issue.number))
                let id = "issue:\(remote.id):\(issue.number)"
                source.entries.append(WorkNextEntry(id: id, scope: item.key, title: issue.title, triage: triage, order: index, focus: focus))
                source.destinations[id] = (item, .issues)
            }
        }
        return source
    }
}

/// The short "what should I work on now" list, for the whole portfolio or for one app.
/// Both overviews, on every platform, use this view so ranking and wording never diverge.
struct WorkNextSection: View {
    let releases: ReleaseStore
    /// The entries in scope: all visible items for the portfolio, one for an app.
    let items: [SidebarItem]
    var limit = 3
    let open: (SidebarItem, RepositoryDetailMode) -> Void

    @State private var showsPriorities = false

    /// Work Next for one app, limited to its own plan and issues.
    init(releases: ReleaseStore, repository: Repository, open: @escaping (SidebarItem, RepositoryDetailMode) -> Void) {
        self.init(releases: releases, items: [releases.sidebarItem(for: repository)], open: open)
    }

    init(releases: ReleaseStore, items: [SidebarItem], limit: Int = 3, open: @escaping (SidebarItem, RepositoryDetailMode) -> Void) {
        self.releases = releases; self.items = items; self.limit = limit; self.open = open
    }

    var body: some View {
        let source = releases.workNextSource(for: items)
        let ranked = WorkNextRanking.rank(source.entries, limit: limit)
        Section("Work Next") {
            if ranked.isEmpty {
                Text(source.isComplete ? "Triage work in Issues or Plan to build this shortlist." : "Issues are still loading, so this shortlist may be incomplete.")
                    .foregroundStyle(.secondary)
            }
            ForEach(ranked) { entry in
                if let destination = source.destinations[entry.id] {
                    WorkNextRow(releases: releases, entry: entry, item: destination.item) { open(destination.item, destination.mode) }
                }
            }
            if !ranked.isEmpty {
                Text(source.isComplete
                     ? "Ranked from local priority and estimates; blocked or incomplete sources are not treated as ready."
                     : "Some issue lists are not loaded yet, so this shortlist may be incomplete.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            if !source.entries.isEmpty {
                Button("View All Priorities", systemImage: "list.bullet.rectangle") { showsPriorities = true }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("workNext.viewAll")
                    .sheet(isPresented: $showsPriorities) {
                        PrioritiesView(releases: releases, items: items) { item, mode in
                            showsPriorities = false
                            open(item, mode)
                        }
                    }
            }
        }
    }
}

private struct WorkNextRow: View {
    let releases: ReleaseStore
    let entry: WorkNextEntry
    let item: SidebarItem
    var detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).lineLimit(2)
                Text(detail ?? "\(item.name) · \(entry.reason ?? "") · \(entry.focus.displayName)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workNext.row")
    }
}

/// All open work across the entries in scope, through a few overlapping lenses.
struct PrioritiesView: View {
    let releases: ReleaseStore
    let items: [SidebarItem]
    let open: (SidebarItem, RepositoryDetailMode) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var lens = WorkLens.workNext
    @State private var search = ""

    var body: some View {
        let source = releases.workNextSource(for: items)
        let shown = WorkNextRanking.items(in: lens, from: source.entries)
            .filter { search.isEmpty || $0.title.localizedStandardContains(search) }
        NavigationStack {
            List {
                Section {
                    Picker("Lens", selection: $lens) {
                        ForEach(WorkLens.allCases) { candidate in
                            // Counts are only shown when every source is loaded.
                            let count = WorkNextRanking.items(in: candidate, from: source.entries).count
                            Text(source.isComplete ? "\(candidate.title) (\(count))" : candidate.title).tag(candidate)
                        }
                    }
                    if !source.isComplete {
                        Label("Some issue lists are not loaded, so this list may be incomplete.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    if shown.isEmpty {
                        Text("Nothing here.").foregroundStyle(.secondary)
                    }
                    ForEach(shown) { entry in
                        if let destination = source.destinations[entry.id] {
                            WorkNextRow(releases: releases, entry: entry, item: destination.item,
                                        detail: "\(destination.item.name) · \(entry.triage.priority.title) · \(entry.focus.displayName)") {
                                open(destination.item, destination.mode)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Priorities")
            .searchable(text: $search)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 420, minHeight: 480)
    }
}
