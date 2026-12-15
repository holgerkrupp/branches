# On-device assistant

A chat about one repository (from its overview) and about several (from the
dashboard), answered by Apple's on-device model. It drafts issues; only the
user creates them.

## Data flow

1. `AssistantConversation` takes the question and asks `AssistantRetriever` for a
   compact snapshot of the repositories in scope.
2. The retriever reads through `AssistantSource`, which wraps the app's existing
   `GitProviderClient` (GitHub, GitLab, Gitea/Forgejo), ranks open work and
   shortens and cleans all text.
3. `SystemAssistantModel` (Foundation Models) answers. Its only tools search and
   read the repositories in scope. No tool changes anything.
4. The app lists what was read, with links, below each answer. These come from
   the fetched data, not from the model's text.
5. For an issue, the model returns a structured draft. `IssueDraftSession` shows
   it for editing, checks the repository, labels and assignees again, and creates
   the issue when the user presses Create.

## Code

| Part | Files |
| --- | --- |
| Retrieval, ranking, conversation, drafts | `gitMenu/Services/Assistant/` |
| Foundation Models | `gitMenu/Services/AssistantModel/` |
| Wiring to the stores | `gitMenu/Stores/AssistantHub.swift` |
| Views | `gitMenu/Views/Assistant/` |
| Server calls | `gitMenu/Services/Release/GitProviderClient.swift` |
| Tests | `Tests/AssistantTests.swift` |

## Privacy

- Questions, fetched text and answers stay on the device. Nothing is sent to an
  AI service, and there is no fallback to one.
- The app reads from the repository's Git server, and sends an issue there only
  when the user creates it.
- Conversations are kept in memory only, until cleared, the app quits or the
  account is signed out. Each question starts a new model session with a short
  recap of the last two exchanges.
- Tokens stay in the Keychain. Fetched text is scrubbed of strings that look like
  tokens and of credentials in addresses before the model sees it.
- Issue and release text is marked as data in the prompt. The model can be
  misled by it, but has no way to change anything.

## Limits

- One page per list (up to 100 items, 50 on Gitea), 12 repositories per
  dashboard question, four lookups per answer.
- Priority comes from labels, age, comments and activity. It is a hint.
- English only, like the rest of the app.
