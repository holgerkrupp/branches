import Foundation
import Observation

/// Keeps the assistant's conversations while the app runs, in memory only.
@MainActor
@Observable
final class AssistantHub {
    @ObservationIgnored let model: any AssistantModel = SystemAssistantModel()
    /// Repositories the user took out of the dashboard chat.
    var excludedFromDashboard: Set<String> = []
    /// By repository key, or "dashboard".
    @ObservationIgnored private var conversations: [String: AssistantConversation] = [:]

    func conversation(_ id: String, repositories: [AssistantRepository], source: any AssistantSource) -> AssistantConversation {
        if let known = conversations[id] { return known }
        let conversation = AssistantConversation(repositories: repositories, source: source, model: model)
        conversations[id] = conversation
        return conversation
    }

    /// After signing out, nothing read with that account may stay.
    func reset() {
        for conversation in conversations.values { conversation.clear() }
        conversations = [:]
        excludedFromDashboard = []
    }
}

extension ReleaseStore {
    /// The assistant's view of a repository, if it is on a known server.
    func assistantRepository(_ repository: Repository) -> AssistantRepository? {
        guard let ref = remoteRef(repository) else { return nil }
        var notes: [String] = []
        let unshipped = unshippedCount(for: repository)
        if unshipped > 0 { notes.append("\(unshipped) commits are not yet released.") }
        let appID = mapping(for: repository)?.appID
        let tasks = plan(for: repository, appID: appID).tasks.filter { !$0.isDone }
        if !tasks.isEmpty {
            notes.append("\(tasks.count) open to-dos: " + tasks.prefix(3).map(\.title).joined(separator: "; ") + ".")
        }
        return AssistantRepository(key: repository.stableKey, name: repository.name, ref: ref, notes: notes)
    }

    func assistantSource(for repositories: [AssistantRepository]) -> any AssistantSource {
        ProviderAssistantSource(clients: Array(Set(repositories.map(\.ref.host))).map { client($0) })
    }
}

extension ReleaseStore: IssueSubmitting {
    func canWrite(_ ref: RemoteRef) -> Bool { canWrite(to: ref.host) }

    func options(_ ref: RemoteRef) async throws -> IssueOptions {
        let client = client(ref.host)
        let target = try await client.issueTarget(ref.path)
        // Without the right to set them there is nothing to offer.
        guard target.canLabel != false, target.issuesEnabled, !target.isArchived else {
            return IssueOptions(target: target, labels: [], assignees: [])
        }
        async let labels = client.labels(ref.path)
        async let assignees = client.assignees(ref.path)
        // Some tokens may not list people; the issue can still be written.
        return IssueOptions(target: target, labels: try await labels, assignees: (try? await assignees) ?? [])
    }

    func create(
        _ ref: RemoteRef, title: String, body: String, labels: [RemoteLabelOption], assignees: [RemoteAssignee]
    ) async throws -> RemoteIssue {
        try await createIssue(ref, title: title, body: body, labels: labels, assignees: assignees)
    }
}
