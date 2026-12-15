import Foundation
import FoundationModels

/// Apple's on-device model. There is no other one to fall back to.
nonisolated struct SystemAssistantModel: AssistantModel {
    var availability: AssistantAvailability {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.supportsLocale() ? .available : .unsupportedLanguage
        case let .unavailable(reason):
            switch reason {
            case .deviceNotEligible: return .deviceNotEligible
            case .appleIntelligenceNotEnabled: return .intelligenceTurnedOff
            case .modelNotReady: return .modelNotReady
            @unknown default: return .unavailable
            }
        }
    }

    /// About three characters make a token; less than half the context goes to the
    /// prompt, the rest to instructions, tools, lookups and the answer.
    var promptBudget: Int { SystemLanguageModel.default.contextSize * 3 * 2 / 5 }

    func answer(prompt: String, instructions: String, lookup: any AssistantLookup) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(
                        tools: [SearchTool(lookup: lookup), ReadTool(lookup: lookup)],
                        instructions: instructions
                    )
                    let options = GenerationOptions(maximumResponseTokens: 700)
                    for try await partial in session.streamResponse(to: prompt, options: options) {
                        try Task.checkCancellation()
                        continuation.yield(partial.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.describe(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func draft(description: String, instructions: String, labels: [String]) async throws -> IssueDraft {
        do {
            let session = LanguageModelSession(instructions: instructions)
            var prompt = "Description of the task:\n\(AssistantText.data(description))"
            if !labels.isEmpty { prompt += "\nLabels to choose from: \(AssistantText.clean(labels.joined(separator: ", "), limit: 600))" }
            let answer = try await session.respond(to: prompt, generating: GeneratedIssue.self)
            return IssueDraft(title: answer.content.title, body: answer.content.body, labels: answer.content.labels)
        } catch {
            throw Self.describe(error)
        }
    }

    // MARK: - Errors

    private static func describe(_ error: any Error) -> any Error {
        if error is CancellationError { return error }
        if let call = error as? LanguageModelSession.ToolCallError { return describe(call.underlyingError) }
        if #available(iOS 27.0, macOS 27.0, *) {
            if let error = error as? LanguageModelError {
                switch error {
                case .contextSizeExceeded: return AssistantFailure.tooLong
                case .guardrailViolation, .refusal: return AssistantFailure.refused
                case .unsupportedLanguageOrLocale: return AssistantFailure.unsupportedLanguage
                case .rateLimited, .timeout: return AssistantFailure.busy
                default: return AssistantFailure.generation
                }
            }
            if error is SystemLanguageModel.Error { return AssistantFailure.modelNotReady }
        }
        return (LegacyErrors() as any ErrorDescribing).describe(error)
    }
}

/// Systems before 27 report errors with the earlier type. Calling through the
/// protocol keeps the deprecation warnings inside.
private nonisolated protocol ErrorDescribing {
    func describe(_ error: any Error) -> AssistantFailure
}

private nonisolated struct LegacyErrors: ErrorDescribing {
    @available(iOS, deprecated: 26.0)
    @available(macOS, deprecated: 26.0)
    func describe(_ error: any Error) -> AssistantFailure {
        guard let error = error as? LanguageModelSession.GenerationError else { return .generation }
        switch error {
        case .exceededContextWindowSize: return .tooLong
        case .guardrailViolation, .refusal: return .refused
        case .unsupportedLanguageOrLocale: return .unsupportedLanguage
        case .assetsUnavailable: return .modelNotReady
        case .rateLimited, .concurrentRequests: return .busy
        default: return .generation
        }
    }
}

// MARK: - Tools, all read-only

private nonisolated struct SearchTool: Tool {
    let lookup: any AssistantLookup
    let name = "searchWork"
    let description = "Searches issues and pull requests of the repositories in this conversation."

    @Generable
    nonisolated struct Arguments {
        @Guide(description: "Words to look for, or empty for the most pressing items")
        var query: String
        @Guide(description: "Repository name, or empty for all")
        var repository: String
        @Guide(description: "True to search closed and merged items instead of open ones")
        var closed: Bool
    }

    @concurrent
    func call(arguments: Arguments) async throws -> String {
        await lookup.search(query: arguments.query, repository: arguments.repository, closed: arguments.closed)
    }
}

private nonisolated struct ReadTool: Tool {
    let lookup: any AssistantLookup
    let name = "readItem"
    let description = "Reads one issue or pull request with its latest comments."

    @Generable
    nonisolated struct Arguments {
        @Guide(description: "Repository name")
        var repository: String
        @Guide(description: "Issue or pull request number")
        var number: Int
    }

    @concurrent
    func call(arguments: Arguments) async throws -> String {
        await lookup.read(repository: arguments.repository, number: arguments.number)
    }
}

@Generable
private nonisolated struct GeneratedIssue {
    @Guide(description: "Short title, one line")
    var title: String
    @Guide(description: "What should be done and why, in Markdown")
    var body: String
    @Guide(description: "Names from the offered labels, or empty")
    var labels: [String]
}
