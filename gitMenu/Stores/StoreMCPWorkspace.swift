#if os(macOS)
import Foundation

/// Answers agents from the same stores the windows use, and saves through them.
@MainActor
final class StoreMCPWorkspace: MCPWorkspace {
    private let store: GitMenuStore
    private let subscriptionManager: SubscriptionManager
    private var releases: ReleaseStore { store.releases }

    init(store: GitMenuStore, subscriptionManager: SubscriptionManager) {
        self.store = store
        self.subscriptionManager = subscriptionManager
    }

    // MARK: - What may be seen

    /// Right after launch, repositories and the plan's limits are still loading.
    private func ready() async throws {
        for _ in 0..<100 {
            if !store.isImportingRepository, subscriptionManager.hasCheckedEntitlements { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        // Better to answer with what is there than to keep the agent waiting.
    }

    private func requirePro() throws {
        guard subscriptionManager.isUnlimited else {
            throw MCPToolError("This operation requires Branches Pro.")
        }
    }

    private var openRepositories: [Repository] {
        store.visibleRepositories.filter { !store.isLocked($0) }
    }

    private func find(_ id: String) async throws -> Repository {
        try await ready()
        guard let repository = openRepositories.first(where: { $0.stableKey == id }) else {
            throw MCPToolError("No repository with this id. See list_repositories.")
        }
        return repository
    }

    private func isShown(_ appID: String) -> Bool {
        !releases.isAppHidden(appID) && !subscriptionManager.isAppLocked(appID, linked: releases.linkedApps)
    }

    /// The App Store link, unless the app is hidden or locked.
    private func mapping(_ repository: Repository) -> AppStoreMapping? {
        releases.mapping(for: repository).flatMap { isShown($0.appID) ? $0 : nil }
    }

    // MARK: - Repositories

    private func describe(_ repository: Repository) -> MCPRepository {
        let mapping = mapping(repository)
        return MCPRepository(
            id: repository.stableKey,
            name: repository.name,
            path: repository.path,
            source: repository.source.isRemote ? "hosted" : "local",
            webURL: repository.originWebURL,
            currentBranch: repository.currentBranchName,
            defaultBranch: repository.defaultBranchName,
            uncommittedChanges: repository.workingTreeStatus?.changeCount ?? 0,
            group: releases.groups.group(of: repository.stableKey)?.name,
            appID: mapping?.appID,
            appName: mapping?.appName,
            unshippedCommits: mapping == nil ? 0 : releases.unshippedCount(for: repository),
            openTasks: releases.plan(for: repository, appID: mapping?.appID).openCount
        )
    }

    func repositories() async throws -> [MCPRepository] {
        try await ready()
        return openRepositories.map(describe)
    }

    func repository(_ id: String) async throws -> MCPRepository {
        let repository = try await find(id)
        var result = describe(repository)
        result.branches = Set(repository.branches.map(\.name)).sorted()
        if mapping(repository) != nil { result.release = releases.status(for: repository) }
        return result
    }

    func commits(_ id: String, branch: String?, limit: Int) async throws -> [MCPCommit] {
        let repository = try await find(id)
        var arguments = ["log", "-n", String(limit), "--date=iso-strict", "--pretty=format:%H%x1f%an%x1f%ad%x1f%s%x1e"]
        if let branch {
            // Only listed names reach Git, so an argument cannot pose as an option.
            guard repository.branches.contains(where: { $0.name == branch }) else { throw MCPToolError("No such branch") }
            arguments.append((repository.source.isRemote ? "refs/remotes/origin/" : "refs/heads/") + branch)
        } else {
            arguments.append("--all")
        }
        arguments.append("--")

        let log = try await GitCommandRunner().string(arguments, in: repository.url)
        return log.split(separator: "\u{1E}").compactMap { record in
            let fields = record.trimmingCharacters(in: .newlines).split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            return fields.count == 4 ? MCPCommit(hash: fields[0], author: fields[1], date: fields[2], message: fields[3]) : nil
        }
    }

    func unshipped(_ id: String) async throws -> [MCPUnshipped] {
        let repository = try await find(id)
        guard mapping(repository) != nil else { throw MCPToolError("This repository is not linked to an App Store app.") }
        await releases.updateUnshipped([repository])
        return releases.unshippedStates(for: repository).sorted { $0.key.rawValue < $1.key.rawValue }.map { platform, state in
            switch state {
            case .noLiveRelease:
                MCPUnshipped(platform: platform.title, summary: "Not released yet")
            case let .releaseNotFound(tag, version):
                MCPUnshipped(platform: platform.title, summary: "No tag \(tag) or commit found for the release", releasedVersion: version)
            case let .branchNotFound(branch):
                MCPUnshipped(platform: platform.title, summary: "Branch not found", branch: branch)
            case let .commits(value):
                MCPUnshipped(
                    platform: platform.title, summary: "\(value.count) commits since \(value.base)",
                    releasedVersion: value.version, branch: value.branch, count: value.count,
                    commits: value.commits.map { MCPCommit(hash: $0.id, author: $0.author, date: $0.date, message: $0.message) }
                )
            }
        }
    }

    // MARK: - Plans

    private func owner(_ target: MCPPlanTarget) async throws -> (Repository?, String?) {
        switch target {
        case let .repository(id):
            let repository = try await find(id)
            return (repository, mapping(repository)?.appID)
        case let .app(appID):
            try await ready()
            guard releases.apps.contains(where: { $0.id == appID }), isShown(appID) else {
                throw MCPToolError("No app with this id. See list_apps.")
            }
            return (store.linkedRepository(for: appID), appID)
        }
    }

    func plan(_ target: MCPPlanTarget) async throws -> Plan {
        let (repository, appID) = try await owner(target)
        return releases.plan(for: repository, appID: appID)
    }

    func editPlan(_ target: MCPPlanTarget, _ change: @Sendable (inout Plan) throws -> Void) async throws -> Plan {
        try requirePro()
        let (repository, appID) = try await owner(target)
        var plan = releases.plan(for: repository, appID: appID)
        try change(&plan)
        releases.setPlan(plan, for: repository, appID: appID)
        releases.flushPlans()
        return plan
    }

    // MARK: - App Store

    func apps() async throws -> [MCPApp] {
        try await ready()
        if releases.apps.isEmpty, releases.hasAppStoreCredentials { try await releases.loadApps() }
        return releases.apps.filter { isShown($0.id) }.map { app in
            let repository = store.linkedRepository(for: app.id).flatMap { store.isLocked($0) ? nil : $0 }
            return MCPApp(id: app.id, name: app.name, bundleID: app.bundleID, repositoryID: repository?.stableKey,
                          release: releases.appStatus(app.id, repository: repository))
        }
    }

    func reviews(appID: String) async throws -> [MCPReview] {
        _ = try await owner(.app(appID))
        await releases.insights.loadReviews(appID)
        if let error = releases.insights.reviewErrors[appID] { throw MCPToolError(error) }
        // Reviewers' nicknames are left out; no task needs them.
        return (releases.insights.reviews[appID] ?? []).prefix(50).map {
            MCPReview(rating: $0.rating, title: $0.title, body: $0.body, territory: $0.territory, created: $0.created, reply: $0.response?.body)
        }
    }

    // MARK: - Issues

    private func remote(_ id: String) async throws -> RemoteRef {
        let repository = try await find(id)
        guard let ref = releases.remoteRef(repository) else { throw MCPToolError("This repository is not on a known Git server.") }
        return ref
    }

    private func describe(_ issue: RemoteIssue) -> MCPIssue {
        MCPIssue(number: issue.number, title: issue.title, state: issue.isOpen ? "open" : "closed", author: issue.author,
                 labels: issue.labels.map(\.name), commentCount: issue.commentCount, updated: issue.updated, url: issue.webURL)
    }

    func issues(_ id: String, open: Bool) async throws -> [MCPIssue] {
        let ref = try await remote(id)
        try await releases.loadIssues(ref, open: open)
        return (releases.issueList(ref, open: open) ?? []).prefix(100).map(describe)
    }

    func issue(_ id: String, number: Int) async throws -> MCPIssue {
        let ref = try await remote(id)
        var found: RemoteIssue?
        for open in [true, false] where found == nil {
            try await releases.loadIssues(ref, open: open)
            found = releases.issueList(ref, open: open)?.first { $0.number == number }
        }
        guard let found else { throw MCPToolError("No issue with this number among the recently updated ones.") }
        var result = describe(found)
        result.body = found.body
        result.comments = try await releases.comments(ref, issue: number).map {
            MCPIssue.Comment(author: $0.author, created: $0.created, body: $0.body)
        }
        return result
    }

    func createIssue(_ id: String, title: String, body: String) async throws -> MCPIssue {
        try requirePro()
        return describe(try await releases.createIssue(remote(id), title: title, body: body))
    }

    func comment(_ id: String, number: Int, body: String) async throws {
        try requirePro()
        try await releases.addComment(remote(id), issue: number, body: body)
    }

    func setIssue(_ id: String, number: Int, open: Bool) async throws -> MCPIssue {
        try requirePro()
        return describe(try await releases.setIssueOpen(remote(id), number: number, open: open))
    }
}
#endif
