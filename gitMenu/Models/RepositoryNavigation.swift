import Foundation

enum RepositoryDetailMode: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case history = "History"
    case architecture = "Architecture"
    case issues = "Issues"
    case reviews = "Reviews"
    case plan = "Plan"
    case assets = "Assets"

    var id: String { rawValue }
}

/// A point in history that can be analyzed. A `nil` reference is the working copy,
/// or the default branch of a remote repository.
struct ArchitectureRevision: Hashable, Identifiable {
    let reference: String?
    let title: String

    var id: String { reference ?? "" }

    static func current(of repository: Repository) -> ArchitectureRevision {
        ArchitectureRevision(reference: nil, title: repository.source.isRemote ? "Default Branch" : "Working Copy")
    }

    static func commit(_ commit: GitCommit) -> ArchitectureRevision {
        let message = commit.message.count > 48 ? String(commit.message.prefix(46)) + "…" : commit.message
        return ArchitectureRevision(reference: commit.id, title: "\(commit.shortHash) \(message)")
    }

    static func branches(of repository: Repository) -> [ArchitectureRevision] {
        let namespace = repository.source.isRemote ? "refs/remotes/origin" : "refs/heads"
        return repository.branches.map {
            ArchitectureRevision(reference: "\(namespace)/\($0.name)", title: $0.name)
        }
    }

    static func custom(_ reference: String) -> ArchitectureRevision {
        let isHash = reference.count == 40 && reference.allSatisfy(\.isHexDigit)
        let short = reference.replacingOccurrences(of: "refs/heads/", with: "")
            .replacingOccurrences(of: "refs/remotes/origin/", with: "")
        return ArchitectureRevision(reference: reference, title: isHash ? String(reference.prefix(7)) : short)
    }
}
