#if os(iOS)
import Foundation
import Observation

/// The repositories an iPhone or iPad can show: those saved in the iCloud list that
/// are on a known Git server, and the rest of the signed-in accounts.
@MainActor
@Observable
final class MobileRepositories {
    let releases: ReleaseStore
    private(set) var defaultBranches: [String: String] = [:]
    private(set) var isRefreshing = false

    init(releases: ReleaseStore) {
        self.releases = releases
    }

    private static let keyPrefix = "git:"

    /// The server and path of a library entry's key, if the app can read that server.
    private func ref(_ key: String) -> RemoteRef? {
        guard key.hasPrefix(Self.keyPrefix) else { return nil }
        return RemoteRef(webURL: URL(string: "https://" + key.dropFirst(Self.keyPrefix.count)))
    }

    var added: [Repository] {
        releases.libraryEntries.compactMap { entry in
            ref(entry.key).map { repository($0, name: entry.name) }
        }
        .filter { !releases.isHidden($0) }
    }

    /// Everything is hosted here, so the free version opens one of these.
    var hostedKeys: [String] {
        releases.libraryEntries.map(\.key).filter { ref($0) != nil }
    }

    func isLocked(_ repository: Repository, by subscription: SubscriptionManager) -> Bool {
        subscription.isRepositoryLocked(repository.stableKey, existing: hostedKeys)
    }

    /// Saved on a Mac without a server this app knows, so there is nothing to read here.
    var macOnlyCount: Int {
        releases.libraryEntries.filter { ref($0.key) == nil }.count
    }

    var notAdded: [RemoteRepository] {
        let keys = Set(releases.libraryEntries.map(\.key))
        return releases.accountRepositories.filter { !keys.contains(Self.keyPrefix + $0.id) }
    }

    func linked(to appID: String) -> Repository? {
        added.first { releases.mapping(for: $0)?.appID == appID }
    }

    func repository(_ ref: RemoteRef, name: String) -> Repository {
        let details = releases.metadata(id: ref.id)
        // Keys are lowercase; the server knows the original spelling.
        let webURL = ref.host.webURL(details?.path ?? ref.path)
        return Repository(
            // Stable, so a selection survives reloading the list.
            id: Self.identifier(for: ref.id),
            source: .remote(remoteURL: webURL.absoluteString + ".git"),
            url: webURL,
            name: name,
            path: ref.host.name + "/" + (details?.path ?? ref.path),
            icon: .symbol("network", .main),
            branches: [],
            commits: [],
            defaultBranchName: details?.defaultBranch ?? defaultBranches[ref.id],
            originWebURL: webURL,
            hasRemote: true
        )
    }

    private static func identifier(for text: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (index, byte) in text.utf8.enumerated() {
            bytes[index % 16] = bytes[index % 16] &* 31 &+ byte
        }
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    func add(_ remote: RemoteRepository, subscription: SubscriptionManager) {
        guard let ref = ref(Self.keyPrefix + remote.id) else { return }
        let name = String(remote.path.split(separator: "/").last ?? "")
        releases.addToLibrary(repository(ref, name: name))
        // The account list already knows the default branch.
        if let branch = remote.defaultBranch { defaultBranches[ref.id] = branch }
        // A full refresh would be skipped while another one runs.
        Task {
            let added = repository(ref, name: name)
            await releases.linkApps([added]) {
                subscription.allowsAutomaticLink($0, appID: $1, linked: releases.linkedApps)
            }
            await releases.synchronize([added])
            await releases.updateUnshipped([added])
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        await releases.refreshHosts(added)
        for repository in added where repository.defaultBranchName == nil {
            if let ref = releases.remoteRef(repository), let details = try? await releases.remoteRepository(ref) {
                defaultBranches[ref.id] = details.defaultBranch
            }
        }
        await releases.synchronize(added)
        if !releases.apps.isEmpty || releases.lacksIcons(added) { try? await releases.loadApps() }
        await releases.updateUnshipped(added)
    }
}
#endif
