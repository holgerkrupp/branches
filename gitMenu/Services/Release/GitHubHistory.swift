import Foundation

/// History read from GitHub, for devices without a local copy.
nonisolated public struct GitHubCommit: Decodable, Hashable, Sendable, Identifiable {
    private struct Detail: Decodable, Hashable, Sendable {
        struct Author: Decodable, Hashable, Sendable { let name: String?; let date: String? }
        let message: String
        let author: Author?
    }

    public let sha: String
    private let commit: Detail

    public var id: String { sha }
    public var subject: String { String(commit.message.prefix { $0 != "\n" && $0 != "\r" }) }
    public var author: String { commit.author?.name ?? "Unknown" }
    /// `yyyy-MM-dd`
    public var day: String { String(commit.author?.date?.prefix(10) ?? "") }
}

nonisolated extension GitHubClient {
    public func branches(_ fullName: String) async throws -> [String] {
        struct Branch: Decodable { let name: String }
        return try await get("/repos/\(fullName)/branches?per_page=100", as: [Branch].self).map(\.name)
    }

    /// Newest first.
    public func commits(_ fullName: String, branch: String) async throws -> [GitHubCommit] {
        try await get("/repos/\(fullName)/commits?sha=\(Self.query(branch))&per_page=100", as: [GitHubCommit].self)
    }

    /// The commits on `branch` that the live release does not contain. Without a tag
    /// named like the release, the newest commit announcing the version stands in.
    public func unshipped(
        _ fullName: String,
        branch: String,
        mapping: AppStoreMapping,
        live: AppStoreVersion?
    ) async throws -> UnshippedState {
        guard let live else { return .noLiveRelease }
        let tag = mapping.tagName(version: live.versionString, build: live.buildNumber)

        var base = tag
        var source = ReleaseSource.tag
        do {
            _ = try await get("/repos/\(fullName)/git/ref/tags/\(Self.path(tag))", as: Reference.self)
        } catch GitHubError.server(404) {
            let matches = ReleaseCommitFinder.matcher(for: live.versionString)
            guard let release = try await commits(fullName, branch: branch).first(where: { matches($0.subject) }) else {
                return .releaseNotFound(tag: tag, version: live.versionString)
            }
            (base, source) = (release.sha, .commitMessage)
        }

        struct Comparison: Decodable {
            let totalCommits: Int
            let commits: [GitHubCommit]
            enum CodingKeys: String, CodingKey { case totalCommits = "total_commits", commits }
        }
        let comparison = try await get("/repos/\(fullName)/compare/\(Self.path(base))...\(Self.path(branch))", as: Comparison.self)
        return .commits(UnshippedCommits(
            base: base,
            source: source,
            version: live.versionString,
            branch: branch,
            count: comparison.totalCommits,
            commits: comparison.commits.reversed().prefix(200).map {
                UnshippedCommit(id: $0.sha, author: $0.author, date: $0.day, message: $0.subject)
            }
        ))
    }

    private struct Reference: Decodable { let ref: String }

    private static func path(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    private static func query(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
