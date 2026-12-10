import Foundation

nonisolated public struct GitHubIssue: Decodable, Hashable, Sendable, Identifiable {
    public struct User: Decodable, Hashable, Sendable { public let login: String }
    public struct Label: Decodable, Hashable, Sendable { public let name: String; public let color: String }
    private struct PullRequestMarker: Decodable, Hashable, Sendable {}

    public let number: Int
    public let title: String
    public let state: String
    public let body: String?
    public let user: User?
    public let labels: [Label]
    public let commentCount: Int
    public let createdAt: String
    public let updatedAt: String
    public let webURL: URL
    private let pullRequest: PullRequestMarker?

    public var id: Int { number }
    public var isOpen: Bool { state == "open" }
    /// GitHub lists pull requests among issues.
    public var isPullRequest: Bool { pullRequest != nil }

    enum CodingKeys: String, CodingKey {
        case number, title, state, body, user, labels
        case commentCount = "comments", createdAt = "created_at", updatedAt = "updated_at"
        case webURL = "html_url", pullRequest = "pull_request"
    }
}

nonisolated public struct GitHubComment: Decodable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let body: String?
    public let user: GitHubIssue.User?
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, body, user, createdAt = "created_at"
    }
}

nonisolated extension GitHubClient {
    /// Most recently updated first, without pull requests.
    public func issues(_ fullName: String, state: String, maximumPages: Int = 5) async throws -> [GitHubIssue] {
        var result: [GitHubIssue] = []
        for page in 1...max(1, maximumPages) {
            let batch = try await get("/repos/\(fullName)/issues?state=\(state)&sort=updated&per_page=100&page=\(page)", as: [GitHubIssue].self)
            result += batch.filter { !$0.isPullRequest }
            if batch.count < 100 { break }
        }
        return result
    }

    public func comments(_ fullName: String, issue: Int) async throws -> [GitHubComment] {
        try await get("/repos/\(fullName)/issues/\(issue)/comments?per_page=100", as: [GitHubComment].self)
    }
}

/// Issue text is written by others: only web links stay clickable.
nonisolated public enum IssueMarkdown {
    public static func prepare(_ body: String) -> String {
        // Screenshots are pasted as HTML or Markdown images; show them as links.
        body.replacingOccurrences(of: #"<img\b[^>]*?\bsrc="([^"]+)"[^>]*>"#, with: "[Image]($1)", options: .regularExpression)
            .replacingOccurrences(of: #"!\[([^\]]*)\]\("#, with: "[Image $1](", options: .regularExpression)
            .replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    public static func isSafeLink(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "")
    }
}
