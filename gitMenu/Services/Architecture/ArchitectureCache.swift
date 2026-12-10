#if os(macOS)
import CryptoKit
import Foundation
#if SWIFT_PACKAGE
import GitMenuArchitecture
#endif

nonisolated public struct ArchitectureCacheKey: Codable, Hashable, Sendable {
    public let repositoryID: String
    /// Commit SHA, or commit plus working-tree state.
    public let fingerprint: String
    public let schema: Int
    public let analyzerVersion: Int
    /// Distinguishes rule-based results from refined ones.
    public let variant: String

    public init(
        repositoryID: String,
        fingerprint: String,
        schema: Int = RepositoryArchitecture.schemaVersion,
        analyzerVersion: Int = RepositoryAnalysis.analyzerVersion,
        variant: String = "rules"
    ) {
        self.repositoryID = repositoryID
        self.fingerprint = fingerprint
        self.schema = schema
        self.analyzerVersion = analyzerVersion
        self.variant = variant
    }

    var fileName: String {
        let value = [repositoryID, fingerprint, String(schema), String(analyzerVersion), variant].joined(separator: "\u{0}")
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
    }
}

nonisolated public struct ArchitectureCacheLimits: Hashable, Sendable {
    public var maxEntries: Int
    public var maxBytes: Int64

    public init(maxEntries: Int = 60, maxBytes: Int64 = 40 * 1024 * 1024) {
        self.maxEntries = max(0, maxEntries)
        self.maxBytes = max(0, maxBytes)
    }
}

/// On-device cache of derived diagrams, one file per key, evicting the least recently used.
public actor ArchitectureCache {
    private struct Entry: Codable {
        let key: ArchitectureCacheKey
        let diagram: ArchitectureDiagram
    }

    public static let shared = ArchitectureCache(directory: URL.applicationSupportDirectory
        .appendingPathComponent("gitMenu/ArchitectureCache", isDirectory: true))

    private let directory: URL
    private let limits: ArchitectureCacheLimits

    public init(directory: URL, limits: ArchitectureCacheLimits = .init()) {
        self.directory = directory
        self.limits = limits
    }

    public func diagram(for key: ArchitectureCacheKey) -> ArchitectureDiagram? {
        let url = directory.appendingPathComponent(key.fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let entry = try? JSONDecoder().decode(Entry.self, from: data), entry.key == key else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return entry.diagram
    }

    public func insert(_ diagram: ArchitectureDiagram, for key: ArchitectureCacheKey) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Entry(key: key, diagram: diagram))
        try data.write(to: directory.appendingPathComponent(key.fileName), options: .atomic)
        evict()
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    public func count() -> Int { entries().count }

    private func entries() -> [(url: URL, date: Date, size: Int64)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.filter { $0.pathExtension == "json" }.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return (url, values?.contentModificationDate ?? .distantPast, Int64(values?.fileSize ?? 0))
        }
    }

    private func evict() {
        var count = 0
        var bytes: Int64 = 0
        for entry in entries().sorted(by: { $0.date > $1.date }) {
            count += 1
            bytes += entry.size
            if count > limits.maxEntries || bytes > limits.maxBytes {
                try? FileManager.default.removeItem(at: entry.url)
            }
        }
    }
}
#endif
