import Foundation
import os

/// The software a server runs, which decides its API and web addresses.
nonisolated public enum GitProviderKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case github, gitlab, gitea

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .github: return "GitHub"
        case .gitlab: return "GitLab"
        case .gitea: return "Gitea / Forgejo"
        }
    }
}

/// A Git server, either a public one or the user's own.
nonisolated public struct GitHost: Codable, Hashable, Sendable, Identifiable {
    public let kind: GitProviderKind
    /// `https://host`, with a port if needed.
    public let baseURL: URL

    public init(kind: GitProviderKind, baseURL: URL) {
        self.kind = kind
        self.baseURL = baseURL
    }

    /// The lowercased host name, which identifies the server.
    public var name: String { baseURL.host()?.lowercased() ?? "" }
    public var id: String { name }

    public static let github = GitHost(kind: .github, baseURL: URL(string: "https://github.com")!)
    public static let gitlab = GitHost(kind: .gitlab, baseURL: URL(string: "https://gitlab.com")!)
    public static let codeberg = GitHost(kind: .gitea, baseURL: URL(string: "https://codeberg.org")!)
    public static let publicHosts = [github, gitlab, codeberg]

    public var isPublic: Bool { Self.publicHosts.contains { $0.name == name } }

    public var title: String {
        switch name {
        case "github.com": return "GitHub"
        case "gitlab.com": return "GitLab"
        case "codeberg.org": return "Codeberg"
        default: return name
        }
    }

    /// A server typed by the user. Only HTTPS, as a token is sent to it.
    public static func custom(kind: GitProviderKind, address: String) -> GitHost? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let typed = URLComponents(string: text.contains("://") ? text : "https://" + text),
              typed.scheme?.lowercased() == "https", let name = typed.host, name.contains("."), typed.user == nil else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = name.lowercased()
        components.port = typed.port
        return components.url.map { GitHost(kind: kind, baseURL: $0) }
    }

    public var apiURL: String {
        switch kind {
        case .github: return name == "github.com" ? "https://api.github.com" : baseURL.absoluteString + "/api/v3"
        case .gitlab: return baseURL.absoluteString + "/api/v4"
        case .gitea: return baseURL.absoluteString + "/api/v1"
        }
    }

    // MARK: - Recognizing addresses

    private static let added = OSAllocatedUnfairLock<[GitHost]>(initialState: [])

    /// The user's own servers, so that their addresses are recognized everywhere.
    public static func register(_ hosts: [GitHost]) {
        added.withLock { $0 = hosts }
    }

    /// The server of a repository's web address. Unknown names are guessed from the
    /// software they mention.
    public static func of(_ url: URL?) -> GitHost? {
        guard let url, let name = url.host()?.lowercased() else { return nil }
        if let known = (publicHosts + added.withLock { $0 }).first(where: { $0.name == name }) { return known }
        let guess: GitProviderKind
        if name.contains("gitlab") {
            guess = .gitlab
        } else if ["gitea", "forgejo", "codeberg"].contains(where: name.contains) {
            guess = .gitea
        } else if name.contains("github") {
            guess = .github
        } else {
            return nil
        }
        return custom(kind: guess, address: name)
    }

    // MARK: - Web addresses

    public func webURL(_ path: String) -> URL { baseURL.appendingPathComponent(path) }

    public func newIssueURL(_ path: String) -> URL {
        webURL(path).appendingPathComponent(kind == .gitlab ? "-/issues/new" : "issues/new")
    }

    /// Where to create an access token, with its permissions filled in where the server allows.
    public var tokenURL: URL {
        let query: String
        switch kind {
        case .github:
            query = name == "github.com"
                ? "/settings/personal-access-tokens/new?name=Branches&description=Access+for+the+Branches+app&contents=write&issues=write&pull_requests=read"
                : "/settings/tokens/new?description=Branches&scopes=repo"
        case .gitlab:
            query = "/-/user_settings/personal_access_tokens?name=Branches&scopes=api"
        case .gitea:
            query = "/user/settings/applications"
        }
        return URL(string: baseURL.absoluteString + query)!
    }
}

/// One repository on a server.
nonisolated public struct RemoteRef: Hashable, Sendable, Identifiable {
    public let host: GitHost
    /// `owner/name`; GitLab may nest groups.
    public let path: String

    public init(host: GitHost, path: String) {
        self.host = host
        self.path = path
    }

    public var id: String { host.name + "/" + path.lowercased() }
    public var webURL: URL { host.webURL(path) }
    public var name: String { String(path.split(separator: "/").last ?? "") }

    public init?(webURL: URL?) {
        guard let webURL, let host = GitHost.of(webURL) else { return nil }
        var path = webURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.hasSuffix(".git") { path.removeLast(4) }
        let parts = path.split(separator: "/")
        guard parts.count >= 2, host.kind == .gitlab || parts.count == 2 else { return nil }
        self.init(host: host, path: parts.joined(separator: "/"))
    }
}
