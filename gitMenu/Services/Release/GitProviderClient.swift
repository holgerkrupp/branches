import Foundation

nonisolated public struct RemoteRepository: Codable, Hashable, Sendable, Identifiable {
    public let host: String
    /// `owner/name`
    public let path: String
    public let isFork: Bool
    public let isArchived: Bool
    public let cloneURL: String
    public let defaultBranch: String?

    public var id: String { host + "/" + path.lowercased() }
}

nonisolated public struct RemoteIssue: Hashable, Sendable, Identifiable {
    public struct Label: Hashable, Sendable {
        public let name: String
        /// Six hex digits.
        public let color: String
    }

    public let number: Int
    public let title: String
    public let isOpen: Bool
    public let body: String
    public let author: String
    public let labels: [Label]
    public let commentCount: Int
    public let created: Date?
    public let updated: Date?
    public let webURL: URL

    public var id: Int { number }
}

nonisolated public struct RemoteComment: Hashable, Sendable, Identifiable {
    public let id: Int
    public let body: String
    public let author: String
    public let created: Date?
}

/// History read from the server, for devices without a local copy.
nonisolated public struct RemoteCommit: Hashable, Sendable, Identifiable {
    public let sha: String
    public let subject: String
    public let author: String
    public let date: Date?
    /// `yyyy-MM-dd`
    public let day: String

    public var id: String { sha }
}

nonisolated public enum GitProviderError: LocalizedError, Equatable {
    case unauthorized(String)
    case signInRequired(String)
    case server(status: Int, host: String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case let .unauthorized(host): return "\(host) rejected the access token."
        case let .signInRequired(host): return "Sign in to \(host) in Settings to read this."
        case .server(404, _): return "Not found. For a private repository, sign in with a token that may read it."
        case let .server(403, host), let .server(429, host):
            return "\(host) refused the request: the rate limit is reached, or the token may not read this."
        case .server(410, _): return "Issues are turned off for this repository."
        case let .server(status, host): return "\(host) error \(status)."
        case let .invalidResponse(host): return "\(host) sent an unexpected response. Check the server type."
        }
    }
}

