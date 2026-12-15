# Agent Instructions

## Documentation authority and navigation

- Start with the [documentation index](docs/README.md) and read only the guidance relevant to the task. For interface work use [hig.md](hig.md); for App Intents and related system integrations use [agentic.md](agentic.md). Neither file establishes that an optional platform or feature is supported.
- Treat source code, tests, and actual targets/build settings as evidence of current behavior and configuration. The README describes intended product and platform scope; investigate and explicitly report discrepancies rather than assuming either is current.
- Follow applicable agent instructions and the user's current request for mandatory rules and scope. A current issue describes requested or proposed work, not proof it is implemented. Resolve conflicting requirements explicitly; do not silently override safety or project constraints.
- Platform and integration guides apply only where relevant and supported. Decision records, audits, spikes, and dated notes may describe historical or proposed states; check their status, date, source evidence, and any successor before relying on them. Never claim a capability or device validation based on documentation alone.
- Keep each topic's reusable guidance in its owning file; link to it rather than copying checklists. Record material documentation conflicts, verification performed, and remaining limitations.

## Required guides for development

These apply to new and changed code. Before starting, read every guide whose topic the task touches, follow it, and say in your report where the change does not meet it. Existing code that falls short is a gap to report, not a reason to widen the task. A guide never adds a platform, target, permission or feature by itself.

| When the task touches | Read |
| --- | --- |
| Any user interface | [hig.md](hig.md) |
| Any user-facing text, formatting of dates, numbers or money, sorting or layout direction | [docs/localization.md](docs/localization.md) |
| Data that is stored, synced, sent or logged; credentials, permissions, entitlements, third-party services | [docs/privacy.md](docs/privacy.md) |
| The Mac app | [docs/platforms/mac.md](docs/platforms/mac.md) |
| The iPhone or iPad app | [docs/platforms/iphone-ipad.md](docs/platforms/iphone-ipad.md) |
| Compact and expanded layouts, resizing, folding devices | [docs/platforms/duo.md](docs/platforms/duo.md) |
| A Watch app (none exists; needs a product decision first) | [docs/platforms/watch.md](docs/platforms/watch.md) |
| App Intents, Siri, Shortcuts | [agentic.md](agentic.md), [docs/integration/app-intents.md](docs/integration/app-intents.md) |
| Spotlight | [docs/integration/spotlight.md](docs/integration/spotlight.md) |
| MCP server, access for agents | [docs/integration/mcp.md](docs/integration/mcp.md) |
| URLs, navigation from outside the app | [docs/integration/deep-linking.md](docs/integration/deep-linking.md) |
| Share sheet, copy and paste, drag and drop, import and export | [docs/integration/content-sharing.md](docs/integration/content-sharing.md) |
| Files, folders, Open panels, Finder, Quick Look | [docs/integration/files.md](docs/integration/files.md) |
| Widgets, complications, controls | [docs/integration/widgets.md](docs/integration/widgets.md) |
| Notifications, Live Activities | [docs/integration/notifications.md](docs/integration/notifications.md) |
| Handoff | [docs/integration/handoff.md](docs/integration/handoff.md) |
