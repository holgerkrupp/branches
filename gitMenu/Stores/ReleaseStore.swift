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
    }

    private var state: State
    private(set) var unshipped: [String: [AppStorePlatform: UnshippedState]] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var isSyncing = false
    private(set) var apps: [AppStoreApp] = []
    private(set) var appStoreKey: (issuerID: String, keyID: String)?
    private(set) var githubError: String?

    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let transport: any HTTPTransport
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var unshippedTask: Task<Void, Never>?

    init(
        secrets: any SecretStore = KeychainStore(),
        transport: any HTTPTransport = URLSessionTransport(),
        fileURL: URL = URL.applicationSupportDirectory.appendingPathComponent("gitMenu/workspace.json")
    ) {
        self.secrets = secrets
        self.transport = transport
        self.fileURL = fileURL
        state = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        if let credentials = Self.credentials(in: secrets) {
            appStoreKey = (credentials.issuerID, credentials.keyID)
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Visibility

    var hidesForks: Bool {
        get { state.hidesForks }
        set { state.hidesForks = newValue; save() }
    }

    var hidesArchived: Bool {
        get { state.hidesArchived }
        set { state.hidesArchived = newValue; save() }
    }

    func metadata(for repository: Repository) -> GitHubRepository? {
        GitHubClient.fullName(of: repository.originWebURL).flatMap { state.metadata[$0.lowercased()] }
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
        save()
    }

    // MARK: - Groups

    var groups: [RepositoryGroup] {
        get { state.groups ?? [] }
        set { state.groups = newValue; save() }
    }

    // MARK: - GitHub

    var githubLogin: String? { state.githubLogin }

    var accountRepositories: [GitHubRepository] {
        state.accountRepositories.filter { !(state.hidesForks && $0.isFork) && !(state.hidesArchived && $0.isArchived) }
    }

    private var githubClient: GitHubClient? {
        secrets.read(Secret.github).map { GitHubClient(token: $0, transport: transport) }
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
        apps = []
        errors = [:]
    }

    func removeAppStoreCredentials() throws {
        try secrets.write(nil, to: Secret.appStore)
        appStoreKey = nil
        apps = []
        errors = [:]
    }

    func loadApps() async throws {
        guard let client = appStoreClient else { return }
        apps = try await client.apps()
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
                states[platform.platform] = await UnshippedCommitsService().unshipped(
                    at: repository.url,
                    isRemote: repository.source.isRemote,
                    branch: branch,
                    mapping: mapping,
                    live: platform.live
                )
            }
            unshipped[repository.stableKey] = states
        }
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
