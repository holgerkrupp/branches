import Foundation

/// Web URLs on the repository host, for the layouts of GitHub, GitLab and Gitea.
nonisolated enum RepositoryWebLinks {
    private static func kind(_ base: URL) -> GitProviderKind { GitHost.of(base)?.kind ?? .github }

    static func file(_ path: String, revision: String, base: URL) -> URL {
        let prefix: String
        switch kind(base) {
        case .gitlab: prefix = "-/blob"
        case .gitea: prefix = "src/commit"
        case .github: prefix = "blob"
        }
        return base.appendingPathComponent(prefix).appendingPathComponent(revision).appendingPathComponent(path)
    }

    static func commit(_ sha: String, base: URL) -> URL {
        base.appendingPathComponent(kind(base) == .gitlab ? "-/commit" : "commit").appendingPathComponent(sha)
    }

    static func compare(from: String, to: String, base: URL) -> URL {
        base.appendingPathComponent(kind(base) == .gitlab ? "-/compare" : "compare").appendingPathComponent("\(from)...\(to)")
    }
}
