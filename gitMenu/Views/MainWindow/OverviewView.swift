import AppKit
import SwiftUI

/// Git state of one repository plus, for linked ones, its App Store release.
struct OverviewView: View {
    @Bindable var store: GitMenuStore
    let repository: Repository

    @State private var isEditingMapping = false

    private var releases: ReleaseStore { store.releases }

    var body: some View {
        ScopedOverview(store: store, repositories: [repository], app: repository) { _ in
            showingDetails = true
        }
        .sheet(isPresented: $showingDetails) {
            details.frame(minWidth: 520, minHeight: 420)
        }
    }

    @State private var showingDetails = false

    private var details: some View {
        Form {
            if let mapping = releases.mapping(for: repository) {
                AppStorePanelView(store: store, repository: repository, mapping: mapping) {
                    isEditingMapping = true
                }
                unshippedSection
            }

            Section("Git") {
                LabeledContent("Current Branch", value: repository.currentBranchName ?? "Detached HEAD")
                if let status = repository.workingTreeStatus {
                    LabeledContent("Working Copy", value: status.summaryText)
                }
                LabeledContent("Branches") {
                    Text(repository.branches.map(\.name).joined(separator: ", "))
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                if let web = repository.originWebURL {
                    LabeledContent("Remote") {
                        Link(web.absoluteString, destination: web)
                    }
                }
            }

            Section("Recent Commits") {
                ForEach(repository.commits.prefix(10)) { commit in
                    commitRow(id: commit.id, message: commit.message, detail: "\(commit.author) · \(commit.dateText)")
                }
                if repository.commits.isEmpty {
                    Text("No commits").foregroundStyle(.secondary)
                }
            }

            if releases.mapping(for: repository) == nil, releases.hasAppStoreCredentials {
                Section {
                    Button("Link App Store App…") { isEditingMapping = true }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isEditingMapping) {
            AppStoreMappingSheet(store: store, repository: repository)
        }
        .task(id: repository.id) {
            await releases.updateUnshipped([repository])
        }
    }

    @ViewBuilder
    private var unshippedSection: some View {
        switch releases.unshippedState(for: repository) {
        case let .commits(unshipped):
            Section("Unshipped Commits (\(unshipped.count)) — \(unshipped.tag) to \(unshipped.branch)") {
                if let web = repository.originWebURL, unshipped.count > 0 {
                    Link("Compare on the Web", destination: RepositoryWebLinks.compare(from: unshipped.tag, to: unshipped.branch, base: web))
                }
                ForEach(unshipped.commits) { commit in
                    commitRow(id: commit.id, message: commit.message, detail: "\(commit.author) · \(commit.date)")
                }
                if unshipped.count > unshipped.commits.count {
                    Text("\(unshipped.count - unshipped.commits.count) older commits not shown").foregroundStyle(.secondary)
                }
                if unshipped.count == 0 {
                    Text("Everything on \(unshipped.branch) has shipped.").foregroundStyle(.secondary)
                }
            }
        case let .tagNotFound(tag):
            Section("Unshipped Commits") {
                Text("No tag “\(tag)” in this repository. Tag the released commit, fetch tags, or change the tag format.")
                    .foregroundStyle(.secondary)
            }
        case let .branchNotFound(branch):
            Section("Unshipped Commits") {
                Text("Branch “\(branch)” was not found.").foregroundStyle(.secondary)
            }
        case .noLiveRelease:
            Section("Unshipped Commits") {
                Text("No version is live on the App Store yet.").foregroundStyle(.secondary)
            }
        case nil:
            EmptyView()
        }
    }

    private func commitRow(id: String, message: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(id.prefix(7))
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(message).lineLimit(2).textSelection(.enabled)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let web = repository.originWebURL {
                Link(destination: RepositoryWebLinks.commit(id, base: web)) {
                    Image(systemName: "arrow.up.forward.square")
                }
                .accessibilityLabel("Open commit on the web")
            }
        }
    }
}

/// Both scopes read the same release cache. A missing app mapping must never
/// fall through to the vendor-wide proceeds calculation.
struct ScopedOverview: View {
    let store: GitMenuStore
    let repositories: [Repository]
    let app: Repository?
    let open: (Repository) -> Void
    @State private var showAll = false

    private func attention(_ repository: Repository) -> String? {
        if store.releases.errors[repository.stableKey] != nil {
            return String(localized: "Release refresh failed")
        }
        if let version = store.releases.status(for: repository)?.current,
           version.state.contains("REJECTED") || version.state == "INVALID_BINARY" {
            return "\(version.versionString) · \(version.stateTitle)"
        }
        if let count = store.releases.unshippedState(for: repository)?.count, count > 0 {
            return String(localized: "\(count) unshipped commits")
        }
        return nil
    }

    private func name(_ repository: Repository) -> String {
        store.releases.mapping(for: repository)?.appName ?? repository.name
    }

    var body: some View {
        let attentionRows = repositories.filter { attention($0) != nil }.sorted {
            priority($0) < priority($1)
        }
        Form {
            Section {
                if let app {
                    Label(name(app), systemImage: "app")
                    if let mapping = store.releases.mapping(for: app) { Text(mapping.platform.title) }
                } else {
                    Label("Portfolio Overview", systemImage: "square.grid.2x2")
                    Text("Visible repositories and linked apps").foregroundStyle(.secondary)
                }
            }
            Section("Needs attention") {
                ForEach(showAll ? attentionRows : Array(attentionRows.prefix(3))) { repository in
                    Button { open(repository) } label: {
                        LabeledContent(name(repository), value: attention(repository) ?? "")
                    }
                }
                if attentionRows.count > 3 {
                    Button(showAll ? "Show less" : "View all") { showAll.toggle() }
                }
                if attentionRows.isEmpty {
                    Text("No attention items in available data.")
                }
            }
            if let app {
                if let mapping = store.releases.mapping(for: app) {
                    ProceedsSection(releases: store.releases, mapping: mapping)
                } else {
                    Section("Annual proceeds") { Text("No App Store app linked.") }
                }
            } else {
                ProceedsSection(releases: store.releases, mapping: nil)
            }
            Section("Status") {
                ForEach(repositories) { repository in
                    Button { open(repository) } label: {
                        VStack(alignment: .leading) {
                            Text(name(repository))
                            if let current = store.releases.status(for: repository)?.current {
                                Label("\(current.versionString) · \(current.stateTitle)", systemImage: current.symbolName)
                            } else {
                                Text("Release status unavailable")
                            }
                            if let fetched = store.releases.status(for: repository)?.fetchedAt {
                                Text(fetched, style: .relative).font(.caption)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func priority(_ repository: Repository) -> Int {
        if let state = store.releases.status(for: repository)?.current?.state,
           state.contains("REJECTED") || state == "INVALID_BINARY" { return 0 }
        return store.releases.errors[repository.stableKey] == nil ? 2 : 1
    }
}
