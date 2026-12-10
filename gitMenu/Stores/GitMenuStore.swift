#if os(macOS)
import Observation
import SwiftUI

@MainActor
@Observable
final class GitMenuStore {
    static let allBranchesName = "All Branches"
    /// Earlier versions use another key, so a copy of them cannot overwrite this list.
    static let repositoriesKey = "recentRepositoriesV2"

    var repositories: [Repository] {
        didSet {
            releases.adopt(repositories)
            releases.scheduleUnshippedUpdate(repositories)
        }
    }
    let releases: ReleaseStore
    var selectedRepositoryID: Repository.ID?
    var selectedBranchName: String = "All Branches"
    var importErrorMessage: String?
    var persistedRepositoriesData: Data {
        didSet { userDefaults.set(persistedRepositoriesData, forKey: Self.repositoriesKey) }
    }
    var isImportingRepository = false
    var importProgressText = "Loading repository..."
    var detailMode: RepositoryDetailMode = .overview
    /// `nil` shows the architecture of the current state.
    var architectureRevision: ArchitectureRevision?
    var comparisonRevision: ArchitectureRevision?

    private let service: GitServiceProtocol
    private let userDefaults = UserDefaults.standard
    private var backgroundRefreshTask: Task<Void, Never>?
    private let subscriptionManager: SubscriptionManager
    private var securityScopedPaths: Set<String> = []
    /// Saved repositories that could not be opened. They stay saved.
    private var unloaded: [UnloadedRepository] = []
    /// The saved bookmark of each folder, in case a new one cannot be made.
    private var bookmarks: [String: Data] = [:]
    private var isRestoringUnloaded = false
    private var refreshSignatures: [Repository.ID: String] = [:]
    private var repositoryChangeMonitor: RepositoryChangeMonitor?
    private var repositoryChangeDebounceTask: Task<Void, Never>?
    private var autoRefreshTask: Task<Void, Never>?
    private var repositoryViewVisibilityCount = 0
    private var isCheckingForRepositoryChanges = false

    init(
        service: GitServiceProtocol,
        subscriptionManager: SubscriptionManager,
        persistedRepositoriesData: Data = Data(),
        releases: ReleaseStore? = nil
    ) {
        self.releases = releases ?? ReleaseStore()
        self.service = service
        self.subscriptionManager = subscriptionManager
        self.persistedRepositoriesData = persistedRepositoriesData
        self.repositories = []
        self.selectedRepositoryID = nil

        restoreInitialRepositories(from: persistedRepositoriesData)
    }

    var visibleRepositories: [Repository] {
        repositories.filter { !releases.isHidden($0) }
    }

    var selectedRepository: Repository? {
        let visible = visibleRepositories
        return visible.first(where: { $0.id == selectedRepositoryID }) ?? visible.first
    }

    func linkedRepository(for appID: String) -> Repository? {
        visibleRepositories.first { releases.mapping(for: $0)?.appID == appID }
    }

    var selectedBranches: [GitBranch] {
        selectedRepository?.branches ?? []
    }

    var visibleCommits: [GitCommit] {
        selectedRepository?.commits ?? []
    }

    func showArchitecture(at revision: ArchitectureRevision?) {
        detailMode = .architecture
        architectureRevision = revision
        comparisonRevision = nil
    }

    func compareArchitecture(with revision: ArchitectureRevision) {
        detailMode = .architecture
        architectureRevision = nil
        comparisonRevision = revision
    }

    func selectRepository(_ repository: Repository) {
        if repository.id != selectedRepository?.id {
            architectureRevision = nil
            comparisonRevision = nil
        }
        selectedRepositoryID = repository.id
        selectedBranchName = Self.allBranchesName

        guard isRepositoryViewVisible else { return }
        updateRepositoryChangeMonitor()
        scheduleSelectedRepositoryRefresh(delay: .zero)
    }

    func selectBranch(_ branchName: String) {
        guard selectedBranchName != branchName else { return }
        selectedBranchName = branchName
        reloadSelectedRepository()
    }

