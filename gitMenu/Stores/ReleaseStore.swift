import Foundation
import Observation
import UserNotifications

/// Shared state behind the menu bar, main window and Settings: repository visibility,
/// GitHub account, App Store links and their cached statuses.
@MainActor
@Observable
final class ReleaseStore {
    private enum Secret {
        static let github = "github-token"
        static let appStore = "app-store-connect"
    }

    private struct State: Codable {
        var mappings: [String: AppStoreMapping] = [:]
        var statuses: [String: AppStoreStatus] = [:]
        var hidden: Set<String> = []
        var hidesForks = false
        var hidesArchived = false
        var githubLogin: String?
        /// Repositories of the signed-in account.
        var accountRepositories: [GitHubRepository] = []
        /// Fork and archive flags by lowercased `owner/name`.
        var metadata: [String: GitHubRepository] = [:]
        /// Optional so files written before groups existed still load.
        var groups: [RepositoryGroup]?
        /// Set once the data of earlier versions has been copied into the library.
        var copiedToLibrary: Bool?
        var listedRepositories: Bool?
        /// Cache of the account's apps, so the list opens instantly.
        var apps: [AppStoreApp]?
        var appIcons: [String: URL]?
    }

    private var state: State
    private(set) var unshipped: [String: [AppStorePlatform: UnshippedState]] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var isSyncing = false
    /// Fetched issue lists, keyed by repository and state, so switching tabs is instant.
    private(set) var issueLists: [String: [GitHubIssue]] = [:]
    /// Status of apps without a repository, fetched when one is opened.
    private(set) var unlinkedStatuses: [String: AppStoreStatus] = [:]
    private(set) var appStoreKey: (issuerID: String, keyID: String)?
    private(set) var githubError: String?
    /// Repositories added on any of the user's Macs.
    private(set) var libraryEntries: [LibraryEntry] = []

    /// Sales, ratings and reviews.
    let insights: InsightsStore

    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let transport: any HTTPTransport
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var unshippedTask: Task<Void, Never>?
    @ObservationIgnored private let library: LibraryDatabase?

    init(
        secrets: any SecretStore = KeychainStore(),
        transport: any HTTPTransport = URLSessionTransport(),
        fileURL: URL = URL.applicationSupportDirectory.appendingPathComponent("gitMenu/workspace.json"),
        library: LibraryDatabase? = nil
    ) {
        self.library = library
        self.secrets = secrets
        self.transport = transport
        self.fileURL = fileURL
        insights = InsightsStore(directory: fileURL.deletingLastPathComponent(), transport: transport)
        let saved = try? Data(contentsOf: fileURL)
        let decoded = saved.flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        // Never overwrite a file this version cannot read.
        if let saved, decoded == nil {
            try? saved.write(to: fileURL.appendingPathExtension("unreadable"))
        }
        state = decoded ?? State()
        copyToLibrary()
        reloadFromLibrary()
        library?.observeImports { [weak self] in self?.reloadFromLibrary() }
        if let credentials = Self.credentials(in: secrets) {
            appStoreKey = (credentials.issuerID, credentials.keyID)
        }
        insights.client = { [weak self] in self?.appStoreClient }
    }

    // MARK: - Library

    private func copyToLibrary() {
        guard let library, state.copiedToLibrary != true else { return }
        // What another Mac already synced wins over this Mac's old data.
        let existing = library.snapshot()
        for (key, mapping) in state.mappings where existing.mappings[key] == nil {
            library.setMapping(mapping, for: key)
            if let status = state.statuses[key] { library.setStatus(status, for: key) }
        }
        for key in state.hidden { library.setHidden(true, for: key) }
        library.setGroups(existing.groups + groups.filter { group in !existing.groups.contains { $0.id == group.id } })
        if state.hidesForks || state.hidesArchived {
            library.setFilters(hidesForks: state.hidesForks, hidesArchived: state.hidesArchived)
        }
        state.copiedToLibrary = true
        save()
    }

    private func reloadFromLibrary() {
        guard let snapshot = library?.snapshot(), !snapshot.isEmpty else { return }
        libraryEntries = snapshot.entries
        state.mappings = snapshot.mappings
        state.statuses = snapshot.statuses
        state.hidden = snapshot.hidden
        state.groups = snapshot.groups
        state.hidesForks = snapshot.hidesForks
        state.hidesArchived = snapshot.hidesArchived
        save()
    }

