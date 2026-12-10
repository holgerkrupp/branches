import Foundation

/// One tracked, analyzable file of a repository snapshot.
nonisolated public struct RepositoryFile: Codable, Hashable, Sendable, Identifiable {
    public let path: String
    public let size: Int64
    public let isDocumentation: Bool
    public let isManifest: Bool
    /// Git blob ID. Only set for snapshots read from a commit.
    public let objectID: String?

    public init(path: String, size: Int64, isDocumentation: Bool = false, isManifest: Bool = false, objectID: String? = nil) {
        self.path = path
        self.size = size
        self.isDocumentation = isDocumentation
        self.isManifest = isManifest
        self.objectID = objectID
    }

    public var id: String { path }
}

nonisolated public struct RepositoryTreeNode: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case directory, file }

    public let name: String
    public let path: String
    public let kind: Kind
    public let size: Int64?
    public let children: [RepositoryTreeNode]

    public init(name: String, path: String, kind: Kind, size: Int64? = nil, children: [RepositoryTreeNode] = []) {
        self.name = name
        self.path = path
        self.kind = kind
        self.size = size
        self.children = children
    }

    public var id: String { path }

    /// Builds a normalized, deterministically sorted tree from repository-relative paths.
    public static func tree(for files: [RepositoryFile]) -> RepositoryTreeNode {
        final class Builder {
            var children: [String: Builder] = [:]
            var size: Int64?
        }

        let root = Builder()
        for file in files {
            var node = root
            for component in file.path.split(separator: "/").map(String.init) {
                let child = node.children[component] ?? Builder()
                node.children[component] = child
                node = child
            }
            node.size = file.size
        }

        func freeze(_ builder: Builder, name: String, path: String) -> RepositoryTreeNode {
            let isFile = builder.children.isEmpty && !path.isEmpty
            return RepositoryTreeNode(
                name: name,
                path: path,
                kind: isFile ? .file : .directory,
                size: isFile ? builder.size : nil,
                children: builder.children.keys.sorted().map {
                    freeze(builder.children[$0]!, name: $0, path: path.isEmpty ? $0 : "\(path)/\($0)")
                }
            )
        }
        return freeze(root, name: "", path: "")
    }
}

/// Text of a README, other documentation, or project manifest.
nonisolated public struct RepositoryDocument: Codable, Hashable, Sendable, Identifiable {
    public let path: String
    public let text: String
    public var id: String { path }

    public init(path: String, text: String) {
        self.path = path
        self.text = text
    }
}

nonisolated public struct RepositorySnapshot: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public let schema: Int
    public let repositoryID: String
    public let rootURL: URL
    /// Commit SHA the snapshot is based on.
    public let revision: String
    /// `true` when file contents come from the working copy rather than from `revision`.
    public let isWorkingTree: Bool
    /// Changes whenever the analyzed content changes. Equals `revision` for commit snapshots.
    public let fingerprint: String
    public let files: [RepositoryFile]
    public let tree: RepositoryTreeNode
    public let documents: [RepositoryDocument]
    public let omittedFileCount: Int
    public let omittedByteCount: Int64

    public init(
        repositoryID: String,
        rootURL: URL,
        revision: String,
        isWorkingTree: Bool = false,
        fingerprint: String? = nil,
        files: [RepositoryFile],
        documents: [RepositoryDocument] = [],
        omittedFileCount: Int = 0,
        omittedByteCount: Int64 = 0,
        schema: Int = RepositorySnapshot.schemaVersion
    ) {
        self.schema = schema
        self.repositoryID = repositoryID
        self.rootURL = rootURL
        self.revision = revision
        self.isWorkingTree = isWorkingTree
        self.fingerprint = fingerprint ?? revision
        self.files = files
        self.tree = RepositoryTreeNode.tree(for: files)
        self.documents = documents
        self.omittedFileCount = omittedFileCount
        self.omittedByteCount = omittedByteCount
    }

    public var documentation: [RepositoryFile] { files.filter(\.isDocumentation) }
    public var manifests: [RepositoryFile] { files.filter(\.isManifest) }
}
