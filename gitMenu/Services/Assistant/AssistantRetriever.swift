import Foundation
#if SWIFT_PACKAGE
import ReleaseServices
#endif

/// What the model's tools can ask for.
nonisolated public protocol AssistantLookup: Sendable {
    func search(query: String, repository: String, closed: Bool) async -> String
    func read(repository: String, number: Int) async -> String
}

/// Reads and shortens what one question needs, and remembers what it used.
public actor AssistantRetriever: AssistantLookup {
    public static let maximumRepositories = 12
    public static let maximumLookups = 4

    private let repositories: [AssistantRepository]
    private let source: any AssistantSource
    private var cache: [String: [Item]] = [:]
    private var used: [URL: AssistantCitation] = [:]
    private var order: [URL] = []
    private var missing: [String] = []
    private var lookups = 0
    /// Characters a tool may return.
    private var toolBudget = 1800

    public init(repositories: [AssistantRepository], source: any AssistantSource) {
        self.repositories = repositories
        self.source = source
    }

    /// What the latest question was answered from.
    public var citations: [AssistantCitation] { order.compactMap { used[$0] } }
    /// What could not be read.
    public var gaps: [String] { missing }

    public func startQuestion(toolBudget: Int = 1800) {
        used = [:]
        order = []
        missing = []
        lookups = 0
        cache = [:]
        self.toolBudget = toolBudget
    }

    // MARK: - Items

    private struct Item: Sendable {
        let citation: AssistantCitation
        let score: Int
        let labels: [String]
        let text: String
    }

    private func items(_ repository: AssistantRepository, closed: Bool) async throws -> [Item] {
        let key = "\(repository.key)|\(closed)"
        if let known = cache[key] { return known }
        var found: [Item] = []
        var failures: [any Error] = []
        do {
            found += try await source.issues(repository.ref, open: !closed).map { item($0, in: repository) }
        } catch {
            failures.append(error)
        }
        try Task.checkCancellation()
        do {
            found += try await source.pullRequests(repository.ref, open: !closed).map { item($0, in: repository) }
        } catch {
            failures.append(error)
        }
        try Task.checkCancellation()
        if failures.count == 2 { throw failures[0] }
        if let failure = failures.first {
            note("\(repository.name): part of its work could not be loaded. \(failure.localizedDescription)")
        }
        found.sort { ($0.score, $0.citation.number ?? 0) > ($1.score, $1.citation.number ?? 0) }
        cache[key] = found
        return found
    }

    private func item(_ issue: RemoteIssue, in repository: AssistantRepository) -> Item {
        let labels = issue.labels.map(\.name)
        let rank = AssistantPriority.rank(labels: labels, comments: issue.commentCount, updated: issue.updated)
        return Item(
            citation: AssistantCitation(
                kind: .issue, repository: repository, number: issue.number, title: AssistantText.redact(issue.title),
                webURL: issue.webURL, reasons: rank.reasons, issue: issue
            ),
            score: rank.score, labels: labels, text: issue.body
        )
    }

    private func item(_ pull: RemotePullRequest, in repository: AssistantRepository) -> Item {
        let rank = AssistantPriority.rank(labels: pull.labels, updated: pull.updated, isPullRequest: true, isDraft: pull.isDraft)
        return Item(
            citation: AssistantCitation(
                kind: .pullRequest, repository: repository, number: pull.number, title: AssistantText.redact(pull.title),
                webURL: pull.webURL, reasons: rank.reasons
            ),
            score: rank.score, labels: pull.labels, text: pull.body
        )
    }

    private func cite(_ citation: AssistantCitation) {
        if used[citation.webURL] == nil { order.append(citation.webURL) }
        used[citation.webURL] = citation
    }

    private func note(_ gap: String) {
        if !missing.contains(gap) { missing.append(gap) }
    }

    private func line(_ item: Item, naming: Bool) -> String {
        let citation = item.citation
        let kind = citation.kind == .pullRequest ? "PR" : "Issue"
        let place = naming ? citation.repository.name + " " : ""
        let why = citation.reasons.isEmpty ? "" : " (\(citation.reasons.joined(separator: ", ")))"
        return "- \(place)\(kind) #\(citation.number ?? 0): \(AssistantText.clean(citation.title, limit: 90))\(why)"
    }

    // MARK: - Snapshot

    /// The most pressing open work in scope, within `budget` characters. Throws only
    /// if nothing at all could be read.
    public func snapshot(budget: Int) async throws -> String {
        let scope = Array(repositories.prefix(Self.maximumRepositories))
        if repositories.count > scope.count {
            note("Only the first \(scope.count) of \(repositories.count) repositories were read. Choose fewer to cover the others.")
        }

        var loaded: [(AssistantRepository, [Item])] = []
        var firstFailure: (any Error)?
        // A few at a time, to stay below the servers' rate limits.
        for start in stride(from: 0, to: scope.count, by: 4) {
            let batch = scope[start..<min(start + 4, scope.count)]
            await withTaskGroup(of: (Int, Result<[Item], any Error>).self) { group in
                for index in batch.indices {
                    let repository = batch[index]
                    group.addTask {
                        do { return (index, .success(try await self.items(repository, closed: false))) }
                        catch { return (index, .failure(error)) }
                    }
                }
                var results: [Int: Result<[Item], any Error>] = [:]
                for await (index, result) in group { results[index] = result }
                for index in batch.indices {
                    switch results[index] {
                    case let .success(items):
                        loaded.append((batch[index], items))
                    case let .failure(error):
                        firstFailure = firstFailure ?? error
                        note("\(batch[index].name) could not be loaded. \(error.localizedDescription)")
                    case nil:
                        break
                    }
                }
            }
            try Task.checkCancellation()
        }
        if loaded.isEmpty, let firstFailure { throw firstFailure }

        var parts: [String] = []
        let single = scope.count == 1
        for (repository, items) in loaded {
            let pulls = items.filter { $0.citation.kind == .pullRequest }.count
            var head = "\(repository.name) (\(repository.ref.path)): \(items.count - pulls) open issues, \(pulls) open pull requests."
            if !repository.notes.isEmpty { head += " " + AssistantText.clean(repository.notes.joined(separator: " "), limit: single ? 400 : 160) }
            parts.append(head)
        }

        if single, let repository = scope.first {
            if let target = try? await source.target(repository.ref) {
                var facts = AssistantText.clean(target.description, limit: 200)
                if target.isArchived { facts += " The repository is archived." }
                if !facts.isEmpty { parts.append("About: " + facts) }
            }
            do {
                for release in try await source.releases(repository.ref).filter({ !$0.isDraft }).prefix(3) {
                    let date = release.date?.formatted(.iso8601.year().month().day()) ?? "undated"
                    parts.append("Release \(AssistantText.clean(release.tag, limit: 40)) (\(date)): \(AssistantText.clean(release.body, limit: 160))")
                    if let url = release.webURL {
                        cite(AssistantCitation(kind: .release, repository: repository, number: nil, title: AssistantText.redact(release.name), webURL: url))
                    }
                }
            } catch {
                note("Releases could not be loaded. \(error.localizedDescription)")
            }
        }

        var used = parts.reduce(0) { $0 + $1.count + 1 }
        let ranked = loaded.flatMap(\.1).sorted { $0.score > $1.score }
        var shown = 0
        if !ranked.isEmpty { parts.append("Open work, most pressing first:") }
        for item in ranked {
            let text = line(item, naming: !single)
            guard used + text.count < budget, shown < 20 else { break }
            parts.append(text)
            used += text.count + 1
            cite(item.citation)
            shown += 1
        }
        if ranked.count > shown {
            parts.append("\(ranked.count - shown) more open items are not listed here; search for them.")
        }
        if !missing.isEmpty { parts.append("Missing: " + AssistantText.clean(missing.joined(separator: " "), limit: 300)) }
        return parts.joined(separator: "\n")
    }

    // MARK: - Named items

    /// The items a question names by number, read up front: the model does not
    /// reliably ask for them itself.
    public func mentioned(in question: String) async -> String? {
        guard let pattern = try? Regex(#"(?i)(?:#|\b(?:issue|pr|pull request|number)\s+#?)(\d{1,7})\b"#) else { return nil }
        var numbers: [Int] = []
        for match in question.matches(of: pattern) {
            if let number = match.output[1].substring.flatMap({ Int($0) }), !numbers.contains(number) { numbers.append(number) }
        }
        // Across repositories a number means nothing without the name.
        let named = repositories.filter { question.localizedCaseInsensitiveContains($0.name) }
        guard !numbers.isEmpty, let repository = repositories.count == 1 ? repositories.first : named.count == 1 ? named.first : nil else {
            return nil
        }
        var found: [String] = []
        for number in numbers.prefix(2) {
            found.append(await read(repository: repository.ref.path, number: number))
        }
        // These do not count against the model's own lookups.
        lookups = 0
        return found.joined(separator: "\n")
    }

    // MARK: - Tools

    private func matching(_ name: String) -> [AssistantRepository] {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return repositories }
        return repositories.filter { $0.name.lowercased() == wanted || $0.ref.path.lowercased() == wanted }
    }

    private func spendLookup() -> Bool {
        lookups += 1
        return lookups <= Self.maximumLookups
    }

    public func search(query: String, repository: String, closed: Bool) async -> String {
        guard spendLookup() else { return "No more lookups. Answer with what you have." }
        let scope = matching(repository).prefix(Self.maximumRepositories)
        guard !scope.isEmpty else { return "That repository is not part of this conversation." }
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "#" }).map(String.init)

        var found: [(hits: Int, item: Item)] = []
        for repository in scope {
            do {
                for item in try await items(repository, closed: closed) {
                    let haystack = ([item.citation.title, item.text] + item.labels).joined(separator: " ").lowercased()
                    let hits = words.filter { haystack.contains($0) }.count
                    if words.isEmpty || hits > 0 { found.append((hits, item)) }
                }
            } catch {
                note("\(repository.name) could not be loaded. \(error.localizedDescription)")
            }
        }
        found.sort { ($0.hits, $0.item.score) > ($1.hits, $1.item.score) }

        var lines: [String] = []
        var length = 0
        for (_, item) in found {
            let text = line(item, naming: repositories.count > 1)
            guard length + text.count < toolBudget, lines.count < 10 else { break }
            lines.append(text)
            length += text.count + 1
            cite(item.citation)
        }
        guard !lines.isEmpty else { return "Nothing matches among the \(closed ? "closed" : "open") items that were read." }
        return AssistantText.data(lines.joined(separator: "\n"))
    }

    public func read(repository: String, number: Int) async -> String {
        guard spendLookup() else { return "No more lookups. Answer with what you have." }
        let scope = matching(repository)
        guard scope.count == 1, let found = scope.first else {
            return scope.isEmpty ? "That repository is not part of this conversation." : "Say which repository."
        }
        var item: Item?
        var body = ""
        var state = ""
        do {
            if let issue = try? await source.issue(found.ref, number: number) {
                item = self.item(issue, in: found)
                body = issue.body
                state = issue.isOpen ? "open" : "closed"
            } else if let pull = try await source.pullRequest(found.ref, number: number) {
                item = self.item(pull, in: found)
                body = pull.body
                state = pull.isOpen ? (pull.isDraft ? "open draft" : "open") : "closed or merged"
            }
        } catch {
            note("\(found.name) #\(number) could not be loaded. \(error.localizedDescription)")
            return "It could not be loaded."
        }
        guard let item else { return "There is no issue or pull request with that number." }
        cite(item.citation)

        var lines = [
            line(item, naming: repositories.count > 1),
            "State: \(state). Labels: \(AssistantText.clean(item.labels.joined(separator: ", "), limit: 100))",
            "Text: \(AssistantText.clean(body, limit: toolBudget / 2))"
        ]
        let comments = (try? await source.comments(found.ref, number: number, onPullRequest: item.citation.kind == .pullRequest)) ?? []
        for comment in comments.suffix(3) {
            lines.append("Comment by \(AssistantText.clean(comment.author, limit: 30)): \(AssistantText.clean(comment.body, limit: toolBudget / 8))")
        }
        return AssistantText.data(String(lines.joined(separator: "\n").prefix(toolBudget)))
    }
}