    /// Moves settings saved under folder paths to portable keys, and lists the
    /// repositories of earlier versions in the library once.
    func adopt(_ repositories: [Repository]) {
        for repository in repositories where repository.stableKey != repository.pathKey {
            let old = repository.pathKey, new = repository.stableKey
            guard state.mappings[old] != nil || state.hidden.contains(old) || groups.contains(where: { $0.members.contains(old) })
                    || libraryEntries.contains(where: { $0.key == old }) else { continue }
            if state.mappings[new] == nil {
                state.mappings[new] = state.mappings[old]
                state.statuses[new] = state.statuses[old]
            }
            state.mappings[old] = nil
            state.statuses[old] = nil
            if state.hidden.remove(old) != nil { state.hidden.insert(new) }
            var moved = groups
            for index in moved.indices where moved[index].members.remove(old) != nil {
                moved[index].members.insert(new)
            }
            state.groups = moved
            library?.rekey(old, to: new)
            libraryEntries = library?.snapshot().entries ?? []
            save()
        }
        if state.listedRepositories != true, library != nil, !repositories.isEmpty {
            repositories.forEach(addToLibrary)
            state.listedRepositories = true
            save()
        }
    }

    func addToLibrary(_ repository: Repository) {
        let address: String?
        if case let .remote(remoteURL) = repository.source {
            address = remoteURL
        } else {
            address = repository.originWebURL?.absoluteString
        }
        library?.setEntry(LibraryEntry(key: repository.stableKey, name: repository.name, address: address, isRemote: repository.source.isRemote))
        libraryEntries = library?.snapshot().entries ?? []
    }

