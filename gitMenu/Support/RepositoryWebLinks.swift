import Foundation

/// Web URLs on the repository host, for the layouts of GitHub, GitLab and Gitea.
nonisolated enum RepositoryWebLinks {
    private static func isGitLab(_ base: URL) -> Bool { base.host()?.lowercased().contains("gitlab") ?? false }

    private static func isGitea(_ base: URL) -> Bool {
        let host = base.host()?.lowercased() ?? ""
        return ["codeberg", "gitea", "forgejo"].contains(where: host.contains)
    }

    static func file(_ path: String, revision: String, base: URL) -> URL {
        let prefix = isGitLab(base) ? "-/blob" : isGitea(base) ? "src/commit" : "blob"
        return base.appendingPathComponent(prefix).appendingPathComponent(revision).appendingPathComponent(path)
    }

    static func commit(_ sha: String, base: URL) -> URL {
        base.appendingPathComponent(isGitLab(base) ? "-/commit" : "commit").appendingPathComponent(sha)
    }

    static func compare(from: String, to: String, base: URL) -> URL {
        base.appendingPathComponent(isGitLab(base) ? "-/compare" : "compare").appendingPathComponent("\(from)...\(to)")
    }
}
