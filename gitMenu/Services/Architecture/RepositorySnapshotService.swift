#if os(macOS)
import CryptoKit
import Foundation
#if SWIFT_PACKAGE
import GitMenuArchitecture
#endif

nonisolated public struct RepositoryIdentity: Hashable, Sendable {
    public let repositoryID: String
    public let revision: String
    public let fingerprint: String
}

nonisolated public struct RepositorySnapshotOptions: Sendable, Hashable {
    public var maxFileCount: Int
    public var maxTotalBytes: Int64
    public var maxFileSizeBytes: Int64
    public var maxDocumentCount: Int
    public var maxDocumentBytes: Int64

    public init(
        maxFileCount: Int = 10_000,
        maxTotalBytes: Int64 = 50 * 1024 * 1024,
        maxFileSizeBytes: Int64 = 2 * 1024 * 1024,
        maxDocumentCount: Int = 24,
        maxDocumentBytes: Int64 = 64 * 1024
    ) {
        self.maxFileCount = max(0, maxFileCount)
        self.maxTotalBytes = max(0, maxTotalBytes)
        self.maxFileSizeBytes = max(0, maxFileSizeBytes)
        self.maxDocumentCount = max(0, maxDocumentCount)
        self.maxDocumentBytes = max(0, maxDocumentBytes)
    }
}