    func refresh() {
        guard !repositories.isEmpty else {
            return
        }

        let canUseRemoteFeatures = subscriptionManager.canUseRemoteFeatures
        if !canUseRemoteFeatures,
           selectedRepository?.source.isRemote == true,
           !subscriptionManager.requestAccess(to: .refresh) {
            return
        }

        let repositories = self.repositories
        let selectedRepositoryID = selectedRepository?.id
        let activeBranchSelection = self.activeBranchSelection
        let service = self.service

        runBackgroundLoad(progressText: "Refreshing history...") { [weak self] in
            do {
                let refreshedRepositories = try await Task.detached(priority: .userInitiated) {
                    try repositories.map { repository in
                        if repository.source.isRemote, !canUseRemoteFeatures {
                            return repository
                        }

                        let branch = repository.id == selectedRepositoryID ? activeBranchSelection : nil
                        return try service.refreshRepository(repository, selectedBranch: branch)
                            .preservingIdentity(from: repository)
                    }
                }.value

                guard let self else { return }
                self.repositories = refreshedRepositories
                self.validateSelectedBranch()
                self.captureRefreshSignatures()
                self.persistRepositories()
                self.importErrorMessage = nil
            } catch {
                self?.importErrorMessage = error.localizedDescription
            }
        }
    }

    func refreshSelectedRepository() {
        guard let selectedRepositoryID = selectedRepository?.id,
              let repositoryIndex = repositories.firstIndex(where: { $0.id == selectedRepositoryID }) else {
            return
        }

        let repository = repositories[repositoryIndex]
        if repository.source.isRemote,
           !subscriptionManager.requestAccess(to: .refresh) {
            return
        }
        let selectedBranch = activeBranchSelection
        let service = self.service
        let progressText = repository.source.isRemote ? "Fetching remote history..." : "Refreshing history..."

        runBackgroundLoad(progressText: progressText) { [weak self] in
            do {
                let refreshedRepository = try await Task.detached(priority: .userInitiated) {
                    try service.refreshRepository(repository, selectedBranch: selectedBranch)
                        .preservingIdentity(from: repository)
                }.value

                guard let self,
                      let refreshedIndex = self.repositories.firstIndex(where: { $0.id == selectedRepositoryID }) else {
                    return
                }

                self.repositories[refreshedIndex] = refreshedRepository
                self.validateSelectedBranch()
                self.captureRefreshSignatures()
                self.persistRepositories()
                self.importErrorMessage = nil
            } catch {
                self?.importErrorMessage = error.localizedDescription
            }
        }
    }

    func addRepository(from url: URL) {
        guard !isImportingRepository else { return }

        let startedAccess = startAccessIfNeeded(for: url)
        let service = self.service

        runBackgroundLoad(progressText: "Loading repository...") { [weak self] in
            do {
                let repository = try await Task.detached(priority: .userInitiated) {
                    try service.openRepository(at: url, selectedBranch: nil)
                }.value

                guard let self else { return }
                _ = self.startAccessIfNeeded(for: repository.url)
                self.insertAndSelect(repository)
                self.captureRefreshSignatures()
                self.persistRepositories()
                self.importErrorMessage = nil
            } catch {
                guard let self else { return }
                if startedAccess {
                    self.stopAccess(for: url)
                }
                self.importErrorMessage = error.localizedDescription
            }
        }
    }

    func addRemoteRepository(from remoteURL: String) {
        guard !isImportingRepository else { return }
        guard subscriptionManager.requestAccess(to: .browse) else { return }

        let service = self.service

        runBackgroundLoad(progressText: "Fetching remote history...") { [weak self] in
            do {
                let repository = try await Task.detached(priority: .userInitiated) {
                    try service.openRemoteRepository(from: remoteURL, selectedBranch: nil)
                }.value

                guard let self else { return }
                self.insertAndSelect(repository)
                self.captureRefreshSignatures()
                self.persistRepositories()
                self.importErrorMessage = nil
            } catch {
                self?.importErrorMessage = error.localizedDescription
            }
        }
    }

