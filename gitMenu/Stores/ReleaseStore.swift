import Foundation
import Observation
import UserNotifications

/// Shared state behind the menu bar, main window and Settings: repository visibility,
/// Git accounts, App Store links and their cached statuses.
@MainActor
@Observable
final class ReleaseStore {
    private enum Secret {
        /// github.com keeps the name of earlier versions.
        static func token(_ host: GitHost) -> String {
            host.name == "github.com" ? "github-token" : "git-token:" + host.name
        }
        static let appStore = "app-store-connect"
        static let googlePlay = "google-play"
        static let hosts = "git-hosts"
        static let vendor = "app-store-vendor"
    }

    private struct State: Codable {
        var mappings: [String: AppStoreMapping] = [:]
        var statuses: [String: AppStoreStatus] = [:]
        var hidden: Set<String> = []
        var plans: [String: Plan]?
        var triage: [String: WorkTriage]?
        var focuses: [String: PortfolioFocus]?
        /// Distribution channels besides the App Store, by repository.
        var channels: [String: [DistributionChannel]]?
        /// What the Git servers last answered, by repository.
        var gitReleases: [String: GitReleaseStatus]?
        /// What Google Play last answered, by package name.
        var playReleases: [String: PlayReleaseStatus]?
        var hidesForks = false
        var hidesArchived = false
        var githubLogin: String?
        /// Account names by host; `githubLogin` is what earlier versions saved.
        var logins: [String: String]?
        /// The user's own servers.
        var customHosts: [GitHost]?
        /// Set once the servers have been merged with those of the other devices.
        var sharesHosts: Bool?
        /// Repositories of the signed-in accounts.
        var remoteRepositories: [RemoteRepository]?
        /// Fork and archive flags by `RemoteRef.id`.
        var remoteMetadata: [String: RemoteRepository]?
        /// Optional so files written before groups existed still load.
        var groups: [RepositoryGroup]?
        var pinnedKeys: [String]?
        /// Set once the data of earlier versions has been copied into the library.
        var copiedToLibrary: Bool?
        var listedRepositories: Bool?
        /// Cache of the account's apps, so the list opens instantly.
        var apps: [AppStoreApp]?
        var appIcons: [String: URL]?
        var exchangeRates: ExchangeRates?
        var removedApps: Set<String>?
        var releasedApps: Set<String>?
        var unreleasedApps: Set<String>?
    }

    private var state: State
    private(set) var unshipped: [String: [AppStorePlatform: UnshippedState]] = [:]
    private(set) var errors: [String: String] = [:]
    /// Why the releases of a repository could not be fetched.
    private(set) var gitReleaseErrors: [String: String] = [:]
    /// Why an app could not be fetched from Google Play, by package name.
    private(set) var playErrors: [String: String] = [:]
    /// The connected service account; `nil` without a key.
    private(set) var googlePlayAccount: String?
    var isSyncing: Bool { syncCount > 0 }
    private var syncCount = 0
    private(set) var isLinking = false
    /// What "Link All" did, shown until dismissed.
    var linkReport: String?
    /// Fetched issue lists, keyed by repository and state, so switching tabs is instant.
    private(set) var issueLists: [String: [RemoteIssue]] = [:]
    /// Lists cut off by the page limit.
    private(set) var incompleteIssueLists: [String: Bool] = [:]
    /// Status of apps without a repository, fetched when one is opened.
    private(set) var unlinkedStatuses: [String: AppStoreStatus] = [:]
    private(set) var appStoreKey: (issuerID: String, keyID: String)?
    private(set) var hostErrors: [String: String] = [:]
    /// Repositories added on any of the user's Macs.
    private(set) var libraryEntries: [LibraryEntry] = []
    private(set) var pinnedKeys: [String] = []

    /// Keys of the repositories open on this Mac.
    private(set) var openKeys: Set<String> = []

    /// App IDs by repository, for repositories that still exist; the free version counts these.
    var linkedApps: [String: String] {
        let known = openKeys.union(libraryEntries.map(\.key))
        return state.mappings.filter { known.contains($0.key) }.mapValues(\.appID)
    }

    /// Sales, ratings and reviews.
    let insights: InsightsStore

