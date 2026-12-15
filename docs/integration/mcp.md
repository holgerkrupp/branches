# MCP server (Mac)

Branches can let agents on the same Mac, such as Claude Code, read its data and,
if allowed, change it, through the [Model Context Protocol](https://modelcontextprotocol.io).
It is off until the user turns it on in **Settings > Agents**, and it answers only
while Branches is running. There is no iPhone or iPad equivalent.

## Connecting

Turn the server on, choose **Copy Claude Code Command** and run it in a terminal.
The command contains the access token. Other clients need:

- URL `http://127.0.0.1:47247/mcp` (Streamable HTTP, POST only)
- Header `Authorization: Bearer <token>`

`defaults write de.holgerkrupp.gitMenu mcpPort -int <port>` changes the port
(restart Branches afterwards). Clients that only speak stdio need a bridge.

## Tools

| Needs | Tools |
| --- | --- |
| Server on | `list_repositories`, `get_repository`, `list_commits`, `get_unshipped_commits`, `get_plan`, `list_apps`, `list_reviews`, `list_issues`, `get_issue` |
| Edit To-Do Lists and Plan Notes | `add_task`, `update_task`, `remove_task`, `append_to_notes` |
| Create, Comment On and Close Issues | `create_issue`, `comment_on_issue`, `set_issue_state` |

Not offered: any Git operation that changes a repository (commit, pull, push,
merge, checkout, tags, branch deletion), replying to reviews, sales figures,
repository groups and settings.

## Data and safety

- Loopback only; `Host` and `Origin` are checked, so web pages cannot reach it.
- A random 256-bit token is required on every request and kept in the Keychain.
  **New Token** revokes the old one.
- Hidden repositories and apps, and anything the free plan locks, are not listed.
- Tokens and App Store Connect keys are never returned. Reviewer nicknames are
  left out. Local folder paths, commit authors and issue authors are included.
- What a client reads may be sent to its model provider. This is a disclosure the
  App Store privacy answers and any privacy policy should be checked against.
- Commit messages, issues and reviews are other people's text and can carry
  prompt injection. The change switches are the protection; leave them off if
  the client runs tools without asking.

The sandbox needs the incoming-network entitlement
(`ENABLE_INCOMING_NETWORK_CONNECTIONS`), which App Review may ask about.

## Code

- `gitMenu/Services/MCP`: protocol, HTTP listener and tool definitions; tested by `Tests/MCPTests.swift`.
- `gitMenu/Stores/StoreMCPWorkspace.swift`: what is visible, and saving through the app's stores.
- `gitMenu/Stores/MCPController.swift`, `gitMenu/Views/Settings/AgentSettingsView.swift`: switches and token.

Protocol: revision 2026-07-28, plus `initialize`-based clients (2025-03-26 to
2025-11-25). Only tools are implemented.

## Verified (2026-12-12)

macOS 27.2, Xcode 27.2: unit tests; macOS and iOS Simulator builds; an ad-hoc
signed, sandboxed copy without iCloud answering over HTTP with a public
repository; Claude Code 2.1.263 reporting it connected.

Not verified: a tool call made by a model, a build signed for distribution, local
folders, App Store apps and reviews with a real key, issue writes, clicking
through the Settings pane, VoiceOver, and localization (strings are English only,
like the rest of the app).