    func cloneRepository(from remoteURL: String, into parentURL: URL) {
        guard !isImportingRepository else { return }
        guard subscriptionManager.requestAccess(to: .clone) else { return }

        let startedAccess = startAccessIfNeeded(for: parentURL)
        let service = self.service

        runBackgroundLoad(progressText: "Cloning repository...") { [weak self] in
            do {
                let repository = try await Task.detached(priority: .userInitiated) {
                    try service.cloneRepository(from: remoteURL, into: parentURL)
                }.value

                guard let self else { return }
                _ = self.startAccessIfNeeded(for: repository.url)
                self.insertAndSelect(repository)
                self.captureRefreshSignatures()
                self.persistRepositories()
                self.importErrorMessage = nil
            } catch {
                guard let self else { return }
                if startedAccess {
                    self.stopAccess(for: parentURL)
                }
                self.importErrorMessage = error.localizedDescription
            }
        }
    }

    func removeRepository(_ repository: Repository) {
        guard let index = repositories.firstIndex(where: { $0.id == repository.id }) else {
            return
        }

        let removed = repositories.remove(at: index)
        if !repositories.contains(where: { $0.stableKey == removed.stableKey }) {
            releases.removeFromLibrary(removed.stableKey)
        }
        bookmarks[removed.url.standardizedFileURL.path] = nil

        if case .local = removed.source {
            stopAccess(for: removed.url)
        }

        refreshSignatures.removeValue(forKey: removed.id)

        if selectedRepositoryID == removed.id {
            selectedRepositoryID = repositories.first?.id
            selectedBranchName = Self.allBranchesName
        }

        persistRepositories()

        if isRepositoryViewVisible {
            updateRepositoryChangeMonitor()
            scheduleSelectedRepositoryRefresh(delay: .zero)
        }
    }

    func commitWorkingTree(message: String) {
        guard let repository = selectedRepository else { return }
        performRepositoryMutation(progressText: "Creating commit...", repository: repository) { service, repository in
            try service.commitAll(in: repository, message: message)
        }
    }

    func pullSelectedRepository() {
        guard let repository = selectedRepository else { return }
        guard subscriptionManager.requestAccess(to: .pull) else { return }
        let branch = repository.currentBranchName ?? "current branch"
        performRepositoryMutation(progressText: "Pulling \(branch)...", repository: repository) { service, repository in
            try service.pull(repository)
        }
    }

    func pushSelectedRepository() {
        guard let repository = selectedRepository else { return }
        guard subscriptionManager.requestAccess(to: .push) else { return }
        let branch = repository.currentBranchName ?? "current branch"
        performRepositoryMutation(progressText: "Pushing \(branch)...", repository: repository) { service, repository in
            try service.push(repository)
        }
    }

    func push(commitID: String, to branch: String) {
        guard let repository = selectedRepository else { return }
        guard subscriptionManager.requestAccess(to: .pushCommit) else { return }
        performRepositoryMutation(
            progressText: "Pushing \(String(commitID.prefix(7))) to \(branch)...",
            repository: repository
        ) { service, repository in
            try service.push(commitID: commitID, to: branch, in: repository)
        }
    }

    func checkout(branch: String) {
        guard let repository = selectedRepository else { return }
        performRepositoryMutation(progressText: "Checking out \(branch)...", repository: repository) { service, repository in
            try service.checkout(branch: branch, in: repository)
        }
    }

    func merge(branch: String) {
        guard let repository = selectedRepository else { return }
        performRepositoryMutation(progressText: "Merging \(branch)...", repository: repository) { service, repository in
            try service.merge(branch: branch, into: repository)
        }
    }

    func cherryPick(commitID: String) {
        guard let repository = selectedRepository else { return }
        performRepositoryMutation(progressText: "Cherry-picking commit...", repository: repository) { service, repository in
            try service.cherryPick(commitID: commitID, in: repository)
        }
    }

    func createBranch(named branch: String, from commitID: String) {
        guard let repository = selectedRepository else { return }
        performRepositoryMutation(progressText: "Creating branch...", repository: repository) { service, repository in
            try service.createBranch(named: branch, from: commitID, in: repository)
        }
    }

    /// Asks for a tag name, offering the App Store submissions, and tags the commit.
    func promptForTag(on commitID: String) {
        guard let repository = selectedRepository, !repository.source.isRemote, !isImportingRepository else { return }
        let mapping = releases.mapping(for: repository)
        let suggestions = mapping.flatMap { releases.status(for: repository)?.tagSuggestions(for: $0) } ?? []

        guard let request = ReleaseTagPrompt.request(
            commit: commitID,
            suggestions: suggestions,
            existingTags: service.tagNames(in: repository),
            canPush: repository.hasRemote
        ) else { return }

        // Without remote features the tag is still created locally.
        let push = request.push && subscriptionManager.requestAccess(to: .push)
        performRepositoryMutation(progressText: "Tagging \(commitID.prefix(7))...", repository: repository) { service, repository in
            try service.createTag(named: request.name, at: commitID, push: push, in: repository)
        }
    }

