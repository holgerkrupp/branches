import Foundation

nonisolated public struct GitHubRepository: Codable, Hashable, Sendable, Identifiable {
    /// `owner/name`
    public let fullName: String
    public let isFork: Bool
    public let isArchived: Bool
    public let cloneURL: String
    public var defaultBranch: String?

    public var id: String { fullName.lowercased() }

    public init(fullName: String, isFork: Bool, isArchived: Bool, cloneURL: String) {
        self.fullName = fullName
        self.isFork = isFork
        self.isArchived = isArchived
        self.cloneURL = cloneURL
    }

    enum CodingKeys: String, CodingKey {
        case fullName = "full_name", isFork = "fork", isArchived = "archived", cloneURL = "clone_url", defaultBranch = "default_branch"
    }
}

nonisolated public enum GitHubError: LocalizedError, Equatable {
    case unauthorized
    case server(Int)

    public var errorDescription: String? {
        switch self {
        case .server(404): return "Not found. For a private repository, sign in with a token that may read its issues."
        case .server(403), .server(429): return "GitHub refused the request: the rate limit is reached, or the token may not read this."
        case .server(410): return "Issues are turned off for this repository."
        case .unauthorized: return "GitHub rejected the access token."
        case let .server(status): return "GitHub error \(status)."
        }
    }
}

nonisolated public struct GitHubClient: Sendable {
    /// Without a token only public data is readable, with a low rate limit.
    private let token: String?
    private let transport: any HTTPTransport

    public init(token: String?, transport: any HTTPTransport = URLSessionTransport()) {
        self.token = token
        self.transport = transport
    }

    /// Validates the token and returns the account name.
    public func login() async throws -> String {
        struct User: Decodable { let login: String }
        return try await get("/user", as: User.self).login
    }

    public func repositories(maximumPages: Int = 10) async throws -> [GitHubRepository] {
        var result: [GitHubRepository] = []
        for page in 1...max(1, maximumPages) {
            let batch = try await get("/user/repos?per_page=100&sort=pushed&page=\(page)", as: [GitHubRepository].self)
            result += batch
            if batch.count < 100 { break }
        }
        return result
    }

    public func repository(_ fullName: String) async throws -> GitHubRepository {
        try await get("/repos/\(fullName)", as: GitHubRepository.self)
    }

    /// `owner/name` for a github.com web URL.
    public static func fullName(of url: URL?) -> String? {
        guard let url, url.host()?.lowercased() == "github.com" else { return nil }
        let parts = url.path.split(separator: "/")
        return parts.count == 2 ? parts.joined(separator: "/") : nil
    }

    func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        guard let url = URL(string: "https://api.github.com" + path) else { throw GitHubError.server(0) }
        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, status) = try await transport.send(request)
        if status == 401 { throw GitHubError.unauthorized }
        guard status == 200 else { throw GitHubError.server(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
