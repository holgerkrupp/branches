A lightweight Git client for the menu bar.

Open local repositories for free, inspect commit history, commit working-tree changes, and manage branches from the menu bar. The free version also includes one hosted repository added from a URL or Git account and one linked App Store app, both fixed once chosen; a subscription removes both limits. With a token that has write access you can create and delete tags and branches and create, edit, comment on, close and reopen issues on GitHub, GitLab, Codeberg and self-hosted servers.

On the Mac, agents such as Claude Code can read and, if you allow it, edit plans and issues through a local [MCP server](docs/integration/mcp.md). It is off by default.

With Apple Intelligence you can ask about a repository from its overview, or about all of them from the dashboard, and have an issue drafted for you to review. The [assistant](docs/assistant.md) runs on the device.

## ESA Developer Tools plans

Branches keeps local Git workflows free. Branches Pro unlocks the existing
premium hosted and developer workflows through verified StoreKit 2 standalone
or ESA Developer Bundle entitlements. Verified customers of the former paid
Mac App Store app retain permanent Pro access and are shown `Legacy purchase —
Branches Pro included`; they are never required to subscribe to Branches.

The always-free Developer Tools section in Dashboard and Settings compares
Branches, StoreLocalizer, ScreenshotTool, and the native ESA Developer Bundle.
Sibling-app status is shown as unknown unless Apple provides authoritative
information. Plan navigation uses the versioned
`esa-devtools://v1/plan/<app-id>` contract. Shared StoreKit primitives live in
the local [ESASubscriptionsKit](Packages/ESASubscriptionsKit/README.md) package;
publication instructions are documented there and in the
[architecture note](docs/architecture/esa-subscriptions.md).

No production price, App Store availability, or subscription configuration is
changed by this repository implementation. See the [release verification
checklist](docs/release/branches-monetization.md) for manual Apple checks.