    func pullRequestURL(for sourceBranch: String) -> URL? {
        guard let repository = selectedRepository else { return nil }
        return service.pullRequestURL(for: repository, sourceBranch: sourceBranch)
    }

    func clearImportError() {
        importErrorMessage = nil
    }

    /// Remote repositories wait for the subscription check; folders may be back.
    private func restoreUnloaded() async {
        guard !isRestoringUnloaded, !unloaded.isEmpty else { return }
        isRestoringUnloaded = true
        defer { isRestoringUnloaded = false }

        let references = unloaded.compactMap(\.resolved)
        let service = self.service
        let includeRemote = subscriptionManager.canUseRemoteFeatures
        let restored = await Task.detached(priority: .utility) {
            Self.loadPersistedRepositories(from: references, service: service, includeRemoteRepositories: includeRemote)
        }.value

        for repository in restored.repositories where !repositories.contains(where: { $0.pathKey == repository.pathKey }) {
            repositories.append(repository)
        }
        unloaded.removeAll { item in repositories.contains { item.matches($0) } }
    }

    func repositoryViewDidAppear() {
        Task { await restoreUnloaded() }
        repositoryViewVisibilityCount += 1
        guard repositoryViewVisibilityCount == 1 else { return }

        updateRepositoryChangeMonitor()
        startAutoRefresh()
        scheduleSelectedRepositoryRefresh(delay: .zero)
    }

    func repositoryViewDidDisappear() {
        repositoryViewVisibilityCount = max(0, repositoryViewVisibilityCount - 1)
        guard !isRepositoryViewVisible else { return }

        repositoryChangeMonitor?.stopMonitoring()
        repositoryChangeMonitor = nil
        repositoryChangeDebounceTask?.cancel()
        repositoryChangeDebounceTask = nil
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
    }

    // MARK: - Background refresh