    /// The assistant's conversations, kept while the app runs.
    @ObservationIgnored let assistant = AssistantHub()
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let transport: any HTTPTransport
    /// Git servers limit requests, so their answers are kept.
    @ObservationIgnored private let gitCache: CachingTransport
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var unshippedTask: Task<Void, Never>?
    @ObservationIgnored private var planSave: Task<Void, Never>?
    @ObservationIgnored private var unsavedPlans: Set<String> = []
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
        gitCache = CachingTransport(base: transport, directory: fileURL.deletingLastPathComponent().appendingPathComponent("http-cache"))
        self.fileURL = fileURL
        insights = InsightsStore(directory: fileURL.deletingLastPathComponent(), transport: transport)
        let saved = try? Data(contentsOf: fileURL)
        let decoded = saved.flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        // Never overwrite a file this version cannot read.
        if let saved, decoded == nil {
            try? saved.write(to: fileURL.appendingPathExtension("unreadable"))
        }
        state = decoded ?? State()
        pinnedKeys = state.pinnedKeys ?? []
        GitHost.register(state.customHosts ?? [])
        copyToLibrary()
        reloadFromLibrary()
        library?.observeImports { [weak self] in self?.reloadFromLibrary() }
        insights.client = { [weak self] in self?.appStoreClient }
        insights.vendorNumberChanged = { [weak self] number in
            try? self?.secrets.write(number.isEmpty ? Self.noVendor : number, to: Secret.vendor)
        }
        reloadAccounts()
    }

    // MARK: - Account setup from other devices

    /// Stands for "removed", which a missing item could not tell from "not arrived yet".
    private static let noVendor = "none"

    /// Takes over what iCloud Keychain brought from another device, and shares what only
    /// this one has. `true` if an account changed.
    @discardableResult
    func reloadAccounts() -> Bool {
        var changed = false

        let credentials = Self.credentials(in: secrets)
        if credentials?.issuerID != appStoreKey?.issuerID || credentials?.keyID != appStoreKey?.keyID {
            // At launch the cached apps belong to the saved key.
            if appStoreKey != nil { clearApps() }
            appStoreKey = credentials.map { ($0.issuerID, $0.keyID) }
            changed = true
        } else if credentials == nil, state.apps != nil {
            // Removed on another device while the app was not running.
            clearApps()
        }

        let playAccount = Self.playCredentials(in: secrets)?.clientEmail
        if playAccount != googlePlayAccount {
            googlePlayAccount = playAccount
            clearPlayReleases()
            changed = true
        } else if playAccount == nil, state.playReleases != nil {
            clearPlayReleases()
        }

        if let number = secrets.read(Secret.vendor) {
            insights.vendorNumber = number
        } else if !insights.vendorNumber.isEmpty {
            try? secrets.write(insights.vendorNumber, to: Secret.vendor)
        }

        let local = state.customHosts ?? []
        if let shared = secrets.read(Secret.hosts).flatMap({ try? JSONDecoder().decode([GitHost].self, from: Data($0.utf8)) }) {
            // The first time, servers added on either device are kept.
            let merged = state.sharesHosts == true ? shared : shared + local.filter { host in !shared.contains { $0.name == host.name } }
            if merged != local || state.sharesHosts != true {
                for host in local where !merged.contains(where: { $0.name == host.name }) { forget(host) }
                state.customHosts = merged
                state.sharesHosts = true
                GitHost.register(merged)
                if merged != shared { shareHosts() }
                save()
                changed = changed || merged != local
            }
        } else if !local.isEmpty {
            shareHosts()
            state.sharesHosts = true
            save()
        }

        for host in hosts {
            let hasToken = secrets.read(Secret.token(host)) != nil
            if hasToken != (login(for: host) != nil) { changed = true }
            if !hasToken, login(for: host) != nil { forget(host) }
        }
        return changed
    }

    private func shareHosts() {
        guard let data = try? JSONEncoder().encode(state.customHosts ?? []) else { return }
        try? secrets.write(String(decoding: data, as: UTF8.self), to: Secret.hosts)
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
        for (key, focus) in state.focuses ?? [:] where existing.focuses[key] == nil { library.setFocus(focus, for: key) }
        for key in state.hidden { library.setHidden(true, for: key) }
        library.setGroups(existing.groups + groups.filter { group in !existing.groups.contains { $0.id == group.id } })
        if state.hidesForks || state.hidesArchived {
            library.setFilters(hidesForks: state.hidesForks, hidesArchived: state.hidesArchived)
        }
        state.copiedToLibrary = true
        save()
    }

    private func reloadFromLibrary() {
        // An import must not replace what was just typed.
        flushPlans()
        guard let snapshot = library?.snapshot(), !snapshot.isEmpty else { return }
        libraryEntries = snapshot.entries
        state.mappings = snapshot.mappings
        state.statuses = snapshot.statuses
        state.hidden = snapshot.hidden
        state.groups = snapshot.groups
        state.pinnedKeys = snapshot.pinnedKeys
        pinnedKeys = snapshot.pinnedKeys
        state.plans = snapshot.plans
        state.focuses = snapshot.focuses
        state.channels = snapshot.channels
        state.hidesForks = snapshot.hidesForks
        state.hidesArchived = snapshot.hidesArchived
        save()
    }

    /// Moves settings saved under folder paths to portable keys, and lists the
    /// repositories of earlier versions in the library once.
    func adopt(_ repositories: [Repository]) {
        openKeys = Set(repositories.map(\.stableKey))
        for repository in repositories where repository.stableKey != repository.pathKey {
            let old = repository.pathKey, new = repository.stableKey
            guard state.mappings[old] != nil || state.hidden.contains(old) || state.plans?[old] != nil || state.channels?[old] != nil || groups.contains(where: { $0.members.contains(old) })
                    || libraryEntries.contains(where: { $0.key == old }) else { continue }
            if state.mappings[new] == nil {
                state.mappings[new] = state.mappings[old]
                state.statuses[new] = state.statuses[old]
            }
            state.mappings[old] = nil
            state.statuses[old] = nil
            if state.hidden.remove(old) != nil { state.hidden.insert(new) }
            if let plan = state.plans?.removeValue(forKey: old), state.plans?[new] == nil { state.plans?[new] = plan }
            if let focus = state.focuses?.removeValue(forKey: old), state.focuses?[new] == nil { state.focuses?[new] = focus }
            if let channels = state.channels?.removeValue(forKey: old), state.channels?[new] == nil { state.channels?[new] = channels }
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

    func isPinned(_ item: SidebarItem) -> Bool {
        item.keys.contains { pinnedKeys.contains($0) }
    }

    func setPinned(_ pinned: Bool, for item: SidebarItem) {
        var keys = pinnedKeys
        keys.removeAll { item.keys.contains($0) }
        if pinned { keys.append(item.key) }
        updatePinnedKeys(keys)
    }

    func movePinned(_ item: SidebarItem, to destination: Int) {
        guard let source = pinnedKeys.firstIndex(where: { item.keys.contains($0) }) else { return }
        var keys = pinnedKeys
        let key = keys.remove(at: source)
        keys.insert(key, at: min(max(destination, 0), keys.count))
        updatePinnedKeys(keys)
    }

    private func updatePinnedKeys(_ keys: [String]) {
        var seen = Set<String>()
        pinnedKeys = keys.filter { seen.insert($0).inserted }
        state.pinnedKeys = pinnedKeys
        library?.setPinnedKeys(pinnedKeys)
        save()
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

    func remoteRef(_ repository: Repository) -> RemoteRef? {
        RemoteRef(webURL: repository.originWebURL)
    }

    func metadata(for repository: Repository) -> RemoteRepository? {
        remoteRef(repository).flatMap { metadata(id: $0.id) }
    }

    func metadata(id: String) -> RemoteRepository? {
        state.remoteMetadata?[id]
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

    func triage(for key: RemoteIssueTriageKey) -> WorkTriage { state.triage?[key.storageKey] ?? WorkTriage() }

    func setTriage(_ value: WorkTriage, for key: RemoteIssueTriageKey) {
        var values = state.triage ?? [:]
        if value == WorkTriage() { values[key.storageKey] = nil } else { values[key.storageKey] = value }
        state.triage = values.isEmpty ? nil : values
        save()
    }

    // MARK: - Plans

    /// A plan written for an app moves along once the app is linked to a repository.
    func plan(for repository: Repository?, appID: String?) -> Plan {
        let own = repository.flatMap { state.plans?[$0.stableKey] }
        return own ?? appID.flatMap { state.plans?["app:" + $0] } ?? Plan()
    }

    func setPlan(_ plan: Plan, for repository: Repository?, appID: String?) {
        let appKey = appID.map { "app:" + $0 }
        guard let key = repository?.stableKey ?? appKey, plan != self.plan(for: repository, appID: appID) else { return }
        store(plan, key: key)
        if repository != nil, let appKey, state.plans?[appKey] != nil { store(Plan(), key: appKey) }
        // Notes change with every keystroke, so writing waits for a pause.
        planSave?.cancel()
        planSave = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { flushPlans() }
        }
    }

    private func store(_ plan: Plan, key: String) {
        var plans = state.plans ?? [:]
        plans[key] = plan.isEmpty ? nil : plan
        state.plans = plans
        unsavedPlans.insert(key)
    }

    func flushPlans() {
        guard !unsavedPlans.isEmpty else { return }
        for key in unsavedPlans { library?.setPlan(state.plans?[key] ?? Plan(), for: key) }
        unsavedPlans = []
        save()
    }

    // MARK: - Distribution channels

    func channels(for repository: Repository) -> [DistributionChannel] {
        state.channels?[repository.stableKey] ?? []
    }

    func setChannels(_ channels: [DistributionChannel], for repository: Repository) {
        let key = repository.stableKey
        let channels = channels.map { $0.trimmed() }
        state.channels = state.channels ?? [:]
        state.channels?[key] = channels.isEmpty ? nil : channels
        library?.setChannels(channels, for: key)
        save()
    }

    func gitReleases(for repository: Repository) -> GitReleaseStatus? {
        state.gitReleases?[repository.stableKey]
    }

    /// Asks the server only for repositories that show their releases as a channel.
    func refreshGitReleases(_ repositories: [Repository]) async {
        for repository in repositories where channels(for: repository).contains(where: { $0.kind == .gitReleases }) {
            guard let ref = remoteRef(repository) else { continue }
            let key = repository.stableKey
            do {
                let status = GitReleaseStatus(releases: try await client(ref.host).releases(ref.path))
                state.gitReleases = state.gitReleases ?? [:]
                state.gitReleases?[key] = status
                gitReleaseErrors[key] = nil
                save()
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                gitReleaseErrors[key] = error.localizedDescription
            }
        }
    }

    func playReleases(package: String) -> PlayReleaseStatus? {
        googlePlayAccount == nil ? nil : state.playReleases?[package]
    }

    /// Fetches what the channels of `repositories` show and the app does not know by itself.
    func refreshChannels(_ repositories: [Repository]) async {
        await refreshGooglePlay(repositories)
        await refreshGitReleases(repositories)
    }

    private func refreshGooglePlay(_ repositories: [Repository]) async {
        let packages = Set(repositories.flatMap { channels(for: $0).compactMap(\.playPackage) })
        guard !packages.isEmpty, let credentials = Self.playCredentials(in: secrets) else { return }
        let client = GooglePlayClient(credentials: credentials, transport: transport)
        let token: String
        do {
            token = try await client.accessToken()
        } catch {
            if Task.isCancelled { return }
            for package in packages { playErrors[package] = error.localizedDescription }
            return
        }
        for package in packages.sorted() {
            do {
                let status = try await client.production(package, token: token)
                // The key was removed or replaced while this was running.
                guard googlePlayAccount == credentials.clientEmail else { return }
                state.playReleases = state.playReleases ?? [:]
                state.playReleases?[package] = status
                playErrors[package] = nil
                save()
            } catch {
                if Task.isCancelled { return }
                playErrors[package] = error.localizedDescription
            }
        }
    }

    /// The store listing graphics of a Google Play app, or `nil` without a Google Play key.
    func playListingAssets(package: String) async throws -> [PlayListingAssets]? {
        guard let credentials = Self.playCredentials(in: secrets) else { return nil }
        let client = GooglePlayClient(credentials: credentials, transport: transport)
        return try await client.listingAssets(package, token: try await client.accessToken())
    }

    func uploadPlayImages(package: String, language: String, type: PlayImageType, files: [PlayUploadFile], replacing: Bool) async throws {
        guard let credentials = Self.playCredentials(in: secrets) else { throw GooglePlayError.unauthorized }
        let client = GooglePlayClient(credentials: credentials, transport: transport)
        try await client.uploadListingImages(package, token: try await client.accessToken(), language: language, type: type, files: files, replacing: replacing)
    }

    private static func playCredentials(in secrets: any SecretStore) -> GooglePlayCredentials? {
        secrets.read(Secret.googlePlay).flatMap { try? JSONDecoder().decode(GooglePlayCredentials.self, from: Data($0.utf8)) }
    }

    private func clearPlayReleases() {
        state.playReleases = nil
        playErrors = [:]
        save()
    }

    /// Checks the key with Google and stores it only if it works.
    func saveGooglePlayCredentials(_ credentials: GooglePlayCredentials) async throws {
        _ = try await GooglePlayClient(credentials: credentials, transport: transport).accessToken()
        let data = try JSONEncoder().encode(credentials)
        try secrets.write(String(decoding: data, as: UTF8.self), to: Secret.googlePlay)
        googlePlayAccount = credentials.clientEmail
        clearPlayReleases()
    }

    func removeGooglePlayCredentials() throws {
        try secrets.write(nil, to: Secret.googlePlay)
        googlePlayAccount = nil
        clearPlayReleases()
    }

    // MARK: - Exchange rates

    var exchangeRates: ExchangeRates? { state.exchangeRates }

    /// Outdated rates stay in use when the service cannot be reached.
    func loadExchangeRates() async {
        guard state.exchangeRates?.isOutdated ?? true else { return }
        if let rates = try? await ExchangeRates.load(transport: transport) {
            state.exchangeRates = rates
            save()
        }
    }

    // MARK: - Hidden apps

    /// Shared with hidden repositories, so they sync the same way.
    private static func hiddenKey(app id: String) -> String { "app:" + id }
    private static func shownKey(app id: String) -> String { "shown-app:" + id }

    /// Never on the App Store so far.
    func isUnreleased(_ appID: String) -> Bool {
        state.unreleasedApps?.contains(appID) ?? false
    }

    /// An unreleased app is not sold anywhere either, which does not make it removed.
    func isRemovedFromSale(_ appID: String) -> Bool {
        !isUnreleased(appID) && state.removedApps?.contains(appID) ?? false
    }

    /// Apps removed from sale are hidden until the user unhides them.
    func isAppHidden(_ appID: String) -> Bool {
        state.hidden.contains(Self.hiddenKey(app: appID))
            || isRemovedFromSale(appID) && !state.hidden.contains(Self.shownKey(app: appID))
    }

    /// Existing links keep working.
    func setAppHidden(_ hidden: Bool, appID: String) {
        for (key, isSet) in [(Self.hiddenKey(app: appID), hidden), (Self.shownKey(app: appID), !hidden)] {
            if isSet { state.hidden.insert(key) } else { state.hidden.remove(key) }
            library?.setHidden(isSet, for: key)
        }
        save()
    }

    /// Runs one request per app, a few at a time.
    private nonisolated static func perApp<Value: Sendable>(
        _ appIDs: [String],
        _ request: @escaping @Sendable (String) async -> Value
    ) async -> [String: Value] {
        await withTaskGroup(of: (String, Value).self) { group in
            var result: [String: Value] = [:]
            for (index, appID) in appIDs.enumerated() {
                if index >= 4, let done = await group.next() { result[done.0] = done.1 }
                group.addTask { (appID, await request(appID)) }
            }
            for await done in group { result[done.0] = done.1 }
            return result
        }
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

    // MARK: - Git accounts

    /// The public servers and the user's own.
    var hosts: [GitHost] { GitHost.publicHosts + (state.customHosts ?? []) }

    var signedInHosts: [GitHost] { hosts.filter { login(for: $0) != nil } }

    func login(for host: GitHost) -> String? {
        state.logins?[host.name] ?? (host.name == "github.com" ? state.githubLogin : nil)
    }

    var accountRepositories: [RemoteRepository] {
        (state.remoteRepositories ?? []).filter { !(state.hidesForks && $0.isFork) && !(state.hidesArchived && $0.isArchived) }
    }

    /// The signed-in connection to a server. The token stays inside it.
    func client(_ host: GitHost) -> GitProviderClient {
        GitProviderClient(host: host, token: secrets.read(Secret.token(host)), transport: gitCache)
    }

    func addHost(kind: GitProviderKind, address: String) -> Bool {
        guard let host = GitHost.custom(kind: kind, address: address), !hosts.contains(where: { $0.name == host.name }) else { return false }
        state.customHosts = (state.customHosts ?? []) + [host]
        GitHost.register(state.customHosts ?? [])
        shareHosts()
        save()
        return true
    }

    func removeHost(_ host: GitHost) {
        signOut(host)
        state.customHosts?.removeAll { $0 == host }
        GitHost.register(state.customHosts ?? [])
        shareHosts()
        save()
    }

    /// Takes over the tokens earlier versions kept per host. `true` once none is left
    /// to move, so the old data can go.
    func importLegacyAccounts(_ data: Data) -> Bool {
        guard let accounts = try? JSONDecoder().decode([GitHostAccount].self, from: data) else { return false }
        var complete = true
        for account in accounts {
            let stored = "host-token-" + account.id.uuidString
            let token = account.token.isEmpty ? secrets.read(stored) ?? "" : account.token
            guard !token.isEmpty else { continue }
            let address = account.hostURL.isEmpty ? account.kind.defaultURL : account.hostURL
            let kind: GitProviderKind
            switch account.kind {
            case .github: kind = .github
            case .gitlab: kind = .gitlab
            case .codeberg: kind = .gitea
            case .custom: kind = GitHost.of(URL(string: address))?.kind ?? .gitea
            }
            guard let typed = GitHost.custom(kind: kind, address: address) else {
                complete = false
                continue
            }
            let host = hosts.first { $0.name == typed.name } ?? typed
            do {
                if secrets.read(Secret.token(host)) == nil { try secrets.write(token, to: Secret.token(host)) }
                if !hosts.contains(host) {
                    state.customHosts = (state.customHosts ?? []) + [host]
                    GitHost.register(state.customHosts ?? [])
                    shareHosts()
                }
                // The account name is filled in by the next refresh.
                if login(for: host) == nil { state.logins = (state.logins ?? [:]).merging([host.name: ""]) { old, _ in old } }
            } catch {
                complete = false
            }
        }
        save()
        return complete
    }

    /// Validates the token before it is stored in the Keychain.
    func connect(_ host: GitHost, token: String) async {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        hostErrors[host.name] = nil
        do {
            let login = try await GitProviderClient(host: host, token: token, transport: transport).login()
            try secrets.write(token, to: Secret.token(host))
            state.logins = (state.logins ?? [:]).merging([host.name: login]) { _, new in new }
            save()
        } catch {
            hostErrors[host.name] = error.localizedDescription
        }
    }

    func signOut(_ host: GitHost) {
        do {
            try secrets.write(nil, to: Secret.token(host))
            forget(host)
        } catch {
            hostErrors[host.name] = error.localizedDescription
        }
    }

    /// Drops everything fetched with a token that is gone.
    private func forget(_ host: GitHost) {
        if let server = URL(string: host.apiURL)?.host() {
            let cache = gitCache
            Task { await cache.forget(host: server) }
        }
        assistant.reset()
        state.logins?[host.name] = nil
        if host.name == "github.com" { state.githubLogin = nil }
        state.remoteRepositories?.removeAll { $0.host == host.name }
        state.remoteMetadata = state.remoteMetadata?.filter { $0.value.host != host.name }
        issueLists = issueLists.filter { !$0.key.hasPrefix(host.name + "/") }
        incompleteIssueLists = incompleteIssueLists.filter { !$0.key.hasPrefix(host.name + "/") }
        hostErrors[host.name] = nil
        save()
    }

    /// Lists the repositories of every signed-in account and looks up the added ones.
    func refreshHosts(_ repositories: [Repository]) async {
        reloadAccounts()
        let added = repositories.compactMap(remoteRef)
        for host in hosts where secrets.read(Secret.token(host)) != nil {
            let client = client(host)
            do {
                let login: String
                if let known = self.login(for: host), !known.isEmpty { login = known } else { login = try await client.login() }
                let account = try await client.repositories()
                var found = Dictionary(account.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                // Added repositories the account does not own are looked up one by one.
                for ref in added where ref.host == host && found[ref.id] == nil {
                    found[ref.id] = (try? await client.repository(ref.path)) ?? state.remoteMetadata?[ref.id]
                }
                // Signed out while this was running.
                guard secrets.read(Secret.token(host)) != nil else { continue }
                state.logins = (state.logins ?? [:]).merging([host.name: login]) { _, new in new }
                state.remoteRepositories = (state.remoteRepositories ?? []).filter { $0.host != host.name } + account
                state.remoteMetadata = (state.remoteMetadata ?? [:]).filter { $0.value.host != host.name }.merging(found) { _, new in new }
                hostErrors[host.name] = nil
                save()
            } catch {
                hostErrors[host.name] = error.localizedDescription
            }
        }
    }

    func remoteBranches(_ ref: RemoteRef) async throws -> [String] {
        try await client(ref.host).branches(ref.path)
    }

    func remoteCommits(_ ref: RemoteRef, branch: String) async throws -> [RemoteCommit] {
        try await client(ref.host).commits(ref.path, branch: branch)
    }

    func remoteRepository(_ ref: RemoteRef) async throws -> RemoteRepository {
        try await client(ref.host).repository(ref.path)
    }

    func issueList(_ ref: RemoteRef, open: Bool) -> [RemoteIssue]? {
        issueLists["\(ref.id)|\(open)"]
    }

    func loadIssues(_ ref: RemoteRef, open: Bool, loadingEverything: Bool = false) async throws {
        let key = "\(ref.id)|\(open)"
        let list = try await client(ref.host).issueList(ref.path, open: open, maximumPages: loadingEverything ? Self.allPages : Self.firstPages)
        issueLists[key] = list.issues
        incompleteIssueLists[key] = list.isComplete ? nil : true
    }

    /// Enough for browsing; selecting everything loads all of them.
    private static let firstPages = 5
    private static let allPages = 200

    /// `false` when more issues exist on the server than are loaded.
    func isIssueListComplete(_ ref: RemoteRef, open: Bool) -> Bool {
        incompleteIssueLists["\(ref.id)|\(open)"] == nil
    }

    func comments(_ ref: RemoteRef, issue: Int) async throws -> [RemoteComment] {
        try await client(ref.host).comments(ref.path, issue: issue)
    }

    // MARK: - Changes on the server

    func canWrite(to host: GitHost) -> Bool { login(for: host) != nil }

    /// Moves a changed issue into the right list.
    private func apply(_ issue: RemoteIssue, to ref: RemoteRef) {
        for open in [true, false] {
            let key = "\(ref.id)|\(open)"
            guard var list = issueLists[key] else { continue }
            list.removeAll { $0.number == issue.number }
            if issue.isOpen == open { list.insert(issue, at: 0) }
            issueLists[key] = list
        }
    }

    func createIssue(
        _ ref: RemoteRef, title: String, body: String,
        labels: [RemoteLabelOption] = [], assignees: [RemoteAssignee] = []
    ) async throws -> RemoteIssue {
        let issue = try await client(ref.host).createIssue(ref.path, title: title, body: body, labels: labels, assignees: assignees)
        apply(issue, to: ref)
        return issue
    }

    func updateIssue(_ ref: RemoteRef, number: Int, title: String?, body: String?) async throws -> RemoteIssue {
        let issue = try await client(ref.host).updateIssue(ref.path, number: number, title: title, body: body)
        apply(issue, to: ref)
        return issue
    }

    func setIssueOpen(_ ref: RemoteRef, number: Int, open: Bool, reason: IssueCloseReason? = nil) async throws -> RemoteIssue {
        try await setIssueState(ref, number: number, change: open ? .reopen : .close(reason))
    }

    /// Changes one issue's state and moves it between the cached lists.
    func setIssueState(_ ref: RemoteRef, number: Int, change: IssueStateChange) async throws -> RemoteIssue {
        let issue = try await client(ref.host).setIssueState(ref.path, number: number, change: change)
        apply(issue, to: ref)
        return issue
    }

    func addComment(_ ref: RemoteRef, issue: Int, body: String) async throws {
        try await client(ref.host).addComment(ref.path, issue: issue, body: body)
    }

    func remoteTags(_ ref: RemoteRef) async throws -> [String] {
        try await client(ref.host).tags(ref.path)
    }

    func createRef(_ ref: RemoteRef, name: String, commit: String, isTag: Bool) async throws {
        if isTag {
            try await client(ref.host).createTag(ref.path, name: name, commit: commit)
        } else {
            try await client(ref.host).createBranch(ref.path, name: name, commit: commit)
        }
    }

    func deleteRef(_ ref: RemoteRef, name: String, isTag: Bool) async throws {
        if isTag {
            try await client(ref.host).deleteTag(ref.path, name: name)
        } else {
            try await client(ref.host).deleteBranch(ref.path, name: name)
        }
    }

    // MARK: - App Store Connect

    var hasAppStoreCredentials: Bool { appStoreKey != nil }
    var apps: [AppStoreApp] { state.apps ?? [] }
    var appIcons: [String: URL] { state.appIcons ?? [:] }

    func storeIcon(for repository: Repository) -> URL? {
        mapping(for: repository).flatMap { appIcons[$0.appID] }
    }

    /// A link made on another device arrives before the apps were ever listed here.
    func lacksIcons(_ repositories: [Repository]) -> Bool {
        repositories.contains { mapping(for: $0) != nil && storeIcon(for: $0) == nil }
    }

    private static func credentials(in secrets: any SecretStore) -> AppStoreCredentials? {
        secrets.read(Secret.appStore).flatMap { try? JSONDecoder().decode(AppStoreCredentials.self, from: Data($0.utf8)) }
    }

    private var appStoreClient: AppStoreConnectClient? {
        guard appStoreKey != nil else { return nil }
        return Self.credentials(in: secrets).map { AppStoreConnectClient(credentials: $0, transport: transport) }
    }

    /// The release editor uses the same authenticated client and transport as
    /// synchronization. Mutating operations remain in the editor behind review.
    func releaseClient() -> AppStoreConnectClient? { appStoreClient }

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
        state.removedApps = nil
        state.releasedApps = nil
        state.unreleasedApps = nil
        unlinkedStatuses = [:]
        save()
    }

    func loadApps() async throws {
        guard let client = appStoreClient else { return }
        let apps = try await client.apps()
        state.apps = apps
        // Icons and availability are niceties; the list works without them.
        if var icons = try? await client.appIcons() {
            // Icons found earlier stay if their builds have dropped out of the list.
            icons.merge(state.appIcons ?? [:]) { new, _ in new }
            let older = await Self.perApp(apps.map(\.id).filter { icons[$0] == nil }) { try? await client.appIcon(appID: $0) }
            icons.merge(older.compactMapValues { $0 }) { _, new in new }
            state.appIcons = icons
        }
        let availability = await Self.perApp(apps.map(\.id)) { try? await client.isRemovedFromSale(appID: $0) }
        // An app that could not be checked keeps its last answer.
        var removed = state.removedApps ?? []
        for (appID, isRemoved) in availability.compactMapValues({ $0 }) {
            if isRemoved { removed.insert(appID) } else { removed.remove(appID) }
        }
        state.removedApps = removed

        // A first release is final, so only the others are asked again.
        var released = state.releasedApps ?? []
        let history = await Self.perApp(apps.map(\.id).filter { !released.contains($0) }) { appID -> Bool? in
            guard let versions = try? await client.versions(appID: appID) else { return nil }
            return versions.values.joined().contains { AppStoreVersion.wasReleased($0.state) }
        }
        var unreleased = (state.unreleasedApps ?? []).subtracting(released)
        for (appID, wasReleased) in history.compactMapValues({ $0 }) {
            if wasReleased {
                released.insert(appID)
                unreleased.remove(appID)
            } else {
                unreleased.insert(appID)
            }
        }
        state.releasedApps = released
        state.unreleasedApps = unreleased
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
        let oldFocusKey = focusKey(for: repository)
        let newFocusKey = mapping.map { "app:" + $0.appID } ?? key
        if oldFocusKey != newFocusKey, let focus = state.focuses?[oldFocusKey], state.focuses?[newFocusKey] == nil {
            state.focuses?[newFocusKey] = focus
            state.focuses?[oldFocusKey] = nil
            library?.setFocus(focus, for: newFocusKey)
        }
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

    func focus(for repository: Repository) -> PortfolioFocus {
        state.focuses?[focusKey(for: repository)] ?? PortfolioFocus()
    }

    func setFocus(_ focus: PortfolioFocus, for repository: Repository) {
        let key = focusKey(for: repository)
        state.focuses = state.focuses ?? [:]
        state.focuses?[key] = focus
        library?.setFocus(focus, for: key)
        save()
    }

    private func focusKey(for repository: Repository) -> String {
        mapping(for: repository).map { "app:" + $0.appID } ?? repository.stableKey
    }

    // MARK: - Linking by bundle identifier

    /// The App Store apps whose bundle identifier a repository's Xcode projects use.
    func detectedApps(for repository: Repository) async -> [AppStoreApp] {
        guard hasAppStoreCredentials else { return [] }
        if apps.isEmpty { try? await loadApps() }
        guard !apps.isEmpty else { return [] }

        var identifiers: Set<String> = []
        #if os(macOS)
        let reference = repository.source.isRemote
            ? "refs/remotes/origin/" + (repository.defaultBranchName ?? "main")
            : "HEAD"
        identifiers = await XcodeProjectScanner.identifiers(at: repository.url, reference: reference)
        #else
        if let ref = remoteRef(repository) {
            let client = client(ref.host)
            var branch = repository.defaultBranchName
            if branch == nil { branch = try? await client.repository(ref.path).defaultBranch }
            if let branch, let files = try? await client.projectFiles(ref.path, branch: branch) {
                identifiers = files.reduce(into: []) { $0.formUnion(XcodeProjectScanner.identifiers(in: $1)) }
            }
        }
        #endif
        return XcodeProjectScanner.matches(identifiers, in: apps.filter { !isAppHidden($0.id) })
    }

    /// Languages and device families named in the repository's Xcode projects.
    func xcodeTraits(for repository: Repository) async -> XcodeAppTraits {
        var texts: [String] = []
        #if os(macOS)
        let reference = repository.source.isRemote
            ? "refs/remotes/origin/" + (repository.defaultBranchName ?? "main")
            : "HEAD"
        texts = await XcodeProjectScanner.files(at: repository.url, reference: reference)
        #else
        if let ref = remoteRef(repository) {
            let client = client(ref.host)
            var branch = repository.defaultBranchName
            if branch == nil { branch = try? await client.repository(ref.path).defaultBranch }
            if let branch, let files = try? await client.projectFiles(ref.path, branch: branch) { texts = files }
        }
        #endif
        return XcodeAppTraits(projectFiles: texts)
    }

    struct LinkResult {
        var linked: [(repository: String, app: String)] = []
        /// Several apps fit, or the plan leaves the choice to the user.
        var undecided: [(repository: String, apps: String)] = []
        var unmatched = 0

        var summary: String {
            var lines: [String] = []
            if !linked.isEmpty {
                lines.append("Linked:\n" + linked.map { "\($0.repository) → \($0.app)" }.joined(separator: "\n"))
            }
            if !undecided.isEmpty {
                lines.append("Link these yourself:\n" + undecided.map { "\($0.repository): \($0.apps)" }.joined(separator: "\n"))
            }
            if unmatched > 0 {
                lines.append("No matching app found for \(unmatched) \(unmatched == 1 ? "repository" : "repositories").")
            }
            return lines.isEmpty ? "Every repository is already linked." : lines.joined(separator: "\n\n")
        }
    }

    /// Links the unlinked repositories to the one app their project belongs to.
    /// Existing links stay. `allows` keeps to the limits of the plan.
    @discardableResult
    func linkApps(_ repositories: [Repository], allows: (_ key: String, _ appID: String) -> Bool) async -> LinkResult {
        var result = LinkResult()
        var linked: [Repository] = []
        for repository in repositories where mapping(for: repository) == nil {
            let found = await detectedApps(for: repository)
            // Linked by hand while the project was read.
            guard mapping(for: repository) == nil else { continue }
            let key = repository.stableKey
            if found.count == 1, let app = found.first, allows(key, app.id) {
                let mapping = AppStoreMapping(appID: app.id, appName: app.name)
                state.mappings[key] = mapping
                library?.setMapping(mapping, for: key)
                save()
                linked.append(repository)
                result.linked.append((repository.name, app.name))
            } else if !found.isEmpty {
                result.undecided.append((repository.name, found.map(\.name).joined(separator: ", ")))
            } else {
                result.unmatched += 1
            }
        }
        if !linked.isEmpty { await synchronize(linked) }
        return result
    }

    /// The menu action: links what it can and reports it.
    func linkAll(_ repositories: [Repository], allows: (_ key: String, _ appID: String) -> Bool) async {
        guard !isLinking else { return }
        guard hasAppStoreCredentials else {
            linkReport = "Add an App Store Connect API key in Settings first."
            return
        }
        isLinking = true
        defer { isLinking = false }
        do {
            try await loadApps()
        } catch {
            linkReport = error.localizedDescription
            return
        }
        linkReport = await linkApps(repositories, allows: allows).summary
    }

    /// Fetches the status of the linked repositories among `repositories`.
    func synchronize(_ repositories: [Repository]) async {
        await refreshChannels(repositories)
        let mappings = Dictionary(repositories.compactMap { repository in
            mapping(for: repository).map { (repository.stableKey, $0) }
        }, uniquingKeysWith: { first, _ in first })
        guard !mappings.isEmpty, let client = appStoreClient else { return }

        syncCount += 1
        defer { syncCount -= 1 }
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
        // There is no Git here; ask the server.
        guard let ref = remoteRef(repository) else { return nil }
        return try? await client(ref.host).unshipped(ref.path, branch: branch, mapping: mapping, live: live)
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
