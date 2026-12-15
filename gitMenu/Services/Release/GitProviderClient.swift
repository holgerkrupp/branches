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

nonisolated public struct RemotePullRequest: Hashable, Sendable, Identifiable {
    public let number: Int
    public let title: String
    public let isOpen: Bool
    public let isDraft: Bool
    public let body: String
    public let author: String
    public let labels: [String]
    public let created: Date?
    public let updated: Date?
    public let webURL: URL

    public var id: Int { number }
}

nonisolated public struct RemoteRelease: Hashable, Sendable {
    public let tag: String
    public let name: String
    public let body: String
    public let isDraft: Bool
    public let isPrerelease: Bool
    public let date: Date?
    public let webURL: URL?
}

/// Whether issues can be added to a repository.
nonisolated public struct RemoteIssueTarget: Hashable, Sendable {
    public let description: String
    public let isArchived: Bool
    public let issuesEnabled: Bool
    /// `nil` when the server does not say.
    public let canLabel: Bool?

    public init(description: String, isArchived: Bool, issuesEnabled: Bool, canLabel: Bool?) {
        self.description = description
        self.isArchived = isArchived
        self.issuesEnabled = issuesEnabled
        self.canLabel = canLabel
    }
}

nonisolated public struct RemoteLabelOption: Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

nonisolated public struct RemoteAssignee: Hashable, Sendable, Identifiable {
    public let id: Int
    public let login: String

    public init(id: Int, login: String) {
        self.id = id
        self.login = login
    }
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
    case rateLimited(host: String, until: Date)
    /// The token does not allow this change.
    case forbidden(String)
    /// The server explains why it did not make a change.
    case refused(host: String, message: String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case let .unauthorized(host): return "\(host) rejected the access token."
        case let .signInRequired(host): return "Sign in to \(host) in Settings first."
        case let .forbidden(host): return "Your token for \(host) does not allow this change. Create one with write access in Settings."
        case let .refused(host, message): return "\(host) refused the change: \(message)"
        case .server(404, _): return "Not found. For a private repository, sign in with a token that may read it."
        case let .rateLimited(host, until):
            return "\(host) limits how often the app may ask. Try again after \(until.formatted(date: .omitted, time: .shortened))."
        case let .server(403, host):
            return "\(host) refused the request: your token may not read this. Check its repository access and permissions."
        case let .server(429, host): return "\(host) is receiving too many requests. Try again shortly."
        case .server(410, _): return "Issues are turned off for this repository."
        case let .server(status, host): return "\(host) error \(status)."
        case let .invalidResponse(host): return "\(host) sent an unexpected response. Check the server type."
        }
    }
}

