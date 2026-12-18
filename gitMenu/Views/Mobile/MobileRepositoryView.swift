#if os(iOS)
import SwiftUI

/// Overview, History and Issues of one repository, read from its Git server and App Store Connect.
struct MobileRepositoryView: View {
    let releases: ReleaseStore
    let repository: Repository
    var opensWith = RepositoryDetailMode.overview

    @State private var mode = RepositoryDetailMode.overview
    @State private var isEditingMapping = false
    @State private var showsReviews = false
    @State private var branches: [String] = []
    @State private var branch = ""
    @State private var commits: [RemoteCommit] = []
    @State private var historyError: String?
    @State private var isLoadingHistory = false
    @State private var newRef: NewRef?
    @State private var showsRefs = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $mode) {
                // Architecture needs a local copy of the repository.
                ForEach(modes) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)

            switch mode {
            case .history: history
            case .plan:
                PlanView(releases: releases, repository: repository, appID: releases.mapping(for: repository)?.appID)
            case .assets:
                if let mapping = releases.mapping(for: repository) {
                    AppStoreAssetsPage(releases: releases, appID: mapping.appID, appName: mapping.appName, repository: repository)
                        .id(mapping.appID)
                }
            case .issues:
                if let remote {
                    IssuesView(releases: releases, remote: remote)
                }
            default: overview
            }
        }
        .navigationTitle(repository.name)
        .navigationBarTitleDisplayMode(.inline)
        // Reviews are part of the overview here.
        .onAppear {
            mode = opensWith == .reviews ? .overview : opensWith
            showsReviews = opensWith == .reviews
        }
        .toolbar {
            Link(destination: repository.url) { Label("Open on \(remote?.host.title ?? "the Web")", systemImage: "safari") }
        }
        .task {
            await releases.updateUnshipped([repository])
        }
        .sheet(isPresented: $isEditingMapping) {
            AppStoreMappingSheet(releases: releases, repository: repository.with(branches: branches))
        }
    }

    private var modes: [RepositoryDetailMode] {
        var modes: [RepositoryDetailMode] = [.overview, .history, .issues, .plan]
        if releases.hasAppStoreCredentials, releases.mapping(for: repository) != nil { modes.append(.assets) }
        return modes
    }

    private var remote: RemoteRef? {
        releases.remoteRef(repository)
    }

    // MARK: - Overview

    private var overview: some View {
        let mapping = releases.mapping(for: repository)
        return SectionColumns {
            AppOverviewCards(releases: releases, item: releases.sidebarItem(for: repository), appID: mapping?.appID) { destination in
                // Issues need a signed-in Git host.
                mode = destination == .issues && remote == nil ? .plan : destination
            } showReviews: {
                showsReviews = true
            }
        } content: {
            if let assistant = releases.assistantRepository(repository) {
                Section("Assistant") {
                    AssistantButton(releases: releases, repositories: [assistant], id: assistant.key)
                }
            }

            if let mapping {
                AppStorePanelView(releases: releases, repository: repository, mapping: mapping) { isEditingMapping = true }
                Section("Repository") {
                    NavigationLink("Unshipped Commits") {
                        Form {
                            UnshippedSections(releases: releases, repository: repository) { id, message, detail in
                                commitRow(id: id, message: message, detail: detail)
                            }
                        }
                        .navigationTitle("Unshipped Commits")
                    }
                }
            } else {
                Section("App Store") {
                    Button("Link App Store App…") { isEditingMapping = true }
                        .disabled(!releases.hasAppStoreCredentials)
                    if !releases.hasAppStoreCredentials {
                        Text("Add an App Store Connect key in Settings first.").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .sheet(isPresented: $showsReviews) {
            if let app = releases.apps.first(where: { $0.id == mapping?.appID }) {
                OverviewSheet(title: "Ratings & Reviews") {
                    Form { ReviewsSection(releases: releases, app: app) }
                }
            }
        }
        .refreshable {
            await CachingTransport.$asksServer.withValue(true) {
                await releases.synchronize([repository])
                await releases.updateUnshipped([repository])
            }
        }
        .task {
            if releases.hasAppStoreCredentials, releases.status(for: repository) == nil {
                await releases.synchronize([repository])
                await releases.updateUnshipped([repository])
            }
        }
    }

    // MARK: - History

    private var history: some View {
        List {
            if !branches.isEmpty {
                Picker("Branch", selection: $branch) {
                    ForEach(branches, id: \.self) { Text($0).tag($0) }
                }
            }
            if let historyError {
                Label(historyError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if isLoadingHistory {
                ProgressView().frame(maxWidth: .infinity)
            }
            ForEach(commits) { commit in
                commitRow(id: commit.sha, message: commit.subject, detail: "\(commit.author) · \(commit.day)")
                    .contextMenu { refMenu(commit.sha) }
                    .swipeActions {
                        if canWrite {
                            Button("Tag", systemImage: "tag") { newRef = NewRef(commit: commit.sha, isTag: true) }
                        }
                    }
            }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .bottom) {
            if canWrite {
                Button("Tags and Branches…", systemImage: "tag") { showsRefs = true }
                    .buttonStyle(.bordered)
                    .padding(8)
            }
        }
        .sheet(item: $newRef) { request in
            if let remote {
                NewRefSheet(
                    commit: request.commit,
                    isTag: request.isTag,
                    suggestions: request.isTag ? releases.tagSuggestions(for: repository) : []
                ) { name in
                    try await releases.createRef(remote, name: name, commit: request.commit, isTag: request.isTag)
                    await refsChanged()
                }
            }
        }
        .sheet(isPresented: $showsRefs) {
            if let remote {
                releases.refsSheet(for: remote, defaultBranch: repository.defaultBranchName) {
                    Task { await refsChanged() }
                }
            }
        }
        .refreshable { await CachingTransport.$asksServer.withValue(true) { await loadCommits() } }
        .task { await loadBranches() }
        .task(id: branch) { await loadCommits() }
    }

    private var canWrite: Bool {
        remote.map { releases.canWrite(to: $0.host) } ?? false
    }

    @ViewBuilder
    private func refMenu(_ commit: String) -> some View {
        if canWrite {
            Button("Add Tag…", systemImage: "tag") { newRef = NewRef(commit: commit, isTag: true) }
            Button("Create Branch Here…", systemImage: "arrow.triangle.branch") { newRef = NewRef(commit: commit, isTag: false) }
        }
    }

    private func refsChanged() async {
        let chosen = branch
        branches = []
        await loadBranches()
        if branches.contains(chosen) { branch = chosen } else { branch = branches.first ?? "" }
        await releases.updateUnshipped([repository])
    }

    private struct NewRef: Identifiable {
        let commit: String
        let isTag: Bool
        var id: String { "\(isTag)-\(commit)" }
    }

    private func loadBranches() async {
        guard branches.isEmpty, let remote else { return }
        do {
            var names = try await releases.remoteBranches(remote)
            var main = repository.defaultBranchName
            if main == nil { main = try await releases.remoteRepository(remote).defaultBranch }
            // The default branch leads, even beyond the first page of names.
            if let main {
                names.removeAll { $0 == main }
                names.insert(main, at: 0)
            }
            branches = names
            if branch.isEmpty { branch = names.first ?? "" }
        } catch {
            if !Task.isCancelled { historyError = error.localizedDescription }
        }
    }

    private func loadCommits() async {
        guard !branch.isEmpty, let remote else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        do {
            commits = try await releases.remoteCommits(remote, branch: branch)
            historyError = nil
        } catch {
            if !Task.isCancelled { historyError = error.localizedDescription }
        }
    }

    private func commitRow(id: String, message: String, detail: String) -> some View {
        Link(destination: RepositoryWebLinks.commit(id, base: repository.url)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(message).foregroundStyle(.primary).lineLimit(3)
                Text("\(String(id.prefix(7))) · \(detail)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private extension Repository {
    /// For the branch choice of the mapping sheet.
    func with(branches names: [String]) -> Repository {
        Repository(
            id: id, source: source, url: url, name: name, path: path, icon: icon,
            branches: names.map { GitBranch(name: $0, laneIndex: 0, color: .main) },
            commits: [], defaultBranchName: defaultBranchName, originWebURL: originWebURL, hasRemote: hasRemote
        )
    }
}
#endif
