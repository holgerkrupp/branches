import Foundation
#if SWIFT_PACKAGE
import ArchitectureServices
#endif

nonisolated public struct UnshippedCommit: Hashable, Sendable, Identifiable {
    public let id: String
    public let author: String
    public let date: String
    public let message: String
}

nonisolated public struct UnshippedCommits: Equatable, Sendable {
    public let tag: String
    public let branch: String
    public let count: Int
    /// Newest first, limited to the most recent ones.
    public let commits: [UnshippedCommit]
}

nonisolated public enum UnshippedState: Equatable, Sendable {
    case noLiveRelease
    case tagNotFound(String)
    case branchNotFound(String)
    case commits(UnshippedCommits)

    public var count: Int? {
        if case let .commits(value) = self { return value.count }
        return nil
    }
}

/// Counts the commits on the tracked branch that the live release does not contain.
nonisolated public struct UnshippedCommitsService: Sendable {
    private let git = GitCommandRunner()

    public init() {}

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
        guard let from = await commit("refs/tags/\(tag)", in: url) else { return .tagNotFound(tag) }
        let reference = (isRemote ? "refs/remotes/origin/" : "refs/heads/") + branch
        guard let to = await commit(reference, in: url) else { return .branchNotFound(branch) }

        do {
            let range = "\(from)..\(to)"
            let count = try await git.string(["rev-list", "--count", range], in: url)
            let log = try await git.string(["log", "-n", String(limit), "--date=short", "--pretty=format:%H%x1f%an%x1f%ad%x1f%s%x1e", range], in: url)
            let commits = log.split(separator: "\u{1E}").compactMap { record -> UnshippedCommit? in
                let fields = record.trimmingCharacters(in: .newlines).split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
                return fields.count == 4 ? UnshippedCommit(id: fields[0], author: fields[1], date: fields[2], message: fields[3]) : nil
            }
            return .commits(UnshippedCommits(
                tag: tag,
                branch: branch,
                count: Int(count.trimmingCharacters(in: .whitespacesAndNewlines)) ?? commits.count,
                commits: commits
            ))
        } catch {
            return .tagNotFound(tag)
        }
    }

    private func commit(_ reference: String, in url: URL) async -> String? {
        let output = try? await git.string(["rev-parse", "--verify", "--quiet", "--end-of-options", "\(reference)^{commit}"], in: url)
        return output?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