/// The calls the app needs, the same for every kind of server.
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

    private func request(_ method: String, _ path: String, body: (any Encodable)? = nil) throws -> URLRequest {
        guard let url = URL(string: host.apiURL + path) else { throw GitProviderError.invalidResponse(host.name) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let token {
            switch kind {
            case .github: request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            case .gitlab: request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
            case .gitea: request.setValue("token \(token)", forHTTPHeaderField: "Authorization")
            }
        }
        request.setValue(kind == .github ? "application/vnd.github+json" : "application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        let (data, status) = try await transport.send(try request("GET", path))
        if status == 401 { throw token == nil ? GitProviderError.signInRequired(host.name) : .unauthorized(host.name) }
        guard status == 200 else { throw GitProviderError.server(status: status, host: host.name) }
        return try decode(data, as: type)
    }

    private func decode<T: Decodable>(_ data: Data, as type: T.Type) throws -> T {
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw GitProviderError.invalidResponse(host.name) }
        return value
    }

    /// Every change needs a token with write access.
    @discardableResult
    private func send(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws -> Data {
        guard token != nil else { throw GitProviderError.signInRequired(host.name) }
        let (data, status) = try await transport.send(try request(method, path, body: body))
        switch status {
        case 200..<300: return data
        case 401: throw GitProviderError.unauthorized(host.name)
        // GitHub hides what a token may not change behind "not found".
        case 403, 404: throw GitProviderError.forbidden(host.name)
        default:
            struct Failure: Decodable { let message: String }
            if let failure = try? JSONDecoder().decode(Failure.self, from: data) {
                throw GitProviderError.refused(host: host.name, message: failure.message)
            }
            throw GitProviderError.server(status: status, host: host.name)
        }
    }

    /// Follows pages until one is empty; servers may return fewer than asked for.
    private func pages<T: Decodable>(_ path: String, of type: T.Type, maximum: Int) async throws -> [T] {
        try await pagesReportingEnd(path, of: type, maximum: maximum).items
    }

    /// `reachedEnd` is `false` when the page limit stopped the walk, so more items may exist.
    private func pagesReportingEnd<T: Decodable>(_ path: String, of type: T.Type, maximum: Int) async throws -> (items: [T], reachedEnd: Bool) {
        var result: [T] = []
        for page in 1...max(1, maximum) {
            let separator = path.contains("?") ? "&" : "?"
            let batch = try await get("\(path)\(separator)\(limit)&page=\(page)", as: [T].self)
            result += batch
            if batch.isEmpty || kind != .gitea && batch.count < pageSize { return (result, true) }
        }
        return (result, false)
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
        try await issueList(path, open: open, maximumPages: maximumPages).issues
    }

    /// Also says whether every page was read, so a limit is never mistaken for the whole list.
    public func issueList(_ path: String, open: Bool, maximumPages: Int) async throws -> (issues: [RemoteIssue], isComplete: Bool) {
        let query: String
        switch kind {
        case .github: query = "state=\(open ? "open" : "closed")&sort=updated"
        case .gitlab: query = "state=\(open ? "opened" : "closed")&order_by=updated_at&with_labels_details=true"
        case .gitea: query = "state=\(open ? "open" : "closed")&type=issues"
        }
        let (items, reachedEnd) = try await pagesReportingEnd("\(repositoryPath(path))/issues?\(query)", of: IssueDTO.self, maximum: maximumPages)
        return (items.compactMap(issue).sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }, reachedEnd)
    }

    private func issue(_ dto: IssueDTO) -> RemoteIssue? {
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

    // MARK: Changing issues

    private func changedIssue(_ data: Data) throws -> RemoteIssue {
        // GitLab answers with label names only.
        struct Plain: Decodable {
            let number: Int?
            let iid: Int?
            let title: String
            let state: String
            let body: String?
            let description: String?
            let user: Person?
            let author: Person?
            let user_notes_count: Int?
            let comments: Int?
            let created_at: String?
            let updated_at: String?
            let html_url: String?
            let web_url: String?
        }
        if let full = try? JSONDecoder().decode(IssueDTO.self, from: data), let issue = issue(full) { return issue }
        let dto = try decode(data, as: Plain.self)
        let labels = (try? JSONDecoder().decode(LabelNames.self, from: data))?.labels ?? []
        guard let number = dto.iid ?? dto.number, let address = (dto.web_url ?? dto.html_url).flatMap(URL.init(string:)) else {
            throw GitProviderError.invalidResponse(host.name)
        }
        return RemoteIssue(
            number: number, title: dto.title, isOpen: dto.state != "closed",
            body: dto.description ?? dto.body ?? "", author: (dto.author ?? dto.user)?.name ?? "Unknown",
            labels: labels.map { RemoteIssue.Label(name: $0, color: "") },
            commentCount: dto.user_notes_count ?? dto.comments ?? 0,
            created: Self.date(dto.created_at), updated: Self.date(dto.updated_at), webURL: address
        )
    }

    private struct LabelNames: Decodable { let labels: [String] }

    private var textField: String { kind == .gitlab ? "description" : "body" }
    private var updateMethod: String { kind == .gitlab ? "PUT" : "PATCH" }

    /// Labels and assignees are named differently by every kind of server. Without
    /// the right to set them, GitHub creates the issue and drops them.
    public func createIssue(
        _ path: String,
        title: String,
        body: String,
        labels: [RemoteLabelOption] = [],
        assignees: [RemoteAssignee] = []
    ) async throws -> RemoteIssue {
        var fields: [String: Field] = ["title": .text(title), textField: .text(body)]
        if !labels.isEmpty {
            switch kind {
            case .github: fields["labels"] = .texts(labels.map(\.name))
            case .gitlab: fields["labels"] = .text(labels.map(\.name).joined(separator: ","))
            case .gitea: fields["labels"] = .numbers(labels.map(\.id))
            }
        }
        if !assignees.isEmpty {
            if kind == .gitlab {
                fields["assignee_ids"] = .numbers(assignees.map(\.id))
            } else {
                fields["assignees"] = .texts(assignees.map(\.login))
            }
        }
        return try changedIssue(try await send("POST", "\(repositoryPath(path))/issues", body: fields))
    }

    private enum Field: Encodable {
        case text(String), texts([String]), numbers([Int])

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .text(value): try container.encode(value)
            case let .texts(value): try container.encode(value)
            case let .numbers(value): try container.encode(value)
            }
        }
    }

    /// `nil` keeps what the server has, so parallel edits of the other field survive.
    public func updateIssue(_ path: String, number: Int, title: String? = nil, body: String? = nil) async throws -> RemoteIssue {
        var fields: [String: String] = [:]
        if let title { fields["title"] = title }
        if let body { fields[textField] = body }
        return try changedIssue(try await send(updateMethod, "\(repositoryPath(path))/issues/\(number)", body: fields))
    }

    public func setIssueOpen(_ path: String, number: Int, open: Bool, reason: IssueCloseReason? = nil) async throws -> RemoteIssue {
        try await setIssueState(path, number: number, change: open ? .reopen : .close(reason))
    }

    /// Changes only the state, and on GitHub optionally why; reasons other servers cannot
    /// record are not sent.
    public func setIssueState(_ path: String, number: Int, change: IssueStateChange) async throws -> RemoteIssue {
        try changedIssue(try await send(updateMethod, "\(repositoryPath(path))/issues/\(number)", body: change.fields(for: kind)))
    }

    public func addComment(_ path: String, issue: Int, body: String) async throws {
        let collection = kind == .gitlab ? "notes" : "comments"
        try await send("POST", "\(repositoryPath(path))/issues/\(issue)/\(collection)", body: ["body": body])
    }

    // MARK: - Single items, pull requests and releases

    /// `nil` when the number belongs to a pull request.
    public func issue(_ path: String, number: Int) async throws -> RemoteIssue? {
        issue(try await get("\(repositoryPath(path))/issues/\(number)", as: IssueDTO.self))
    }

    private struct PullDTO: Decodable {
        struct Label: Decodable { let name: String }
        let number: Int?
        let iid: Int?
        let title: String
        let state: String
        let draft: Bool?
        let body: String?
        let description: String?
        let user: Person?
        let author: Person?
        let labels: [Label]?
        let created_at: String?
        let updated_at: String?
        let html_url: String?
        let web_url: String?
    }

    private func pull(_ dto: PullDTO) -> RemotePullRequest? {
        guard let number = dto.iid ?? dto.number,
              let address = (dto.web_url ?? dto.html_url).flatMap(URL.init(string:)) else { return nil }
        return RemotePullRequest(
            number: number,
            title: dto.title,
            isOpen: dto.state == "open" || dto.state == "opened",
            isDraft: dto.draft ?? false,
            body: dto.description ?? dto.body ?? "",
            author: (dto.author ?? dto.user)?.name ?? "Unknown",
            labels: (dto.labels ?? []).map(\.name),
            created: Self.date(dto.created_at),
            updated: Self.date(dto.updated_at),
            webURL: address
        )
    }

    private var pullCollection: String { kind == .gitlab ? "merge_requests" : "pulls" }

    /// The first page, most recently updated first.
    public func pullRequests(_ path: String, open: Bool) async throws -> [RemotePullRequest] {
        let query: String
        switch kind {
        case .github: query = "state=\(open ? "open" : "closed")&sort=updated&direction=desc"
        case .gitlab: query = "state=\(open ? "opened" : "closed")&order_by=updated_at&with_labels_details=true"
        case .gitea: query = "state=\(open ? "open" : "closed")&sort=recentupdate"
        }
        return try await get("\(repositoryPath(path))/\(pullCollection)?\(query)&\(limit)", as: [PullDTO].self).compactMap(pull)
    }

    public func pullRequest(_ path: String, number: Int) async throws -> RemotePullRequest? {
        pull(try await get("\(repositoryPath(path))/\(pullCollection)/\(number)", as: PullDTO.self))
    }

    /// The conversation on a pull request, without comments on single lines.
    public func pullRequestComments(_ path: String, number: Int) async throws -> [RemoteComment] {
        kind == .gitlab
            ? try await comments(path, at: "\(repositoryPath(path))/merge_requests/\(number)/notes?sort=asc&order_by=created_at")
            : try await comments(path, issue: number)
    }

    /// The newest releases.
    public func releases(_ path: String) async throws -> [RemoteRelease] {
        struct DTO: Decodable {
            struct Links: Decodable { let `self`: String? }
            let tag_name: String
            let name: String?
            let body: String?
            let description: String?
            let draft: Bool?
            let prerelease: Bool?
            let upcoming_release: Bool?
            let published_at: String?
            let released_at: String?
            let html_url: String?
            let _links: Links?
        }
        return try await get("\(repositoryPath(path))/releases?\(kind == .gitea ? "limit=10" : "per_page=10")", as: [DTO].self).map {
            RemoteRelease(
                tag: $0.tag_name,
                name: $0.name ?? $0.tag_name,
                body: $0.description ?? $0.body ?? "",
                isDraft: $0.draft ?? false,
                isPrerelease: $0.prerelease ?? $0.upcoming_release ?? false,
                date: Self.date($0.released_at ?? $0.published_at),
                webURL: ($0.html_url ?? $0._links?.`self`).flatMap(URL.init(string:))
            )
        }
    }

    // MARK: - What a new issue may carry

    public func issueTarget(_ path: String) async throws -> RemoteIssueTarget {
        struct DTO: Decodable {
            struct Permissions: Decodable {
                struct Access: Decodable { let access_level: Int? }
                let push: Bool?
                let triage: Bool?
                let admin: Bool?
                let project_access: Access?
                let group_access: Access?
            }
            let description: String?
            let archived: Bool?
            let has_issues: Bool?
            let issues_enabled: Bool?
            let permissions: Permissions?
        }
        let found = try await get(repositoryPath(path), as: DTO.self)
        var canLabel: Bool?
        if let permissions = found.permissions {
            if kind == .gitlab {
                // Reporters and above may set labels and assignees.
                let level = max(permissions.project_access?.access_level ?? 0, permissions.group_access?.access_level ?? 0)
                canLabel = level >= 20
            } else {
                canLabel = permissions.push == true || permissions.triage == true || permissions.admin == true
            }
        }
        return RemoteIssueTarget(
            description: found.description ?? "",
            isArchived: found.archived ?? false,
            issuesEnabled: found.has_issues ?? found.issues_enabled ?? true,
            canLabel: canLabel
        )
    }

    public func labels(_ path: String) async throws -> [RemoteLabelOption] {
        struct DTO: Decodable { let id: Int; let name: String }
        return try await pages("\(repositoryPath(path))/labels", of: DTO.self, maximum: 3)
            .map { RemoteLabelOption(id: $0.id, name: $0.name) }
    }

    public func assignees(_ path: String) async throws -> [RemoteAssignee] {
        struct DTO: Decodable { let id: Int; let login: String?; let username: String? }
        let collection = kind == .gitlab ? "members/all" : "assignees"
        return try await pages("\(repositoryPath(path))/\(collection)", of: DTO.self, maximum: 3)
            .compactMap { found in (found.login ?? found.username).map { RemoteAssignee(id: found.id, login: $0) } }
    }

    // MARK: - Project files

    /// The contents of the Xcode project files on `branch`.
    public func projectFiles(_ path: String, branch: String) async throws -> [String] {
        struct Entry: Decodable { let path: String; let type: String; let sha: String?; let id: String? }
        struct Tree: Decodable { let tree: [Entry] }
        struct Blob: Decodable { let content: String }
        let reference = Self.encode(branch, allowing: "")
        let entries = kind == .gitlab
            ? try await pages("\(repositoryPath(path))/repository/tree?recursive=true&ref=\(reference)", of: Entry.self, maximum: 20)
            : try await get("\(repositoryPath(path))/git/trees/\(reference)?recursive=\(kind == .github ? "1" : "true")", as: Tree.self).tree
        let files = Dictionary(entries.filter { $0.type == "blob" }.compactMap { entry in
            (entry.sha ?? entry.id).map { (entry.path, $0) }
        }, uniquingKeysWith: { first, _ in first })

        var result: [String] = []
        let blobs = kind == .gitlab ? "repository/blobs" : "git/blobs"
        for file in XcodeProjectScanner.choose(Array(files.keys)) {
            guard let id = files[file] else { continue }
            let blob = try await get("\(repositoryPath(path))/\(blobs)/\(id)", as: Blob.self)
            if let data = Data(base64Encoded: blob.content, options: .ignoreUnknownCharacters) {
                result.append(String(decoding: data, as: UTF8.self))
            }
        }
        return result
    }

    // MARK: - Tags and branches

    public func tags(_ path: String, maximumPages: Int = 5) async throws -> [String] {
        struct Tag: Decodable { let name: String }
        return try await pages("\(repositoryPath(path))\(repositoryHistory)/tags", of: Tag.self, maximum: maximumPages).map(\.name)
    }

    /// A lightweight tag.
    public func createTag(_ path: String, name: String, commit: String) async throws {
        switch kind {
        case .github: try await send("POST", "\(repositoryPath(path))/git/refs", body: ["ref": "refs/tags/" + name, "sha": commit])
        case .gitlab: try await send("POST", "\(repositoryPath(path))/repository/tags", body: ["tag_name": name, "ref": commit])
        case .gitea: try await send("POST", "\(repositoryPath(path))/tags", body: ["tag_name": name, "target": commit])
        }
    }

    public func createBranch(_ path: String, name: String, commit: String) async throws {
        switch kind {
        case .github: try await send("POST", "\(repositoryPath(path))/git/refs", body: ["ref": "refs/heads/" + name, "sha": commit])
        case .gitlab: try await send("POST", "\(repositoryPath(path))/repository/branches", body: ["branch": name, "ref": commit])
        case .gitea: try await send("POST", "\(repositoryPath(path))/branches", body: ["new_branch_name": name, "old_ref_name": commit])
        }
    }

    public func deleteTag(_ path: String, name: String) async throws {
        try await send("DELETE", refPath(path, name, github: "git/refs/tags", other: "tags"))
    }

    public func deleteBranch(_ path: String, name: String) async throws {
        try await send("DELETE", refPath(path, name, github: "git/refs/heads", other: "branches"))
    }

    private func refPath(_ path: String, _ name: String, github: String, other: String) -> String {
        let collection = kind == .github ? github : other
        return "\(repositoryPath(path))\(repositoryHistory)/\(collection)/\(Self.encode(name, allowing: kind == .gitlab ? "" : "/"))"
    }

    public func comments(_ path: String, issue: Int) async throws -> [RemoteComment] {
        let address = kind == .gitlab
            ? "\(repositoryPath(path))/issues/\(issue)/notes?sort=asc&order_by=created_at"
            : "\(repositoryPath(path))/issues/\(issue)/comments"
        return try await comments(path, at: address)
    }

    private func comments(_ path: String, at address: String) async throws -> [RemoteComment] {
        struct CommentDTO: Decodable {
            let id: Int
            let body: String?
            let user: Person?
            let author: Person?
            let created_at: String?
            /// GitLab records changes as notes too.
            let system: Bool?
        }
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