    /// Refreshes once now and then at the configured interval. Restart after changing it.
    func startBackgroundRefresh() {
        backgroundRefreshTask?.cancel()
        backgroundRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = AppPreferences.refreshInterval
                guard interval > 0 else { return }
                await self?.refreshInBackground()
                try? await Task.sleep(for: .seconds(interval * 60))
            }
        }
    }

    /// Fetches remotes, GitHub metadata and App Store status without blocking the UI.
    func refreshInBackground() async {
        let service = self.service
        await restoreUnloaded()
        if subscriptionManager.canUseRemoteFeatures {
            for repository in visibleRepositories where repository.source.isRemote {
                let refreshed = try? await Task.detached(priority: .utility) {
                    try service.refreshRepository(repository, selectedBranch: nil).preservingIdentity(from: repository)
                }.value
                guard let refreshed, !Task.isCancelled,
                      repository.id != selectedRepositoryID || selectedBranchName == Self.allBranchesName,
                      let index = repositories.firstIndex(where: { $0.id == repository.id }) else { continue }
                repositories[index] = refreshed
            }
        }
        await releases.refreshGitHub(repositories)
        // Only once the Apps list has been opened.
        if !releases.apps.isEmpty { try? await releases.loadApps() }
        await releases.synchronize(visibleRepositories)
        await releases.updateUnshipped(visibleRepositories)
    }

    @discardableResult
    private func startAccessIfNeeded(for url: URL) -> Bool {
        let standardizedPath = url.standardizedFileURL.path

        if securityScopedPaths.contains(standardizedPath) {
            return false
        }

        let started = url.startAccessingSecurityScopedResource()
        if started {
            securityScopedPaths.insert(standardizedPath)
        }

        return started
    }

    private func stopAccess(for url: URL) {
        let standardizedPath = url.standardizedFileURL.path
        guard securityScopedPaths.contains(standardizedPath) else { return }

        url.stopAccessingSecurityScopedResource()
        securityScopedPaths.remove(standardizedPath)
    }

    private var activeBranchSelection: String? {
        selectedBranchName == Self.allBranchesName ? nil : selectedBranchName
    }

    private func persistRepositories() {
        unloaded.removeAll { item in repositories.contains { item.matches($0) } }
        let references = repositories.compactMap { repository -> PersistedRepositoryReference? in
            switch repository.source {
            case .local:
                let path = repository.url.standardizedFileURL.path
                guard let bookmarkData = (try? repository.url.bookmarkData(
                    options: [.withSecurityScope],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )) ?? bookmarks[path] else {
                    return nil
                }

                return .local(bookmarkData: bookmarkData)
            case let .remote(remoteURL):
                return .remote(remoteURL: remoteURL)
            }
        } + unloaded.map(\.reference)

        persistedRepositoriesData = (try? JSONEncoder().encode(references)) ?? Data()
    }

    private func reloadSelectedRepository() {
        guard let selectedRepositoryID = selectedRepository?.id,
              let repositoryIndex = repositories.firstIndex(where: { $0.id == selectedRepositoryID }) else {
            return
        }

        let repository = repositories[repositoryIndex]
        if repository.source.isRemote,
           !subscriptionManager.requestAccess(to: .refresh) {
            return
        }

        let selectedBranch = activeBranchSelection
        let service = self.service

        runBackgroundLoad(progressText: "Refreshing history...") { [weak self] in
            do {
                let refreshedRepository = try await Task.detached(priority: .userInitiated) {
                    try service.refreshRepository(repository, selectedBranch: selectedBranch)
                        .preservingIdentity(from: repository)
                }.value

                guard let self,
                      let refreshedIndex = self.repositories.firstIndex(where: { $0.id == selectedRepositoryID }) else {
                    return
                }

                self.repositories[refreshedIndex] = refreshedRepository
                self.validateSelectedBranch()
                self.captureRefreshSignatures()
                self.importErrorMessage = nil
            } catch {
                self?.importErrorMessage = error.localizedDescription
            }
        }
    }

    private func performRepositoryMutation(
        progressText: String,
        repository: Repository,
        action: @escaping @Sendable (GitServiceProtocol, Repository) throws -> Repository
    ) {
        let service = self.service
        let selectedRepositoryID = repository.id

        runBackgroundLoad(progressText: progressText) { [weak self] in
            do {
                let refreshedRepository = try await Task.detached(priority: .userInitiated) {
                    try action(service, repository)
                        .preservingIdentity(from: repository)
                }.value

                guard let self else { return }

                if let repositoryIndex = self.repositories.firstIndex(where: { $0.id == selectedRepositoryID }) {
                    self.repositories[repositoryIndex] = refreshedRepository
                } else {
                    self.insertAndSelect(refreshedRepository)
                }

                self.selectedRepositoryID = refreshedRepository.id
                self.validateSelectedBranch()
                self.captureRefreshSignatures()
                self.persistRepositories()
                self.importErrorMessage = nil
            } catch {
                self?.importErrorMessage = error.localizedDescription
            }
        }
    }

    private func insertAndSelect(_ repository: Repository) {
        if let existingIndex = repositories.firstIndex(where: { existingRepository in
            switch (existingRepository.source, repository.source) {
            case (.local, .local):
                return existingRepository.url == repository.url
            case let (.remote(existingURL), .remote(newURL)):
                return existingURL == newURL
            default:
                return false
            }
        }) {
            repositories[existingIndex] = repository
        } else {
            repositories.insert(repository, at: 0)
        }

        releases.addToLibrary(repository)
        releases.setHidden(false, for: repository)
        selectedRepositoryID = repository.id
        selectedBranchName = Self.allBranchesName

        if isRepositoryViewVisible {
            updateRepositoryChangeMonitor()
            scheduleSelectedRepositoryRefresh(delay: .zero)
        }
    }

    private func validateSelectedBranch() {
        guard selectedBranchName != Self.allBranchesName,
              let repository = selectedRepository,
              !repository.branches.contains(where: { $0.name == selectedBranchName }) else {
            return
        }

        selectedBranchName = Self.allBranchesName
    }

    private func runBackgroundLoad(
        progressText: String,
        operation: @escaping @MainActor () async -> Void
    ) {
        guard !isImportingRepository else { return }

        isImportingRepository = true
        importProgressText = progressText

        Task { @MainActor in
            await operation()
            self.isImportingRepository = false
        }
    }

    private var isRepositoryViewVisible: Bool {
        repositoryViewVisibilityCount > 0
    }

    private func updateRepositoryChangeMonitor() {
        repositoryChangeMonitor?.stopMonitoring()
        repositoryChangeMonitor = nil

        guard isRepositoryViewVisible,
              let repository = selectedRepository,
              !repository.source.isRemote else {
            return
        }

        let monitor = RepositoryChangeMonitor { [weak self] in
            self?.scheduleSelectedRepositoryRefresh()
        }
        repositoryChangeMonitor = monitor
        monitor.startMonitoring(repository.url)
    }

    private func startAutoRefresh() {
        autoRefreshTask?.cancel()
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshSelectedRepositoryIfNeeded()

                do {
                    try await Task.sleep(for: .seconds(3))
                } catch {
                    return
                }
            }
        }
    }

    private func scheduleSelectedRepositoryRefresh(delay: Duration = .milliseconds(250)) {
        repositoryChangeDebounceTask?.cancel()
        repositoryChangeDebounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }

            guard let self else { return }
            await self.refreshSelectedRepositoryIfNeeded()
        }
    }

    private func refreshSelectedRepositoryIfNeeded() async {
        guard isRepositoryViewVisible,
              !isImportingRepository,
              !isCheckingForRepositoryChanges,
              let repository = selectedRepository,
              !repository.source.isRemote else {
            return
        }

        isCheckingForRepositoryChanges = true
        defer { isCheckingForRepositoryChanges = false }

        let service = self.service
        let activeBranchSelection = self.activeBranchSelection
        let existingSignature = refreshSignatures[repository.id]
        let selectedRepositoryID = repository.id

        do {
            let newSignature = try await Task.detached(priority: .utility) {
                try service.refreshSignature(for: repository)
            }.value

            guard newSignature != existingSignature else {
                return
            }

            let refreshedRepository = try await Task.detached(priority: .userInitiated) {
                try service.refreshRepository(repository, selectedBranch: activeBranchSelection)
                    .preservingIdentity(from: repository)
            }.value

            guard let repositoryIndex = repositories.firstIndex(where: { $0.id == selectedRepositoryID }) else {
                return
            }

            repositories[repositoryIndex] = refreshedRepository
            if let newSignature {
                refreshSignatures[selectedRepositoryID] = newSignature
            } else {
                refreshSignatures.removeValue(forKey: selectedRepositoryID)
            }
            validateSelectedBranch()
        } catch {
            // Automatic refresh is best-effort and should not interrupt the user.
        }
    }

    private func captureRefreshSignatures() {
        var signatures: [Repository.ID: String] = [:]

        for repository in repositories where !repository.source.isRemote {
            if let signature = try? service.refreshSignature(for: repository) {
                signatures[repository.id] = signature
            }
        }

        refreshSignatures = signatures
    }

    private func restoreInitialRepositories(from persistedRepositoriesData: Data) {
        guard !persistedRepositoriesData.isEmpty else {
            let loadedRepositories = service.loadRepositories()
            repositories = loadedRepositories
            selectedRepositoryID = loadedRepositories.first?.id
            captureRefreshSignatures()
            startBackgroundRefresh()
            return
        }

        isImportingRepository = true
        importProgressText = "Loading repositories..."

        let service = self.service
        let resolved = resolvePersistedReferences(from: persistedRepositoriesData)
        let resolvedReferences = resolved.compactMap(\.resolved)
        let includeRemoteRepositories = subscriptionManager.canUseRemoteFeatures

        Task { [weak self] in
            let restored = await Task.detached(priority: .userInitiated) {
                Self.loadPersistedRepositories(
                    from: resolvedReferences,
                    service: service,
                    includeRemoteRepositories: includeRemoteRepositories
                )
            }.value

            guard let self else { return }

            self.repositories = restored.repositories.isEmpty ? service.loadRepositories() : restored.repositories
            self.unloaded = resolved.filter { item in !self.repositories.contains { item.matches($0) } }
            self.selectedRepositoryID = self.repositories.first?.id
            self.captureRefreshSignatures()
            self.isImportingRepository = false
            self.startBackgroundRefresh()

            if self.isRepositoryViewVisible {
                self.updateRepositoryChangeMonitor()
                self.scheduleSelectedRepositoryRefresh(delay: .zero)
            }
        }
    }

    /// Every saved reference, including those whose folder cannot be found right now.
    private func resolvePersistedReferences(from persistedRepositoriesData: Data) -> [UnloadedRepository] {
        let references: [PersistedRepositoryReference]

        if let decodedReferences = try? JSONDecoder().decode([PersistedRepositoryReference].self, from: persistedRepositoriesData) {
            references = decodedReferences
        } else if let bookmarks = try? JSONDecoder().decode([PersistedRepositoryBookmark].self, from: persistedRepositoriesData) {
            references = bookmarks.map { PersistedRepositoryReference.local(bookmarkData: $0.bookmarkData) }
        } else {
            return []
        }

        return references.map { reference in
            switch reference {
            case let .local(bookmarkData):
                var isStale = false

                guard let url = try? URL(
                    resolvingBookmarkData: bookmarkData,
                    options: [.withSecurityScope],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ) else {
                    return UnloadedRepository(reference: reference, resolved: nil)
                }

                _ = startAccessIfNeeded(for: url)
                bookmarks[url.standardizedFileURL.path] = bookmarkData
                return UnloadedRepository(reference: reference, resolved: .local(url))
            case let .remote(remoteURL):
                return UnloadedRepository(reference: reference, resolved: .remote(remoteURL))
            }
        }
    }

    nonisolated private static func loadPersistedRepositories(
        from references: [ResolvedPersistedReference],
        service: GitServiceProtocol,
        includeRemoteRepositories: Bool
    ) -> RestoredRepositories {
        var restoredRepositories: [Repository] = []

        for reference in references {
            switch reference {
            case let .local(url):
                if let repository = try? service.openRepository(at: url, selectedBranch: nil) {
                    restoredRepositories.append(repository)
                }
            case let .remote(remoteURL):
                guard includeRemoteRepositories else {
                    continue
                }

                // The cached copy opens instantly; the background refresh fetches afterwards.
                if let repository = (try? service.openCachedRemoteRepository(from: remoteURL))
                    ?? (try? service.openRemoteRepository(from: remoteURL, selectedBranch: nil)) {
                    restoredRepositories.append(repository)
                }
            }
        }

        return RestoredRepositories(repositories: restoredRepositories)
    }

}

