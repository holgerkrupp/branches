#if os(iOS)
import Foundation
import Observation

/// The repositories an iPhone or iPad can show: those saved in the iCloud list that
/// are on GitHub, and the rest of the signed-in account.
@MainActor
@Observable
final class MobileRepositories {
    let releases: ReleaseStore
    private(set) var defaultBranches: [String: String] = [:]
    private(set) var isRefreshing = false

    init(releases: ReleaseStore) {
        self.releases = releases
    }

    private static let keyPrefix = "git:github.com/"

    var added: [Repository] {
        releases.libraryEntries.compactMap { entry in
            guard entry.key.hasPrefix(Self.keyPrefix) else { return nil }
            return repository(fullName: String(entry.key.dropFirst(Self.keyPrefix.count)), name: entry.name)
        }
        .filter { !releases.isHidden($0) }
    }

    /// Saved on a Mac without a GitHub remote, so there is nothing to read here.
    var macOnlyCount: Int {
        releases.libraryEntries.filter { !$0.key.hasPrefix(Self.keyPrefix) }.count
    }

    var notAdded: [GitHubRepository] {
        let keys = Set(releases.libraryEntries.map(\.key))
        return releases.accountRepositories.filter { !keys.contains(Self.keyPrefix + $0.id) }
    }

    func linked(to appID: String) -> Repository? {
        added.first { releases.mapping(for: $0)?.appID == appID }
    }

    func repository(fullName: String, name: String) -> Repository {
        let webURL = URL(string: "https://github.com/\(fullName)") ?? URL(string: "https://github.com")!
        let details = releases.metadata(forFullName: fullName)
        return Repository(
            // Stable, so a selection survives reloading the list.
            id: Self.identifier(for: fullName.lowercased()),
            source: .remote(remoteURL: webURL.absoluteString + ".git"),
            url: webURL,
            name: name,
            path: details?.fullName ?? fullName,
            icon: .symbol("network", .main),
            branches: [],
            commits: [],
            defaultBranchName: details?.defaultBranch ?? defaultBranches[fullName.lowercased()],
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

    func add(_ remote: GitHubRepository) {
        releases.addToLibrary(repository(fullName: remote.fullName, name: String(remote.fullName.split(separator: "/").last ?? "")))
        Task { await refresh() }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        await releases.refreshGitHub(added)
        for repository in added where repository.defaultBranchName == nil {
            if let details = try? await releases.gitHubRepository(repository.path) {
                defaultBranches[repository.path.lowercased()] = details.defaultBranch
            }
        }
        await releases.synchronize(added)
        if !releases.apps.isEmpty { try? await releases.loadApps() }
        await releases.updateUnshipped(added)
    }
}
#endif
