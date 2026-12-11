#if os(iOS)
import SwiftUI

/// Overview, History and Issues of one repository, read from its Git server and App Store Connect.
struct MobileRepositoryView: View {
    let releases: ReleaseStore
    @Bindable var subscriptionManager: SubscriptionManager
    let repository: Repository

    @State private var mode = RepositoryDetailMode.overview
    @State private var isEditingMapping = false
    @State private var branches: [String] = []
    @State private var branch = ""
    @State private var commits: [RemoteCommit] = []
    @State private var historyError: String?
    @State private var isLoadingHistory = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $mode) {
                // Architecture needs a local copy of the repository.
                ForEach([RepositoryDetailMode.overview, .history, .issues]) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)

            switch mode {
            case .history: history
            case .issues:
                if let remote {
                    IssuesView(releases: releases, remote: remote)
                }
            default: overview
            }
        }
        .navigationTitle(repository.name)
        .navigationBarTitleDisplayMode(.inline)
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

    private var remote: RemoteRef? {
        releases.remoteRef(repository)
    }

    // MARK: - Overview

    private var overview: some View {
        Form {
            if let mapping = releases.mapping(for: repository) {
                AppStorePanelView(releases: releases, repository: repository, mapping: mapping) { isEditingMapping = true }
                AppInsightsSections(releases: releases, appID: mapping.appID)
            } else {
                Section("App Store") {
                    Button("Link App Store App…") { isEditingMapping = true }
                        .disabled(!releases.hasAppStoreCredentials)
                    if !releases.hasAppStoreCredentials {
                        Text("Add an App Store Connect key in Settings first.").foregroundStyle(.secondary)
                    }
                }
            }

            UnshippedSections(releases: releases, repository: repository) { id, message, detail in
                commitRow(id: id, message: message, detail: detail)
            }
        }
        .refreshable {
            await releases.synchronize([repository])
            await releases.updateUnshipped([repository])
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
            if !subscriptionManager.canUseRemoteFeatures {
                Button("Unlock Remote History") { _ = subscriptionManager.requestAccess(to: .browse) }
            } else {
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
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await loadCommits() }
        .task(id: subscriptionManager.canUseRemoteFeatures) { await loadBranches() }
        .task(id: branch) { await loadCommits() }
    }

    private func loadBranches() async {
        guard subscriptionManager.canUseRemoteFeatures, branches.isEmpty, let remote else { return }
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
        guard subscriptionManager.canUseRemoteFeatures, !branch.isEmpty, let remote else { return }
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