private enum PersistedRepositoryReference: Codable {
    case local(bookmarkData: Data)
    case remote(remoteURL: String)

    private enum CodingKeys: String, CodingKey {
        case kind
        case bookmarkData
        case remoteURL
    }

    private enum Kind: String, Codable {
        case local
        case remote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)

        switch kind {
        case .local:
            self = .local(bookmarkData: try container.decode(Data.self, forKey: .bookmarkData))
        case .remote:
            self = .remote(remoteURL: try container.decode(String.self, forKey: .remoteURL))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case let .local(bookmarkData):
            try container.encode(Kind.local, forKey: .kind)
            try container.encode(bookmarkData, forKey: .bookmarkData)
        case let .remote(remoteURL):
            try container.encode(Kind.remote, forKey: .kind)
            try container.encode(remoteURL, forKey: .remoteURL)
        }
    }
}

private struct PersistedRepositoryBookmark: Codable {
    let bookmarkData: Data
}

private enum ResolvedPersistedReference: Sendable {
    case local(URL)
    case remote(String)
}

/// A saved reference and, if its bookmark still resolves, what it points to.
private struct UnloadedRepository {
    let reference: PersistedRepositoryReference
    let resolved: ResolvedPersistedReference?

    func matches(_ repository: Repository) -> Bool {
        switch (resolved, repository.source) {
        case let (.local(url), .local):
            return url.standardizedFileURL.path == repository.url.standardizedFileURL.path
        case let (.remote(remoteURL), .remote(loadedURL)):
            return remoteURL == loadedURL
        default:
            return false
        }
    }
}

nonisolated private struct RestoredRepositories: Sendable {
    let repositories: [Repository]
}
#endif