/// The read-only calls the app needs, the same for every kind of server.
nonisolated public struct GitProviderClient: Sendable {
    public let host: GitHost
    /// Without a token only public data is readable, with a low rate limit.
    private let token: String?
    private let transport: any HTTPTransport

    public init(host: GitHost, token: String?, transport: any HTTPTransport = URLSessionTransport()) {
        self.host = host
        self.token = token
        self.transport = transport
    }

    private var kind: GitProviderKind { host.kind }
    private var pageSize: Int { kind == .gitea ? 50 : 100 }
    private var limit: String { (kind == .gitea ? "limit=" : "per_page=") + String(pageSize) }

    /// The repository's address within the API.
    private func repositoryPath(_ path: String) -> String {
        kind == .gitlab
            ? "/projects/" + Self.encode(path, allowing: "")
            : "/repos/" + Self.encode(path, allowing: "/")
    }

    private static func encode(_ value: String, allowing extra: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~" + extra)
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        guard let url = URL(string: host.apiURL + path) else { throw GitProviderError.invalidResponse(host.name) }
        var request = URLRequest(url: url)
        if let token {
            switch kind {
            case .github: request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            case .gitlab: request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
            case .gitea: request.setValue("token \(token)", forHTTPHeaderField: "Authorization")
            }
        }
        request.setValue(kind == .github ? "application/vnd.github+json" : "application/json", forHTTPHeaderField: "Accept")
        let (data, status) = try await transport.send(request)
        if status == 401 { throw token == nil ? GitProviderError.signInRequired(host.name) : .unauthorized(host.name) }
        guard status == 200 else { throw GitProviderError.server(status: status, host: host.name) }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw GitProviderError.invalidResponse(host.name) }
        return value
    }

    /// Follows pages until one is empty; servers may return fewer than asked for.
    private func pages<T: Decodable>(_ path: String, of type: T.Type, maximum: Int) async throws -> [T] {
        var result: [T] = []
        for page in 1...max(1, maximum) {
            let separator = path.contains("?") ? "&" : "?"
            let batch = try await get("\(path)\(separator)\(limit)&page=\(page)", as: [T].self)
            result += batch
            if batch.isEmpty || kind != .gitea && batch.count < pageSize { break }
        }
        return result
    }

    private static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        if let date = try? Date(value, strategy: .iso8601) { return date }
        return try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    // MARK: - Account and repositories

    private struct User: Decodable {
        let login: String?
        let username: String?
    }

    /// Validates the token and returns the account name.
    public func login() async throws -> String {
        let user = try await get("/user", as: User.self)
        guard let name = user.login ?? user.username else { throw GitProviderError.invalidResponse(host.name) }
        return name
    }

    private struct RepositoryDTO: Decodable {
        struct Parent: Decodable {}
        let full_name: String?
        let path_with_namespace: String?
        let fork: Bool?
        let forked_from_project: Parent?
        let archived: Bool?
        let clone_url: String?
        let http_url_to_repo: String?
        let default_branch: String?
    }

    private func repository(_ dto: RepositoryDTO) -> RemoteRepository? {
        guard let path = dto.full_name ?? dto.path_with_namespace else { return nil }
        return RemoteRepository(
            host: host.name,
            path: path,
            isFork: dto.fork ?? (dto.forked_from_project != nil),
            isArchived: dto.archived ?? false,
            cloneURL: dto.clone_url ?? dto.http_url_to_repo ?? host.webURL(path).absoluteString + ".git",
            defaultBranch: dto.default_branch
        )
    }

    /// The repositories of the signed-in account.
    public func repositories(maximumPages: Int = 20) async throws -> [RemoteRepository] {
        let path: String
        switch kind {
        case .github: path = "/user/repos?sort=pushed"
        case .gitlab: path = "/projects?membership=true&order_by=last_activity_at"
        case .gitea: path = "/user/repos"
        }
        return try await pages(path, of: RepositoryDTO.self, maximum: maximumPages).compactMap(repository)
    }

    public func repository(_ path: String) async throws -> RemoteRepository {
        guard let found = repository(try await get(repositoryPath(path), as: RepositoryDTO.self)) else {
            throw GitProviderError.invalidResponse(host.name)
        }
        return found
    }

    // MARK: - History

    private struct CommitDTO: Decodable {
        struct Detail: Decodable {
            struct Author: Decodable { let name: String?; let date: String? }
            let message: String
            let author: Author?
        }
        // GitHub and Gitea
        let sha: String?
        let commit: Detail?
        // GitLab
        let id: String?
        let title: String?
        let author_name: String?
        let authored_date: String?
    }

    private func commit(_ dto: CommitDTO) -> RemoteCommit? {
        guard let sha = dto.sha ?? dto.id else { return nil }
        let date = dto.commit?.author?.date ?? dto.authored_date
        let message = dto.commit?.message ?? dto.title ?? ""
        return RemoteCommit(
            sha: sha,
            subject: String(message.prefix { $0 != "\n" && $0 != "\r" }),
            author: dto.commit?.author?.name ?? dto.author_name ?? "Unknown",
            date: Self.date(date),
            day: String(date?.prefix(10) ?? "")
        )
    }

    private var repositoryHistory: String { kind == .gitlab ? "/repository" : "" }

    public func branches(_ path: String) async throws -> [String] {
        struct Branch: Decodable { let name: String }
        return try await get("\(repositoryPath(path))\(repositoryHistory)/branches?\(limit)", as: [Branch].self).map(\.name)
    }

    /// Newest first.
    public func commits(_ path: String, branch: String) async throws -> [RemoteCommit] {
        let reference = (kind == .gitlab ? "ref_name=" : "sha=") + Self.encode(branch, allowing: "/")
        return try await get("\(repositoryPath(path))\(repositoryHistory)/commits?\(reference)&\(limit)", as: [CommitDTO].self).compactMap(commit)
    }

    private func hasTag(_ path: String, _ tag: String) async throws -> Bool {
        struct Found: Decodable {}
        let name = Self.encode(tag, allowing: "")
        let address: String
        switch kind {
        case .github: address = "\(repositoryPath(path))/git/ref/tags/\(name)"
        case .gitlab: address = "\(repositoryPath(path))/repository/tags/\(name)"
        case .gitea: address = "\(repositoryPath(path))/tags/\(name)"
        }
        do {
            _ = try await get(address, as: Found.self)
            return true
        } catch GitProviderError.server(404, _) {
            return false
        }
    }

    /// The commits `head` has beyond `base`, newest first, and their total number.
    private func compare(_ path: String, base: String, head: String) async throws -> (Int, [RemoteCommit]) {
        struct Comparison: Decodable {
            let total_commits: Int?
            let commits: [CommitDTO]
        }
        let from = Self.encode(base, allowing: "/"), to = Self.encode(head, allowing: "/")
        let address = kind == .gitlab
            ? "\(repositoryPath(path))/repository/compare?from=\(from)&to=\(to)"
            : "\(repositoryPath(path))/compare/\(from)...\(to)"
        let result = try await get(address, as: Comparison.self)
        var commits = result.commits.compactMap(commit)
        // Servers disagree about the order.
        if let first = commits.first?.date, let last = commits.last?.date, first < last { commits.reverse() }
        return (result.total_commits ?? commits.count, commits)
    }

    /// The commits on `branch` that the live release does not contain. Without a tag
    /// named like the release, the newest commit announcing the version stands in.
    public func unshipped(
        _ path: String,
        branch: String,
        mapping: AppStoreMapping,
        live: AppStoreVersion?
    ) async throws -> UnshippedState {
        guard let live else { return .noLiveRelease }
        let tag = mapping.tagName(version: live.versionString, build: live.buildNumber)

        var base = tag
        var source = ReleaseSource.tag
        if try await !hasTag(path, tag) {
            let matches = ReleaseCommitFinder.matcher(for: live.versionString)
            guard let release = try await commits(path, branch: branch).first(where: { matches($0.subject) }) else {
                return .releaseNotFound(tag: tag, version: live.versionString)
            }
            (base, source) = (release.sha, .commitMessage)
        }

        let (count, commits) = try await compare(path, base: base, head: branch)
        return .commits(UnshippedCommits(
            base: base,
            source: source,
            version: live.versionString,
            branch: branch,
            count: count,
            commits: commits.prefix(200).map { UnshippedCommit(id: $0.sha, author: $0.author, date: $0.day, message: $0.subject) }
        ))
    }

    // MARK: - Issues

    private struct Person: Decodable {
        let login: String?
        let username: String?
        var name: String { login ?? username ?? "Unknown" }
    }

    private struct IssueDTO: Decodable {
        struct Label: Decodable { let name: String; let color: String? }
        struct PullRequest: Decodable {}
        let number: Int?
        let iid: Int?
        let title: String
        let state: String
        let body: String?
        let description: String?
        let user: Person?
        let author: Person?
        let labels: [Label]?
        let comments: Int?
        let user_notes_count: Int?
        let created_at: String?
        let updated_at: String?
        let html_url: String?
        let web_url: String?
        let pull_request: PullRequest?
    }

    /// Most recently updated first, without pull requests.
    public func issues(_ path: String, open: Bool, maximumPages: Int = 5) async throws -> [RemoteIssue] {
        let query: String
        switch kind {
        case .github: query = "state=\(open ? "open" : "closed")&sort=updated"
        case .gitlab: query = "state=\(open ? "opened" : "closed")&order_by=updated_at&with_labels_details=true"
        case .gitea: query = "state=\(open ? "open" : "closed")&type=issues"
        }
        return try await pages("\(repositoryPath(path))/issues?\(query)", of: IssueDTO.self, maximum: maximumPages)
            .compactMap { dto -> RemoteIssue? in
                guard dto.pull_request == nil, let number = dto.iid ?? dto.number,
                      let address = (dto.web_url ?? dto.html_url).flatMap(URL.init(string:)) else { return nil }
                return RemoteIssue(
                    number: number,
                    title: dto.title,
                    isOpen: dto.state != "closed",
                    body: dto.description ?? dto.body ?? "",
                    author: (dto.author ?? dto.user)?.name ?? "Unknown",
                    labels: (dto.labels ?? []).map { RemoteIssue.Label(name: $0.name, color: ($0.color ?? "").replacingOccurrences(of: "#", with: "")) },
                    commentCount: dto.user_notes_count ?? dto.comments ?? 0,
                    created: Self.date(dto.created_at),
                    updated: Self.date(dto.updated_at),
                    webURL: address
                )
            }
            .sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
    }

    public func comments(_ path: String, issue: Int) async throws -> [RemoteComment] {
        struct CommentDTO: Decodable {
            let id: Int
            let body: String?
            let user: Person?
            let author: Person?
            let created_at: String?
            /// GitLab records changes as notes too.
            let system: Bool?
        }
        let address = kind == .gitlab
            ? "\(repositoryPath(path))/issues/\(issue)/notes?sort=asc&order_by=created_at"
            : "\(repositoryPath(path))/issues/\(issue)/comments"
        let separator = address.contains("?") ? "&" : "?"
        return try await get("\(address)\(separator)\(limit)", as: [CommentDTO].self)
            .filter { $0.system != true }
            .map { RemoteComment(id: $0.id, body: $0.body ?? "", author: ($0.author ?? $0.user)?.name ?? "Unknown", created: Self.date($0.created_at)) }
    }
}

/// Issue text is written by others: only web links stay clickable.
nonisolated public enum IssueMarkdown {
    /// `projectURL` completes the relative addresses of GitLab uploads.
    public static func prepare(_ body: String, projectURL: URL? = nil) -> String {
        var text = body
        if let projectURL {
            text = text.replacingOccurrences(of: "](/uploads/", with: "](\(projectURL.absoluteString)/uploads/")
        }
        // Screenshots are pasted as HTML or Markdown images; show them as links.
        return text.replacingOccurrences(of: #"<img\b[^>]*?\bsrc="([^"]+)"[^>]*>"#, with: "[Image]($1)", options: .regularExpression)
            .replacingOccurrences(of: #"!\[([^\]]*)\]\("#, with: "[Image $1](", options: .regularExpression)
            .replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    public static func isSafeLink(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "")
    }
}
