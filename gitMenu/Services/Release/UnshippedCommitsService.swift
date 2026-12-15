import Foundation
#if os(macOS) && SWIFT_PACKAGE
import ArchitectureServices
#endif

nonisolated public struct UnshippedCommit: Hashable, Sendable, Identifiable {
    public let id: String
    public let author: String
    public let date: String
    public let message: String
}

nonisolated public struct UnshippedCommits: Equatable, Sendable {
    /// Tag name or commit hash the release was built from.
    public let base: String
    public let source: ReleaseSource
    public let version: String
    public let branch: String
    public let count: Int
    /// Newest first, limited to the most recent ones.
    public let commits: [UnshippedCommit]
}

nonisolated public enum UnshippedState: Equatable, Sendable {
    case noLiveRelease
    /// Neither the expected tag nor a commit identifying the version exists.
    case releaseNotFound(tag: String, version: String)
    case branchNotFound(String)
    case commits(UnshippedCommits)

    public var count: Int? {
        if case let .commits(value) = self { return value.count }
        return nil
    }
}

#if os(macOS)
/// Counts the commits on the tracked branch that the live release does not contain.
nonisolated public struct UnshippedCommitsService: Sendable {
    private let git = GitCommandRunner()

    public init() {}

    /// Runs off the main actor: scanning history for a release takes a moment.
    @concurrent
    public func unshipped(
        at url: URL,
        isRemote: Bool,
        branch: String,
        mapping: AppStoreMapping,
        live: AppStoreVersion?,
        limit: Int = 200
    ) async -> UnshippedState {
        guard let live else { return .noLiveRelease }
        let tag = mapping.tagName(version: live.versionString, build: live.buildNumber)
        let tagged = await commit("refs/tags/\(tag)", in: url)
        let reference = (isRemote ? "refs/remotes/origin/" : "refs/heads/") + branch
        guard let to = await commit(reference, in: url) else { return .branchNotFound(branch) }

        let from: String, base: String, source: ReleaseSource
        if let tagged {
            (from, base, source) = (tagged, tag, .tag)
        } else if let found = await ReleaseCommitFinder().find(version: live.versionString, on: to, in: url) {
            (from, base, source) = (found.commit, found.commit, found.source)
        } else {
            return .releaseNotFound(tag: tag, version: live.versionString)
        }

        do {
            let range = "\(from)..\(to)"
            let count = try await git.string(["rev-list", "--count", range], in: url)
            let log = try await git.string(["log", "-n", String(limit), "--date=short", "--pretty=format:%H%x1f%an%x1f%ad%x1f%s%x1e", range], in: url)
            let commits = log.split(separator: "\u{1E}").compactMap { record -> UnshippedCommit? in
                let fields = record.trimmingCharacters(in: .newlines).split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
                return fields.count == 4 ? UnshippedCommit(id: fields[0], author: fields[1], date: fields[2], message: fields[3]) : nil
            }
            return .commits(UnshippedCommits(
                base: base,
                source: source,
                version: live.versionString,
                branch: branch,
                count: Int(count.trimmingCharacters(in: .whitespacesAndNewlines)) ?? commits.count,
                commits: commits
            ))
        } catch {
            return .releaseNotFound(tag: tag, version: live.versionString)
        }
    }

    private func commit(_ reference: String, in url: URL) async -> String? {
        let output = try? await git.string(["rev-parse", "--verify", "--quiet", "--end-of-options", "\(reference)^{commit}"], in: url)
        return output?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