    /// Links, groups and history are kept, so adding the repository again restores them.
    func removeFromLibrary(_ key: String) {
        library?.removeEntry(key)
        libraryEntries = library?.snapshot().entries ?? []
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Visibility

    var hidesForks: Bool {
        get { state.hidesForks }
        set {
            state.hidesForks = newValue
            library?.setFilters(hidesForks: newValue, hidesArchived: state.hidesArchived)
            save()
        }
    }

    var hidesArchived: Bool {
        get { state.hidesArchived }
        set {
            state.hidesArchived = newValue
            library?.setFilters(hidesForks: state.hidesForks, hidesArchived: newValue)
            save()
        }
    }

    func metadata(for repository: Repository) -> GitHubRepository? {
        GitHubClient.fullName(of: repository.originWebURL).flatMap { state.metadata[$0.lowercased()] }
    }

    func metadata(forFullName name: String) -> GitHubRepository? {
        state.metadata[name.lowercased()]
    }

    func isFiltered(_ repository: Repository) -> Bool {
        guard let metadata = metadata(for: repository) else { return false }
        return state.hidesForks && metadata.isFork || state.hidesArchived && metadata.isArchived
    }

    func isHidden(_ repository: Repository) -> Bool {
        state.hidden.contains(repository.stableKey) || isFiltered(repository)
    }

    func setHidden(_ hidden: Bool, for repository: Repository) {
        if hidden { state.hidden.insert(repository.stableKey) } else { state.hidden.remove(repository.stableKey) }
        library?.setHidden(hidden, for: repository.stableKey)
        save()
    }

    // MARK: - Groups

    var groups: [RepositoryGroup] {
        get { state.groups ?? [] }
        set {
            let removed = Set(groups.map(\.id)).subtracting(newValue.map(\.id))
            state.groups = newValue
            library?.setGroups(newValue, removed: removed)
            save()
        }
    }

    // MARK: - GitHub

    var githubLogin: String? { state.githubLogin }

    var accountRepositories: [GitHubRepository] {
        state.accountRepositories.filter { !(state.hidesForks && $0.isFork) && !(state.hidesArchived && $0.isArchived) }
    }

    private var githubClient: GitHubClient? {
        secrets.read(Secret.github).map { GitHubClient(token: $0, transport: transport) }
    }

    private var readingClient: GitHubClient {
        GitHubClient(token: secrets.read(Secret.github), transport: transport)
    }

    func gitHubBranches(_ fullName: String) async throws -> [String] {
        try await readingClient.branches(fullName)
    }

    func gitHubCommits(_ fullName: String, branch: String) async throws -> [GitHubCommit] {
        try await readingClient.commits(fullName, branch: branch)
    }

    func gitHubRepository(_ fullName: String) async throws -> GitHubRepository {
        try await readingClient.repository(fullName)
    }

    func loadIssues(_ fullName: String, state: String) async throws {
        issueLists["\(fullName)|\(state)"] = try await readingClient.issues(fullName, state: state)
    }

    func comments(_ fullName: String, issue: Int) async throws -> [GitHubComment] {
        try await readingClient.comments(fullName, issue: issue)
    }

    /// Validates the token before it is stored in the Keychain.
    func connectGitHub(token: String) async {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        githubError = nil
        do {
            let login = try await GitHubClient(token: token, transport: transport).login()
            try secrets.write(token, to: Secret.github)
            state.githubLogin = login
            save()
        } catch {
            githubError = error.localizedDescription
        }
    }

    func signOutGitHub() {
        do {
            try secrets.write(nil, to: Secret.github)
            state.githubLogin = nil
            issueLists = [:]
            state.accountRepositories = []
            state.metadata = [:]
            githubError = nil
            save()
        } catch {
            githubError = error.localizedDescription
        }
    }

    func refreshGitHub(_ repositories: [Repository]) async {
        guard let client = githubClient else { return }
        do {
            if state.githubLogin == nil { state.githubLogin = try await client.login() }
            let account = try await client.repositories()
            var metadata = Dictionary(account.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            // Added repositories the account does not own are looked up one by one.
            for name in repositories.compactMap({ GitHubClient.fullName(of: $0.originWebURL) }) where metadata[name.lowercased()] == nil {
                metadata[name.lowercased()] = (try? await client.repository(name)) ?? state.metadata[name.lowercased()]
            }
            guard state.githubLogin != nil else { return }
            state.accountRepositories = account
            state.metadata = metadata
            githubError = nil
            save()
        } catch {
            githubError = error.localizedDescription
        }
    }

    // MARK: - App Store Connect

    var hasAppStoreCredentials: Bool { appStoreKey != nil }
    var apps: [AppStoreApp] { state.apps ?? [] }
    var appIcons: [String: URL] { state.appIcons ?? [:] }

    private static func credentials(in secrets: any SecretStore) -> AppStoreCredentials? {
        secrets.read(Secret.appStore).flatMap { try? JSONDecoder().decode(AppStoreCredentials.self, from: Data($0.utf8)) }
    }

    private var appStoreClient: AppStoreConnectClient? {
        guard appStoreKey != nil else { return nil }
        return Self.credentials(in: secrets).map { AppStoreConnectClient(credentials: $0, transport: transport) }
    }

    /// Checks the key against App Store Connect and stores it only if it works.
    func saveAppStoreCredentials(_ credentials: AppStoreCredentials) async throws {
        try await AppStoreConnectClient(credentials: credentials, transport: transport).validate()
        let data = try JSONEncoder().encode(credentials)
        try secrets.write(String(decoding: data, as: UTF8.self), to: Secret.appStore)
        appStoreKey = (credentials.issuerID, credentials.keyID)
        clearApps()
        errors = [:]
    }

    func removeAppStoreCredentials() throws {
        try secrets.write(nil, to: Secret.appStore)
        appStoreKey = nil
        clearApps()
        errors = [:]
    }

    private func clearApps() {
        insights.reset()
        state.apps = nil
        state.appIcons = nil
        unlinkedStatuses = [:]
        save()
    }

    func loadApps() async throws {
        guard let client = appStoreClient else { return }
        let apps = try await client.apps()
        state.apps = apps
        // Icons are a nicety; the list works without them.
        if let icons = try? await client.appIcons() { state.appIcons = icons }
        save()
    }

    /// The cached status of a linked repository, else what was fetched for the app itself.
    func appStatus(_ appID: String, repository: Repository?) -> AppStoreStatus? {
        repository.flatMap { status(for: $0) } ?? unlinkedStatuses[appID]
    }

    func loadStatus(ofApp app: AppStoreApp) async {
        guard let client = appStoreClient else { return }
        let result = await ReleaseSynchronizer(client: client)
            .synchronize([app.id: AppStoreMapping(appID: app.id, appName: app.name)], previous: unlinkedStatuses)
        unlinkedStatuses.merge(result.statuses) { _, new in new }
        errors[app.id] = result.errors[app.id]
    }

    func mapping(for repository: Repository) -> AppStoreMapping? {
        state.mappings[repository.stableKey]
    }

    func status(for repository: Repository) -> AppStoreStatus? {
        guard let mapping = mapping(for: repository), let status = state.statuses[repository.stableKey],
              status.appID == mapping.appID else { return nil }
        return status
    }

    /// The most recent release on any platform.
    func releaseDate(for repository: Repository) -> Date? {
        status(for: repository)?.platforms.compactMap(\.releaseDate).max()
    }

    func unshippedStates(for repository: Repository) -> [AppStorePlatform: UnshippedState] {
        mapping(for: repository) == nil ? [:] : unshipped[repository.stableKey] ?? [:]
    }

    /// The largest backlog of any platform.
    func unshippedCount(for repository: Repository) -> Int {
        unshippedStates(for: repository).values.compactMap(\.count).max() ?? 0
    }

    func setMapping(_ mapping: AppStoreMapping?, for repository: Repository) async {
        let key = repository.stableKey
        state.mappings[key] = mapping
        library?.setMapping(mapping, for: key)
        if mapping == nil {
            state.statuses[key] = nil
            errors[key] = nil
            unshipped[key] = nil
        }
        save()
        if mapping != nil { await synchronize([repository]) }
    }

    /// Fetches the status of the linked repositories among `repositories`.
    func synchronize(_ repositories: [Repository]) async {
        let mappings = Dictionary(repositories.compactMap { repository in
            mapping(for: repository).map { (repository.stableKey, $0) }
        }, uniquingKeysWith: { first, _ in first })
        guard !mappings.isEmpty, let client = appStoreClient else { return }

        isSyncing = true
        defer { isSyncing = false }
        let result = await ReleaseSynchronizer(client: client).synchronize(mappings, previous: state.statuses)

        for (key, status) in result.statuses where state.mappings[key]?.appID == status.appID {
            state.statuses[key] = status
            library?.setStatus(status, for: key)
            errors[key] = nil
        }
        errors.merge(result.errors) { _, new in new }
        save()
        for change in result.changed { notify(change) }
        await updateUnshipped(repositories)
    }

    // MARK: - Unshipped commits (local Git only)

    func scheduleUnshippedUpdate(_ repositories: [Repository]) {
        unshippedTask?.cancel()
        unshippedTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await self?.updateUnshipped(repositories)
        }
    }

    func updateUnshipped(_ repositories: [Repository]) async {
        for repository in repositories {
            guard let mapping = mapping(for: repository), let status = status(for: repository),
                  let branch = mapping.branch ?? repository.defaultBranchName else { continue }
            var states: [AppStorePlatform: UnshippedState] = [:]
            for platform in status.platforms {
                states[platform.platform] = await unshipped(repository, branch: branch, mapping: mapping, live: platform.live)
            }
            unshipped[repository.stableKey] = states
        }
    }

    private func unshipped(_ repository: Repository, branch: String, mapping: AppStoreMapping, live: AppStoreVersion?) async -> UnshippedState? {
        #if os(macOS)
        return await UnshippedCommitsService().unshipped(
            at: repository.url, isRemote: repository.source.isRemote, branch: branch, mapping: mapping, live: live
        )
        #else
        // There is no Git here; ask GitHub.
        guard let name = GitHubClient.fullName(of: repository.originWebURL) else { return nil }
        return try? await readingClient.unshipped(name, branch: branch, mapping: mapping, live: live)
        #endif
    }

    // MARK: - Notifications

    static func requestNotificationPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    private func notify(_ change: ReleaseSynchronizer.Change) {
        guard UserDefaults.standard.bool(forKey: AppPreferences.notifyKey), Bundle.main.bundleIdentifier != nil,
              let mapping = state.mappings[change.key],
              let version = state.statuses[change.key]?[change.platform]?.current else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(mapping.appName) (\(change.platform.title))"
        content.body = "Version \(version.versionString) is now \(version.stateTitle)."
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(change.key)-\(change.platform.rawValue)", content: content, trigger: nil))
    }
}