/// Builds `RepositorySnapshot`s from a local repository or from Branches' bare cache of
/// a remote one. Everything is read-only: the checkout, index and refs are never touched.
nonisolated public struct RepositorySnapshotService: Sendable {
    private let git = GitCommandRunner()

    public init() {}

    /// - Parameter revision: `nil` analyzes the working copy (or the default branch of a
    ///   bare repository); otherwise any commit-ish.
    @concurrent
    public func snapshot(
        at url: URL,
        revision: String? = nil,
        options: RepositorySnapshotOptions = .init()
    ) async throws -> RepositorySnapshot {
        let location = try await locate(url, revision: revision)
        let (root, sha, readsWorkingTree) = (location.root, location.sha, location.readsWorkingTree)

        let candidates = readsWorkingTree
            ? try await workingTreeFiles(in: root)
            : try await commitFiles(sha, in: root)

        var files: [RepositoryFile] = []
        var totalBytes: Int64 = 0
        var omittedCount = 0
        var omittedBytes: Int64 = 0

        for candidate in candidates.sorted(by: { $0.path < $1.path }) {
            try Task.checkCancellation()
            guard !Self.isExcluded(candidate.path) else { continue }
            guard files.count < options.maxFileCount,
                  candidate.size <= options.maxFileSizeBytes,
                  totalBytes <= options.maxTotalBytes - candidate.size,
                  !(readsWorkingTree && Self.looksBinary(root.appendingPathComponent(candidate.path))) else {
                omittedCount += 1
                omittedBytes += candidate.size
                continue
            }
            totalBytes += candidate.size
            files.append(RepositoryFile(
                path: candidate.path,
                size: candidate.size,
                isDocumentation: Self.isDocumentation(candidate.path),
                isManifest: Self.isManifest(candidate.path),
                objectID: candidate.objectID
            ))
        }

        let fingerprint = readsWorkingTree ? Self.fingerprint(sha, candidates) : sha

        // READMEs and manifests nearest the root are the most informative.
        let highSignal = files
            .filter { ($0.isDocumentation || $0.isManifest) && $0.size <= options.maxDocumentBytes }
            .sorted { (Self.documentRank($0), $0.path) < (Self.documentRank($1), $1.path) }
            .prefix(options.maxDocumentCount)
        let partial = RepositorySnapshot(
            repositoryID: root.standardizedFileURL.path,
            rootURL: root,
            revision: sha,
            isWorkingTree: readsWorkingTree,
            fingerprint: fingerprint,
            files: files
        )
        let texts = try await contents(of: Array(highSignal), in: partial)

        return RepositorySnapshot(
            repositoryID: partial.repositoryID,
            rootURL: root,
            revision: sha,
            isWorkingTree: readsWorkingTree,
            fingerprint: fingerprint,
            files: files,
            documents: texts.keys.sorted().map { RepositoryDocument(path: $0, text: texts[$0]!) },
            omittedFileCount: omittedCount,
            omittedByteCount: omittedBytes
        )
    }

    /// UTF-8 text of the given files, keyed by path. Binary and unreadable files are left out.
    @concurrent
    public func contents(of files: [RepositoryFile], in snapshot: RepositorySnapshot) async throws -> [String: String] {
        guard !files.isEmpty else { return [:] }
        var result: [String: String] = [:]

        if snapshot.isWorkingTree {
            for file in files {
                try Task.checkCancellation()
                if let data = try? Data(contentsOf: snapshot.rootURL.appendingPathComponent(file.path)),
                   let text = Self.text(from: data) {
                    result[file.path] = text
                }
            }
            return result
        }

        let wanted = files.filter { $0.objectID != nil }
        let request = Data(wanted.map { $0.objectID! + "\n" }.joined().utf8)
        let output = try await git.data(["cat-file", "--batch"], in: snapshot.rootURL, input: request)

        // Each answer is "<oid> <type> <size>\n<content>\n".
        var index = output.startIndex
        for file in wanted {
            try Task.checkCancellation()
            guard let newline = output[index...].firstIndex(of: 0x0A) else { break }
            let header = String(decoding: output[index..<newline], as: UTF8.self).split(separator: " ")
            index = output.index(after: newline)
            guard header.count == 3, let size = Int(header[2]) else { continue }
            let end = output.index(index, offsetBy: size, limitedBy: output.endIndex) ?? output.endIndex
            if let text = Self.text(from: output.subdata(in: index..<end)) {
                result[file.path] = text
            }
            index = output.index(end, offsetBy: 1, limitedBy: output.endIndex) ?? output.endIndex
        }
        return result
    }

    /// Repository, commit and content fingerprint without reading any file contents;
    /// matches what `snapshot(at:revision:)` would report.
    @concurrent
    public func identity(at url: URL, revision: String? = nil) async throws -> RepositoryIdentity {
        let location = try await locate(url, revision: revision)
        var fingerprint = location.sha
        if location.readsWorkingTree {
            fingerprint = Self.fingerprint(location.sha, try await workingTreeFiles(in: location.root))
        }
        return RepositoryIdentity(
            repositoryID: location.root.standardizedFileURL.path,
            revision: location.sha,
            fingerprint: fingerprint
        )
    }

    private struct Location {
        let root: URL
        let sha: String
        let readsWorkingTree: Bool
    }

    private func locate(_ url: URL, revision: String?) async throws -> Location {
        let isBare = try await trimmed(["rev-parse", "--is-bare-repository"], in: url) == "true"
        let root = isBare ? url : URL(fileURLWithPath: try await trimmed(["rev-parse", "--show-toplevel"], in: url), isDirectory: true)
        let sha: String
        if let revision {
            sha = try await resolveCommit(revision, in: root)
        } else if isBare {
            sha = try await resolveDefaultCommit(in: root)
        } else {
            sha = try await resolveCommit("HEAD", in: root)
        }
        return Location(root: root, sha: sha, readsWorkingTree: revision == nil && !isBare)
    }

    private static func fingerprint(_ sha: String, _ candidates: [Candidate]) -> String {
        var hasher = SHA256()
        for candidate in candidates.sorted(by: { $0.path < $1.path }) {
            hasher.update(data: Data("\(candidate.path)\u{0}\(candidate.size)\u{0}\(candidate.modified)\u{0}".utf8))
        }
        return sha + "-" + hasher.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Git

    private struct Candidate {
        let path: String
        let size: Int64
        var modified: TimeInterval = 0
        var objectID: String?
    }

    private func trimmed(_ arguments: [String], in url: URL) async throws -> String {
        try await git.string(arguments, in: url).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func resolveCommit(_ revision: String, in url: URL) async throws -> String {
        try await trimmed(["rev-parse", "--verify", "--end-of-options", "\(revision)^{commit}"], in: url)
    }

    private func resolveDefaultCommit(in url: URL) async throws -> String {
        for reference in ["refs/remotes/origin/HEAD", "HEAD", "refs/remotes/origin/main", "refs/remotes/origin/master"] {
            if let sha = try? await resolveCommit(reference, in: url) { return sha }
        }
        let newest = try await trimmed(["for-each-ref", "--count=1", "--sort=-committerdate", "--format=%(objectname)", "refs/remotes", "refs/heads"], in: url)
        return try await resolveCommit(newest.isEmpty ? "HEAD" : newest, in: url)
    }

    private func workingTreeFiles(in root: URL) async throws -> [Candidate] {
        let output = try await git.string(["ls-files", "-z"], in: root)
        return output.split(separator: "\0").compactMap { entry in
            let path = String(entry)
            let url = root.appendingPathComponent(path)
            // Skips deleted files, submodules and symlinks (which may point outside the repository).
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { return nil }
            return Candidate(
                path: path,
                size: Int64(values.fileSize ?? 0),
                modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0
            )
        }
    }

    private func commitFiles(_ sha: String, in root: URL) async throws -> [Candidate] {
        let output = try await git.string(["ls-tree", "-r", "-z", "--long", "--full-tree", sha], in: root)
        return output.split(separator: "\0").compactMap { entry in
            guard let tab = entry.firstIndex(of: "\t") else { return nil }
            let fields = entry[..<tab].split(separator: " ", omittingEmptySubsequences: true)
            // 100644/100755 are regular files; 120000 is a symlink, 160000 a submodule.
            guard fields.count == 4, fields[0].hasPrefix("100"), let size = Int64(fields[3]) else { return nil }
            return Candidate(path: String(entry[entry.index(after: tab)...]), size: size, objectID: String(fields[2]))
        }
    }

    // MARK: - Filtering

    private static let excludedDirectories: Set<String> = [
        ".git", "build", ".build", "deriveddata", "node_modules", "pods", "carthage", "vendor", "vendors",
        "third_party", "thirdparty", "dist", ".swiftpm", "xcuserdata", "__pycache__", ".venv", "venv", ".gradle"
    ]

    private static let binaryExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp", "icns", "ico", "pdf", "zip", "gz", "tar",
        "7z", "rar", "dmg", "pkg", "ipa", "apk", "jar", "class", "o", "a", "so", "dylib", "framework", "exe",
        "dll", "bin", "dat", "sqlite", "db", "car", "nib", "ttf", "otf", "woff", "woff2", "mp3", "mp4", "m4a",
        "mov", "wav", "aiff", "psd", "ai", "sketch", "keychain", "p12", "cer", "mobileprovision", "p8"
    ]

    public static func isExcluded(_ path: String) -> Bool {
        let components = path.lowercased().split(separator: "/")
        guard let name = components.last else { return true }
        if components.dropLast().contains(where: { excludedDirectories.contains(String($0)) }) { return true }
        if let dot = name.lastIndex(of: "."), binaryExtensions.contains(String(name[name.index(after: dot)...])) {
            return true
        }
        return [".generated.swift", ".pb.swift", ".grpc.swift", "+coredataproperties.swift", ".min.js", ".min.css", ".map"]
            .contains { name.hasSuffix($0) }
    }

    static func isDocumentation(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        let stem = (name as NSString).deletingPathExtension
        return ["readme", "changelog", "license", "architecture", "contributing"].contains(stem)
            || ["md", "mdx", "rst", "adoc"].contains((name as NSString).pathExtension)
    }

    static func isManifest(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return [
            "package.swift", "project.pbxproj", "contents.xcworkspacedata", "podfile", "cartfile", "project.yml",
            "package.json", "cargo.toml", "go.mod", "pom.xml", "build.gradle", "build.gradle.kts",
            "settings.gradle", "pyproject.toml", "requirements.txt", "gemfile", "composer.json",
            "cmakelists.txt", "makefile", "dockerfile", "docker-compose.yml", "docker-compose.yaml"
        ].contains(name)
    }

    private static func documentRank(_ file: RepositoryFile) -> Int {
        let depth = file.path.split(separator: "/").count
        let name = (file.path as NSString).lastPathComponent.lowercased()
        return (file.isManifest ? 0 : name.hasPrefix("readme") ? 100 : 200) + depth
    }

    private static func text(from data: Data) -> String? {
        guard !data.prefix(8_000).contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func looksBinary(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 8_000))?.contains(0) ?? false
    }
}
#endif
