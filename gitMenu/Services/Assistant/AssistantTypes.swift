import Foundation
#if SWIFT_PACKAGE
import ReleaseServices
#endif

/// A repository the assistant may read, with what only the app knows about it.
nonisolated public struct AssistantRepository: Hashable, Sendable, Identifiable {
    /// The app's stable key.
    public let key: String
    public let name: String
    public let ref: RemoteRef
    /// Short lines such as unshipped commits or open to-dos.
    public let notes: [String]

    public var id: String { key }

    public init(key: String, name: String, ref: RemoteRef, notes: [String] = []) {
        self.key = key
        self.name = name
        self.ref = ref
        self.notes = notes
    }
}

/// Something fetched that an answer rests on. The app builds these from server
/// data, so links never come from the model.
nonisolated public struct AssistantCitation: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case issue, pullRequest, release
    }

    public let kind: Kind
    public let repository: AssistantRepository
    /// Not set for releases.
    public let number: Int?
    public let title: String
    public let webURL: URL
    /// Why it was ranked where it is.
    public var reasons: [String]
    public let issue: RemoteIssue?

    public var id: URL { webURL }

    public var label: String {
        let what: String
        switch kind {
        case .issue: what = "Issue"
        case .pullRequest: what = "Pull request"
        case .release: what = "Release"
        }
        return "\(what) \(number.map { "#\($0) " } ?? "")\(title)"
    }

    public init(
        kind: Kind, repository: AssistantRepository, number: Int?, title: String, webURL: URL,
        reasons: [String] = [], issue: RemoteIssue? = nil
    ) {
        self.kind = kind
        self.repository = repository
        self.number = number
        self.title = title
        self.webURL = webURL
        self.reasons = reasons
        self.issue = issue
    }
}

/// What the assistant may read. There is deliberately nothing here that writes.
nonisolated public protocol AssistantSource: Sendable {
    func target(_ ref: RemoteRef) async throws -> RemoteIssueTarget
    func issues(_ ref: RemoteRef, open: Bool) async throws -> [RemoteIssue]
    func issue(_ ref: RemoteRef, number: Int) async throws -> RemoteIssue?
    func pullRequests(_ ref: RemoteRef, open: Bool) async throws -> [RemotePullRequest]
    func pullRequest(_ ref: RemoteRef, number: Int) async throws -> RemotePullRequest?
    func comments(_ ref: RemoteRef, number: Int, onPullRequest: Bool) async throws -> [RemoteComment]
    func releases(_ ref: RemoteRef) async throws -> [RemoteRelease]
}

/// The app's server connections as a source.
nonisolated public struct ProviderAssistantSource: AssistantSource {
    private let clients: [String: GitProviderClient]

    public init(clients: [GitProviderClient]) {
        self.clients = Dictionary(clients.map { ($0.host.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func client(_ ref: RemoteRef) throws -> GitProviderClient {
        guard let client = clients[ref.host.name] else { throw GitProviderError.signInRequired(ref.host.name) }
        return client
    }

    public func target(_ ref: RemoteRef) async throws -> RemoteIssueTarget {
        try await client(ref).issueTarget(ref.path)
    }

    public func issues(_ ref: RemoteRef, open: Bool) async throws -> [RemoteIssue] {
        try await client(ref).issues(ref.path, open: open, maximumPages: 1)
    }

    public func issue(_ ref: RemoteRef, number: Int) async throws -> RemoteIssue? {
        try await client(ref).issue(ref.path, number: number)
    }

    public func pullRequests(_ ref: RemoteRef, open: Bool) async throws -> [RemotePullRequest] {
        try await client(ref).pullRequests(ref.path, open: open)
    }

    public func pullRequest(_ ref: RemoteRef, number: Int) async throws -> RemotePullRequest? {
        try await client(ref).pullRequest(ref.path, number: number)
    }

    public func comments(_ ref: RemoteRef, number: Int, onPullRequest: Bool) async throws -> [RemoteComment] {
        onPullRequest
            ? try await client(ref).pullRequestComments(ref.path, number: number)
            : try await client(ref).comments(ref.path, issue: number)
    }

    public func releases(_ ref: RemoteRef) async throws -> [RemoteRelease] {
        try await client(ref).releases(ref.path)
    }
}

/// Text written by others, made short and harmless before the model reads it.
nonisolated public enum AssistantText {
    private static let secrets = [
        #"gh[pousr]_[A-Za-z0-9]{16,}"#,
        #"github_pat_[A-Za-z0-9_]{20,}"#,
        #"glpat-[A-Za-z0-9_\-]{16,}"#,
        #"sk-[A-Za-z0-9_\-]{20,}"#,
        #"AKIA[0-9A-Z]{16}"#,
        #"eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]+"#,
        #"(?i)\b(bearer|token|password|secret|api[_-]?key)(\s*[:=]\s*|\s+)[A-Za-z0-9_\-\.]{16,}"#,
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)"#
    ]

    public static func redact(_ text: String) -> String {
        var result = text
        for pattern in secrets {
            result = result.replacingOccurrences(of: pattern, with: "[removed]", options: .regularExpression)
        }
        // Names and passwords inside addresses.
        return result.replacingOccurrences(of: #"(?i)\b([a-z][a-z0-9+.\-]*://)[^/\s@]+@"#, with: "$1", options: .regularExpression)
    }

    /// One paragraph of at most `limit` characters, without the markers that frame
    /// fetched data in prompts.
    public static func clean(_ text: String, limit: Int) -> String {
        let plain = redact(text)
            .replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</?\s*data\s*>"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return plain.count > limit ? plain.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : plain
    }

    /// Marks text as data for the instructions to refer to.
    public static func data(_ text: String) -> String { "<data>\n\(text)\n</data>" }
}

/// How urgent something looks, and why. A hint from labels and activity, not a verdict.
nonisolated public enum AssistantPriority {
    public static func rank(
        labels: [String], comments: Int = 0, updated: Date?, isPullRequest: Bool = false,
        isDraft: Bool = false, now: Date = Date()
    ) -> (score: Int, reasons: [String]) {
        var score = 0
        var reasons: [String] = []
        func label(_ words: [String], _ points: Int) {
            guard let found = labels.first(where: { label in words.contains { label.localizedCaseInsensitiveContains($0) } }) else { return }
            score += points
            reasons.append("labelled “\(AssistantText.clean(found, limit: 30))”")
        }
        label(["security", "critical", "urgent", "blocker", "p0"], 50)
        label(["priority: high", "high priority", "priority/high", "p1"], 30)
        label(["bug", "crash", "regression"], 25)
        label(["blocked", "wontfix", "on hold"], -25)
        if isPullRequest {
            if isDraft {
                reasons.append("draft pull request")
                score += 5
            } else {
                reasons.append("open pull request")
                score += 20
            }
        }
        if comments >= 5 {
            score += 10
            reasons.append("\(comments) comments")
        }
        if let updated {
            let days = max(0, Int(now.timeIntervalSince(updated) / 86_400))
            if days <= 7 {
                score += 10
                reasons.append("updated in the last week")
            } else if days >= 90 {
                score -= 5
                reasons.append("no activity for \(days) days")
            }
        }
        return (score, reasons)
    }
}
