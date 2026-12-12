import CryptoKit
import Foundation

/// Keeps what a Git server sent, so the same data is not requested again. Answers
/// younger than a few minutes are reused; older ones are only confirmed with the
/// server, which GitHub does not count against the rate limit.
public actor CachingTransport: HTTPTransport {
    public static let freshness: TimeInterval = 5 * 60
    private static let unusedAfter: TimeInterval = 30 * 24 * 3600

    /// Set while the user asks for a refresh: recent answers are confirmed too.
    @TaskLocal public static var asksServer = false

    private nonisolated struct Entry: Codable {
        var body: Data
        var status: Int
        var etag: String?
        var modified: String?
        var fetched: Date
    }

    private let base: any HTTPTransport
    private let directory: URL
    private let now: @Sendable () -> Date
    private var entries: [String: Entry] = [:]
    private var running: [String: Task<(Data, Int), any Error>] = [:]
    /// Until when a server refuses requests, by host and token.
    private var blocked: [String: Date] = [:]
    /// When something was last changed on a host; older answers may be outdated.
    private var changed: [String: Date] = [:]

    public init(base: any HTTPTransport, directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.base = base
        self.directory = directory
        self.now = now
        Self.prune(directory, before: now().addingTimeInterval(-Self.unusedAfter))
    }

    public func send(_ request: URLRequest) async throws -> (Data, Int) {
        guard let url = request.url, let host = url.host()?.lowercased() else { return try await base.send(request) }
        // Another token sees other things, so it gets its own answers.
        let account = Self.hash(["Authorization", "PRIVATE-TOKEN"].compactMap { request.value(forHTTPHeaderField: $0) }.joined())

        guard request.httpMethod ?? "GET" == "GET" else {
            let reply = try await base.reply(request)
            if 200..<300 ~= reply.status { changed[host] = now() }
            try refuseIfLimited(reply, host: host, account: account)
            return (reply.data, reply.status)
        }

        let key = host + "/" + Self.hash(account + url.absoluteString)
        let cached = entry(key)
        if let cached {
            // A file blob is named by its content and never changes.
            let isPermanent = url.path().contains("/blobs/")
            let isRecent = now().timeIntervalSince(cached.fetched) < Self.freshness
                && cached.fetched > changed[host] ?? .distantPast
            if isPermanent && cached.status == 200 || isRecent && !Self.asksServer { return (cached.body, cached.status) }
        }
        if let until = blocked[host + account], until > now() {
            if let cached, cached.status == 200 { return (cached.body, cached.status) }
            throw GitProviderError.rateLimited(host: host, until: until)
        }

        if let task = running[key] { return try await task.value }
        let task = Task { try await fetch(request, key: key, host: host, account: account, cached: cached) }
        running[key] = task
        defer { running[key] = nil }
        return try await task.value
    }

    /// After signing out, nothing read with that account may stay.
    public func forget(host: String) {
        let host = host.lowercased()
        entries = entries.filter { !$0.key.hasPrefix(host + "/") }
        blocked = blocked.filter { !$0.key.hasPrefix(host) }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(host))
    }

    private func fetch(_ request: URLRequest, key: String, host: String, account: String, cached: Entry?) async throws -> (Data, Int) {
        var request = request
        // URLSession's own cache would hide the server's "not modified".
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let cached, cached.status == 200 {
            if let etag = cached.etag {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            } else if let modified = cached.modified {
                request.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
            }
        }

        let reply = try await base.reply(request)
        switch reply.status {
        case 304:
            guard var cached else { break }
            cached.fetched = now()
            store(cached, key)
            return (cached.body, cached.status)
        case 200, 404:
            // "Not found" is kept too: most release tags that are asked for do not exist.
            store(Entry(
                body: reply.data, status: reply.status, etag: reply.headers["etag"],
                modified: reply.headers["last-modified"], fetched: now()
            ), key)
        default:
            do {
                try refuseIfLimited(reply, host: host, account: account)
            } catch {
                // Older data is better than none until the limit resets.
                if let cached, cached.status == 200 { return (cached.body, cached.status) }
                throw error
            }
        }
        return (reply.data, reply.status)
    }

    private func refuseIfLimited(_ reply: HTTPReply, host: String, account: String) throws {
        guard reply.status == 403 || reply.status == 429 else { return }
        let headers = reply.headers
        let until: Date
        if let seconds = headers["retry-after"].flatMap(Double.init) {
            until = now().addingTimeInterval(seconds)
        } else if (headers["x-ratelimit-remaining"] ?? headers["ratelimit-remaining"]) == "0" {
            let reset = (headers["x-ratelimit-reset"] ?? headers["ratelimit-reset"]).flatMap(Double.init)
            until = reset.map { Date(timeIntervalSince1970: $0) } ?? now().addingTimeInterval(60)
        } else if reply.status == 429 || String(decoding: reply.data, as: UTF8.self).localizedCaseInsensitiveContains("rate limit") {
            until = now().addingTimeInterval(60)
        } else {
            // The token may not do this; asking later would not help.
            return
        }
        blocked[host + account] = until
        throw GitProviderError.rateLimited(host: host, until: until)
    }

    // MARK: - Storage

    private func entry(_ key: String) -> Entry? {
        if let entry = entries[key] { return entry }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(key)),
              let entry = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        entries[key] = entry
        return entry
    }

    private func store(_ entry: Entry, _ key: String) {
        entries[key] = entry
        guard let data = try? JSONEncoder().encode(entry) else { return }
        var file = directory.appendingPathComponent(key)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        // Everything here can be fetched again.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    private static func prune(_ directory: URL, before limit: Date) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else { return }
        for case let file as URL in files {
            let values = try? file.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == true, let date = values?.contentModificationDate, date < limit {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
